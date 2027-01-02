import Foundation

/// 长句纠错（P1）：把整串拼音与本地组词最优结果交给本地 Ollama `/api/generate`
/// 或兼容的云拼音网关，取回整句中文候选。
///
/// 约束：
/// - 纯文本、无凭据；地址与模型来自只读共享配置 `ime_config.json`；
/// - 仅在开启「允许完全访问」且配置了 http/https 地址时发起请求，超时/失败静默忽略；
/// - 输出必须做严格清洗（拒绝拼音回显、拒绝超长、只保留首行中文），避免污染候选栏。
struct LLMCorrectionRequest: Equatable {
    let url: URL
    let model: String
    let prompt: String
    let timeoutMs: Int
    let body: Data
}

enum LLMCorrection {
    /// 触发纠错的最小拼音字母数（单字/短词本地词库足够准确）。
    static let minPinyinLength = 6
    /// 纠错候选最大字符数，超过视为异常输出丢弃。
    static let maxOutputCharacters = 48

    static let systemPrompt = "你是中文输入法纠错助手。用户输入的是无声调拼音，请把它转换成最自然、最可能的简体中文句子。只输出转换后的中文句子，不要解释、不要输出拼音、不要加标点以外的任何内容。"

    /// 是否满足发起纠错请求的条件（纯字母拼音、达到长度阈值、开关开启、地址合法）。
    static func shouldRequest(config: ImeSharedConfig, preedit: String) -> Bool {
        guard config.llmCorrectEnabled else { return false }
        guard normalizeEndpoint(config.llmEndpoint) != nil else { return false }
        guard preedit.count >= minPinyinLength, preedit.count <= 64 else { return false }
        return preedit.allSatisfy { $0.isASCII && $0.isLetter }
    }

    /// 本地无中文候选兜底：生僻词/新词/长尾词本地词库未命中时，较短拼音也允许交给 LLM 尝试转换
    /// （仅在开启纠错、配置了合法地址、纯字母且长度 4–64 时生效；由调用方确认本地中文候选数为 0）。
    static func shouldRequestFallback(config: ImeSharedConfig, preedit: String) -> Bool {
        guard config.llmCorrectEnabled else { return false }
        guard normalizeEndpoint(config.llmEndpoint) != nil else { return false }
        guard preedit.count >= 4, preedit.count <= 64 else { return false }
        return preedit.allSatisfy { $0.isASCII && $0.isLetter }
    }

    /// 规范化服务地址：去空白与末尾 `/`，只接受 http/https 且必须带 host。
    static func normalizeEndpoint(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return trimmed
    }

    /// 构造给模型的提示词：拼音串 + 本地组词结果作为参考。
    static func prompt(pinyin: String, localBest: String) -> String {
        var lines: [String] = []
        lines.append("拼音：\(pinyin)")
        if !localBest.isEmpty {
            lines.append("本地组词参考：\(localBest)")
        }
        lines.append("请输出最可能的中文句子：")
        return lines.joined(separator: "\n")
    }

    /// 构造 Ollama `/api/generate` 的非流式请求；配置非法返回 nil。
    static func makeRequest(config: ImeSharedConfig, pinyin: String, localBest: String) -> URLRequest? {
        guard let base = normalizeEndpoint(config.llmEndpoint), let url = URL(string: base + "/api/generate") else {
            return nil
        }
        let payload: [String: Any] = [
            "model": config.llmModel.isEmpty ? "qwen2.5:7b" : config.llmModel,
            "prompt": prompt(pinyin: pinyin, localBest: localBest),
            "system": systemPrompt,
            "stream": false,
            "options": ["temperature": 0.1, "num_predict": 64],
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(max(0.5, Double(config.llmTimeoutMs) / 1000.0))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    /// 解析响应：兼容 Ollama `/api/generate`（`response`）与 OpenAI 风格（`message.content`）。
    static func parseResponse(data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let text = obj["response"] as? String, !text.isEmpty { return text }
        if let message = obj["message"] as? [String: Any], let content = message["content"] as? String, !content.isEmpty {
            return content
        }
        if let choices = obj["choices"] as? [[String: Any]], let first = choices.first {
            if let message = first["message"] as? [String: Any], let content = message["content"] as? String, !content.isEmpty {
                return content
            }
            if let text = first["text"] as? String, !text.isEmpty { return text }
        }
        return nil
    }

    /// 清洗模型输出：取首个非空行 → 去除首尾空白与引号/前缀 → 校验为中文且非拼音回显。
    static func sanitize(output: String, pinyin: String, localBest: String = "") -> String? {
        let lines = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard var first = lines.first else { return nil }
        // 去掉常见前缀（如「答案：」「中文：」）。
        for prefix in ["答案：", "答案:", "中文：", "中文:", "结果：", "结果:"] where first.hasPrefix(prefix) {
            first = String(first.dropFirst(prefix.count))
        }
        let quotes = CharacterSet(charactersIn: "\"'“”‘’` ")
        first = first.trimmingCharacters(in: quotes)
        guard !first.isEmpty, first.count <= maxOutputCharacters else { return nil }
        // 必须包含至少一个 CJK 统一表意文字，且不能是拼音/英文原文（避免模型复读）。
        let hasCJK = first.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        guard hasCJK else { return nil }
        let asciiLetters = first.filter { $0.isASCII && $0.isLetter }
        guard asciiLetters.isEmpty else { return nil }
        let compact = first.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: " ", with: "").lowercased()
        if compact == pinyin.lowercased() || compact == localBest.lowercased() { return nil }
        return first
    }

    /// 生成一条纠错候选；与本地最优候选相同（或清洗失败）返回 nil。
    static func makeCandidate(output: String, pinyin: String, localBest: String) -> Candidate? {
        guard let text = sanitize(output: output, pinyin: pinyin, localBest: localBest) else { return nil }
        if text == localBest { return nil }
        return Candidate(
            text: text,
            comment: "长句纠错",
            source: .localPredict,
            kind: .chinese,
            baseScore: 900,
            userFreq: 0,
            decayedUserFreq: 0,
            contextBonus: 0,
            finalScore: 1.0
        )
    }
}

/// 异步请求器：只在主线程回调，带请求代次（generation）丢弃过期结果。
final class LLMCorrectionService {
    private let session: URLSession
    private var generation = 0

    init(session: URLSession? = nil) {
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 5
            config.timeoutIntervalForResource = 8
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
    }

    func cancel() {
        generation += 1
    }

    /// 发起纠错请求；`completion` 始终在主线程调用，过期/失败时传 nil。
    func correct(
        config: ImeSharedConfig,
        pinyin: String,
        localBest: String,
        completion: @escaping (Candidate?) -> Void
    ) {
        guard let request = LLMCorrection.makeRequest(config: config, pinyin: pinyin, localBest: localBest) else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        generation += 1
        let token = generation
        session.dataTask(with: request) { [weak self] data, _, error in
            let candidate: Candidate?
            if error == nil, let data = data, let output = LLMCorrection.parseResponse(data: data) {
                candidate = LLMCorrection.makeCandidate(output: output, pinyin: pinyin, localBest: localBest)
            } else {
                candidate = nil
            }
            DispatchQueue.main.async {
                guard let self = self, self.generation == token else {
                    completion(nil)
                    return
                }
                completion(candidate)
            }
        }.resume()
    }
}
