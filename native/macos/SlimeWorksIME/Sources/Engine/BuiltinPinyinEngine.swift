import Foundation

/// 内置最小全拼表：仅在 librime 不可用时兜底，保证基本中文输入不中断。
/// 候选窗会同时显示「引擎不可用 · 内置词表」提示；完整词库由 librime + 节点词库包负责。
final class BuiltinPinyinEngine: InputEngine {
    let displayName = "builtin-pinyin"
    private(set) var lastError: String? = "librime 不可用，已回退内置最小全拼表"
    var isReady: Bool { true }

    private(set) var input: String = ""
    private var allCandidates: [String] = []
    private var pageIndex: Int = 0
    private let pageSize = 5

    /// 常用词 → 候选（按优先级）。
    private static let words: [String: [String]] = [
        "nihao": ["你好", "泥壕"],
        "nihaoma": ["你好吗"],
        "ninhao": ["您好"],
        "shilaimu": ["史莱姆"],
        "shijie": ["世界"],
        "shijian": ["时间"],
        "zhongguo": ["中国"],
        "zhongwen": ["中文"],
        "shurufa": ["输入法"],
        "shuru": ["输入"],
        "lianxiang": ["联想"],
        "jianpan": ["键盘"],
        "pifu": ["皮肤"],
        "pinyin": ["拼音"],
        "heimao": ["黑猫"],
        "heimao fen hui": ["黑猫粉灰"],
        "women": ["我们"],
        "shenme": ["什么"],
        "zenme": ["怎么"],
        "keyi": ["可以"],
        "meiyou": ["没有"],
        "yige": ["一个"],
        "zhege": ["这个"],
        "ceshi": ["测试"],
        "zaoshanghao": ["早上好"],
        "xiexie": ["谢谢"],
        "pengyou": ["朋友"],
        "diannao": ["电脑"],
        "shouji": ["手机"],
        "jiedian": ["节点"],
    ]

    /// 音节 → 单字候选。
    private static let syllables: [String: [String]] = [
        "ni": ["你", "泥"], "hao": ["好", "壕"], "nin": ["您"],
        "shi": ["是", "史", "时", "世", "试", "十"], "lai": ["来"], "mu": ["姆"],
        "jie": ["界", "节"], "jian": ["间", "键"], "zhong": ["中"], "guo": ["国"],
        "wen": ["文"], "shu": ["输", "书"], "ru": ["入"], "fa": ["法"],
        "lian": ["联"], "xiang": ["想"], "pan": ["盘"], "pin": ["拼"], "yin": ["音"],
        "pi": ["皮"], "fu": ["肤"], "hei": ["黑"], "mao": ["猫"], "wo": ["我"],
        "men": ["们"], "shen": ["什"], "me": ["么"], "zen": ["怎"], "ke": ["可"],
        "yi": ["以", "一"], "mei": ["没"], "ge": ["个"], "zhe": ["这"], "ce": ["测"],
        "ma": ["吗"], "xie": ["写", "谢"], "zao": ["早"], "shang": ["上"],
        "peng": ["朋"], "you": ["友", "有"], "dian": ["电", "点"], "nao": ["脑"],
        "shou": ["手"], "ji": ["机", "几"], "de": ["的"], "le": ["了"], "bu": ["不"],
        "da": ["大"], "xiao": ["小"], "ren": ["人"], "zai": ["在"], "tian": ["天"],
        "di": ["地"], "ta": ["他", "她", "它"], "shuo": ["说"], "yao": ["要"],
        "jiu": ["就", "九"], "neng": ["能"], "hui": ["会"], "zuo": ["做", "作"],
        "kan": ["看"], "ting": ["听"],
    ]

    private static let maxSyllableLength = 6

    // MARK: - 候选计算

    private var pageStart: Int { pageIndex * pageSize }

    private var pageCount: Int {
        max(1, (allCandidates.count + pageSize - 1) / pageSize)
    }

