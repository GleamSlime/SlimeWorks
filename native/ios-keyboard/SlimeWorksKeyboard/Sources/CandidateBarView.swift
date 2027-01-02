import UIKit

/// 候选栏的一次渲染输入。
struct CandidateBarState {
    /// 当前拼音串（组合串原文）；为空时左侧不显示拼音。
    var preedit: String = ""
    /// 候选（拼音候选或下一词联想候选）；首候选以主题胶囊高亮。
    var candidates: [Candidate] = []
    /// true 表示当前没有组合串，展示的是下一词联想候选。
    var isPrediction: Bool = false
    /// 无组合串且无候选时的占位/引导文案（单行）。
    var placeholder: String?
    /// 占位文案是否为权限/引导提示（用强调色并可点击查看详情）。
    var placeholderIsHint: Bool = false
}

/// 单个候选胶囊：首候选主题色高亮，其余透明底；带 `×N` 个人词频计数徽标（有数据时）。
final class CandidateChip: UIControl {
    var index: Int = 0
    var onTap: ((Int) -> Void)?
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.isUserInteractionEnabled = false
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1.0 }
    }

    @objc private func handleTap() {
        onTap?(index)
    }

    func configure(candidate: Candidate, index: Int, isFirst: Bool, palette: KeyboardPalette, fontSize: CGFloat) {
        self.index = index
        backgroundColor = isFirst ? palette.candidateSelectedBackground : .clear
        layer.cornerRadius = palette.cornerRadiusCandidate
        layer.cornerCurve = .continuous
        let foreground = isFirst ? palette.candidateSelectedText : palette.keyText
        let baseFont: UIFont
        if candidate.kind == .emoji {
            baseFont = .systemFont(ofSize: fontSize + 3, weight: .regular)
        } else {
            baseFont = .systemFont(ofSize: fontSize, weight: isFirst ? .semibold : .regular)
        }
        let attributed = NSMutableAttributedString(
            string: candidate.text,
            attributes: [.font: baseFont, .foregroundColor: foreground]
        )
        if let badge = candidate.badgeCount {
            // 个人词频计数徽标：累计选择次数（非连击），小号字 + 上标偏移。
            let badgeText = NSAttributedString(
                string: " ×\(badge)",
                attributes: [
                    .font: UIFont.systemFont(ofSize: max(9, fontSize * 0.62), weight: .semibold),
                    .foregroundColor: foreground.withAlphaComponent(0.82),
                    .baselineOffset: 2,
                ]
            )
            attributed.append(badgeText)
        }
        label.attributedText = attributed
        accessibilityLabel = candidate.badgeCount.map { "\(candidate.text)，已选 \($0) 次" } ?? candidate.text
        isAccessibilityElement = true
        accessibilityTraits = .button
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 10, dy: 0)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let labelSize = label.sizeThatFits(CGSize(width: 260, height: size.height))
        return CGSize(width: ceil(labelSize.width) + 20, height: size.height)
    }
}

/// 候选栏：双行布局——上行显示带 `'` 分段的拼音（组合串在候选文字上方），下行横向候选列表 + 展开更多按钮；
/// 无候选时显示一行占位/引导。使用手动 frame 布局与候选胶囊复用池，避免每次按键重建视图。
final class CandidateBarView: UIView {
    /// 候选栏内最多展示的候选胶囊数；其余通过「展开更多」查看。
    static let barCandidateLimit = 24

    var onSelect: ((Int) -> Void)?
    var onExpand: (() -> Void)?
    var onPlaceholderTap: (() -> Void)?

    private let preeditLabel = UILabel()
    private let scrollView = UIScrollView()
    private let expandButton = UIButton(type: .custom)
    private let placeholderButton = UIButton(type: .custom)
    private var chips: [CandidateChip] = []
    private let chipPoolLimit = CandidateBarView.barCandidateLimit
    private var displayed: [Candidate] = []
    private var state = CandidateBarState()
    private var palette: KeyboardPalette?
    private var appliedSignature: String = ""
    private let bottomLine = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        preeditLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        preeditLabel.lineBreakMode = .byTruncatingHead
        preeditLabel.textAlignment = .left
        addSubview(preeditLabel)

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.backgroundColor = .clear
        addSubview(scrollView)

