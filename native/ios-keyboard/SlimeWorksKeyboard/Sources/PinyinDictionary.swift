import Foundation

// MARK: - 持久化后端与自造词

/// 轻量键值持久化后端：键盘扩展内用 `UserDefaults`，测试可注入内存实现。
protocol PersonalDictionaryStorage: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
}

/// 基于 `UserDefaults` 的实现（键盘扩展进程内 `.standard` 即可跨启动保留）。
final class UserDefaultsPersonalStorage: PersonalDictionaryStorage {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func data(forKey key: String) -> Data? { defaults.data(forKey: key) }

    func set(_ data: Data?, forKey key: String) {
        if let data {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// 自造词条目：用户手动保存的「拼音 → 词」。
struct UserWord: Codable, Equatable {
    var pinyin: String
    var word: String
}

/// 自造词存储：内存 + 可选持久化；引擎每次重建索引时并入词库。
final class UserDictionaryStore {
    static let storageKey = "ime.user_words.v1"
    static let maxEntries = 2000

    private let storage: PersonalDictionaryStorage?
    private(set) var words: [UserWord] = []

    init(storage: PersonalDictionaryStorage? = nil) {
        self.storage = storage
        load()
    }

    /// 规范化拼音：小写、音节空格分隔；只接受 ASCII 字母与空格/分隔符 `'`。
    static func normalizePinyin(_ raw: String) -> String? {
        let lower = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty else { return nil }
        let parts = lower.split(whereSeparator: { $0 == " " || $0 == "'" }).map(String.init)
        guard !parts.isEmpty else { return nil }
        for part in parts {
            guard !part.isEmpty, part.count <= 6, part.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        }
        return parts.joined(separator: " ")
    }

    static func isCJKWord(_ word: String) -> Bool {
        guard !word.isEmpty else { return false }
        return word.unicodeScalars.allSatisfy { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || scalar.value == 0x3007
        }
    }

    @discardableResult
    func add(pinyin: String, word: String) -> Bool {
        guard let normalizedPinyin = Self.normalizePinyin(pinyin) else { return false }
        let trimmedWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isCJKWord(trimmedWord), trimmedWord.count <= 32 else { return false }
        if let index = words.firstIndex(where: { $0.pinyin == normalizedPinyin && $0.word == trimmedWord }) {
            // 已存在：移到末尾（最近添加优先保留）并返回成功。
            let existing = words.remove(at: index)
            words.append(existing)
        } else {
            words.append(UserWord(pinyin: normalizedPinyin, word: trimmedWord))
        }
        if words.count > Self.maxEntries {
            words.removeFirst(words.count - Self.maxEntries)
        }
        persist()
        return true
    }

    @discardableResult
    func remove(pinyin: String, word: String) -> Bool {
        guard let normalizedPinyin = Self.normalizePinyin(pinyin) else { return false }
        guard let index = words.firstIndex(where: { $0.pinyin == normalizedPinyin && $0.word == word }) else { return false }
        words.remove(at: index)
        persist()
        return true
    }

    /// 生成词典条目：`weight` 由引擎按当前词库最大权重给出，保证自造词在精确命中时排前。
    func makeEntries(weight: Double) -> [DictEntry] {
        words.map { DictEntry(pinyin: $0.pinyin, word: $0.word, weight: weight) }
    }

    func removeAll() {
        words.removeAll()
        persist()
    }

    private func load() {
        guard let storage, let data = storage.data(forKey: Self.storageKey) else { return }
        guard let decoded = try? JSONDecoder().decode([UserWord].self, from: data) else { return }
        words = Array(decoded.prefix(Self.maxEntries)).filter { Self.normalizePinyin($0.pinyin) != nil && Self.isCJKWord($0.word) }
    }

    private func persist() {
        guard let storage else { return }
        guard let data = try? JSONEncoder().encode(words) else { return }
        storage.set(words.isEmpty ? nil : data, forKey: Self.storageKey)
    }
}

// MARK: - 检索索引

/// 词典检索索引：有序拼音索引 + 首字母索引 + 九宫格索引 + 混合缩写表。
///
/// 设计目标：把「每按一键 O(N) 全表扫描」改为二分定位前缀区间后只扫描命中区间，
/// 从而支撑 3 万+ 词条常驻；混合缩写（如 `nhao` / `nih` → 你好）只为权重最高的
/// `mixedMaxWords` 个多字词预展开（各音节取「首字母」或「完整音节」的笛卡尔组合），
/// 兼顾召回与内存。
struct PinyinDictionaryIndex {
    struct AbbrevKey {
        let key: String
        let weight: Double
        let entryIndex: Int32
    }

    private(set) var entries: [DictEntry] = []
    private(set) var userWordKeys: Set<String> = []
    /// 全库权重总和的对数（长句组词按 unigram 对数概率打分：log(weight) − logTotalWeight）。
    private(set) var logTotalWeight: Double = 0
    private var byPinyin: [Int32] = []
    private var byInitials: [Int32] = []
    private var byNineKey: [Int32] = []
    private var mixedKeys: [AbbrevKey] = []

    /// 混合缩写表最多收录的高频多字词数量与最大音节数（控制内存/构建耗时）。
    static let mixedMaxWords = 6000
    static let mixedMaxSyllables = 4

    var count: Int { entries.count }

    static func entryKey(_ entry: DictEntry) -> String {
        entry.pinyin + "\u{1F}" + entry.word
    }

    mutating func rebuild(entries: [DictEntry], userWordKeys: Set<String>) {
        self.entries = entries
        self.userWordKeys = userWordKeys
        let n = entries.count
        guard n > 0 else {
            byPinyin = []
            byInitials = []
            byNineKey = []
            mixedKeys = []
            return
        }
        let e = entries
        let totalWeight = e.reduce(0.0) { $0 + max(1, $1.weight) }
        logTotalWeight = log(max(totalWeight, 2))
        byPinyin = Array(0..<Int32(n))
        byPinyin.sort { a, b in
            let x = e[Int(a)], y = e[Int(b)]
            if x.pinyin != y.pinyin { return x.pinyin < y.pinyin }
            if x.weight != y.weight { return x.weight > y.weight }
            return x.word < y.word
        }
        byInitials = Array(0..<Int32(n))
        byInitials.sort { a, b in
            let x = e[Int(a)], y = e[Int(b)]
            if x.initials != y.initials { return x.initials < y.initials }
            if x.weight != y.weight { return x.weight > y.weight }
            return x.word < y.word
        }
        // 九宫格签名排序：预先计算一次签名，避免每键对全表重复计算。
        var signatures = [String](repeating: "", count: n)
        signatures.withUnsafeMutableBufferPointer { buffer in
            for i in 0..<n { buffer[i] = NineKeyMapper.signature(e[i].pinyin) }
        }
        byNineKey = Array(0..<Int32(n))
        byNineKey.sort { a, b in
            let x = signatures[Int(a)], y = signatures[Int(b)]
            if x != y { return x < y }
            let wx = e[Int(a)].weight, wy = e[Int(b)].weight
            if wx != wy { return wx > wy }
            return e[Int(a)].word < e[Int(b)].word
        }
        buildMixedKeys()
    }

    private mutating func buildMixedKeys() {
        var ranked: [(index: Int, weight: Double)] = []
        ranked.reserveCapacity(entries.count)
        for (index, entry) in entries.enumerated() where entry.word.count >= 2 && entry.word.count <= Self.mixedMaxSyllables {
            ranked.append((index, entry.weight))
        }
        ranked.sort { $0.weight > $1.weight }
        var keys: [AbbrevKey] = []
        keys.reserveCapacity(Self.mixedMaxWords * 6)
        for item in ranked.prefix(Self.mixedMaxWords) {
            let entry = entries[item.index]
            let syllables = PinyinSyllableSegmenter.segmentLetterRun(entry.pinyin)
            guard syllables.count == entry.word.count, syllables.count >= 2 else { continue }
            var optionLists: [[String]] = []
            var valid = true
            for syllable in syllables {
                guard let first = syllable.first else { valid = false; break }
                var options = [String(first)]
                if syllable.count > 1 { options.append(syllable) }
                optionLists.append(options)
            }
            guard valid else { continue }
            var combos = [""]
            for options in optionLists {
                var next: [String] = []
                next.reserveCapacity(combos.count * options.count)
                for prefix in combos {
                    for option in options { next.append(prefix + option) }
                }
                combos = next
            }
            for key in combos where key != entry.pinyin && key != entry.initials {
                keys.append(AbbrevKey(key: key, weight: item.weight, entryIndex: Int32(item.index)))
            }
        }
        keys.sort { a, b in
            if a.key != b.key { return a.key < b.key }
            return a.weight > b.weight
        }
        mixedKeys = keys
    }

    // MARK: 查询

    /// 小写 ASCII 键的字典序上界（`{` 的码点大于 `z`）。
    private static let upperSentinel = "{"

    private static func lowerBound(_ array: [Int32], target: String, key: (Int32) -> String) -> Int {
        var lo = 0
        var hi = array.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if key(array[mid]) < target {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private static func prefixRange(_ array: [Int32], prefix: String, key: (Int32) -> String) -> Range<Int> {
        guard !array.isEmpty, !prefix.isEmpty else { return 0..<0 }
        let lo = lowerBound(array, target: prefix, key: key)
        let hi = lowerBound(array, target: prefix + upperSentinel, key: key)
        return lo..<max(lo, hi)
    }

    /// 全拼前缀命中区间（有序拼音索引，区间内同拼音按权重降序）。
    func pinyinRange(prefix: String) -> Range<Int> {
        let entries = self.entries
        return Self.prefixRange(byPinyin, prefix: prefix) { entries[Int($0)].pinyin }
    }

    func pinyinEntry(at sortedIndex: Int) -> DictEntry {
        entries[Int(byPinyin[sortedIndex])]
    }

    /// 首字母（简拼）前缀命中区间。
    func initialsRange(prefix: String) -> Range<Int> {
        let entries = self.entries
        return Self.prefixRange(byInitials, prefix: prefix) { entries[Int($0)].initials }
    }

    func initialsEntry(at sortedIndex: Int) -> DictEntry {
        entries[Int(byInitials[sortedIndex])]
    }

    /// 九宫格 T9 签名前缀命中区间。
    func nineKeyRange(prefix: String) -> Range<Int> {
        let entries = self.entries
        return Self.prefixRange(byNineKey, prefix: prefix) { NineKeyMapper.signature(entries[Int($0)].pinyin) }
    }

    func nineKeyEntry(at sortedIndex: Int) -> DictEntry {
        entries[Int(byNineKey[sortedIndex])]
    }

    /// 混合缩写前缀命中区间（按 key 升序、同 key 权重降序）。
    func mixedRange(prefix: String) -> Range<Int> {
        guard !mixedKeys.isEmpty, !prefix.isEmpty else { return 0..<0 }
        var lo = 0
        var hi = mixedKeys.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if mixedKeys[mid].key < prefix { lo = mid + 1 } else { hi = mid }
        }
        let start = lo
        var hi2 = start
        let upper = prefix + Self.upperSentinel
        var lo2 = start
        var high2 = mixedKeys.count
        while lo2 < high2 {
            let mid = (lo2 + high2) / 2
            if mixedKeys[mid].key < upper { lo2 = mid + 1 } else { high2 = mid }
        }
        hi2 = lo2
        return start..<max(start, hi2)
    }

    func mixedKey(at index: Int) -> AbbrevKey {
        mixedKeys[index]
    }

    /// 精确全拼命中（组词 DP 用），已按权重降序。
    func exactPinyin(_ pinyin: String) -> [DictEntry] {
        let range = pinyinRange(prefix: pinyin)
        guard !range.isEmpty else { return [] }
        var result: [DictEntry] = []
        for pos in range {
            let entry = pinyinEntry(at: pos)
            if entry.pinyin == pinyin {
                result.append(entry)
            } else {
                break
            }
        }
        return result
    }

    func entry(at masterIndex: Int32) -> DictEntry {
        entries[Int(masterIndex)]
    }

    func isUserWord(_ entry: DictEntry) -> Bool {
        userWordKeys.contains(Self.entryKey(entry))
    }
}
