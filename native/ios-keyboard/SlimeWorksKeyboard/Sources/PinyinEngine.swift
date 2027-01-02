import Foundation

// MARK: - 候选模型（对齐 PRD §4「统一候选模型」）

/// 候选来源；`node_predict` 为预留枚举值，本任务未接入在线节点联想。
enum CandidateSource: String {
    case localDict = "local_dict"
    case localPredict = "local_predict"
    case userHistory = "user_history"
    case nodePredict = "node_predict"
}

enum CandidateKind: String {
    case chinese
    case emoji
    case number
    case symbol
    case english
}

/// 统一候选：`final_score = normalized_base_score + α·ln(1+decayed_user_freq) + β·context_match_bonus`。
/// `userFreq` 为累计选择次数（用于 `×N` 徽标，不是连击计数）；`badgeCount` 仅在大于 0 时有值。
struct Candidate: Equatable {
    let text: String
    var comment: String?
    var source: CandidateSource
    var kind: CandidateKind
    var baseScore: Double
    var userFreq: Int
    var decayedUserFreq: Double
    var contextBonus: Double
    var finalScore: Double

    var badgeCount: Int? { userFreq > 0 ? userFreq : nil }
}

/// 选词事件：仅保存在键盘扩展内存中（待上报队列）；本任务不实现节点上报与共享容器写入。
struct SelectionEvent: Equatable {
    let eventId: String
    let preedit: String
    let selectedText: String
    let contextPrev: String
    let tsMs: Int
}

/// 输入方案：全拼（默认）与双拼（小鹤 / 自然码 / 微软）；九宫格由 `PinyinEngine.setNineKeyMode` 单独控制。
enum PinyinSchema: String, CaseIterable, Equatable {
    case quanpin
    case xiaohe
    case ziranma
    case microsoft

    var displayName: String {
        switch self {
        case .quanpin: return "全拼"
        case .xiaohe: return "小鹤双拼"
        case .ziranma: return "自然码双拼"
        case .microsoft: return "微软双拼"
        }
    }

    /// 双拼韵母键位表（每个键位给出候选韵母，按声母合法性选择）。
    private var finalTable: [Character: [String]] {
        switch self {
        case .quanpin:
            return [:]
        case .xiaohe:
            return [
                "q": ["iu"], "w": ["ei"], "e": ["e"], "r": ["uan", "er"], "t": ["ue", "ve"],
                "y": ["un"], "u": ["u"], "i": ["i"], "o": ["o", "uo"], "p": ["ie"],
                "a": ["a"], "s": ["ong", "iong"], "d": ["iang", "uang"], "f": ["en"], "g": ["eng"],
                "h": ["ang"], "j": ["an"], "k": ["ao"], "l": ["ai"],
                "z": ["ou"], "x": ["ia", "ua"], "c": ["uai", "ing"], "v": ["ui", "v"], "b": ["in"],
                "n": ["iao"], "m": ["ian"],
            ]
        case .ziranma:
            return [
                "q": ["iu"], "w": ["ia", "ua"], "e": ["e"], "r": ["uan", "er"], "t": ["ue", "ve"],
                "y": ["uai", "ing"], "u": ["u"], "i": ["i"], "o": ["o", "uo"], "p": ["un"],
                "a": ["a"], "s": ["ong", "iong"], "d": ["iang", "uang"], "f": ["en"], "g": ["eng"],
                "h": ["ang"], "j": ["an"], "k": ["ao"], "l": ["ai"],
                "z": ["ei"], "x": ["ie"], "c": ["iao"], "v": ["ui", "v"], "b": ["ou"],
                "n": ["in"], "m": ["ian"],
            ]
        case .microsoft:
            return [
                "q": ["iu"], "w": ["ei"], "e": ["e"], "r": ["uan", "er"], "t": ["ue", "ve"],
                "y": ["un"], "u": ["u"], "i": ["i"], "o": ["o", "uo"], "p": ["ie"],
                "a": ["a"], "s": ["ong", "iong"], "d": ["iang", "uang"], "f": ["en"], "g": ["eng"],
                "h": ["ang"], "j": ["an"], "k": ["ao"], "l": ["ai"],
                "z": ["ou"], "x": ["ia", "ua"], "c": ["uai", "ing"], "v": ["ui", "v"], "b": ["in"],
                "n": ["iao"], "m": ["ian"],
            ]
        }
    }

    /// 双拼声母键：zh/ch/sh 折叠到 v/i/u。
    private func initial(for key: Character) -> String? {
        switch key {
        case "v": return "zh"
        case "i": return "ch"
        case "u": return "sh"
        default:
            return key.isLetter ? String(key) : nil
        }
    }

    /// 把双拼按键串按两键一音节展开为全拼；无法识别的片段原样保留。
    func expand(_ rawKeystrokes: String) -> String {
        let keys = Array(rawKeystrokes.lowercased())
        guard self != .quanpin else { return String(keys) }
        var result = ""
        var index = 0
        while index + 1 < keys.count {
            let first = keys[index]
            let second = keys[index + 1]
            if let expanded = expandPair(first, second) {
                result += expanded
                index += 2
            } else {
                result.append(first)
                index += 1
            }
        }
        if index < keys.count {
            result.append(keys[index])
        }
        return result
    }

    private func expandPair(_ first: Character, _ second: Character) -> String? {
        guard let finals = finalTable[second] else { return nil }
        let isZeroInitial = ["a", "o", "e"].contains(first)
        if isZeroInitial {
            // 零声母：首键重复作声母，如 小鹤 `ai` → `ad` → 展开为 `ai`。
            for final in finals {
                let candidate = final.hasPrefix(String(first)) ? final : String(first) + final
                if PinyinSyllableSegmenter.isValidSyllable(candidate) { return candidate }
            }
            return finals.first.map { final in final.hasPrefix(String(first)) ? final : String(first) + final }
        }
        guard let initial = self.initial(for: first) else { return nil }
        for final in finals {
            var candidates = [initial + final]
            if ["j", "q", "x", "y"].contains(initial) && final.hasPrefix("v") {
                candidates.insert(initial + "u" + final.dropFirst(), at: 0)
            }
            for candidate in candidates where PinyinSyllableSegmenter.isValidSyllable(candidate) {
                return candidate
            }
        }
        return initial
    }
}

