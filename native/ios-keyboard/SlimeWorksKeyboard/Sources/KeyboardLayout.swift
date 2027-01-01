import CoreGraphics
import Foundation

/// 键盘面板：字母 / 数字小键盘 / 符号 / Emoji。
enum KeyboardPanel: String, Equatable {
    case letters
    case numbers
    case symbols
    case emoji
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

    init(
        id: String,
        action: KeyboardKeyAction,
        label: String,
        widthFactor: CGFloat = 1,
        isFunctionKey: Bool = false,
        isAccentKey: Bool = false,
        secondaryLabel: String? = nil,
        secondaryAction: KeyboardKeyAction? = nil
    ) {
        self.id = id
        self.action = action
        self.label = label
        self.widthFactor = max(0.1, widthFactor)
        self.isFunctionKey = isFunctionKey
        self.isAccentKey = isAccentKey
        self.secondaryLabel = secondaryLabel
        self.secondaryAction = secondaryAction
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

/// 纯几何布局计算：不依赖 UIKit，可用单元测试验证「键帽不越界、不重叠、在安全区上方」。
enum KeyboardLayoutCalculator {
    static let regularRowCount = 4
    static let regularKeyCount = 10

    /// Emoji 面板 18 个（3 行 × 6 列）。
    static let emojiKeys: [String] = [
        "😀", "😄", "😂", "😊", "😍", "🥰",
        "😎", "🤔", "😭", "😡", "👍", "👌",
        "🙏", "👋", "💪", "❤️", "🎉", "🌙",
    ]

    /// 字母键上划提示：数字行（Q-P → 1-0）、符号行（A-L / Z-M）。
    static let letterSecondaryTop: [String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
    static let letterSecondaryMiddle: [String] = ["~", "!", "@", "#", "%", "“", "&", "*", "?"]
    static let letterSecondaryBottom: [String] = ["(", ")", "-", "_", ":", ";", "'"]

    /// 符号面板：中文常用标点 + 括号引号 + 运算符。
    static let symbolRow1: [String] = ["，", "。", "？", "！", "：", "；", "、", "…", "~", "\""]
    static let symbolRow2: [String] = ["(", ")", "【", "】", "《", "》", "“", "”", "‘", "’"]
    static let symbolRow3: [String] = ["-", "_", "+", "=", "/", "@", "#", "%", "&", "*"]

    static func metrics(for size: CGSize, mascotVisible: Bool, compactHeight: Bool) -> KeyboardLayoutMetrics {
        // 横屏（垂直 SizeClass 紧凑）压缩工具栏/候选栏与行高；同时隐藏吉祥物条以让出高度。
        if compactHeight {
            return KeyboardLayoutMetrics(
                toolbarHeight: 30, mascotHeight: 0, candidateHeight: 36, rowHeight: 34,
                rowSpacing: 4, horizontalPadding: 4, verticalPadding: 3, keySpacing: 4
            )
        }
        return KeyboardLayoutMetrics(
            toolbarHeight: 36, mascotHeight: mascotVisible ? 28 : 0, candidateHeight: 44, rowHeight: 42,
            rowSpacing: 6, horizontalPadding: 3, verticalPadding: 5, keySpacing: 6
        )
    }

    /// 构建行式面板（字母 / 符号 / Emoji）的按键行；数字面板为专用网格布局，见 `numberPadColumns`。
    static func rows(panel: KeyboardPanel, shifted: Bool, needsGlobe: Bool, returnLabel: String) -> [[KeySpec]] {
        switch panel {
        case .letters:
            return letterRows(shifted: shifted, needsGlobe: needsGlobe, returnLabel: returnLabel)
        case .symbols:
            return symbolRows(needsGlobe: needsGlobe, returnLabel: returnLabel)
        case .emoji:
            return emojiRows(needsGlobe: needsGlobe, returnLabel: returnLabel)
        case .numbers:
            // 数字面板使用 `numberPadColumns` + `numberPadLayout` 的专用网格，不按月行排列。
            return []
        }
    }

    /// 统一布局入口：根据面板选择行式布局或数字小键盘网格布局。
    static func layoutForPanel(
        _ panel: KeyboardPanel,
        shifted: Bool,
        needsGlobe: Bool,
        returnLabel: String,
        in size: CGSize,
        mascotVisible: Bool,
        compactHeight: Bool
    ) -> KeyboardLayoutOutput {
        if panel == .numbers {
            return numberPadLayout(in: size, mascotVisible: mascotVisible, compactHeight: compactHeight, returnLabel: returnLabel)
        }
        let rows = rows(panel: panel, shifted: shifted, needsGlobe: needsGlobe, returnLabel: returnLabel)
        return layout(rows: rows, in: size, mascotVisible: mascotVisible, compactHeight: compactHeight)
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

    private static func letterRows(shifted: Bool, needsGlobe: Bool, returnLabel: String) -> [[KeySpec]] {
        let topLetters = Array("qwertyuiop")
        let middleLetters = Array("asdfghjkl")
        let bottomLetters = Array("zxcvbnm")
        let row1 = topLetters.enumerated().map { index, ch in
            letterSpec(String(ch), shifted: shifted, secondary: letterSecondaryTop[index])
        }
        let row2 = middleLetters.enumerated().map { index, ch in
            letterSpec(String(ch), shifted: shifted, secondary: letterSecondaryMiddle[index])
        }
        var row3: [KeySpec] = [
            KeySpec(id: "key_shift", action: .shift, label: "⇧", widthFactor: 1.3, isFunctionKey: true),
        ]
        row3 += bottomLetters.enumerated().map { index, ch in
            letterSpec(String(ch), shifted: shifted, secondary: letterSecondaryBottom[index])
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

    private static func symbolRows(needsGlobe: Bool, returnLabel: String) -> [[KeySpec]] {
        func makeRow(_ symbols: [String], prefix: String) -> [KeySpec] {
            symbols.enumerated().map { index, symbol in
                KeySpec(id: "\(prefix)_\(index)", action: .symbol(symbol), label: symbol, widthFactor: 1, isFunctionKey: false)
            }
        }
        let row1 = makeRow(symbolRow1, prefix: "sym1")
        let row2 = makeRow(symbolRow2, prefix: "sym2")
        let row3 = makeRow(symbolRow3, prefix: "sym3")
        var row4: [KeySpec] = [
            KeySpec(id: "sym_back", action: .switchToLetters, label: "返回", widthFactor: 1.15, isFunctionKey: true),
            KeySpec(id: "sym_numbers", action: .switchToNumbers, label: "123", widthFactor: 1.0, isFunctionKey: true),
        ]
        if needsGlobe {
            row4.append(KeySpec(id: "sym_globe", action: .globe, label: "🌐", widthFactor: 0.8, isFunctionKey: true))
        }
        row4.append(KeySpec(id: "sym_space", action: .space, label: "空格", widthFactor: 3.1, isFunctionKey: false))
        row4.append(KeySpec(id: "sym_backspace", action: .backspace, label: "⌫", widthFactor: 1.15, isFunctionKey: true))
        row4.append(KeySpec(id: "sym_return", action: .returnKey, label: returnLabel, widthFactor: 1.5, isFunctionKey: false, isAccentKey: true))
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
        let top = metrics.verticalPadding + max(0, (keyAreaHeight - block) / 2)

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
        let top = metrics.verticalPadding + max(0, (keyAreaHeight - block) / 2)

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
