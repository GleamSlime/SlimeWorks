import Foundation

/// 输入法共享配置（只读快照）。
///
/// 字段与 `lib/core/services/ime/ime_shared_contract.dart` 的 `ImeSharedConfig` 对齐；
/// 主应用写入 App Group `group.com.gleamslime.works.widgets` 容器下的 `ime_config.json`，
/// 键盘扩展只读取、不写入。`schema_version` 不兼容或字段类型异常时返回 nil，由调用方回退默认配置。
struct ImeSharedConfig: Equatable {
    static let schemaVersion = 1
    /// 复用系统小组件的 App Group，不另起 App Group 名（PRD §4）。
    static let appGroupIdentifier = "group.com.gleamslime.works.widgets"
    static let configFileName = "ime_config.json"
    static let clipboardCacheFileName = "ime_clipboard_cache.json"
    /// 个人词频只读快照（相对 App Group 容器根目录）；主应用尚未写入时为缺失，键盘使用会话内词频。
    static let personalFrequencyRelativePath = "ime/personal_freq.json"
    /// lite 词库文本（相对 App Group 容器根目录），格式见 README。
    static let liteDictRelativePath = "ime/dict/lite/current.txt"

    var nodeMode: String = "local"
    var nodeId: String = "local"
    var nodeEndpoint: String = ""
    var nodePredictEnabled: Bool = true
    var predictTimeoutMs: Int = 160
    var skinId: String = "slime_works"
    var mascotEnabled: Bool = true
    var reduceMotion: Bool = false
    var dictVersion: String = "0.0.0"
    var dictTier: String = "full"
    var dictSha256: String = ""
    var dictInstalledAtMs: Int = 0
    var clipboardEnabled: Bool = false
    var clipboardRealtime: Bool = false
    var clipboardPollMs: Int = 1500
    var clipboardMaxItems: Int = 100
    var clipboardRetentionDays: Int = 7
    var updatedAtMs: Int = 0
    /// 长句纠错（P1）：本地 Ollama / 兼容云拼音网关；仅在开启完全访问且配置了地址时请求。
    var llmCorrectEnabled: Bool = false
    var llmEndpoint: String = ""
    var llmModel: String = "qwen2.5:7b"
    var llmTimeoutMs: Int = 3000

    /// 默认配置：与 Dart 侧 `ImeSharedConfig.defaults()` 保持一致（未连接节点、内置离线兜底）。
    static let defaults = ImeSharedConfig()

    /// 解析共享配置根对象；非对象、schema 版本不匹配时返回 nil。
    static func parse(json: [String: Any]) -> ImeSharedConfig? {
        guard let version = intValue(json["schema_version"]), version == schemaVersion else {
            return nil
        }
        // node_id 是主应用写入的必填项；缺失/空白视为无效快照，回退默认配置。
        guard let nodeId = json["node_id"] as? String, !nodeId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        var config = ImeSharedConfig.defaults
        config.nodeMode = (json["node_mode"] as? String) == "remote" ? "remote" : "local"
        config.nodeId = nodeId
        config.nodeEndpoint = stringValue(json["node_endpoint"], fallback: "")
        config.nodePredictEnabled = boolValue(json["node_predict_enabled"], fallback: true)
        config.predictTimeoutMs = clampInt(json["predict_timeout_ms"], fallback: 160, min: 80, max: 500)
        config.skinId = stringValue(json["skin_id"], fallback: "slime_works")
        config.mascotEnabled = boolValue(json["mascot_enabled"], fallback: true)
        config.reduceMotion = boolValue(json["reduce_motion"], fallback: false)
        config.dictVersion = stringValue(json["dict_version"], fallback: "0.0.0")
        config.dictTier = stringValue(json["dict_tier"], fallback: "full")
        config.dictSha256 = stringValue(json["dict_sha256"], fallback: "")
        config.dictInstalledAtMs = nonNegativeInt(json["dict_installed_at_ms"])
        config.clipboardEnabled = boolValue(json["clipboard_enabled"], fallback: false)
        config.clipboardRealtime = boolValue(json["clipboard_realtime"], fallback: false)
        config.clipboardPollMs = clampInt(json["clipboard_poll_ms"], fallback: 1500, min: 500, max: 5000)
        config.clipboardMaxItems = clampInt(json["clipboard_max_items"], fallback: 100, min: 1, max: 5000)
        config.clipboardRetentionDays = clampInt(json["clipboard_retention_days"], fallback: 7, min: 1, max: 365)
        config.updatedAtMs = nonNegativeInt(json["updated_at_ms"])
        config.llmCorrectEnabled = boolValue(json["llm_correct_enabled"], fallback: false)
        config.llmEndpoint = stringValue(json["llm_endpoint"], fallback: "")
        let model = stringValue(json["llm_model"], fallback: "").trimmingCharacters(in: .whitespacesAndNewlines)
        config.llmModel = model.isEmpty ? "qwen2.5:7b" : model
        config.llmTimeoutMs = clampInt(json["llm_timeout_ms"], fallback: 3000, min: 500, max: 10000)
        return config
    }