/// 全拼音节切分：用于候选区顶部拼音分段展示（如 `zhe'yang'shu'ru'mei'wen'ti`）与长句组词。
enum PinyinSyllableSegmenter {
    /// 现代汉语拼音全部合法音节（不含声调，ü 记作 v；声母 j/q/x/y 后的 ü 记作 u）。
    static let validSyllables: Set<String> = [
        "a", "o", "e", "ai", "ei", "ao", "ou", "an", "en", "ang", "eng", "er",
        "yi", "ya", "yo", "ye", "yao", "you", "yan", "yin", "yang", "ying", "yong",
        "wu", "wa", "wo", "wai", "wei", "wan", "wen", "wang", "weng",
        "yu", "yue", "yuan", "yun",
        "ba", "bo", "bai", "bei", "bao", "ban", "ben", "bang", "beng", "bi", "bie", "biao", "bian", "bin", "bing", "bu",
        "pa", "po", "pai", "pei", "pao", "pou", "pan", "pen", "pang", "peng", "pi", "pie", "piao", "pian", "pin", "ping", "pu",
        "ma", "mo", "me", "mai", "mei", "mao", "mou", "man", "men", "mang", "meng", "mi", "mie", "miao", "miu", "mian", "min", "ming", "mu",
        "fa", "fo", "fei", "fou", "fan", "fen", "fang", "feng", "fu",
        "da", "de", "dai", "dei", "dao", "dou", "dan", "den", "dang", "deng", "di", "die", "diao", "diu", "dian", "ding", "dong", "du", "duo", "dui", "duan", "dun",
        "ta", "te", "tai", "tao", "tou", "tan", "tang", "teng", "ti", "tie", "tiao", "tian", "ting", "tong", "tu", "tuo", "tui", "tuan", "tun",
        "na", "ne", "nai", "nei", "nao", "nou", "nan", "nen", "nang", "neng", "ni", "nie", "niao", "niu", "nian", "nin", "niang", "ning", "nong", "nu", "nuo", "nuan", "nun", "nv", "nve", "nü", "nüe",
        "la", "le", "lai", "lei", "lao", "lou", "lan", "lang", "leng", "li", "lia", "lie", "liao", "liu", "lian", "lin", "liang", "ling", "long", "lu", "luo", "luan", "lun", "lv", "lve", "lü", "lüe",
        "ga", "ge", "gai", "gei", "gao", "gou", "gan", "gen", "gang", "geng", "gong", "gu", "gua", "guo", "guai", "gui", "guan", "gun", "guang",
        "ka", "ke", "kai", "kei", "kao", "kou", "kan", "ken", "kang", "keng", "kong", "ku", "kua", "kuo", "kuai", "kui", "kuan", "kun", "kuang",
        "ha", "he", "hai", "hei", "hao", "hou", "han", "hen", "hang", "heng", "hong", "hu", "hua", "huo", "huai", "hui", "huan", "hun", "huang",
        "ji", "jia", "jie", "jiao", "jiu", "jian", "jin", "jiang", "jing", "jiong", "ju", "jue", "juan", "jun",
        "qi", "qia", "qie", "qiao", "qiu", "qian", "qin", "qiang", "qing", "qiong", "qu", "que", "quan", "qun",
        "xi", "xia", "xie", "xiao", "xiu", "xian", "xin", "xiang", "xing", "xiong", "xu", "xue", "xuan", "xun",
        "zha", "zhe", "zhai", "zhei", "zhao", "zhou", "zhan", "zhen", "zhang", "zheng", "zhong", "zhu", "zhua", "zhuo", "zhuai", "zhui", "zhuan", "zhun", "zhuang",
        "cha", "che", "chai", "chao", "chou", "chan", "chen", "chang", "cheng", "chong", "chu", "chua", "chuo", "chuai", "chui", "chuan", "chun", "chuang",
        "sha", "she", "shai", "shei", "shao", "shou", "shan", "shen", "shang", "sheng", "shu", "shua", "shuo", "shuai", "shui", "shuan", "shun", "shuang",
        "re", "ri", "rao", "rou", "ran", "ren", "rang", "reng", "rong", "ru", "rua", "ruo", "rui", "ruan", "run",
        "za", "ze", "zai", "zei", "zao", "zou", "zan", "zen", "zang", "zeng", "zong", "zu", "zuo", "zui", "zuan", "zun",
        "ca", "ce", "cai", "cao", "cou", "can", "cen", "cang", "ceng", "cong", "cu", "cuo", "cui", "cuan", "cun",
        "sa", "se", "sai", "sao", "sou", "san", "sen", "sang", "seng", "song", "su", "suo", "sui", "suan", "sun",
    ]

    static func isValidSyllable(_ syllable: String) -> Bool {
        validSyllables.contains(syllable)
    }

    /// 把连续小写字母切成音节序列；无法切分的片段保持原样输出。
    static func syllables(of input: String) -> [String] {
        let chars = Array(input.lowercased())
        guard !chars.isEmpty else { return [] }
        let n = chars.count
        // 仅允许字母；非字母片段直接原样分段。
        var pieces: [String] = []
        var i = 0
        while i < n {
            if chars[i] == "'" {
                // 分隔符本身不进入音节序列，避免出现空段 / 双引号。
                i += 1
                continue
            }
            if !(chars[i].isASCII && chars[i].isLetter) {
                var j = i
                while j < n, !(chars[j].isASCII && chars[j].isLetter), chars[j] != "'" { j += 1 }
                pieces.append(String(chars[i..<j]))
                i = j
                continue
            }
            var j = i
            while j < n, chars[j].isASCII, chars[j].isLetter { j += 1 }
            pieces.append(contentsOf: segmentLetterRun(String(chars[i..<j])))
            i = j
        }
        return pieces
    }

    /// 单次字母串的音节切分：优先完整覆盖、较长音节优先；不完整尾部保留为一段。
    static func segmentLetterRun(_ run: String) -> [String] {
        let chars = Array(run)
        let n = chars.count
        guard n > 0 else { return [] }
        // dp[i]：前缀 0..<i 的最佳切分（得分、切分段数、片段）；不可达为 nil。
        var dp: [(score: Int, pieces: [String])?] = Array(repeating: nil, count: n + 1)
        dp[0] = (0, [])
        var i = 0
        while i < n {
            guard let current = dp[i] else { i += 1; continue }
            var matched = false
            let maxLen = min(6, n - i)
            if maxLen >= 1 {
                for len in stride(from: maxLen, through: 1, by: -1) {
                    let piece = String(chars[i..<(i + len)])
                    if isValidSyllable(piece) {
                        let score = current.score + len * 10 + len // 长音节优先
                        let next = i + len
                        if dp[next] == nil || (dp[next]!.score < score) {
                            dp[next] = (score, current.pieces + [piece])
                        }
                        matched = true
                    }
                }
            }
            _ = matched
            i += 1
        }
        if let full = dp[n] { return full.pieces }
        // 无法完整切分：保留从最远可达位置起的剩余字符作为最后一段。
        var best = 0
        for pos in stride(from: n - 1, through: 0, by: -1) where dp[pos] != nil {
            best = pos
            break
        }
        var pieces = dp[best]?.pieces ?? []
        if best < n { pieces.append(String(chars[best..<n])) }
        return pieces
    }

    /// 候选区顶部展示用：音节间以 `'` 分隔（如 `zhe'yang'shu'ru'mei'wen'ti`）。
    static func segmented(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return syllables(of: trimmed).joined(separator: "'")
    }
}

/// 九宫格 T9 映射：2 abc / 3 def / 4 ghi / 5 jkl / 6 mno / 7 pqrs / 8 tuv / 9 wxyz。
enum NineKeyMapper {
    static let digitByLetter: [Character: Character] = {
        var map: [Character: Character] = [:]
        let groups: [(Character, String)] = [
            ("2", "abc"), ("3", "def"), ("4", "ghi"), ("5", "jkl"),
            ("6", "mno"), ("7", "pqrs"), ("8", "tuv"), ("9", "wxyz"),
        ]
        for (digit, letters) in groups {
            for ch in letters { map[ch] = digit }
        }
        return map
    }()

    static func signature(_ pinyin: String) -> String {
        var out = ""
        for ch in pinyin.lowercased() where ch.isASCII && ch.isLetter {
            if let digit = digitByLetter[ch] { out.append(digit) }
        }
        return out
    }
}

// MARK: - 词典条目

/// 词典条目：`pinyin` 为无空格小写全拼（音节间以空格分隔输入），`initials` 为简拼首字母串。
struct DictEntry: Equatable {
    let pinyin: String
    let initials: String
    let word: String
    let weight: Double
    let shortWeight: Double

    init(pinyin: String, word: String, weight: Double, shortWeight: Double? = nil) {
        let parts = pinyin.lowercased().split(whereSeparator: { $0 == " " || $0 == "'" }).map(String.init)
        self.pinyin = parts.joined()
        self.initials = parts.compactMap { $0.first.map(String.init) }.joined()
        self.word = word
        self.weight = max(1, weight)
        self.shortWeight = max(1, shortWeight ?? max(40, weight * 0.3))
    }

    /// 解析 lite 词库文本的一行：`拼音(音节可空格) \t 词 \t 权重 [\t 简拼权重]`；`#` 开头为注释。
    /// 也接受无 Tab 的空白分隔形式（此时拼音不含空格），如 `nihao 你好 900`。
    static func parse(line: String) -> DictEntry? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { return nil }
        var fields: [String]
        if trimmed.contains("\t") {
            fields = trimmed.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        } else {
            fields = trimmed.split(whereSeparator: { $0 == " " }).map(String.init)
        }
        guard fields.count >= 2 else { return nil }
        let pinyin = fields[0]
        let word = fields[1]
        guard !pinyin.isEmpty, !word.isEmpty,
              pinyin.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == " " || $0 == "'") }),
              word.count <= 32 else { return nil }
        let weight = fields.count >= 3 ? (Double(fields[2]) ?? 500) : 500
        let short = fields.count >= 4 ? Double(fields[3]) : nil
        guard weight > 0 else { return nil }
        return DictEntry(pinyin: pinyin, word: word, weight: weight, shortWeight: short)
    }
}

