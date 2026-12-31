import UIKit

/// 顶部工具栏入口（PRD §3.4：设置、键盘、表情、文字样式、颜文字、对话、主题、贴纸、吉祥物、布局、剪切板）。
enum ToolbarTool: String, CaseIterable {
    case settings
    case keyboard
    case emoji
    case textStyle
    case kaomoji
    case chat
    case theme
    case sticker
    case mascot
    case layout
    case clipboard

    var symbolName: String {
        switch self {
        case .settings: return "gearshape"
        case .keyboard: return "keyboard"
        case .emoji: return "face.smiling"
        case .textStyle: return "textformat.size"
        case .kaomoji: return "face.dashed"
        case .chat: return "bubble.left.and.bubble.right"
        case .theme: return "paintpalette"
        case .sticker: return "seal"
        case .mascot: return "pawprint"
        case .layout: return "rectangle.split.3x1"
        case .clipboard: return "doc.on.clipboard"
        }
    }

    /// SF Symbol 不可用时的文字兜底。
    var fallbackLabel: String {
        switch self {
        case .settings: return "设"
        case .keyboard: return "键"
        case .emoji: return "笑"
        case .textStyle: return "字"
        case .kaomoji: return "颜"
        case .chat: return "聊"
        case .theme: return "肤"
        case .sticker: return "贴"
        case .mascot: return "猫"
        case .layout: return "布"
        case .clipboard: return "剪"
        }
    }

    var title: String {
        switch self {
        case .settings: return "设置"
        case .keyboard: return "键盘"
        case .emoji: return "表情"
        case .textStyle: return "文字样式"
        case .kaomoji: return "颜文字"
        case .chat: return "对话"
        case .theme: return "主题"
        case .sticker: return "贴纸"
        case .mascot: return "吉祥物"
        case .layout: return "布局"
        case .clipboard: return "剪切板"
        }
    }
}

/// 候选栏上方的一排图标按钮；图标用 SF Symbols，缺失时回退单字标签。
final class ToolbarView: UIView {
    var onSelect: ((ToolbarTool) -> Void)?

    private var buttons: [ToolbarTool: UIButton] = [:]
    private let order = ToolbarTool.allCases
    private var palette: KeyboardPalette?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        for tool in order {
            let button = UIButton(type: .custom)
            button.accessibilityLabel = tool.title
            button.accessibilityTraits = .button
            button.addTarget(self, action: #selector(handleTap(_:)), for: .touchUpInside)
            addSubview(button)
            buttons[tool] = button
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    func apply(palette: KeyboardPalette) {
        self.palette = palette
        let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        for tool in order {
            guard let button = buttons[tool] else { continue }
            if let image = UIImage(systemName: tool.symbolName, withConfiguration: config) {
                button.setImage(image.withRenderingMode(.alwaysTemplate), for: .normal)
                button.setTitle(nil, for: .normal)
            } else {
                button.setImage(nil, for: .normal)
                button.setTitle(tool.fallbackLabel, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
            }
            button.tintColor = palette.textSecondary
            button.setTitleColor(palette.textSecondary, for: .normal)
        }
    }

    /// 切换某入口的强调/弱化状态（例如吉祥物关闭时弱化猫爪图标）。
    func setToolDimmed(_ tool: ToolbarTool, dimmed: Bool) {
        buttons[tool]?.alpha = dimmed ? 0.35 : 1.0
    }

    func setToolHighlighted(_ tool: ToolbarTool, highlighted: Bool) {
        guard let palette = palette, let button = buttons[tool] else { return }
        let color = highlighted ? palette.accent : palette.textSecondary
        button.tintColor = color
        button.setTitleColor(color, for: .normal)
    }

    private static func iconSize(for tool: ToolbarTool, in bounds: CGRect) -> CGFloat { min(bounds.height - 8, 22) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let count = CGFloat(max(order.count, 1))
        let itemWidth = bounds.width / count
        for (index, tool) in order.enumerated() {
            buttons[tool]?.frame = CGRect(x: CGFloat(index) * itemWidth, y: 0, width: itemWidth, height: bounds.height)
        }
    }

    @objc private func handleTap(_ sender: UIButton) {
        for tool in order where buttons[tool] === sender {
            onSelect?(tool)
            return
        }
    }
}