        expandButton.addTarget(self, action: #selector(handleExpand), for: .touchUpInside)
        addSubview(expandButton)

        placeholderButton.contentHorizontalAlignment = .left
        placeholderButton.titleLabel?.lineBreakMode = .byTruncatingTail
        placeholderButton.addTarget(self, action: #selector(handlePlaceholder), for: .touchUpInside)
        addSubview(placeholderButton)

        layer.addSublayer(bottomLine)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    func apply(palette: KeyboardPalette) {
        self.palette = palette
        backgroundColor = palette.candidateBackground
        preeditLabel.textColor = palette.textSecondary
        bottomLine.backgroundColor = palette.border.withAlphaComponent(0.6).cgColor
        let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        if let image = UIImage(systemName: "chevron.down", withConfiguration: config) {
            expandButton.setImage(image.withRenderingMode(.alwaysTemplate), for: .normal)
            expandButton.tintColor = palette.textSecondary
        } else {
            expandButton.setTitle("▾", for: .normal)
            expandButton.setTitleColor(palette.textSecondary, for: .normal)
        }
        placeholderButton.setTitleColor(palette.textSecondary, for: .normal)
        placeholderButton.setTitleColor(palette.accent, for: .highlighted)
        appliedSignature = ""
        setNeedsLayout()
    }

    /// 主题切换后强制按当前状态重绘（胶囊配色、占位/提示颜色）。
    func rerender() {
        appliedSignature = ""
        render(state)
    }

    /// 渲染新的候选状态；仅在内容变化时重建文案（胶囊复用）。
    func render(_ newState: CandidateBarState) {
        state = newState
        displayed = Array(newState.candidates.prefix(Self.barCandidateLimit))
        preeditLabel.text = newState.preedit
        let signature = newState.preedit + "|" + String(newState.isPrediction) + "|"
            + displayed.map { "\($0.text)#\($0.badgeCount ?? 0)" }.joined(separator: ",")
            + "|" + (newState.placeholder ?? "")
        guard signature != appliedSignature else { return }
        appliedSignature = signature

        ensureChipCount(displayed.count)
        if let palette = palette {
            let fontSize: CGFloat = 16
            for (index, chip) in chips.enumerated() {
                if index < displayed.count {
                    chip.isHidden = false
                    chip.configure(candidate: displayed[index], index: index, isFirst: index == 0, palette: palette, fontSize: fontSize)
                } else {
                    chip.isHidden = true
                }
            }
        }

        let hasPreedit = !newState.preedit.isEmpty
        let hasCandidates = !displayed.isEmpty
        if !hasPreedit && !hasCandidates {
            let text = newState.placeholder ?? ""
            placeholderButton.setTitle(text, for: .normal)
            placeholderButton.setTitleColor(newState.placeholderIsHint ? (palette?.accent ?? .systemPink) : (palette?.textSecondary ?? .secondaryLabel), for: .normal)
            placeholderButton.titleLabel?.font = .systemFont(ofSize: 12.5, weight: newState.placeholderIsHint ? .medium : .regular)
            placeholderButton.isHidden = text.isEmpty
            placeholderButton.accessibilityLabel = text
        } else {
            placeholderButton.isHidden = true
        }
        scrollView.isHidden = !hasCandidates
        expandButton.isHidden = newState.candidates.count < 3
        setNeedsLayout()
    }

    private func ensureChipCount(_ count: Int) {
        let target = min(max(count, 0), chipPoolLimit)
        while chips.count < target {
            let chip = CandidateChip(frame: .zero)
            let index = chips.count
            chip.onTap = { [weak self] tapped in
                self?.onSelect?(tapped)
            }
            chip.tag = index
            chips.append(chip)
            scrollView.addSubview(chip)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0 else { return }
        bottomLine.frame = CGRect(x: 0, y: height - 0.5, width: width, height: 0.5)

        // 占位态：铺满整行
        if !placeholderButton.isHidden && scrollView.isHidden {
            placeholderButton.frame = CGRect(x: 12, y: 0, width: width - 24, height: height)
            preeditLabel.isHidden = true
            expandButton.isHidden = true
            return
        }

        let padding: CGFloat = 10
        // 双行布局：有组合串时上行显示分段拼音，下行显示候选；无组合串时候选/占位占满整栏。
        let hasPreedit = !(preeditLabel.text ?? "").isEmpty
        let preeditHeight: CGFloat = hasPreedit ? max(16, floor(height * 0.36)) : 0
        if hasPreedit, let text = preeditLabel.text {
            preeditLabel.isHidden = false
            let fit = preeditLabel.sizeThatFits(CGSize(width: width, height: preeditHeight))
            let preeditWidth = min(ceil(fit.width) + 2, width - padding * 2)
            preeditLabel.frame = CGRect(x: padding, y: 2, width: preeditWidth, height: preeditHeight - 2)
            _ = text
        } else {
            preeditLabel.isHidden = true
            preeditLabel.frame = .zero
        }
        let rowTop = preeditHeight
        let rowHeight = max(0, height - rowTop)

        let showExpand = !expandButton.isHidden
        let expandWidth: CGFloat = showExpand ? 30 : 2
        if showExpand {
            expandButton.frame = CGRect(x: width - expandWidth - 2, y: rowTop + 4, width: expandWidth, height: max(0, rowHeight - 8))
        }
        scrollView.frame = CGRect(x: padding, y: rowTop, width: max(0, width - padding - expandWidth - 4), height: rowHeight)

        var cursor: CGFloat = 0
        let chipHeight = max(0, rowHeight - 8)
        for chip in chips where !chip.isHidden {
            let size = chip.sizeThatFits(CGSize(width: 260, height: chipHeight))
            let chipWidth = max(28, min(ceil(size.width), 260))
            chip.frame = CGRect(x: cursor, y: 4, width: chipWidth, height: chipHeight)
            cursor += chipWidth + 2
        }
        scrollView.contentSize = CGSize(width: cursor + 6, height: rowHeight)
    }

    @objc private func handleExpand() {
        onExpand?()
    }

    @objc private func handlePlaceholder() {
        onPlaceholderTap?()
    }
}