    /// 解析共享配置 JSON 数据；格式错误返回 nil（不抛异常）。
    static func parse(data: Data) -> ImeSharedConfig? {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else { return nil }
        return parse(json: dict)
    }

    // MARK: - 宽松取值（与 Dart 侧 _string/_bool/_int 的兜底语义一致）

    private static func stringValue(_ raw: Any?, fallback: String) -> String {
        (raw as? String) ?? fallback
    }

    private static func boolValue(_ raw: Any?, fallback: Bool) -> Bool {
        if let value = raw as? Bool { return value }
        if let number = raw as? NSNumber {
            // JSON 里 0/1 也可能被解析成 NSNumber；与 Dart `raw is bool` 不同，这里保守按数值布尔处理。
            return number.intValue != 0
        }
        return fallback
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let number = raw as? NSNumber { return number.intValue }
        return nil
    }

    private static func nonNegativeInt(_ raw: Any?) -> Int {
        guard let value = intValue(raw), value >= 0 else { return 0 }
        return value
    }

    private static func clampInt(_ raw: Any?, fallback: Int, min lower: Int, max upper: Int) -> Int {
        guard let value = intValue(raw) else { return fallback }
        return Swift.max(lower, Swift.min(upper, value))
    }
}

// MARK: - 个人词频只读快照（本地约定，主应用尚未写入时缺失）

/// 个人词频条目：`count` 为累计选择次数（用于 `×N` 徽标），`contextPrev` 为选择该词时前一个已上屏词。
struct PersonalFrequencyEntry: Equatable {
    let text: String
    let count: Int
    let lastUsedAtMs: Int
    let contextPrev: String
}

struct PersonalFrequencySnapshot: Equatable {
    let nodeId: String
    let entries: [PersonalFrequencyEntry]

    /// 可接受的最大条目数，防止异常/损坏文件撑爆扩展内存。
    static let maxEntries = 5000

    /// 解析 `ime/personal_freq.json`：
    /// `{"schema_version":1,"node_id":"local","entries":[{"text":"泥壕","count":3,"last_used_at_ms":1767...,"context_prev":"你好"}]}`
    static func parse(data: Data) -> PersonalFrequencySnapshot? {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else { return nil }
        if let version = dict["schema_version"] as? Int, version != 1 { return nil }
        guard let rawEntries = dict["entries"] as? [[String: Any]] else { return nil }
        let nodeId = (dict["node_id"] as? String) ?? "local"
        var result: [PersonalFrequencyEntry] = []
        result.reserveCapacity(Swift.min(rawEntries.count, maxEntries))
        for raw in rawEntries {
            if result.count >= maxEntries { break }
            guard let text = raw["text"] as? String, !text.isEmpty else { continue }
            let count = max(0, (raw["count"] as? NSNumber)?.intValue ?? 0)
            guard count > 0 else { continue }
            let lastUsed = max(0, (raw["last_used_at_ms"] as? NSNumber)?.intValue ?? 0)
            let contextPrev = (raw["context_prev"] as? String) ?? ""
            result.append(PersonalFrequencyEntry(text: text, count: count, lastUsedAtMs: lastUsed, contextPrev: contextPrev))
        }
        return PersonalFrequencySnapshot(nodeId: nodeId, entries: result)
    }
}

// MARK: - 剪切板本地只读缓存（元数据 + 可选明文）

struct ClipboardCacheEntry: Equatable {
    enum Kind: String {
        case text
        case image
        case unknown
    }

    let id: String
    let kind: Kind
    let preview: String
    /// 仅当主应用在本地缓存中附带明文时存在；端到端加密条目（ciphertext）不会出现在这里，键盘不负责解密。
    let text: String?
    let sourceDevice: String
    let createdAtMs: Int
    let sizeBytes: Int
    let encrypted: Bool

    /// 是否可以直接 `insertText` 上屏。
    var isInsertableText: Bool {
        kind == .text && !(text ?? "").isEmpty
    }
}