// MARK: - 个人词频（会话内学习 + 共享容器只读快照）

final class PersonalFrequencyStore {
    struct Entry: Equatable {
        var count: Int
        var decayed: Double
        var lastUsedAtMs: Int
        var contextPrev: String
    }

    /// 内存待上报队列上限：无 Full Access 时不上报，只保留最近事件，防止无限增长。
    static let maxPendingEvents = 200
    /// 个人词频权重半衰期（天），与 PRD 默认值一致。
    var halfLifeDays: Double = 30

    private(set) var entries: [String: Entry] = [:]
    private(set) var pendingEvents: [SelectionEvent] = []

    /// 载入只读快照：`count` 作为累计次数，`decayed` 由最近使用时间按半衰期折算（简化模型）。
    func load(_ snapshot: PersonalFrequencySnapshot, nowMs: Int) {
        entries.removeAll(keepingCapacity: true)
        for item in snapshot.entries where item.count > 0 {
            entries[item.text] = Entry(
                count: item.count,
                decayed: decayedValue(count: item.count, lastUsedAtMs: item.lastUsedAtMs, nowMs: nowMs),
                lastUsedAtMs: item.lastUsedAtMs,
                contextPrev: item.contextPrev
            )
        }
    }

    func decayedValue(count: Int, lastUsedAtMs: Int, nowMs: Int) -> Double {
        guard lastUsedAtMs > 0, nowMs > lastUsedAtMs else { return Double(count) }
        let ageDays = Double(nowMs - lastUsedAtMs) / 86_400_000.0
        return Double(count) * pow(0.5, ageDays / max(halfLifeDays, 0.5))
    }

    func info(for text: String) -> Entry? { entries[text] }

    /// 记录一次选词：累计次数 +1（徽标 ×N）、衰减权重 +1、写入内存待上报队列。
    @discardableResult
    func recordSelection(text: String, preedit: String, contextPrev: String, nowMs: Int) -> SelectionEvent {
        var entry = entries[text] ?? Entry(count: 0, decayed: 0, lastUsedAtMs: nowMs, contextPrev: "")
        entry.count += 1
        entry.decayed += 1.0
        entry.lastUsedAtMs = nowMs
        if !contextPrev.isEmpty { entry.contextPrev = contextPrev }
        entries[text] = entry
        let event = SelectionEvent(
            eventId: UUID().uuidString, preedit: preedit, selectedText: text, contextPrev: contextPrev, tsMs: nowMs
        )
        if pendingEvents.count >= Self.maxPendingEvents {
            pendingEvents.removeFirst(pendingEvents.count - Self.maxPendingEvents + 1)
        }
        pendingEvents.append(event)
        return event
    }

    /// 内存告警时只保留最近少量待上报事件（队列本身不持久化，丢失不影响输入）。
    func trimForMemoryPressure(keeping keep: Int = 20) {
        if pendingEvents.count > keep {
            pendingEvents.removeFirst(pendingEvents.count - keep)
        }
        if entries.count > 2000 {
            let sorted = entries.sorted { $0.value.decayed > $1.value.decayed }.prefix(2000)
            entries = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
        }
    }

    func removeAll() {
        entries.removeAll()
        pendingEvents.removeAll()
    }
}

// MARK: - 拼音引擎（本地兜底）

/// 本地全拼输入引擎（不依赖 librime）。
///
/// 能力：内置最小全拼词典（全拼精确 / 模糊前缀 / 简拼首字母 / 中英混输 / 数字与 Emoji 混排候选）、
/// 个人词频加权（共享容器只读快照 + 会话内选词学习）、上下文联想（`predictCandidates`，纯本地词表 + 个人词频上下文）。
/// 未实现：librime 静态库、节点在线联想（`node_predict` 仅预留）、词频上报与写共享容器。
final class PinyinEngine {
    // 排序参数：与 PRD 统一排序公式同语义（客户端本地兜底实现；节点侧 Rust 为权威实现）。
    static let alpha: Double = 0.8
    static let beta: Double = 1.2
    static let emojiBaseRatio: Double = 0.45
    static let maxCandidates = 96
    static let maxPreeditLength = 48
    /// 合并词典后的条目上限：lite 词库再大也裁剪到该数量，守住扩展内存。
    static let maxDictionaryEntries = 12_000
    private static let maxPredictCache = 24

    private(set) var preedit: String = ""
    private(set) var entries: [DictEntry] = []
    let personal: PersonalFrequencyStore
    private var predictCache: [String: [Candidate]] = [:]
    private var pinyinIndex: [String: [DictEntry]] = [:]
    private var dictionaryVersionTag: String = "builtin"

    init(personal: PersonalFrequencyStore = PersonalFrequencyStore()) {
        self.personal = personal
        rebuild(with: Self.builtinEntries)
    }

    // MARK: 输入状态

    /// 输入方案（全拼 / 双拼）；切换时保留当前组合串并重新展开。
    var schema: PinyinSchema = .quanpin {
        didSet {
            guard schema != oldValue else { return }
            invalidatePredictCache()
        }
    }

    /// 是否处于九宫格 T9 输入模式（组合串存储数字 2-9）。
    private(set) var isNineKeyMode = false

    func setNineKeyMode(_ enabled: Bool) {
        guard isNineKeyMode != enabled else { return }
        isNineKeyMode = enabled
        preedit = ""
        invalidatePredictCache()
    }

    /// 追加九宫格数字键（2-9）。非数字或超长返回 false。
    @discardableResult
    func appendNineDigit(_ digit: String) -> Bool {
        guard digit.count == 1, let ch = digit.first, ch.isASCII, ch.isNumber, ("2"..."9").contains(ch) else { return false }
        guard preedit.count < Self.maxPreeditLength else { return false }
        preedit.append(ch)
        return true
    }

    /// 把组合串按当前方案展开为全拼（全拼原样返回；双拼按两键一音节展开）。
    func fullPinyin(for input: String) -> String {
        let raw = input.lowercased()
        guard schema != .quanpin else { return raw }
        guard raw.allSatisfy({ $0.isASCII && $0.isLetter }) else { return raw }
        // 组合串含分隔符 `'` 时逐段展开。
        return raw.split(separator: "'").map { schema.expand(String($0)) }.joined()
    }

    /// 候选区顶部展示的拼音：全拼/双拼按音节用 `'` 分段；九宫格显示数字原文。
    var preeditDisplay: String {
        guard !preedit.isEmpty else { return "" }
        if isNineKeyMode { return preedit }
        return PinyinSyllableSegmenter.segmented(fullPinyin(for: preedit))
    }

    /// 上屏原始拼音（回车 / 插入符号前）：返回用户键入的原始组合串并清空组合串，不自动选首候选。
    @discardableResult
    func commitRawPreedit() -> String {
        let raw = preedit
        if !raw.isEmpty { preedit = "" }
        invalidatePredictCache()
        return raw
    }

    /// 追加字母（自动转小写）。超出长度上限或非 a-z 返回 false。
    @discardableResult
    func appendLetter(_ letter: String) -> Bool {
        let lower = letter.lowercased()
        guard lower.count == 1, let ch = lower.first, ch.isASCII, ch.isLetter else { return false }
        guard preedit.count < Self.maxPreeditLength else { return false }
        preedit.append(ch)
        return true
    }

    /// 追加数字（进入组合串，候选含原文/逐位读法/数值读法）。
    @discardableResult
    func appendDigit(_ digit: String) -> Bool {
        guard digit.count == 1, let ch = digit.first, ch.isASCII, ch.isNumber else { return false }
        guard preedit.count < Self.maxPreeditLength else { return false }
        preedit.append(ch)
        return true
    }

