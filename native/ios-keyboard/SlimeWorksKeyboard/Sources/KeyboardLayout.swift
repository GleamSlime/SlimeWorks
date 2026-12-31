import CoreGraphics
import Foundation

/// 键盘面板：字母 / 数字符号 / Emoji。
enum KeyboardPanel: String, Equatable {
    case letters
    case numbers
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
    case switchToEmoji
    case globe
}

/// 键位描述；`widthFactor` 为行内相对宽度权重。
struct KeySpec: Equatable {
    let id: String
    let action: KeyboardKeyAction
    let label: String
    let widthFactor: CGFloat
    let isFunctionKey: Bool
    let isAccentKey: Bool

    init(id: String, action: KeyboardKeyAction, label: String, widthFactor: CGFloat = 1, isFunctionKey: Bool = false, isAccentKey: Bool = false) {
        self.id = id
        self.action = action
        self.label = label
        self.widthFactor = max(0.1, widthFactor)
        self.isFunctionKey = isFunctionKey
        self.isAccentKey = isAccentKey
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
    static let numberRow: [String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
    static let symbolRow1: [String] = ["-", "/", ":", ";", "(", ")", "¥", "&", "@", "\""]
    static let symbolRow2: [String] = ["。", "，", "、", "？", "！", "…", "~"]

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

    /// 构建指定面板的按键行（每行按宽度权重横向铺满）。
    static func rows(panel: KeyboardPanel, shifted: Bool, needsGlobe: Bool, returnLabel: String) -> [[KeySpec]] {
        switch panel {
        case .letters:
            return letterRows(shifted: shifted, needsGlobe: needsGlobe, returnLabel: returnLabel)
        case .numbers:
            return numberRows(needsGlobe: needsGlobe, returnLabel: returnLabel)
        case .emoji:
            return emojiRows(needsGlobe: needsGlobe, returnLabel: returnLabel)
        }
    }

    private static func letterSpec(_ ch: String, shifted: Bool) -> KeySpec {
        let upper = ch.uppercased()
        return KeySpec(id: "letter_\(ch)", action: .letter(ch), label: shifted ? upper : ch, widthFactor: 1)
    }

    private static func letterRows(shifted: Bool, needsGlobe: Bool, returnLabel: String) -> [[KeySpec]] {
        let row1 = "qwertyuiop".map { letterSpec(String($0), shifted: shifted) }
        let row2 = "asdfghjkl".map { letterSpec(String($0), shifted: shifted) }
        var row3: [KeySpec] = [
            KeySpec(id: "key_shift", action: .shift, label: "⇧", widthFactor: 1.3, isFunctionKey: true),
        ]
        row3 += "zxcvbnm".map { letterSpec(String($0), shifted: shifted) }
        row3.append(KeySpec(id: "key_backspace", action: .backspace, label: "⌫", widthFactor: 1.3, isFunctionKey: true))

        var row4: [KeySpec] = [
            KeySpec(id: "key_numbers", action: .switchToNumbers, label: "123", widthFactor: 1.2, isFunctionKey: true),
            KeySpec(id: "key_emoji", action: .switchToEmoji, label: "😊", widthFactor: 0.95, isFunctionKey: true),
        ]
        if needsGlobe {
            row4.append(KeySpec(id: "key_globe", action: .globe, label: "🌐", widthFactor: 0.9, isFunctionKey: true))
        }
        row4.append(KeySpec(id: "key_space", action: .space, label: "空格", widthFactor: 4.1, isFunctionKey: false))
        row4.append(KeySpec(id: "key_return", action: .returnKey, label: returnLabel, widthFactor: 1.75, isFunctionKey: false, isAccentKey: true))
        return [row1, row2, row3, row4]
    }

    private static func numberRows(needsGlobe: Bool, returnLabel: String) -> [[KeySpec]] {
        let row1 = numberRow.map { digit in
            KeySpec(id: "num_\(digit)", action: .number(digit), label: digit, widthFactor: 1)
        }
        let row2 = symbolRow1.enumerated().map { index, symbol in
            KeySpec(id: "sym1_\(index)", action: .symbol(symbol), label: symbol, widthFactor: 1, isFunctionKey: false)
        }
        var row3 = symbolRow2.enumerated().map { index, symbol in
            KeySpec(id: "sym2_\(index)", action: .symbol(symbol), label: symbol, widthFactor: 1, isFunctionKey: false)
        }
        row3.append(KeySpec(id: "key_backspace", action: .backspace, label: "⌫", widthFactor: 1.4, isFunctionKey: true))
        var row4: [KeySpec] = [
            KeySpec(id: "key_letters", action: .switchToLetters, label: "ABC", widthFactor: 1.3, isFunctionKey: true),
        ]
        if needsGlobe {
            row4.append(KeySpec(id: "key_globe", action: .globe, label: "🌐", widthFactor: 0.9, isFunctionKey: true))
        }
        row4.append(KeySpec(id: "key_space", action: .space, label: "空格", widthFactor: 4.0, isFunctionKey: false))
        row4.append(KeySpec(id: "key_return", action: .returnKey, label: returnLabel, widthFactor: 1.75, isFunctionKey: false, isAccentKey: true))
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
            KeySpec(id: "key_letters", action: .switchToLetters, label: "ABC", widthFactor: 1.3, isFunctionKey: true),
        ]
        if needsGlobe {
            row4.append(KeySpec(id: "key_globe", action: .globe, label: "🌐", widthFactor: 0.9, isFunctionKey: true))
        }
        row4.append(KeySpec(id: "key_space", action: .space, label: "空格", widthFactor: 3.0, isFunctionKey: false))
        row4.append(KeySpec(id: "key_backspace", action: .backspace, label: "⌫", widthFactor: 1.1, isFunctionKey: true))
        row4.append(KeySpec(id: "key_return", action: .returnKey, label: returnLabel, widthFactor: 1.75, isFunctionKey: false, isAccentKey: true))
        rows.append(row4)
        return rows
    }

    /// 计算键区布局：宽度按权重铺满、高度不足时压缩行高（不低于 22pt），多余高度垂直居中。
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
