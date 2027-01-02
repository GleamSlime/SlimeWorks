import CoreGraphics
import Foundation

/// 键盘面板：字母 / 数字小键盘 / 符号 / Emoji / 九宫格。
enum KeyboardPanel: String, Equatable {
    case letters
    case numbers
    case symbols
    case emoji
    case nineKey
}

/// 键帽语义动作；键帽视图只负责视觉与按压反馈，具体动作由控制器处理。
enum KeyboardKeyAction: Equatable {
    case letter(String)
    case number(String)
    case symbol(String)
    case emoji(String)
    case shift
    case backspace
    case space
    case returnKey
    case switchToNumbers
    case switchToLetters
    case switchToSymbols
    case switchToEmoji
    case toggleLanguage
    case globe
    /// 九宫格数字键（2-9），按 T9 映射检索候选。
    case nineDigit(String)
    /// 符号面板左侧分类导航（0 常用 / 1 中文 / 2 英文 / 3 表情）。
    case selectSymbolCategory(Int)
    /// 符号面板上/下翻页（-1 / +1）。
    case symbolPage(Int)
    /// 符号面板底行锁：锁定后输入符号不自动返回字母键盘。
    case toggleSymbolLock
}

/// 上滑气泡长按后可选中的候选项（与参考图 `j & J` 一致：小写 / 上划符号 / 大写）。
struct KeyVariant: Equatable {
    let label: String
    /// nil 表示主字符（松手按普通点击处理）。
    let action: KeyboardKeyAction?
}

/// 键位描述；`widthFactor` 为行内相对宽度权重。
/// `secondaryLabel` / `secondaryAction` 用于字母键上划输入（顶部小号提示与上划动作）。
struct KeySpec: Equatable {
    let id: String
    let action: KeyboardKeyAction
    let label: String
    let widthFactor: CGFloat
    let isFunctionKey: Bool
    let isAccentKey: Bool
    let secondaryLabel: String?
    let secondaryAction: KeyboardKeyAction?
    /// 选中态（符号分类高亮、锁定图标高亮）。
    let isSelected: Bool
    /// 禁用态（翻页到达边界时的置灰箭头）。
    let isDisabled: Bool

    init(
        id: String,
        action: KeyboardKeyAction,
        label: String,
        widthFactor: CGFloat = 1,
        isFunctionKey: Bool = false,
        isAccentKey: Bool = false,
        secondaryLabel: String? = nil,
        secondaryAction: KeyboardKeyAction? = nil,
        isSelected: Bool = false,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.action = action
        self.label = label
        self.widthFactor = max(0.1, widthFactor)
        self.isFunctionKey = isFunctionKey
        self.isAccentKey = isAccentKey
        self.secondaryLabel = secondaryLabel
        self.secondaryAction = secondaryAction
        self.isSelected = isSelected
        self.isDisabled = isDisabled
    }
}

/// 布局尺寸 Token（逻辑点）；横屏/紧凑高度使用压缩值。
struct KeyboardLayoutMetrics: Equatable {
    let toolbarHeight: CGFloat
    let mascotHeight: CGFloat
    let candidateHeight: CGFloat
    let rowHeight: CGFloat
    let rowSpacing: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let keySpacing: CGFloat

    /// 工具栏 + 吉祥物条 + 候选栏的总高度（键区从该 y 开始）。
    var topChromeHeight: CGFloat { toolbarHeight + mascotHeight + candidateHeight }

    /// 推荐内容高度（4 行键位，不含系统安全区）；控制器据此申请键盘高度。
    var preferredHeight: CGFloat {
        topChromeHeight + 4 * rowHeight + 3 * rowSpacing + 2 * verticalPadding
    }
}

/// 单个键帽在键区坐标系内的位置。
struct KeyLayout: Equatable {
    let spec: KeySpec
    let frame: CGRect
}

struct KeyboardLayoutOutput: Equatable {
    let metrics: KeyboardLayoutMetrics
    /// 系统实际给到的键区高度（KeyboardView 总高 - topChromeHeight）。
    let keyAreaSize: CGSize
    /// 键区不足时按可用高度压缩后的实际行高。
    let effectiveRowHeight: CGFloat
    /// 相对键区左上角的键帽位置。
    let keys: [KeyLayout]
}

/// 横向滑动累计器：空格键滑动移动光标时，每累计 `step` 点位移输出 ±1 步。
struct HorizontalSlideTracker: Equatable {
    var anchorX: CGFloat = 0
    var step: CGFloat = 18

    mutating func begin(at x: CGFloat) {
        anchorX = x
    }

    mutating func consume(x: CGFloat) -> Int {
        let safeStep = max(6, step)
        let delta = x - anchorX
        let steps = Int((delta / safeStep).rounded(.towardZero))
        if steps != 0 {
            anchorX += CGFloat(steps) * safeStep
        }
        return steps
    }

    mutating func reset() {
        anchorX = 0
    }
}