    /// 退格：组合串非空时删除最后一个字符并返回 true；为空返回 false（由调用方转发 deleteBackward）。
    @discardableResult
    func backspace() -> Bool {
        guard !preedit.isEmpty else { return false }
        preedit.removeLast()
        invalidatePredictCache()
        return true
    }

    func clearComposition() {
        preedit = ""
    }

    /// 测试/恢复用：直接设置组合串（仅保留 a-z、0-9、'）。
    func setPreedit(_ raw: String) {
        let filtered = raw.lowercased().filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "'" }
        preedit = String(filtered.prefix(Self.maxPreeditLength))
    }

    // MARK: 词典

    /// 合并外部 lite 词库文本行：同 (拼音, 词) 覆盖权重，新词追加；超过上限时按权重裁剪。
    /// 返回成功解析的条目数（0 表示文件为空/格式不符，保持原词典）。
    @discardableResult
    func loadDictionary(lines: [String], versionTag: String = "lite") -> Int {
        let parsed = lines.compactMap { DictEntry.parse(line: $0) }
        guard !parsed.isEmpty else { return 0 }
        var merged: [String: DictEntry] = [:]
        merged.reserveCapacity(min(entries.count + parsed.count, Self.maxDictionaryEntries * 2))
        for entry in entries { merged[entry.pinyin + "\u{1F}" + entry.word] = entry }
        for entry in parsed { merged[entry.pinyin + "\u{1F}" + entry.word] = entry }
        var list = Array(merged.values)
        if list.count > Self.maxDictionaryEntries {
            list.sort { $0.weight > $1.weight }
            list = Array(list.prefix(Self.maxDictionaryEntries))
        }
        rebuild(with: list)
        dictionaryVersionTag = versionTag
        return parsed.count
    }

    var dictionaryTag: String { dictionaryVersionTag }
    var dictionaryEntryCount: Int { entries.count }

    private func rebuild(with list: [DictEntry]) {
        // 同 (pinyin, word) 去重，保留先出现（内置优先）或权重更高者。
        var seen: [String: Int] = [:]
        var unique: [DictEntry] = []
        unique.reserveCapacity(list.count)
        for entry in list {
            let key = entry.pinyin + "\u{1F}" + entry.word
            if let index = seen[key] {
                if entry.weight > unique[index].weight { unique[index] = entry }
            } else {
                seen[key] = unique.count
                unique.append(entry)
            }
        }
        entries = unique
        var index: [String: [DictEntry]] = [:]
        for entry in unique { index[entry.pinyin, default: []].append(entry) }
        pinyinIndex = index
        invalidatePredictCache()
    }

    // MARK: 候选计算

    /// 当前组合串的候选列表（`preedit` 为空返回空数组）。
    func candidates(for input: String? = nil, context: String = "", limit: Int = PinyinEngine.maxCandidates) -> [Candidate] {
        let text = input ?? preedit
        let raw = rawCandidates(preedit: text)
        return finalize(raw, context: context, limit: limit)
    }

    /// 同步联想接口（不发起任何网络请求）。
    ///
    /// - `preedit` 非空：等价于对该串取候选（附带 `context` 的上下文加权）。
    /// - `preedit` 为空：基于 `context` 末尾词做下一词联想（本地 `nextWords` 词表 + 个人词频 `context_prev` 命中）。
    /// 后续若接入节点在线联想，应在此处按 `nodePredictEnabled && hasFullAccess` 扩展异步补全（本任务未实现）。
    func predictCandidates(preedit input: String = "", context: String = "") -> [Candidate] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return candidates(for: trimmed, context: context)
        }
        let ctx = context.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ctx.isEmpty else { return [] }
        let cacheKey = String(ctx.suffix(24))
        if let cached = predictCache[cacheKey] { return cached }

        var raw: [RawCandidate] = []
        var contextBonusTexts: Set<String> = []
        // 1) 个人词频：选该词时记录的前一个词是当前上下文后缀 → 强关联。
        for (text, entry) in personal.entries where !entry.contextPrev.isEmpty && ctx.hasSuffix(entry.contextPrev) && text != entry.contextPrev {
            raw.append(RawCandidate(text: text, comment: "常用", source: .userHistory, kind: Self.isEmojiOnly(text) ? .emoji : .chinese, base: 720))
            contextBonusTexts.insert(text)
        }
        // 2) 本地联想词表：按最长后缀命中，避免「你好」与「好」重复触发。
        let keys = Self.nextWords.keys.sorted { $0.count > $1.count }
        if let key = keys.first(where: { ctx.hasSuffix($0) }), let following = Self.nextWords[key] {
            for (index, word) in following.enumerated() {
                let base = max(160, 620 - Double(index) * 55)
                raw.append(RawCandidate(
                    text: word, comment: nil, source: .localPredict,
                    kind: Self.isEmojiOnly(word) ? .emoji : .chinese, base: base
                ))
            }
        }
        guard !raw.isEmpty else {
            // 无联想结果也需要缓存空结果，避免每次刷新重复扫描；用空数组占位。
            storePredictCache(cacheKey, value: [])
            return []
        }
        let result = finalize(raw, context: ctx, limit: 30)
        storePredictCache(cacheKey, value: result)
        return result
    }

    private func storePredictCache(_ key: String, value: [Candidate]) {
        if predictCache.count >= Self.maxPredictCache { predictCache.removeAll(keepingCapacity: true) }
        predictCache[key] = value
    }

    private func invalidatePredictCache() {
        if !predictCache.isEmpty { predictCache.removeAll(keepingCapacity: true) }
    }

    /// 选词上屏：返回需要插入的文本；清空组合串并记录个人词频与选词事件。
    /// 联想候选（组合串为空时点击）不会改变组合串状态。
    @discardableResult
    func select(_ candidate: Candidate, context: String = "", nowMs: Int = PinyinEngine.nowMs()) -> String {
        let previousPreedit = preedit
        if !preedit.isEmpty { preedit = "" }
        switch candidate.kind {
        case .chinese, .emoji, .english, .number:
            let prevWord = Self.tailWord(of: context)
            personal.recordSelection(text: candidate.text, preedit: previousPreedit, contextPrev: prevWord, nowMs: nowMs)
        case .symbol:
            break
        }
        invalidatePredictCache()
        return candidate.text
    }

    /// 内存告警：清理预测缓存并裁剪待上报队列。
    func handleMemoryWarning() {
        invalidatePredictCache()
        personal.trimForMemoryPressure()
    }

    // MARK: - 原始候选生成

    private struct RawCandidate {
        let text: String
        let comment: String?
        let source: CandidateSource
        let kind: CandidateKind
        let base: Double
    }

    private func rawCandidates(preedit input: String) -> [RawCandidate] {
        let lower = input.lowercased()
        guard !lower.isEmpty else { return [] }
        let letters = String(lower.filter { $0.isASCII && $0.isLetter })
        let digits = String(lower.filter { $0.isASCII && $0.isNumber })
        let others = lower.filter { !($0.isASCII && ($0.isLetter || $0.isNumber)) && $0 != "'" }

        if letters.isEmpty && others.isEmpty && !digits.isEmpty {
            if isNineKeyMode { return nineKeyCandidates(digits) }
            return digitCandidates(digits)
        }
        if !others.isEmpty {
            return mixedScriptCandidates(lower)
        }
        if !digits.isEmpty {
            return mixedLetterDigitCandidates(letters: letters, digits: digits, raw: lower)
        }
        return letterCandidates(letters)
    }

    /// 纯字母：全拼精确 > 模糊前缀 > 简拼 > 长句组词 > Emoji 混排 > 英文兜底。
    /// 双拼方案下先展开为全拼再查询；九宫格走 `nineKeyCandidates`。
    private func letterCandidates(_ letters: String) -> [RawCandidate] {
        guard !letters.isEmpty else { return [] }
        let search = fullPinyin(for: letters)
        var raw: [RawCandidate] = []
        var maxChineseBase: Double = 0
        for entry in entries {
            if entry.pinyin == search {
                raw.append(RawCandidate(text: entry.word, comment: nil, source: .localDict, kind: .chinese, base: entry.weight))
                if entry.weight > maxChineseBase { maxChineseBase = entry.weight }
            } else if entry.pinyin.hasPrefix(search) {
                // 模糊前缀：前缀越接近完整音节、权重越高
                let ratio = Double(search.count) / Double(max(entry.pinyin.count, 1))
                let base = entry.weight * (0.45 + 0.25 * ratio)
                raw.append(RawCandidate(text: entry.word, comment: nil, source: .localDict, kind: .chinese, base: base))
                if base > maxChineseBase { maxChineseBase = base }
            }
            // 简拼：如 nh → 你好 / 泥壕；仅长度 ≥2 时启用，避免与单字母前缀重复
            if search.count >= 2 && entry.initials == search && entry.pinyin != search {
                raw.append(RawCandidate(text: entry.word, comment: "简拼", source: .localDict, kind: .chinese, base: entry.shortWeight))
                if entry.shortWeight > maxChineseBase { maxChineseBase = entry.shortWeight }
            }
        }
        // 长句组词：整串音节切分后按词典做动态规划组词（如 zheyangshurumeiwenti → 这样输入没问题）。
        let phraseRaw = phraseCandidates(search: search)
        for item in phraseRaw {
            raw.append(item)
            if item.base > maxChineseBase { maxChineseBase = item.base }
        }
        // Emoji 混排：取权重靠前的中文候选映射 Emoji（最多 4 个）
        if maxChineseBase > 0 {
            let topChinese = raw.filter { $0.kind == .chinese }.sorted { $0.base > $1.base }.prefix(4)
            for item in topChinese {
                if let emoji = Self.emojiByWord[item.text] {
                    raw.append(RawCandidate(
                        text: emoji, comment: item.text, source: .localDict, kind: .emoji,
                        base: item.base * Self.emojiBaseRatio
                    ))
                }
            }
        }
        if maxChineseBase == 0 {
            // 无任何拼音命中：按英文原文兜底，并给出内置英文前缀补全
            raw.append(RawCandidate(text: letters, comment: "英文", source: .localDict, kind: .english, base: 1000))
            let completions = Self.englishWords.filter { $0.hasPrefix(letters) && $0 != letters }.prefix(6)
            for (index, word) in completions.enumerated() {
                let ratio = Double(letters.count) / Double(max(word.count, 1))
                raw.append(RawCandidate(
                    text: word, comment: "英文", source: .localPredict, kind: .english,
                    base: 860 * (0.6 + 0.4 * ratio) - Double(index) * 20
                ))
            }
        } else if Self.englishWords.contains(letters) {
            // 中英混输：拼音与英文同形（如 he / me / ok）时保留英文原文候选
            raw.append(RawCandidate(text: letters, comment: "英文", source: .localDict, kind: .english, base: max(60, maxChineseBase * 0.3)))
        }
        return raw
    }

    /// 长句组词：把完整音节串按词典最优路径拼接为整句候选；同时给出前几个音节的短句候选。
    private func phraseCandidates(search: String) -> [RawCandidate] {
        let syllables = PinyinSyllableSegmenter.segmentLetterRun(search)
        guard syllables.count >= 2, syllables.allSatisfy({ PinyinSyllableSegmenter.isValidSyllable($0) }) else { return [] }
        let n = syllables.count
        var prefixes: [String] = [""]
        prefixes.reserveCapacity(n + 1)
        for syllable in syllables { prefixes.append(prefixes[prefixes.count - 1] + syllable) }
        // beams[i]：覆盖前 i 个音节的最优若干路径（按得分降序，去重文本）。
        var beams: [[(text: String, base: Double, words: Int)]] = Array(repeating: [], count: n + 1)
        beams[0] = [("", 0, 0)]
        for i in 0..<n where !beams[i].isEmpty {
            let upper = min(n, i + 8)
            for j in (i + 1)...upper {
                let start = prefixes[i].count
                let end = prefixes[j].count
                let key = String(prefixes[j][prefixes[j].index(prefixes[j].startIndex, offsetBy: start)..<prefixes[j].index(prefixes[j].startIndex, offsetBy: end)])
                guard let matches = pinyinIndex[key], !matches.isEmpty else { continue }
                let top = matches.sorted { $0.weight > $1.weight }.prefix(2)
                for entry in top {
                    // 多字词优先：整词跨度越长，组词权重加成越高，避免被逐字拆分反超。
                    let spanLength = j - i
                    let wordBonus = entry.word.count >= 2 ? (1.0 + 1.10 * Double(spanLength - 1)) : 1.0
                    let spanWeight = entry.weight * wordBonus
                    for path in beams[i] {
                        let text = path.text + entry.word
                        let base = path.base + spanWeight
                        if let existing = beams[j].firstIndex(where: { $0.text == text }) {
                            if beams[j][existing].base < base { beams[j][existing] = (text, base, path.words + 1) }
                        } else {
                            beams[j].append((text, base, path.words + 1))
                        }
                    }
                }
                beams[j].sort { $0.base > $1.base }
                if beams[j].count > 4 { beams[j] = Array(beams[j].prefix(4)) }
            }
        }
        var result: [RawCandidate] = []
        for path in beams[n].prefix(3) where path.words >= 1 {
            result.append(RawCandidate(
                text: path.text, comment: "组词", source: .localDict, kind: .chinese,
                base: path.base * 0.6
            ))
        }
        // 前缀短句候选（如输入整句时仍给出「这样」），从最短前缀开始补充，按句长递减。
        if n >= 3 {
            var added = 0
            for k in 2..<n {
                guard let path = beams[k].first else { continue }
                if result.contains(where: { $0.text == path.text }) { continue }
                result.append(RawCandidate(
                    text: path.text, comment: "组词", source: .localDict, kind: .chinese,
                    base: path.base * 0.42 - Double(n - k) * 10
                ))
                added += 1
                if added >= 3 { break }
            }
        }
        return result
    }

    /// 九宫格 T9：把 2-9 数字串按拼音签名前缀匹配词典，权重高者优先。
    private func nineKeyCandidates(_ digits: String) -> [RawCandidate] {
        var raw: [RawCandidate] = []
        for entry in entries {
            let signature = NineKeyMapper.signature(entry.pinyin)
            guard !signature.isEmpty, signature.hasPrefix(digits) else { continue }
            if signature == digits {
                raw.append(RawCandidate(text: entry.word, comment: nil, source: .localDict, kind: .chinese, base: entry.weight))
            } else {
                let ratio = Double(digits.count) / Double(max(signature.count, 1))
                raw.append(RawCandidate(text: entry.word, comment: nil, source: .localDict, kind: .chinese, base: entry.weight * (0.35 + 0.3 * ratio)))
            }
        }
        raw.append(RawCandidate(text: digits, comment: "数字", source: .localDict, kind: .number, base: 120))
        return raw
    }

    /// 纯数字：原文 + 逐位读法 + 数值读法（0–99）。
    private func digitCandidates(_ digits: String) -> [RawCandidate] {
        var raw: [RawCandidate] = [
            RawCandidate(text: digits, comment: "数字", source: .localDict, kind: .number, base: 1000),
        ]
        let perDigit = Self.chineseDigits(digits)
        if let numeric = Self.chineseNumber(digits), numeric != perDigit {
            raw.append(RawCandidate(text: numeric, comment: "数值读法", source: .localDict, kind: .chinese, base: 820))
        }
        raw.append(RawCandidate(text: perDigit, comment: "逐位读法", source: .localDict, kind: .chinese, base: 760))
        return raw
    }

    /// 字母 + 数字混输（如 ni2 → 你2）：字母段取最佳中文候选拼接数字，原文兜底。
    private func mixedLetterDigitCandidates(letters: String, digits: String, raw: String) -> [RawCandidate] {
        guard raw.first?.isLetter == true, !letters.isEmpty else {
            return [RawCandidate(text: raw, comment: "原文", source: .localDict, kind: .english, base: 1000)]
        }
        let chinese = letterCandidates(letters).filter { $0.kind == .chinese }.sorted { $0.base > $1.base }
        var result: [RawCandidate] = []
        for (index, item) in chinese.prefix(2).enumerated() {
            result.append(RawCandidate(
                text: item.text + digits, comment: "中英数字混输", source: .localDict, kind: .chinese,
                base: item.base * (index == 0 ? 0.86 : 0.6)
            ))
        }
        result.append(RawCandidate(text: raw, comment: "原文", source: .localDict, kind: .english, base: chinese.isEmpty ? 1000 : 480))
        return result
    }

    /// 含非 ASCII 字符（如 ni好）或符号的混输：连续字母段取拼音最佳候选，其余原样保留。
    private func mixedScriptCandidates(_ lower: String) -> [RawCandidate] {
        let chars = Array(lower)
        var pieces: [String] = []
        var hasLetterSegment = false
        var resolvedAll = true
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if ch.isASCII && ch.isLetter {
                hasLetterSegment = true
                var end = index
                while end < chars.count, chars[end].isASCII, chars[end].isLetter { end += 1 }
                let segment = String(chars[index..<end])
                let best = letterCandidates(segment).filter { $0.kind == .chinese }.max { $0.base < $1.base }
                if let best = best {
                    pieces.append(best.text)
                } else {
                    pieces.append(segment)
                    resolvedAll = false
                }
                index = end
            } else {
                var end = index
                while end < chars.count, !(chars[end].isASCII && chars[end].isLetter) { end += 1 }
                pieces.append(String(chars[index..<end]))
                index = end
            }
        }
        let rawText = String(lower)
        guard hasLetterSegment, resolvedAll else {
            return [RawCandidate(text: rawText, comment: "原文", source: .localDict, kind: .english, base: 1000)]
        }
        let mixed = pieces.joined()
        if mixed == rawText {
            return [RawCandidate(text: rawText, comment: "原文", source: .localDict, kind: .english, base: 1000)]
        }
        return [
            RawCandidate(text: mixed, comment: "混输", source: .localDict, kind: .chinese, base: 900),
            RawCandidate(text: rawText, comment: "原文", source: .localDict, kind: .english, base: 520),
        ]
    }

    /// 去重、归一化、应用个人词频与上下文加权并排序。
    private func finalize(_ raw: [RawCandidate], context: String, limit: Int) -> [Candidate] {
        guard !raw.isEmpty, limit > 0 else { return [] }
        var best: [String: RawCandidate] = [:]
        var order: [String] = []
        var sequence: [String: Int] = [:]
        for (index, item) in raw.enumerated() {
            if let existing = best[item.text] {
                if item.base > existing.base {
                    best[item.text] = item
                    sequence[item.text] = index
                }
            } else {
                best[item.text] = item
                order.append(item.text)
                sequence[item.text] = index
            }
        }
        let maxBase = order.compactMap { best[$0]?.base }.max() ?? 1
        let safeMax = maxBase > 0 ? maxBase : 1
        var scored: [(candidate: Candidate, seq: Int)] = []
        scored.reserveCapacity(order.count)
        for text in order {
            guard let item = best[text] else { continue }
            let info = personal.entries[text]
            let userFreq = info?.count ?? 0
            let decayed = max(0, info?.decayed ?? 0)
            var contextMatch = 0.0
            if let prev = info?.contextPrev, !prev.isEmpty, !context.isEmpty, context.hasSuffix(prev) {
                contextMatch = 1.0
            }
            let baseNorm = item.base / safeMax
            let final = baseNorm + Self.alpha * log(1 + decayed) + Self.beta * contextMatch
            let candidate = Candidate(
                text: item.text, comment: item.comment, source: item.source, kind: item.kind,
                baseScore: item.base, userFreq: userFreq, decayedUserFreq: decayed,
                contextBonus: contextMatch, finalScore: final
            )
            scored.append((candidate, sequence[text] ?? Int.max))
        }
        scored.sort { lhs, rhs in
            let a = lhs.candidate
            let b = rhs.candidate
            if abs(a.finalScore - b.finalScore) > 1e-9 { return a.finalScore > b.finalScore }
            if abs(a.baseScore - b.baseScore) > 1e-9 { return a.baseScore > b.baseScore }
            return lhs.seq < rhs.seq
        }
        return scored.prefix(min(limit, Self.maxCandidates)).map { $0.candidate }
    }

    // MARK: - 工具函数

    static func nowMs() -> Int { Int(Date().timeIntervalSince1970 * 1000) }

    /// 取上下文末尾的中文词（最多 4 个汉字）作为「前一个已上屏词」。
    static func tailWord(of context: String, maxLength: Int = 4) -> String {
        var result: [Character] = []
        for ch in context.reversed() {
            guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1,
                  scalar.value >= 0x4E00, scalar.value <= 0x9FFF else { break }
            result.append(ch)
            if result.count >= maxLength { break }
        }
        return String(result.reversed())
    }

    static func isEmojiOnly(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.unicodeScalars.allSatisfy { $0.value > 0x2000 && ($0.properties.isEmoji || $0.properties.isEmojiPresentation) }
    }

    /// 逐位读法：`12` → `一二`。
    static func chineseDigits(_ digits: String) -> String {
        let map: [Character: String] = ["0": "零", "1": "一", "2": "二", "3": "三", "4": "四", "5": "五", "6": "六", "7": "七", "8": "八", "9": "九"]
        return digits.map { map[$0] ?? String($0) }.joined()
    }

    /// 数值读法（0–99）：`12` → `十二`，`20` → `二十`；超出范围或含前导零返回 nil。
    static func chineseNumber(_ digits: String) -> String? {
        guard digits.count == 1 || digits.count == 2, let value = Int(digits), value >= 0, value <= 99 else { return nil }
        if digits.count == 2 && digits.hasPrefix("0") { return nil }
        let numerals = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        if value < 10 { return numerals[value] }
        let tens = value / 10
        let ones = value % 10
        var text = tens == 1 ? "十" : numerals[tens] + "十"
        if ones > 0 { text += numerals[ones] }
        return text
    }

    // MARK: - 内置最小全拼词库

    private static func d(_ pinyin: String, _ word: String, _ weight: Double, _ shortWeight: Double? = nil) -> DictEntry {
        DictEntry(pinyin: pinyin, word: word, weight: weight, shortWeight: shortWeight)
    }

    /// 内置兜底词库（约 200 条）：覆盖日常问候、常用动词/代词、地点、输入法界面词与 PRD 验收示例。
    /// 不是完整词库；完整 `lite` 词库由主应用从节点同步后写入共享容器 `ime/dict/lite/current.txt`。
    static let builtinEntries: [DictEntry] = [
        // PRD 验收示例
        d("ni hao", "你好", 1000, 280),
        d("ni hao", "泥壕", 240, 320),
        d("ni hao", "拟好", 85, 40),
        d("shi lai mu", "史莱姆", 900, 400),
        d("shi lai mu", "是来吗", 60, 30),
        // 单音节高频
        d("ni", "你", 900, 300), d("ni", "泥", 280, 90), d("ni", "尼", 160), d("ni", "妮", 150), d("ni", "拟", 180), d("ni", "逆", 170),
        d("hao", "好", 920, 300), d("hao", "号", 300), d("hao", "豪", 190), d("hao", "壕", 170), d("hao", "耗", 140), d("hao", "浩", 130),
        d("wo", "我", 960, 320), d("wo", "握", 150), d("wo", "窝", 120),
        d("men", "们", 520, 150), d("men", "门", 300), d("men", "闷", 100),
        d("ta", "他", 800, 260), d("ta", "她", 780, 250), d("ta", "它", 500, 160), d("ta", "塔", 120), d("ta", "踏", 110),
        d("shi", "是", 950, 320), d("shi", "时", 500, 160), d("shi", "事", 480, 160), d("shi", "十", 450), d("shi", "使", 300),
        d("shi", "市", 280), d("shi", "试", 260), d("shi", "师", 220), d("shi", "史", 180), d("shi", "诗", 160), d("shi", "式", 150),
        d("de", "的", 980, 320), d("de", "得", 300), d("de", "地", 250), d("de", "德", 190),
        d("le", "了", 900, 300), d("le", "乐", 250), d("le", "勒", 60),
        d("ma", "吗", 700, 220), d("ma", "妈", 500, 160), d("ma", "马", 420, 140), d("ma", "嘛", 300), d("ma", "码", 260),
        d("ne", "呢", 600, 200),
        d("ba", "吧", 600, 200), d("ba", "把", 500, 160), d("ba", "八", 380), d("ba", "爸", 350, 110),
        d("a", "啊", 600, 200), d("a", "阿", 300),
        d("en", "嗯", 520, 180), d("o", "哦", 520, 180),
        d("zai", "在", 820, 280), d("zai", "再", 600, 200), d("zai", "载", 150),
        d("you", "有", 820, 270), d("you", "又", 500), d("you", "友", 380), d("you", "由", 300), d("you", "油", 260), d("you", "游", 240), d("you", "右", 200),
        d("mei", "没", 700, 230), d("mei", "美", 500, 160), d("mei", "每", 420), d("mei", "妹", 350, 110), d("mei", "梅", 150),
        d("ren", "人", 800, 260), d("ren", "认", 380), d("ren", "任", 300), d("ren", "忍", 180),
        d("zhong", "中", 720, 240), d("zhong", "种", 400), d("zhong", "重", 380), d("zhong", "钟", 200), d("zhong", "众", 180),
        d("guo", "国", 700, 230), d("guo", "过", 600, 200), d("guo", "果", 350), d("guo", "锅", 180),
        d("jia", "家", 700, 230), d("jia", "加", 400), d("jia", "假", 300), d("jia", "价", 260),
        d("jian", "见", 600, 200), d("jian", "间", 450), d("jian", "件", 400), d("jian", "建", 350), d("jian", "简", 250), d("jian", "键", 240), d("jian", "剪", 180),
        d("qing", "请", 600, 200), d("qing", "情", 450), d("qing", "清", 300), d("qing", "轻", 250), d("qing", "青", 220),
        d("wen", "问", 500, 160), d("wen", "文", 450), d("wen", "温", 160), d("wen", "闻", 150),
        d("ti", "体", 420), d("ti", "题", 400), d("ti", "提", 380),
        d("bu", "不", 920, 310), d("bu", "部", 350), d("bu", "步", 280), d("bu", "补", 200), d("bu", "布", 180),
        d("yao", "要", 700, 230), d("yao", "药", 200), d("yao", "摇", 150),
        d("xiang", "想", 600, 200), d("xiang", "像", 350), d("xiang", "向", 300), d("xiang", "香", 250),
        d("hui", "会", 700, 230), d("hui", "回", 500, 160), d("hui", "灰", 200), d("hui", "绘", 120),
        d("neng", "能", 620, 200),
        d("kan", "看", 650, 210), d("kan", "砍", 100),
        d("ting", "听", 500, 160), d("ting", "停", 300),
        d("shuo", "说", 650, 210),
        d("zou", "走", 400), d("lai", "来", 700, 230), d("qu", "去", 650, 210), d("qu", "取", 300), d("qu", "区", 250),
        d("gei", "给", 600, 200), d("rang", "让", 450), d("bei", "被", 450), d("bei", "北", 380), d("bei", "背", 250),
        d("cong", "从", 450), d("dao", "到", 600, 200), d("dao", "道", 400), d("dao", "倒", 250),
        d("dui", "对", 600, 200), d("dui", "队", 250), d("dui", "堆", 100),
        d("gen", "跟", 400), d("gen", "根", 200),
        d("dian", "点", 500, 160), d("dian", "电", 420), d("dian", "店", 300), d("dian", "典", 120),
        d("ai", "爱", 720, 230), d("ai", "哎", 300), d("ai", "唉", 250), d("ai", "矮", 100),
        d("shui", "谁", 420), d("shui", "水", 500, 160), d("shui", "睡", 380),
        // 高频词 / 短语
        d("ni men", "你们", 800, 260),
        d("wo men", "我们", 850, 280),
        d("ta men", "他们", 700, 240),
        d("ta men", "她们", 650, 200),
        d("ta men", "它们", 500, 120),
        d("shi de", "是的", 600, 150),
        d("shi de", "似的", 100),
        d("hao de", "好的", 760, 240),
        d("xie xie", "谢谢", 800, 260),
        d("xie xie ni", "谢谢你", 500, 140),
        d("dui bu qi", "对不起", 600, 120),
        d("mei guan xi", "没关系", 500, 80),
        d("zai jian", "再见", 650, 260),
        d("shen me", "什么", 800, 250),
        d("zen me", "怎么", 700, 200),
        d("zen me yang", "怎么样", 500, 90),
        d("wei shen me", "为什么", 700, 140),
        d("ke yi", "可以", 700, 180),
        d("zhi dao", "知道", 650, 180),
        d("shi bu shi", "是不是", 500, 100),
        d("zhe ge", "这个", 700, 200),
        d("na ge", "那个", 650, 200),
        d("zhe shi", "这是", 600, 150),
        d("na shi", "那是", 550, 150),
        d("na li", "哪里", 500, 160),
        d("zhe li", "这里", 500, 160),
        d("wo de", "我的", 700, 220),
        d("ni de", "你的", 650, 220),
        d("ta de", "他的", 600, 200),
        d("zai ma", "在吗", 400, 120),
        d("zai gan ma", "在干嘛", 350, 90),
        d("shi jie", "世界", 700, 180),
        d("zhong guo", "中国", 800, 200),
        d("bei jing", "北京", 700, 200),
        d("shang hai", "上海", 680, 200),
        d("shen zhen", "深圳", 600, 180),
        d("guang zhou", "广州", 600, 180),
        d("hang zhou", "杭州", 580, 180),
        d("cheng du", "成都", 580, 180),
        d("nan jing", "南京", 560, 170),
        d("wu han", "武汉", 560, 170),
        d("xi an", "西安", 520, 150),
        d("chong qing", "重庆", 560, 170),
        d("tian jin", "天津", 520, 170),
        d("su zhou", "苏州", 520, 170),
        d("ping guo", "苹果", 650, 180),
        d("hua wei", "华为", 600, 180),
        d("wei xin", "微信", 650, 200),
        d("shou ji", "手机", 700, 220),
        d("dian nao", "电脑", 650, 200),
        d("jian pan", "键盘", 700, 220),
        d("shu ru fa", "输入法", 650, 140),
        d("wen jian", "文件", 600, 160),
        d("tu pian", "图片", 600, 160),
        d("zhao pian", "照片", 600, 160),
        d("shi pin", "视频", 600, 160),
        d("yin yue", "音乐", 600, 160),
        d("dian ying", "电影", 600, 160),
        d("you xi", "游戏", 600, 160),
        d("xue xi", "学习", 600, 160),
        d("gong zuo", "工作", 650, 160),
        d("sheng huo", "生活", 500, 160),
        d("peng you", "朋友", 650, 160),
        d("jia ting", "家庭", 500, 160),
        d("sheng ri", "生日", 500, 140),
        d("sheng ri kuai le", "生日快乐", 460, 60),
        d("kuai le", "快乐", 600, 160),
        d("kuai le", "快了", 200, 80),
        d("xin nian", "新年", 500, 140),
        d("zhu ni", "祝你", 400, 100),
        d("ha ha", "哈哈", 720, 250),
        d("xi xi", "嘻嘻", 400, 140),
        d("he he", "呵呵", 400, 140),
        d("xi huan", "喜欢", 650, 160),
        d("ai ni", "爱你", 500, 120),
        d("zao shang hao", "早上好", 500, 90),
        d("wan shang hao", "晚上好", 500, 90),
        d("wan an", "晚安", 500, 150),
        d("ming tian", "明天", 550, 160),
        d("jin tian", "今天", 600, 160),
        d("zuo tian", "昨天", 500, 160),
        d("xian zai", "现在", 650, 170),
        d("shi jian", "时间", 600, 170),
        d("hen hao", "很好", 450, 120),
        d("bu cuo", "不错", 450, 120),
        d("fei chang", "非常", 450, 120),
        d("yi jing", "已经", 500, 140),
        d("ying gai", "应该", 450, 140),
        d("ke neng", "可能", 450, 140),
        d("dan shi", "但是", 550, 170),
        d("yin wei", "因为", 550, 170),
        d("suo yi", "所以", 500, 170),
        d("ru guo", "如果", 500, 160),
        d("ran hou", "然后", 500, 160),
        d("hai shi", "还是", 500, 160),
        d("jiu shi", "就是", 550, 170),
        d("zhi shi", "只是", 400, 120),
        d("yi ge", "一个", 600, 180),
        d("yi xia", "一下", 500, 150),
        d("yi qi", "一起", 550, 170),
        d("chi fan", "吃饭", 500, 150),
        d("shui jiao", "睡觉", 450, 140),
        d("qi chuang", "起床", 350, 110),
        d("shang ban", "上班", 450, 140),
        d("xia ban", "下班", 400, 130),
        d("jia you", "加油", 500, 170),
        d("xin ku", "辛苦", 400, 120),
        d("mei shi", "没事", 450, 140),
        d("hao de ya", "好呀", 300, 80),
        d("ke yi de", "可以的", 300, 70),
        d("shou dao", "收到", 500, 160),
        d("ming bai", "明白", 450, 150),
        d("bang zhu", "帮助", 420, 130),
        d("kai shi", "开始", 450, 140),
        d("jie shu", "结束", 400, 130),
        d("chang shi", "尝试", 350, 110),
        d("ce shi", "测试", 550, 150),
        d("chan pin", "产品", 450, 140),
        d("gong si", "公司", 550, 160),
        d("xiang mu", "项目", 500, 150),
        d("yan se", "颜色", 500, 150),
        d("zhu ti", "主题", 600, 170),
        d("pi fu", "皮肤", 550, 160),
        d("ji xiang wu", "吉祥物", 500, 60),
        d("jian qie ban", "剪切板", 550, 90),
        d("jian qie", "剪切", 300, 90),
        d("lian xiang", "联想", 550, 160),
        d("ci ku", "词库", 500, 150),
        d("pin yin", "拼音", 650, 180),
        d("zhong wen", "中文", 600, 180),
        d("ying wen", "英文", 550, 170),
        d("shu ru", "输入", 600, 180),
        d("fa song", "发送", 600, 180),
        d("hui che", "回车", 450, 140),
        d("kong ge", "空格", 500, 150),
        d("tui ge", "退格", 450, 140),
        d("she zhi", "设置", 600, 170),
        d("biao qing", "表情", 600, 160),
        d("wen zi", "文字", 450, 140),
        d("yan wen zi", "颜文字", 450, 100),
        d("dui hua", "对话", 450, 140),
        d("tie zhi", "贴纸", 450, 140),
        d("bu ju", "布局", 400, 130),
        d("xi tong", "系统", 500, 150),
        d("ruan jian", "软件", 500, 150),
        d("ying yong", "应用", 500, 150),
        d("shu ju", "数据", 550, 160),
        d("wen dang", "文档", 500, 150),
        d("sheng cheng", "生成", 420, 130),
        // 长句组词与常用单字（分词 / 组词验收：zheyangshurumeiwenti → 这样输入没问题）
        d("zhe", "这", 860, 300), d("zhe", "着", 420), d("zhe", "者", 260),
        d("yang", "样", 620, 210), d("yang", "阳", 360, 120), d("yang", "羊", 240), d("yang", "养", 220),
        d("shu", "数", 460, 150), d("shu", "输", 420, 140), d("shu", "书", 380), d("shu", "树", 240), d("shu", "属", 180),
        d("ru", "入", 420, 140), d("ru", "如", 380, 120), d("ru", "乳", 140),
        d("shou", "手", 620, 200), d("shou", "收", 420, 140), d("shou", "受", 360), d("shou", "首", 300), d("shou", "售", 220),
        d("mei", "没", 760, 240), d("mei", "美", 520, 160), d("mei", "每", 440), d("mei", "妹", 350), d("mei", "梅", 150),
        d("wen", "问", 560, 180), d("wen", "文", 460, 150), d("wen", "温", 180), d("wen", "闻", 160),
        d("ti", "题", 460, 150), d("ti", "体", 440, 140), d("ti", "提", 400), d("ti", "替", 180),
        d("zhe yang", "这样", 820, 320),
        d("zhe yang", "遮阳", 360, 130),
        d("zhe yang", "这樣", 40, 10),
        d("shu ru", "输入", 720, 190),
        d("shou ru", "收入", 520, 150),
        d("mei wen ti", "没问题", 720, 220),
        d("mei you", "没有", 780, 240),
        d("wen ti", "问题", 680, 190),
        d("tian qi", "天气", 520, 150),
        d("zhe me", "这么", 560, 170),
        d("zhe yang zi", "这样子", 320, 70),
        d("mei tian", "每天", 520, 160),
    ]

    /// 中文候选 → Emoji 映射（用于候选栏混排；最多取靠前的 4 个中文候选）。
    static let emojiByWord: [String: String] = [
        "你好": "👋", "好的": "👌", "可以": "👌", "谢谢": "🙏", "哈哈": "😄", "开心": "😄",
        "爱": "❤️", "爱你": "😘", "喜欢": "😍", "加油": "💪", "笑": "😊", "哭": "😭",
        "史莱姆": "🟢", "赞": "👍", "厉害": "👍", "好": "👍", "是": "✅", "不": "❌",
        "在吗": "👀", "什么": "🤔", "收到": "🫡", "再见": "👋", "对不起": "🙇", "晚安": "🌙",
        "早上好": "🌅", "生日快乐": "🎂", "吃饭": "🍚", "睡觉": "😴", "苹果": "🍎", "咖啡": "☕",
        "明白": "👌", "努力": "💪", "时间": "⏰", "在干嘛": "🤔", "为什么": "🤔",
    ]

    /// 下一词联想表（按上下文末尾最长后缀命中）。
    static let nextWords: [String: [String]] = [
        "你好": ["世界", "吗", "呀", "👋"],
        "谢谢": ["你", "大家", "🙏"],
        "史莱姆": ["工坊", "很好玩", "🟢"],
        "今天": ["天气", "怎么样", "星期几"],
        "明天": ["见", "天气", "会更好"],
        "好的": ["谢谢", "没问题", "👌"],
        "哈哈": ["哈", "😄"],
        "在": ["吗", "干嘛", "家"],
        "我": ["们", "是", "想", "要"],
        "你": ["好", "们", "在吗"],
        "吃": ["饭", "什么"],
        "天气": ["真好", "不错", "怎么样"],
        "周末": ["愉快", "去玩"],
        "加油": ["💪", "哦"],
        "晚安": ["🌙", "好梦"],
        "生日快乐": ["🎂", "呀"],
        "再见": ["👋", "啦"],
        "早上好": ["☀️", "呀"],
        "欢迎": ["使用", "来到"],
        "辛苦": ["了", "啦"],
        "收到": ["👌", "谢谢"],
    ]

    /// 内置英文词（用于纯英文兜底与补全；中英混输时同形英文也会作为候选保留）。
    static let englishWords: [String] = [
        "hello", "help", "here", "hero", "hey", "hi", "world", "work", "word", "test", "time",
        "good", "great", "thank", "thanks", "please", "ok", "okay", "yes", "no", "name", "file",
        "text", "ime", "slime", "slimeworks", "keyboard", "clipboard", "theme", "light", "dark",
        "love", "like", "see", "you", "we", "they", "team", "apple", "iphone", "ipad", "sorry",
        "bye", "he", "me", "so", "go", "on", "in", "it", "is", "at", "to", "do", "be",
    ]
}
