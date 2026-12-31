import UIKit

/// 底部浮层中的一行内容（用于剪切板历史、颜文字、展开候选等）。
struct SheetRow: Equatable {
    let id: String
    let title: String
    let subtitle: String?
    let symbolName: String?
    let enabled: Bool
}

/// 底部浮层内容描述。
struct SheetContent: Equatable {
    let title: String
    let notice: String?
    let rows: [SheetRow]
    let emptyText: String?
    let footer: String?
}

/// 单行控件（标题 + 可选副标题 + 可选图标）；复用池管理，不随每次打开无限增长。
final class SheetRowControl: UIControl {
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let iconView = UIImageView()
    private(set) var rowId: String = ""
    var onTap: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = .systemFont(ofSize: 14.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        subtitleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isUserInteractionEnabled = false
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : (isEnabled ? 1.0 : 0.55) }
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1.0 : 0.55 }
    }

    @objc private func handleTap() {
        onTap?(rowId)
    }

    func configure(row: SheetRow, palette: KeyboardPalette, height: CGFloat) {
        rowId = row.id
        isEnabled = row.enabled
        alpha = row.enabled ? 1.0 : 0.55
        titleLabel.text = row.title
        subtitleLabel.text = row.subtitle
        subtitleLabel.isHidden = (row.subtitle ?? "").isEmpty
        titleLabel.textColor = row.enabled ? palette.keyText : palette.textSecondary
        subtitleLabel.textColor = palette.textSecondary
        if let symbol = row.symbolName, let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .regular)) {
            iconView.image = image.withRenderingMode(.alwaysTemplate)
            iconView.tintColor = row.enabled ? palette.accent : palette.textSecondary
            iconView.isHidden = false
        } else {
            iconView.image = nil
            iconView.isHidden = true
        }
        accessibilityLabel = [row.title, row.subtitle].compactMap { $0 }.joined(separator: "，")
        accessibilityTraits = row.enabled ? .button : .notEnabled
        isAccessibilityElement = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconWidth: CGFloat = iconView.isHidden ? 0 : 24
        let left: CGFloat = 14 + iconWidth + (iconView.isHidden ? 0 : 10)
        iconView.frame = CGRect(x: 14, y: (bounds.height - 20) / 2, width: 24, height: 20)
        if subtitleLabel.isHidden {
            titleLabel.frame = CGRect(x: left, y: 0, width: bounds.width - left - 14, height: bounds.height)
        } else {
            titleLabel.frame = CGRect(x: left, y: bounds.height / 2 - 19, width: bounds.width - left - 14, height: 19)
            subtitleLabel.frame = CGRect(x: left, y: bounds.height / 2 + 1, width: bounds.width - left - 14, height: 16)
        }
    }
}

/// 键盘内自绘底部浮层（不依赖 UIAlertController，避免键盘扩展内弹窗不显示）：
/// 半透明遮罩 + 圆角卡片 + 标题/提示/可滚动行/空态/脚注；点击遮罩或关闭按钮收起。
final class OverlaySheetView: UIView {
    static let rowHeight: CGFloat = 46
    static let maxVisibleRows = 60
    private static let poolRetainLimit = 24

    var onSelect: ((String) -> Void)?
    var onClose: (() -> Void)?