    private func output(handled: Bool = true, commit: String = "") -> EngineOutput {
        let start = pageStart
        let end = min(allCandidates.count, start + pageSize)
        let page = start < end ? Array(allCandidates[start..<end]) : []
        return EngineOutput(handled: handled, preedit: input, candidates: page,
                            pageIndex: pageIndex, pageCount: pageCount, commit: commit)
    }

    private func refresh(resetPage: Bool) {
        if resetPage { pageIndex = 0 }
        guard !input.isEmpty else {
            allCandidates = []
            pageIndex = 0
            return
        }
        var list: [String] = []
        if let exact = Self.words[input] {
            list.append(contentsOf: exact)
        }
        if let phrase = Self.phrase(for: input), !phrase.isEmpty, !list.contains(phrase) {
            list.append(phrase)
        }
        // 首个完整音节的单字候选，保证不完整输入也有候选可看。
        if let syllable = Self.firstSyllablePrefix(of: input), let chars = Self.syllables[syllable] {
            for ch in chars where !list.contains(ch) { list.append(ch) }
        }
        allCandidates = list
        pageIndex = min(pageIndex, pageCount - 1)
    }

    /// 贪心最长音节切分，并取每个音节的首个单字。
    private static func phrase(for raw: String) -> String? {
        var remaining = raw[...]
        var result = ""
        while !remaining.isEmpty {
            let maxLen = min(maxSyllableLength, remaining.count)
            var matched = false
            var len = maxLen
            while len >= 1 {
                let idx = remaining.index(remaining.startIndex, offsetBy: len)
                let prefix = String(remaining[..<idx])
                if let chars = syllables[prefix], let first = chars.first {
                    result += first
                    remaining = remaining[idx...]
                    matched = true
                    break
                }
                len -= 1
            }
            if !matched { return nil }
        }
        return result.isEmpty ? nil : result
    }

    /// 输入串开头能匹配到的最长完整音节。
    private static func firstSyllablePrefix(of raw: String) -> String? {
        let maxLen = min(maxSyllableLength, raw.count)
        var len = maxLen
        while len >= 1 {
            let idx = raw.index(raw.startIndex, offsetBy: len)
            let prefix = String(raw[..<idx])
            if syllables[prefix] != nil { return prefix }
            len -= 1
        }
        return nil
    }

    // MARK: - InputEngine

    func contextSnapshot() -> EngineOutput {
        output()
    }

    func appendLetter(_ letter: Character) -> EngineOutput {
        guard letter.isASCII, letter.isLetter else { return EngineOutput(handled: false) }
        input.append(Character(letter.lowercased()))
        refresh(resetPage: true)
        return output()
    }

    func handleSpace() -> EngineOutput {
        guard !allCandidates.isEmpty, pageStart < allCandidates.count else {
            return EngineOutput(handled: false)
        }
        let text = allCandidates[pageStart]
        clearComposition()
        return EngineOutput(handled: true, commit: text)
    }

    func handleBackspace() -> EngineOutput {
        guard !input.isEmpty else { return EngineOutput(handled: false) }
        input.removeLast()
        refresh(resetPage: true)
        return output()
    }

    func handleReturn() -> EngineOutput {
        guard !input.isEmpty else { return EngineOutput(handled: false) }
        let raw = input
        clearComposition()
        return EngineOutput(handled: true, commit: raw)
    }

    func handleEscape() -> EngineOutput {
        guard !input.isEmpty else { return EngineOutput(handled: false) }
        clearComposition()
        return EngineOutput(handled: true)
    }

    func selectCandidateOnCurrentPage(_ index: Int) -> EngineOutput {
        let absolute = pageStart + index
        guard index >= 0, absolute < allCandidates.count else { return EngineOutput(handled: false) }
        let text = allCandidates[absolute]
        clearComposition()
        return EngineOutput(handled: true, commit: text)
    }

    func changePage(backward: Bool) -> EngineOutput {
        guard !input.isEmpty else { return EngineOutput(handled: false) }
        let next = pageIndex + (backward ? -1 : 1)
        if next >= 0 && next < pageCount {
            pageIndex = next
        }
        return output()
    }

    func clearComposition() {
        input = ""
        allCandidates = []
        pageIndex = 0
    }
}