struct ClipboardCacheSnapshot: Equatable {
    let nodeId: String
    let entries: [ClipboardCacheEntry]

    static let maxEntries = 100

    /// 解析 `ime_clipboard_cache.json`：
    /// `{"schema_version":1,"node_id":"local","entries":[{"id":"...","kind":"text","preview":"...","text":"...","source_device":"iPhone","created_at_ms":1767...,"size_bytes":12,"encrypted":false}]}`
    static func parse(data: Data) -> ClipboardCacheSnapshot? {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else { return nil }
        if let version = dict["schema_version"] as? Int, version != 1 { return nil }
        guard let rawEntries = dict["entries"] as? [[String: Any]] else { return nil }
        let nodeId = (dict["node_id"] as? String) ?? "local"
        var result: [ClipboardCacheEntry] = []
        for (index, raw) in rawEntries.enumerated() {
            if result.count >= maxEntries { break }
            let kind = ClipboardCacheEntry.Kind(rawValue: (raw["kind"] as? String) ?? "") ?? .unknown
            let rawText = raw["text"] as? String
            let preview = (raw["preview"] as? String) ?? (rawText.map { String($0.prefix(80)) } ?? "")
            let id = (raw["id"] as? String) ?? "cache-\(index)"
            result.append(ClipboardCacheEntry(
                id: id,
                kind: kind,
                preview: preview,
                text: rawText,
                sourceDevice: (raw["source_device"] as? String) ?? "未知设备",
                createdAtMs: max(0, (raw["created_at_ms"] as? NSNumber)?.intValue ?? 0),
                sizeBytes: max(0, (raw["size_bytes"] as? NSNumber)?.intValue ?? 0),
                encrypted: (raw["encrypted"] as? Bool) ?? false
            ))
        }
        return ClipboardCacheSnapshot(nodeId: nodeId, entries: result)
    }
}

// MARK: - 分享扩展快捷同步（Share Extension → 剪切板本地缓存）

/// 把系统分享面板送来的文本/链接合并进 `ime_clipboard_cache.json`（只写 App Group 容器）。
///
/// 键盘只读该缓存；分享扩展与主应用都可写，合并时保留已有条目、去重同文、最多 100 条。
enum ClipboardShareMerger {
    static let maxEntries = ClipboardCacheSnapshot.maxEntries
    static let maxTextBytes = 256 * 1024
    static let previewLength = 80

    /// 合并一条分享文本；text 为空/超长返回 nil。
    static func merge(existingData: Data?, text rawText: String, nowMs: Int, sourceDevice: String = "系统分享") -> Data? {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= maxTextBytes else { return nil }
        var existingEntries: [[String: Any]] = []
        var nodeId = "local"
        if let data = existingData,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            nodeId = (obj["node_id"] as? String) ?? "local"
            existingEntries = (obj["entries"] as? [[String: Any]]) ?? []
        }
        var entries: [[String: Any]] = []
        for entry in existingEntries {
            if let existingText = entry["text"] as? String, existingText == text { continue }
            entries.append(entry)
        }
        let preview = String(text.prefix(previewLength)).replacingOccurrences(of: "\n", with: " ")
        let newEntry: [String: Any] = [
            "id": "share-\(nowMs)",
            "kind": "text",
            "preview": preview,
            "text": text,
            "source_device": sourceDevice,
            "created_at_ms": nowMs,
            "size_bytes": text.utf8.count,
            "encrypted": false,
        ]
        entries.insert(newEntry, at: 0)
        if entries.count > maxEntries { entries = Array(entries.prefix(maxEntries)) }
        let root: [String: Any] = [
            "schema_version": 1,
            "node_id": nodeId,
            "entries": entries,
        ]
        return try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }
}

// MARK: - 相对时间文案

enum RelativeTime {
    /// 将毫秒时间戳格式化为简短中文相对时间；用于剪切板条目的来源/时间副标题。
    static func describe(ms: Int, nowMs: Int) -> String {
        guard ms > 0 else { return "" }
        let diffSeconds = max(0, nowMs - ms) / 1000
        if diffSeconds < 60 { return "刚刚" }
        if diffSeconds < 3600 { return "\(diffSeconds / 60) 分钟前" }
        if diffSeconds < 86_400 { return "\(diffSeconds / 3600) 小时前" }
        if diffSeconds < 86_400 * 30 { return "\(diffSeconds / 86_400) 天前" }
        return "较早"
    }
}