/// 符号面板分类（参考图：常用 / 中文 / 英文 / 表情）。
struct SymbolCategoryData: Equatable {
    let title: String
    let symbols: [String]
}

/// 纯几何布局计算：不依赖 UIKit，可用单元测试验证「键帽不越界、不重叠、在安全区上方」。
enum KeyboardLayoutCalculator {
    static let regularRowCount = 4
    static let regularKeyCount = 10
    /// 符号面板每页 4×4 个符号。
    static let symbolPageSize = 16
    /// 符号面板分类数量。
    static let symbolCategoryCount = 4

    /// Emoji 面板 18 个（3 行 × 6 列）。
    static let emojiKeys: [String] = [
        "😀", "😄", "😂", "😊", "😍", "🥰",
        "😎", "🤔", "😭", "😡", "👍", "👌",
        "🙏", "👋", "💪", "❤️", "🎉", "🌙",
    ]

    /// 字母键上划提示：数字行（Q-P → 1-0）固定；符号行区分中文/英文两套。
    static let letterSecondaryTop: [String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
    /// 英文模式下 A-L 上划符号（ASCII）。
    static let letterSecondaryMiddleEnglish: [String] = ["~", "!", "@", "#", "%", "\"", "&", "*", "?"]
    /// 中文模式下 A-L 上划符号（使用中文全角标点）。
    static let letterSecondaryMiddleChinese: [String] = ["~", "!", "@", "#", "%", "“", "&", "*", "？"]
    /// 英文模式下 Z-M 上划符号（ASCII）。
    static let letterSecondaryBottomEnglish: [String] = ["(", ")", "-", "_", ":", ";", "'"]
    /// 中文模式下 Z-M 上划符号（使用中文全角标点）。
    static let letterSecondaryBottomChinese: [String] = ["（", "）", "-", "_", "：", "；", "’"]

    /// 兼容别名（默认中文映射）。
    static let letterSecondaryMiddle: [String] = letterSecondaryMiddleChinese
    static let letterSecondaryBottom: [String] = letterSecondaryBottomChinese

    /// 符号面板数据：四类、每类 60+ 符号（分页展示）。
    static let symbolCategories: [SymbolCategoryData] = [
        SymbolCategoryData(title: "常用", symbols: uniqueSymbols([
            "，", "。", "、", "；", "：", "？", "！", "…", "—", "～", "·", "“", "”", "‘", "’",
            "（", "）", "【", "】", "《", "》", "〈", "〉", "「", "」", "『", "』", "〔", "〕",
            "＋", "－", "×", "÷", "＝", "≠", "≈", "±", "∞", "°", "℃", "￥", "＄", "€", "£", "¥",
            "©", "®", "™", "§", "№", "☆", "★", "○", "●", "◎", "◇", "◆", "□", "■", "△", "▲",
            "※", "→", "←", "↑", "↓", "↔", "↵", "✓", "✗", "〖", "〗", "〘", "〙", "〚", "〛", "〃",
        ])),
        SymbolCategoryData(title: "中文", symbols: uniqueSymbols([
            "，", "。", "、", "；", "：", "？", "！", "…", "“", "”", "‘", "’", "（", "）", "【", "】",
            "《", "》", "〈", "〉", "「", "」", "『", "』", "〔", "〕", "〖", "〗", "〘", "〙", "〚", "〛",
            "～", "·", "—", "–", "〃", "々", "〇", "㈠", "㈡", "㈢", "㈣", "㈤", "㈥", "㈦", "㈧", "㈨",
            "㈩", "①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩", "⑴", "⑵", "⑶", "⑷", "⑸",
            "⑹", "⑺", "⑻", "⑼", "⑽", "⒈", "⒉", "⒊", "⒋", "⒌", "⒍", "⒎", "⒏", "⒐", "⒑", "㊣",
            "﹏", "︵", "︶", "︿", "﹀", "︽", "︾", "﹁", "﹂", "﹃", "﹄", "〝", "〞", "〟", "﹉", "﹊",
        ])),
        SymbolCategoryData(title: "英文", symbols: uniqueSymbols([
            "!", "\"", "#", "$", "%", "&", "'", "(", ")", "*", "+", ",", "-", ".", "/", ":", ";",
            "<", "=", ">", "?", "@", "[", "\\", "]", "^", "_", "`", "{", "|", "}", "~", "¡", "¿",
            "§", "¶", "†", "‡", "•", "…", "‰", "′", "″", "‹", "›", "«", "»", "–", "—", "‘", "’",
            "“", "”", "±", "×", "÷", "≠", "≤", "≥", "∞", "√", "∑", "∏", "∫", "∂", "∆", "∇",
            "∈", "∉", "∩", "∪", "⊂", "⊃", "∧", "∨", "¬", "⊕", "⊗", "⊥", "∠", "∴", "∵", "≈",
            "≡", "∼", "∝", "°", "℃", "℉", "№", "℡", "©", "®", "™", "€", "£", "¥", "¢", "¤",
        ])),
        SymbolCategoryData(title: "表情", symbols: uniqueSymbols([
            "(＾▽＾)", "(￣▽￣)", "(・ω・)", "(´･ω･`)", "(T_T)", "(>_<)", "(^_^)", "(＾ω＾)",
            "(*≧ω≦)", "(｡･ω･｡)", "(＾ｖ＾)", "(=^･ω･^=)", "(≧∇≦)/", "ヽ(°〇°)ﾉ", "(¬_¬)", "(￢_￢)",
            "(´-ω-`)", "(o^^o)", "(＠_＠)", "(°ロ°)", "(⊙_⊙)", "(◕‿◕)", "(＾◡＾)", "(￣ε￣)",
            "(⌒▽⌒)", "(´▽`)", "(・∀・)", "¯\\_(ツ)_/¯", "ʕ•ᴥ•ʔ", "(✿◠‿◠)", "(◕‿◕✿)", "(◡‿◡✿)",
            "(◕ᴗ◕✿)", "(●'◡'●)", "(●◡●)", "(*ﾟ▽ﾟ*)", "(✧∀✧)", "(o´ω`o)", "(￣^￣)", "(￣ω￣)",
            "(・_・;)", "(≧﹏≦)", "(╥﹏╥)", "(இ﹏இ)", "(T▽T)", "(；´д｀)", "(´；ω；`)", "(｀・ω・´)",
            "(｀ω´)", "(人´∀｀)", "(－‸－)", "(￣～￣)", "(๑•̀ㅂ•́)و✧", "(*^▽^*)", "(ﾉ◕ヮ◕)ﾉ*:･ﾟ✧",
            "(づ｡◕‿‿◕｡)づ", "(๑˃̵ᴗ˂̵)", "(๑╹ω╹๑)", "(￣▽￣)ゞ", "(≧ω≦)", "(︶｡︶✽)", "(◍•ᴗ•◍)",
            "ʕっ•ᴥ•ʔっ", "(๑´ㅂ`๑)", "( ＾◡＾)っ", "(ﾉ´ヮ`)ﾉ*: ･ﾟ", "Σ(°△°|||)", "(╯°□°）╯︵ ┻━┻",
        ])),
    ]

    private static func uniqueSymbols(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in raw where !item.isEmpty && !seen.contains(item) {
            seen.insert(item)
            out.append(item)
        }
        return out
    }

    static func symbolCategory(at index: Int) -> SymbolCategoryData {
        let safe = min(max(index, 0), symbolCategories.count - 1)
        return symbolCategories[safe]
    }

    static func symbolCount(category: Int) -> Int {
        symbolCategory(at: category).symbols.count
    }

    static func symbolPageCount(category: Int) -> Int {
        let count = symbolCount(category: category)
        return max(1, Int(ceil(Double(count) / Double(symbolPageSize))))
    }

    /// 取某分类某页的符号（最多 16 个）。
    static func symbols(category: Int, page: Int) -> [String] {
        let data = symbolCategory(at: category)
        let pageCount = symbolPageCount(category: category)
        let safePage = min(max(page, 0), pageCount - 1)
        let start = safePage * symbolPageSize
        guard start < data.symbols.count else { return [] }
        let end = min(data.symbols.count, start + symbolPageSize)
        return Array(data.symbols[start..<end])
    }

    static func metrics(for size: CGSize, mascotVisible: Bool, compactHeight: Bool) -> KeyboardLayoutMetrics {
        // 横屏（垂直 SizeClass 紧凑）压缩工具栏/候选栏与行高。
        // 吉祥物不再占用独立条带：它以悬浮层形式叠在工具栏/候选栏右上角（参考视频形态），
        // 因此 `mascotHeight` 恒为 0，`mascotVisible` 只控制悬浮层是否显示。
        if compactHeight {
            return KeyboardLayoutMetrics(
                toolbarHeight: 30, mascotHeight: 0, candidateHeight: 40, rowHeight: 34,
                rowSpacing: 4, horizontalPadding: 4, verticalPadding: 3, keySpacing: 4
            )
        }
        return KeyboardLayoutMetrics(
            toolbarHeight: 34, mascotHeight: 0, candidateHeight: 56, rowHeight: 40,
            rowSpacing: 6, horizontalPadding: 3, verticalPadding: 4, keySpacing: 6
        )
    }

    /// 构建行式面板（字母 / Emoji / 九宫格）的按键行；数字与符号面板使用专用布局。
    static func rows(
        panel: KeyboardPanel,
        shifted: Bool,
        needsGlobe: Bool,
        returnLabel: String,
        englishMode: Bool = false
    ) -> [[KeySpec]] {
        switch panel {
        case .letters:
            return letterRows(shifted: shifted, needsGlobe: needsGlobe, returnLabel: returnLabel, englishMode: englishMode)
        case .nineKey:
            return nineKeyRows(needsGlobe: needsGlobe, returnLabel: returnLabel)
        case .symbols:
            // 符号面板为「左侧分类导航 + 右侧 4×4 符号网格 + 底行」，见 `symbolPanelLayout`。
            return []
        case .emoji:
            return emojiRows(needsGlobe: needsGlobe, returnLabel: returnLabel)
        case .numbers:
            // 数字面板使用 `numberPadColumns` + `numberPadLayout` 的专用网格。
            return []
        }
    }

    /// 统一布局入口：根据面板选择行式布局、数字小键盘或符号面板布局。
    static func layoutForPanel(
        _ panel: KeyboardPanel,
        shifted: Bool,
        needsGlobe: Bool,
        returnLabel: String,
        in size: CGSize,
        mascotVisible: Bool,
        compactHeight: Bool,
        englishMode: Bool = false,
        symbolCategory: Int = 0,
        symbolPage: Int = 0,
        symbolLocked: Bool = false
    ) -> KeyboardLayoutOutput {
        switch panel {
        case .numbers:
            return numberPadLayout(in: size, mascotVisible: mascotVisible, compactHeight: compactHeight, returnLabel: returnLabel)
        case .symbols:
            return symbolPanelLayout(
                category: symbolCategory, page: symbolPage, locked: symbolLocked,
                in: size, mascotVisible: mascotVisible, compactHeight: compactHeight
            )
        default:
            let rows = rows(panel: panel, shifted: shifted, needsGlobe: needsGlobe, returnLabel: returnLabel, englishMode: englishMode)
            return layout(rows: rows, in: size, mascotVisible: mascotVisible, compactHeight: compactHeight)
        }
    }

    /// 字母键上滑后长按展示的可选内容（小写 / 上划符号 / 大写）。
    static func keyVariants(for spec: KeySpec) -> [KeyVariant] {
        guard case .letter(let ch) = spec.action,
              let secondary = spec.secondaryLabel, !secondary.isEmpty,
              let secondaryAction = spec.secondaryAction else {
            return []
        }
        let lower = ch.lowercased()
        let upper = ch.uppercased()
        var items: [KeyVariant] = [KeyVariant(label: lower, action: nil)]
        if secondary != lower && secondary != upper {
            items.append(KeyVariant(label: secondary, action: secondaryAction))
        }
        if upper != lower && items.contains(where: { $0.label == upper }) == false {
            items.append(KeyVariant(label: upper, action: .symbol(upper)))
        }
        return items
    }

    private static func letterSpec(_ ch: String, shifted: Bool, secondary: String) -> KeySpec {
        let upper = ch.uppercased()
        return KeySpec(
            id: "letter_\(ch)",
            action: .letter(ch),
            label: shifted ? upper : ch,
            widthFactor: 1,
            secondaryLabel: secondary,
            secondaryAction: .symbol(secondary)
        )
    }

    private static func letterRows(shifted: Bool, needsGlobe: Bool, returnLabel: String, englishMode: Bool) -> [[KeySpec]] {
        let topLetters = Array("qwertyuiop")
        let middleLetters = Array("asdfghjkl")
        let bottomLetters = Array("zxcvbnm")
        let middleSecondary = englishMode ? letterSecondaryMiddleEnglish : letterSecondaryMiddleChinese
        let bottomSecondary = englishMode ? letterSecondaryBottomEnglish : letterSecondaryBottomChinese
        let row1 = topLetters.enumerated().map { index, ch in
            letterSpec(String(ch), shifted: shifted, secondary: letterSecondaryTop[index])
        }
        let row2 = middleLetters.enumerated().map { index, ch in
            letterSpec(String(ch), shifted: shifted, secondary: middleSecondary[index])
        }
        var row3: [KeySpec] = [
            KeySpec(id: "key_shift", action: .shift, label: "⇧", widthFactor: 1.3, isFunctionKey: true),
        ]
        row3 += bottomLetters.enumerated().map { index, ch in
            letterSpec(String(ch), shifted: shifted, secondary: bottomSecondary[index])
        }
        row3.append(KeySpec(id: "key_backspace", action: .backspace, label: "⌫", widthFactor: 1.3, isFunctionKey: true))

        var row4: [KeySpec] = [
            KeySpec(id: "key_symbols", action: .switchToSymbols, label: "符", widthFactor: 0.82, isFunctionKey: true),
            KeySpec(id: "key_numbers", action: .switchToNumbers, label: "123", widthFactor: 0.95, isFunctionKey: true),
            KeySpec(id: "key_emoji", action: .switchToEmoji, label: "😊", widthFactor: 0.82, isFunctionKey: true),
        ]
        if needsGlobe {
            row4.append(KeySpec(id: "key_globe", action: .globe, label: "🌐", widthFactor: 0.78, isFunctionKey: true))
        }
        row4.append(KeySpec(id: "key_space", action: .space, label: "空格", widthFactor: 2.9, isFunctionKey: false))
        row4.append(KeySpec(id: "key_language", action: .toggleLanguage, label: "中/英", widthFactor: 1.0, isFunctionKey: true))
        row4.append(KeySpec(id: "key_return", action: .returnKey, label: returnLabel, widthFactor: 1.55, isFunctionKey: false, isAccentKey: true))
        return [row1, row2, row3, row4]
    }

    private static func nineKeySpec(_ digit: String, _ letters: String) -> KeySpec {
        KeySpec(
            id: "nine_\(digit)",
            action: .nineDigit(digit),
            label: "\(digit) \(letters)",
            widthFactor: 1,
            isFunctionKey: true
        )
    }

    /// 九宫格（T9）面板：3 列数字字母键 + 右侧功能列 + 底行。
    static func nineKeyRows(needsGlobe: Bool, returnLabel: String) -> [[KeySpec]] {
        let row1: [KeySpec] = [
            KeySpec(id: "nine_punct", action: .symbol("，"), label: "，", widthFactor: 1, isFunctionKey: true),
            nineKeySpec("2", "abc"),
            nineKeySpec("3", "def"),
            KeySpec(id: "nine_backspace", action: .backspace, label: "⌫", widthFactor: 1, isFunctionKey: true),
        ]
        let row2: [KeySpec] = [
            nineKeySpec("4", "ghi"),
            nineKeySpec("5", "jkl"),
            nineKeySpec("6", "mno"),
            KeySpec(id: "nine_symbols", action: .switchToSymbols, label: "符", widthFactor: 1, isFunctionKey: true),
        ]
        let row3: [KeySpec] = [
            nineKeySpec("7", "pqrs"),
            nineKeySpec("8", "tuv"),
            nineKeySpec("9", "wxyz"),
            KeySpec(id: "nine_return", action: .returnKey, label: returnLabel, widthFactor: 1, isFunctionKey: false, isAccentKey: true),
        ]
        var row4: [KeySpec] = [
            KeySpec(id: "nine_numbers", action: .switchToNumbers, label: "123", widthFactor: 1, isFunctionKey: true),
            KeySpec(id: "nine_space", action: .space, label: "空格", widthFactor: 2.0, isFunctionKey: false),
            KeySpec(id: "nine_language", action: .toggleLanguage, label: "中/英", widthFactor: 1, isFunctionKey: true),
        ]
        if needsGlobe {
            row4.append(KeySpec(id: "nine_globe", action: .globe, label: "🌐", widthFactor: 0.8, isFunctionKey: true))
        }
        row4.append(KeySpec(id: "nine_emoji", action: .switchToEmoji, label: "😊", widthFactor: 0.8, isFunctionKey: true))
        return [row1, row2, row3, row4]
    }

    private static func emojiRows(needsGlobe: Bool, returnLabel: String) -> [[KeySpec]] {
        var rows: [[KeySpec]] = []
        let perRow = 6
        for rowIndex in 0..<3 {
            var row: [KeySpec] = []
            for column in 0..<perRow {
                let index = rowIndex * perRow + column
                guard index < emojiKeys.count else { break }
                let emoji = emojiKeys[index]
                row.append(KeySpec(id: "emoji_\(index)", action: .emoji(emoji), label: emoji, widthFactor: 1, isFunctionKey: false))
            }
            if !row.isEmpty { rows.append(row) }
        }
        var row4: [KeySpec] = [
            KeySpec(id: "emoji_letters", action: .switchToLetters, label: "ABC", widthFactor: 1.3, isFunctionKey: true),
        ]
        if needsGlobe {
            row4.append(KeySpec(id: "emoji_globe", action: .globe, label: "🌐", widthFactor: 0.9, isFunctionKey: true))
        }
        row4.append(KeySpec(id: "emoji_space", action: .space, label: "空格", widthFactor: 3.0, isFunctionKey: false))
        row4.append(KeySpec(id: "emoji_backspace", action: .backspace, label: "⌫", widthFactor: 1.1, isFunctionKey: true))
        row4.append(KeySpec(id: "emoji_return", action: .returnKey, label: returnLabel, widthFactor: 1.75, isFunctionKey: false, isAccentKey: true))
        rows.append(row4)
        return rows
    }

    // MARK: - 符号面板（参考图：左侧分类导航 + 右侧 4×4 符号网格 + 底行）

    /// 符号面板键位定义（纯逻辑，便于测试）。
    static func symbolPanelKeys(category: Int, page: Int, locked: Bool) -> (nav: [KeySpec], grid: [KeySpec], bar: [KeySpec]) {
        let safeCategory = min(max(category, 0), symbolCategoryCount - 1)
        let pageCount = symbolPageCount(category: safeCategory)
        let safePage = min(max(page, 0), pageCount - 1)
        let nav: [KeySpec] = (0..<symbolCategoryCount).map { index in
            KeySpec(
                id: "sym_cat_\(index)",
                action: .selectSymbolCategory(index),
                label: symbolCategory(at: index).title,
                widthFactor: 1,
                isFunctionKey: true,
                isSelected: index == safeCategory
            )
        }
        let grid: [KeySpec] = symbols(category: safeCategory, page: safePage).enumerated().map { index, symbol in
            KeySpec(
                id: "sym_grid_\(safeCategory)_\(safePage)_\(index)",
                action: .symbol(symbol),
                label: symbol,
                widthFactor: 1,
                isFunctionKey: false
            )
        }
        let bar: [KeySpec] = [
            KeySpec(id: "sym_back", action: .switchToLetters, label: "返回", widthFactor: 1.05, isFunctionKey: true),
            KeySpec(
                id: "sym_lock",
                action: .toggleSymbolLock,
                label: locked ? "lock.fill" : "lock.open",
                widthFactor: 0.95,
                isFunctionKey: true,
                isSelected: locked
            ),
            KeySpec(
                id: "sym_page_up",
                action: .symbolPage(-1),
                label: "chevron.up",
                widthFactor: 0.95,
                isFunctionKey: true,
                isDisabled: safePage <= 0
            ),
            KeySpec(
                id: "sym_page_down",
                action: .symbolPage(1),
                label: "chevron.down",
                widthFactor: 0.95,
                isFunctionKey: true,
                isDisabled: safePage >= pageCount - 1
            ),
            KeySpec(id: "sym_backspace", action: .backspace, label: "⌫", widthFactor: 1.1, isFunctionKey: true),
        ]
        return (nav, grid, bar)
    }

    /// 符号面板专用布局：左侧 4 个分类导航（占 4 行高）、右侧 4×4 符号网格、底行 5 个功能键。
    static func symbolPanelLayout(
        category: Int,
        page: Int,
        locked: Bool,
        in size: CGSize,
        mascotVisible: Bool,
        compactHeight: Bool
    ) -> KeyboardLayoutOutput {
        let metrics = metrics(for: size, mascotVisible: mascotVisible, compactHeight: compactHeight)
        let keyAreaWidth = max(0, size.width)
        let keyAreaHeight = max(0, size.height - metrics.topChromeHeight)
        guard keyAreaWidth > 0, keyAreaHeight > 0 else {
            return KeyboardLayoutOutput(
                metrics: metrics, keyAreaSize: CGSize(width: keyAreaWidth, height: keyAreaHeight),
                effectiveRowHeight: 0, keys: []
            )
        }
        let slots = 5 // 4 行内容 + 1 行底栏
        let minimumRowHeight: CGFloat = 20
        var rowHeight = metrics.rowHeight
        let spacing = metrics.keySpacing
        func blockHeight(_ h: CGFloat) -> CGFloat {
            CGFloat(slots) * h + CGFloat(slots - 1) * spacing + 2 * metrics.verticalPadding
        }
        if blockHeight(rowHeight) > keyAreaHeight {
            let fit = (keyAreaHeight - 2 * metrics.verticalPadding - CGFloat(slots - 1) * spacing) / CGFloat(slots)
            rowHeight = max(minimumRowHeight, floor(fit))
        }
        // 参考图行更紧凑：行高略低于字母键盘。
        rowHeight = max(minimumRowHeight, min(rowHeight, floor(metrics.rowHeight * 0.82)))
        let block = blockHeight(rowHeight)
        let top = max(0, (keyAreaHeight - block) / 2)

        let keysDef = symbolPanelKeys(category: category, page: page, locked: locked)
        var keys: [KeyLayout] = []
        keys.reserveCapacity(keysDef.nav.count + keysDef.grid.count + keysDef.bar.count)

        // 左侧分类导航（每个分类一格，高度与网格行对齐）。
        let innerPadding = metrics.horizontalPadding
        let outerWidth = keyAreaWidth - 2 * innerPadding
        let navWidth = floor(outerWidth * 0.21)
        let gap = max(3, spacing - 2)
        let navCellsHeight = 4 * rowHeight + 3 * spacing
        let navCellHeight = (navCellsHeight - CGFloat(keysDef.nav.count - 1) * 2) / CGFloat(keysDef.nav.count)
        for (index, spec) in keysDef.nav.enumerated() {
            let y = top + CGFloat(index) * (navCellHeight + 2)
            let frame = CGRect(x: innerPadding, y: y, width: navWidth, height: navCellHeight).integral
            keys.append(KeyLayout(spec: spec, frame: frame))
        }

        // 右侧 4×4 符号网格。
        let gridX = innerPadding + navWidth + spacing
        let gridWidth = keyAreaWidth - innerPadding - gridX
        let columns = 4
        let cellWidth = (gridWidth - CGFloat(columns - 1) * gap) / CGFloat(columns)
        for (index, spec) in keysDef.grid.enumerated() {
            let row = index / columns
            let col = index % columns
            guard row < 4 else { break }
            let x = gridX + CGFloat(col) * (cellWidth + gap)
            let y = top + CGFloat(row) * (rowHeight + spacing)
            let frame = CGRect(x: x, y: y, width: cellWidth, height: rowHeight).integral
            keys.append(KeyLayout(spec: spec, frame: frame))
        }

        // 底行：返回 / 锁定 / 上翻 / 下翻 / 退格。
        let barY = top + 4 * (rowHeight + spacing)
        let barSpacing = gap
        let totalFactor = keysDef.bar.reduce(CGFloat(0)) { $0 + $1.widthFactor }
        let usable = outerWidth - CGFloat(keysDef.bar.count - 1) * barSpacing
        let unit = totalFactor > 0 ? max(0, usable / totalFactor) : 0
        var x = innerPadding
        for spec in keysDef.bar {
            let width = unit * spec.widthFactor
            let frame = CGRect(x: x, y: barY, width: width, height: rowHeight).integral
            keys.append(KeyLayout(spec: spec, frame: frame))
            x += width + barSpacing
        }
        return KeyboardLayoutOutput(
            metrics: metrics, keyAreaSize: CGSize(width: keyAreaWidth, height: keyAreaHeight),
            effectiveRowHeight: rowHeight, keys: keys
        )
    }

    // MARK: - 数字小键盘（参考图：左运算符列 + 中间九宫格 + 右侧功能列）

    /// 数字面板三列键位定义：左侧 5 个运算符（纵列）、中间 4×3 网格、右侧 4 个功能键。
    static func numberPadColumns(returnLabel: String) -> (left: [KeySpec], grid: [[KeySpec]], right: [KeySpec]) {
        let left: [KeySpec] = [
            KeySpec(id: "num_plus", action: .symbol("+"), label: "+", isFunctionKey: true),
            KeySpec(id: "num_minus", action: .symbol("-"), label: "−", isFunctionKey: true),
            KeySpec(id: "num_multiply", action: .symbol("*"), label: "*", isFunctionKey: true),
            KeySpec(id: "num_divide", action: .symbol("/"), label: "/", isFunctionKey: true),
            KeySpec(id: "num_equals", action: .symbol("="), label: "=", isFunctionKey: true),
        ]
        func digit(_ value: String) -> KeySpec {
            KeySpec(id: "num_\(value)", action: .number(value), label: value, widthFactor: 1, isFunctionKey: false)
        }
        let grid: [[KeySpec]] = [
            [digit("1"), digit("2"), digit("3")],
            [digit("4"), digit("5"), digit("6")],
            [digit("7"), digit("8"), digit("9")],
            [
                KeySpec(id: "num_back", action: .switchToLetters, label: "返回", isFunctionKey: false),
                digit("0"),
                KeySpec(id: "num_dot", action: .symbol("."), label: ".", isFunctionKey: false),
            ],
        ]
        let right: [KeySpec] = [
            KeySpec(id: "num_backspace", action: .backspace, label: "⌫", isFunctionKey: true),
            KeySpec(id: "num_return_alt", action: .returnKey, label: "↵", isFunctionKey: true),
            KeySpec(id: "num_at", action: .symbol("@"), label: "@", isFunctionKey: true),
            KeySpec(id: "num_return", action: .returnKey, label: returnLabel, isFunctionKey: false, isAccentKey: true),
        ]
        return (left, grid, right)
    }

    /// 数字小键盘专用布局：左列 5 键铺满 4 行总高，中间 3 列 × 4 行，右列 4 键与网格行对齐。
    static func numberPadLayout(
        in size: CGSize,
        mascotVisible: Bool,
        compactHeight: Bool,
        returnLabel: String
    ) -> KeyboardLayoutOutput {
        let metrics = metrics(for: size, mascotVisible: mascotVisible, compactHeight: compactHeight)
        let keyAreaWidth = max(0, size.width)
        let keyAreaHeight = max(0, size.height - metrics.topChromeHeight)
        guard keyAreaWidth > 0, keyAreaHeight > 0 else {
            return KeyboardLayoutOutput(
                metrics: metrics, keyAreaSize: CGSize(width: keyAreaWidth, height: keyAreaHeight),
                effectiveRowHeight: 0, keys: []
            )
        }
        let rowCount = 4
        let minimumRowHeight: CGFloat = 22
        var rowHeight = metrics.rowHeight
        func blockHeight(_ height: CGFloat) -> CGFloat {
            CGFloat(rowCount) * height + CGFloat(rowCount - 1) * metrics.rowSpacing + 2 * metrics.verticalPadding
        }
        if blockHeight(rowHeight) > keyAreaHeight {
            let fit = (keyAreaHeight - 2 * metrics.verticalPadding - CGFloat(rowCount - 1) * metrics.rowSpacing) / CGFloat(rowCount)
            rowHeight = max(minimumRowHeight, floor(fit))
        }
        let block = blockHeight(rowHeight)
        let top = max(0, (keyAreaHeight - block) / 2)

        let spacing = metrics.keySpacing
        // 参考图比例：左右功能列宽约为中间数字键的 0.64 倍。
        let sideFactor: CGFloat = 0.64
        let middleFactor: CGFloat = 1.0
        let usableWidth = keyAreaWidth - 2 * metrics.horizontalPadding - 4 * spacing
        let unit = max(0, usableWidth / (2 * sideFactor + 3 * middleFactor))
        let sideWidth = unit * sideFactor
        let middleWidth = unit * middleFactor

        let columns = numberPadColumns(returnLabel: returnLabel)
        var keys: [KeyLayout] = []
        keys.reserveCapacity(columns.left.count + columns.grid.reduce(0) { $0 + $1.count } + columns.right.count)

        // 左列：5 个运算符平分 4 行键区的总高度。
        let totalGridHeight = CGFloat(rowCount) * rowHeight + CGFloat(rowCount - 1) * spacing
        let leftKeyHeight = max(1, (totalGridHeight - CGFloat(columns.left.count - 1) * spacing) / CGFloat(columns.left.count))
        let leftX = metrics.horizontalPadding
        for (index, spec) in columns.left.enumerated() {
            let y = top + CGFloat(index) * (leftKeyHeight + spacing)
            let frame = CGRect(x: leftX, y: y, width: sideWidth, height: leftKeyHeight).integral
            keys.append(KeyLayout(spec: spec, frame: frame))
        }

        // 中间 4×3 网格 + 右侧功能列。
        let gridX = leftX + sideWidth + spacing
        let rightX = gridX + 3 * middleWidth + 3 * spacing
        for (rowIndex, row) in columns.grid.enumerated() {
            let y = top + CGFloat(rowIndex) * (rowHeight + spacing)
            for (columnIndex, spec) in row.enumerated() {
                let x = gridX + CGFloat(columnIndex) * (middleWidth + spacing)
                let frame = CGRect(x: x, y: y, width: middleWidth, height: rowHeight).integral
                keys.append(KeyLayout(spec: spec, frame: frame))
            }
            if rowIndex < columns.right.count {
                let rightFrame = CGRect(x: rightX, y: y, width: sideWidth, height: rowHeight).integral
                keys.append(KeyLayout(spec: columns.right[rowIndex], frame: rightFrame))
            }
        }
        return KeyboardLayoutOutput(
            metrics: metrics, keyAreaSize: CGSize(width: keyAreaWidth, height: keyAreaHeight),
            effectiveRowHeight: rowHeight, keys: keys
        )
    }

    /// 计算行式键区布局：宽度按权重铺满、高度不足时压缩行高（不低于 22pt），多余高度垂直居中。
    static func layout(rows: [[KeySpec]], in size: CGSize, mascotVisible: Bool, compactHeight: Bool) -> KeyboardLayoutOutput {
        let metrics = metrics(for: size, mascotVisible: mascotVisible, compactHeight: compactHeight)
        let keyAreaWidth = max(0, size.width)
        let keyAreaHeight = max(0, size.height - metrics.topChromeHeight)
        let rowCount = rows.count
        guard rowCount > 0, keyAreaWidth > 0, keyAreaHeight > 0 else {
            return KeyboardLayoutOutput(
                metrics: metrics, keyAreaSize: CGSize(width: keyAreaWidth, height: keyAreaHeight),
                effectiveRowHeight: 0, keys: []
            )
        }
        let minimumRowHeight: CGFloat = 22
        var rowHeight = metrics.rowHeight
        func blockHeight(_ height: CGFloat) -> CGFloat {
            CGFloat(rowCount) * height + CGFloat(rowCount - 1) * metrics.rowSpacing + 2 * metrics.verticalPadding
        }
        if blockHeight(rowHeight) > keyAreaHeight {
            let fit = (keyAreaHeight - 2 * metrics.verticalPadding - CGFloat(rowCount - 1) * metrics.rowSpacing) / CGFloat(rowCount)
            rowHeight = max(minimumRowHeight, floor(fit))
        }
        let block = blockHeight(rowHeight)
        let top = max(0, (keyAreaHeight - block) / 2)

        var keys: [KeyLayout] = []
        keys.reserveCapacity(rows.reduce(0) { $0 + $1.count })
        for (rowIndex, row) in rows.enumerated() {
            guard !row.isEmpty else { continue }
            let totalFactor = row.reduce(CGFloat(0)) { $0 + $1.widthFactor }
            let spacing = metrics.keySpacing * CGFloat(row.count - 1)
            let usable = keyAreaWidth - 2 * metrics.horizontalPadding - spacing
            let unit = totalFactor > 0 ? max(0, usable / totalFactor) : 0
            var x = metrics.horizontalPadding
            let y = top + CGFloat(rowIndex) * (rowHeight + metrics.rowSpacing)
            for spec in row {
                let width = unit * spec.widthFactor
                let frame = CGRect(x: x, y: y, width: width, height: rowHeight)
                keys.append(KeyLayout(spec: spec, frame: frame.integral))
                x += width + metrics.keySpacing
            }
        }
        return KeyboardLayoutOutput(
            metrics: metrics, keyAreaSize: CGSize(width: keyAreaWidth, height: keyAreaHeight),
            effectiveRowHeight: rowHeight, keys: keys
        )
    }
}