    private let dimControl = UIControl()
    private let card = UIView()
    private let titleLabel = UILabel()
    private let noticeLabel = UILabel()
    private let emptyLabel = UILabel()
    private let footerLabel = UILabel()
    private let closeButton = UIButton(type: .custom)
    private let scrollView = UIScrollView()
    private var rowPool: [SheetRowControl] = []
    private var activeRows: [SheetRowControl] = []
    private var content: SheetContent?
    private var palette: KeyboardPalette?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        dimControl.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        dimControl.addTarget(self, action: #selector(handleClose), for: .touchUpInside)
        addSubview(dimControl)

        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        addSubview(card)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(titleLabel)

        noticeLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        noticeLabel.numberOfLines = 0
        card.addSubview(noticeLabel)

        emptyLabel.font = .systemFont(ofSize: 13, weight: .regular)
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        card.addSubview(emptyLabel)

        footerLabel.font = .systemFont(ofSize: 11, weight: .regular)
        footerLabel.numberOfLines = 0
        card.addSubview(footerLabel)

        closeButton.setTitle("关闭", for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        closeButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)
        card.addSubview(closeButton)

        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = true
        card.addSubview(scrollView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    var isShowing: Bool { !isHidden }

    func show(_ content: SheetContent, palette: KeyboardPalette) {
        self.content = content
        self.palette = palette
        card.backgroundColor = palette.candidateBackground
        titleLabel.text = content.title
        titleLabel.textColor = palette.keyText
        noticeLabel.text = content.notice
        noticeLabel.isHidden = (content.notice ?? "").isEmpty
        noticeLabel.textColor = palette.textSecondary
        emptyLabel.text = content.emptyText
        emptyLabel.isHidden = (content.emptyText ?? "").isEmpty
        emptyLabel.textColor = palette.textSecondary
        footerLabel.text = content.footer
        footerLabel.isHidden = (content.footer ?? "").isEmpty
        footerLabel.textColor = palette.textSecondary
        closeButton.setTitleColor(palette.accent, for: .normal)

        // 复用行控件：隐藏多余项，按需扩容（上限 maxVisibleRows）。
        let rows = Array(content.rows.prefix(Self.maxVisibleRows))
        while rowPool.count < rows.count {
            let control = SheetRowControl(frame: .zero)
            control.onTap = { [weak self] rowId in
                self?.handleRow(rowId)
            }
            rowPool.append(control)
            scrollView.addSubview(control)
        }
        activeRows = Array(rowPool.prefix(rows.count))
        for (index, control) in activeRows.enumerated() {
            control.configure(row: rows[index], palette: palette, height: Self.rowHeight)
            control.isHidden = false
        }
        for control in rowPool.dropFirst(rows.count) {
            control.isHidden = true
        }
        if emptyLabel.isHidden && activeRows.isEmpty {
            // 没有行也没有空态文案时给出兜底提示，避免出现空白卡片。
            emptyLabel.text = "暂无可显示内容"
            emptyLabel.isHidden = false
        }
        isHidden = false
        setNeedsLayout()
        layoutIfNeeded()
    }

    func hide() {
        isHidden = true
        content = nil
        // 收起后释放超出常驻上限的行控件，避免展开大量候选后长期占用内存。
        if rowPool.count > Self.poolRetainLimit {
            for control in rowPool.dropFirst(Self.poolRetainLimit) {
                control.removeFromSuperview()
            }
            rowPool = Array(rowPool.prefix(Self.poolRetainLimit))
        }
        activeRows = []
    }

    /// 内存告警：直接收起并释放全部行控件。
    func releaseForMemoryWarning() {
        hide()
        for control in rowPool { control.removeFromSuperview() }
        rowPool = []
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0 else { return }
        dimControl.frame = bounds
        guard let content = content else { return }

        let cardX: CGFloat = 10
        let cardWidth = width - cardX * 2
        let horizontal: CGFloat = 16
        let textWidth = cardWidth - horizontal * 2

        let titleHeight: CGFloat = 24
        let noticeHeight: CGFloat = noticeLabel.isHidden ? 0 : ceil(noticeLabel.sizeThatFits(CGSize(width: textWidth, height: 80)).height) + 6
        let footerHeight: CGFloat = footerLabel.isHidden ? 0 : ceil(footerLabel.sizeThatFits(CGSize(width: textWidth, height: 80)).height) + 6
        let rows = Array(content.rows.prefix(Self.maxVisibleRows))
        let rowsHeight = CGFloat(rows.count) * Self.rowHeight
        let emptyHeight: CGFloat = emptyLabel.isHidden ? 0 : ceil(emptyLabel.sizeThatFits(CGSize(width: textWidth - 16, height: 200)).height) + 8
        let bodyHeight = rows.isEmpty ? emptyHeight : rowsHeight
        let preferred = 10 + titleHeight + noticeHeight + 6 + bodyHeight + footerHeight + 12
        let maxCardHeight = max(120, height - 14)
        let cardHeight = min(preferred, maxCardHeight)
        let cardY = height - cardHeight - 4
        card.frame = CGRect(x: cardX, y: cardY, width: cardWidth, height: cardHeight)

        titleLabel.frame = CGRect(x: horizontal, y: 10, width: textWidth - 44, height: titleHeight)
        closeButton.frame = CGRect(x: cardWidth - 60, y: 6, width: 52, height: 30)

        var y: CGFloat = 10 + titleHeight
        if !noticeLabel.isHidden {
            let h = ceil(noticeLabel.sizeThatFits(CGSize(width: textWidth, height: 80)).height)
            noticeLabel.frame = CGRect(x: horizontal, y: y, width: textWidth, height: h)
            y += h + 6
        } else {
            noticeLabel.frame = .zero
        }
        // 脚注与空态固定在卡片底部区域之前；行区域占据剩余空间
        let footerTop = cardHeight - 10 - (footerLabel.isHidden ? 0 : footerHeight)
        let bodyTop = y
        let bodyBottom = footerTop - (footerLabel.isHidden ? 0 : 4)
        let bodyArea = max(0, bodyBottom - bodyTop)
        if rows.isEmpty {
            scrollView.frame = .zero
            emptyLabel.frame = CGRect(x: horizontal + 8, y: bodyTop + max(0, (bodyArea - emptyHeight) / 2), width: textWidth - 16, height: emptyHeight)
        } else {
            emptyLabel.frame = .zero
            let visibleHeight = min(bodyArea, rowsHeight)
            scrollView.frame = CGRect(x: 0, y: bodyTop, width: cardWidth, height: visibleHeight)
            scrollView.contentSize = CGSize(width: cardWidth, height: rowsHeight)
            for (index, control) in activeRows.enumerated() {
                control.frame = CGRect(x: 0, y: CGFloat(index) * Self.rowHeight, width: cardWidth, height: Self.rowHeight)
            }
        }
        if !footerLabel.isHidden {
            let h = ceil(footerLabel.sizeThatFits(CGSize(width: textWidth, height: 80)).height)
            footerLabel.frame = CGRect(x: horizontal, y: footerTop, width: textWidth, height: h)
        } else {
            footerLabel.frame = .zero
        }
    }

    @objc private func handleClose() {
        hide()
        onClose?()
    }

    private func handleRow(_ rowId: String) {
        onSelect?(rowId)
    }
}
