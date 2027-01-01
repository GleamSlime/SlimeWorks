import UIKit

/// 自绘键帽：圆角、轻阴影、按压缩放/变色反馈；支持退格长按连发与字母键上划输入次要符号。
/// 图标使用 SF Symbols（缺失时退回文字）。
final class KeyCapView: UIView {
    private(set) var spec: KeySpec

    /// 按下瞬间（touchesBegan）：用于触发吉祥物状态与手臂动画。
    var onPressBegan: ((KeySpec) -> Void)?
    /// 触发一次键位语义（普通键在抬手时、退格在按下瞬间）。
    var onTap: ((KeySpec) -> Void)?
    /// 长按连发（仅退格）。
    var onRepeat: ((KeySpec) -> Void)?
    /// 上划触发次要动作（字母键顶部的数字/符号）。
    var onSecondaryAction: ((KeySpec, KeyboardKeyAction) -> Void)?

    private let titleLabel = UILabel()
    private let secondaryLabel = UILabel()
    private let iconView = UIImageView()
    private var palette: KeyboardPalette?
    private var fontSize: CGFloat = 20
    private var isShiftActive = false
    private var isEnglishActive = false
    private var isPressedState = false
    private var isTracking = false
    private var didFireTap = false
    private var didSwipeUp = false
    private var touchStartPoint: CGPoint = .zero
    private var repeatTimer: Timer?

    private static let repeatDelay: TimeInterval = 0.42
    private static let repeatInterval: TimeInterval = 0.085

    init(spec: KeySpec) {
        self.spec = spec
        super.init(frame: .zero)
        isMultipleTouchEnabled = false
        layer.masksToBounds = false
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.6
        titleLabel.isUserInteractionEnabled = false
        secondaryLabel.textAlignment = .center
        secondaryLabel.isUserInteractionEnabled = false
        secondaryLabel.isHidden = true
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(titleLabel)
        addSubview(secondaryLabel)
        addSubview(iconView)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = Self.accessibilityText(for: spec)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    deinit {
        repeatTimer?.invalidate()
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        super.willMove(toSuperview: newSuperview)
        if newSuperview == nil {
            stopRepeat()
            isTracking = false
            didSwipeUp = false
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        iconView.frame = bounds
        if secondaryLabel.isHidden {
            secondaryLabel.frame = .zero
            titleLabel.frame = bounds
        } else {
            // 上划提示在键帽顶部居中，主字符下沉并缩小，避免与提示重叠。
            let hintHeight = max(10, min(15, bounds.height * 0.30))
            secondaryLabel.frame = CGRect(x: 0, y: 1.5, width: bounds.width, height: hintHeight)
            let mainTop = hintHeight * 0.55
            titleLabel.frame = CGRect(x: 0, y: mainTop, width: bounds.width, height: bounds.height - mainTop)
        }
    }

    // MARK: - 外观

    /// 应用主题色板与字号（`fontSize` 为键帽基准字号，由 KeyboardView 按行高换算）。
    func apply(palette: KeyboardPalette, fontSize: CGFloat) {
        self.palette = palette
        self.fontSize = fontSize
        layer.cornerRadius = palette.cornerRadiusKey
        layer.cornerCurve = .continuous
        layer.shadowColor = palette.shadow.cgColor
        layer.shadowRadius = 1.2
        layer.shadowOffset = CGSize(width: 0, height: 1)
        configureContent()
        refreshColors()
    }

    /// 切换 Shift 状态（仅 shift 键需要）。
    func setShiftActive(_ active: Bool) {
        guard isShiftActive != active else { return }
        isShiftActive = active
        configureContent()
        refreshColors()
    }

    /// 更新字母键大小写显示（shift 切换时调用，不重建视图）。
    func setLetterLabel(_ text: String) {
        titleLabel.text = text
    }

    /// 更新「中/英」键当前语言态（英文模式时高亮「英」）。
    func setLanguageActive(_ english: Bool) {
        guard isEnglishActive != english else { return }
        isEnglishActive = english
        configureContent()
        refreshColors()
        accessibilityLabel = Self.accessibilityText(for: spec, englishActive: isEnglishActive)
    }

    /// 面板切换复用键帽时更新语义（例如回车文案变化）。
    func updateSpec(_ newSpec: KeySpec) {
        guard newSpec != spec else { return }
        spec = newSpec
        configureContent()
        refreshColors()
        accessibilityLabel = Self.accessibilityText(for: newSpec, englishActive: isEnglishActive)
        setNeedsLayout()
    }

    /// 面板重建时兜底更新显示文本。
    func setDisplayLabel(_ text: String) {
        titleLabel.text = text
    }

    private static func accessibilityText(for spec: KeySpec, englishActive: Bool = false) -> String {
        let base: String
        switch spec.action {
        case .letter(let ch): base = ch
        case .number(let d): base = d
        case .symbol(let s): base = s
        case .emoji(let e): base = e
        case .shift: base = "大小写切换"
        case .backspace: base = "退格"
        case .space: base = "空格"
        case .returnKey: base = spec.label
        case .switchToNumbers: base = "数字键盘"
        case .switchToLetters: base = "返回字母键盘"
        case .switchToSymbols: base = "符号键盘"
        case .switchToEmoji: base = "表情键盘"
        case .toggleLanguage: base = englishActive ? "中英文切换，当前英文" : "中英文切换，当前中文"
        case .globe: base = "切换输入法"
        }
        if let secondary = spec.secondaryLabel, !secondary.isEmpty {
            return "\(base)，上划输入 \(secondary)"
        }
        return base
    }

    /// 计算图标文件名：退格/Shift/地球/数字面板回车优先使用 SF Symbol，其它键使用文字。
    private func symbolName() -> String? {
        switch spec.action {
        case .shift: return isShiftActive ? "shift.fill" : "shift"
        case .backspace: return "delete.left"
        case .globe: return "globe"
        case .returnKey where spec.label == "↵": return "return"
        default: return nil
        }
    }

    private func configureContent() {
        guard palette != nil else { return }
        let fg = resolvedForeground()
        if let name = symbolName(), let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: fontSize * 0.92, weight: .regular)) {
            iconView.image = image.withRenderingMode(.alwaysTemplate)
            iconView.tintColor = fg
            iconView.isHidden = false
            titleLabel.isHidden = true
            titleLabel.attributedText = nil
            secondaryLabel.isHidden = true
            setNeedsLayout()
            return
        }
        iconView.isHidden = true
        titleLabel.isHidden = false

        // 字母键顶部上划提示（数字/符号）
        if let secondary = spec.secondaryLabel, !secondary.isEmpty {
            secondaryLabel.isHidden = false
            secondaryLabel.text = secondary
            secondaryLabel.font = .systemFont(ofSize: max(8, min(11, fontSize * 0.44)), weight: .medium)
        } else {
            secondaryLabel.isHidden = true
            secondaryLabel.text = nil
        }

        if spec.action == .toggleLanguage {
            let size = max(10, fontSize * 0.62)
            // 先写 label 默认样式再赋富文本，避免 textColor 覆盖富文本里已设置的高亮色。
            titleLabel.text = nil
            titleLabel.font = .systemFont(ofSize: size, weight: .medium)
            titleLabel.textColor = fg
            let text = NSMutableAttributedString()
            let active = isEnglishActive ? "英" : "中"
            let inactive = isEnglishActive ? "中" : "英"
            text.append(NSAttributedString(string: active, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: .bold),
                .foregroundColor: palette?.accent ?? fg,
            ]))
            text.append(NSAttributedString(string: "/", attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: .regular),
                .foregroundColor: palette?.textSecondary ?? fg,
            ]))
            text.append(NSAttributedString(string: inactive, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: .medium),
                .foregroundColor: palette?.textSecondary ?? fg,
            ]))
            titleLabel.attributedText = text
        } else {
            titleLabel.attributedText = nil
            titleLabel.textColor = fg
            titleLabel.text = spec.label
            switch spec.action {
            case .emoji:
                titleLabel.font = .systemFont(ofSize: fontSize * 1.12)
            case .letter:
                let scale: CGFloat = secondaryLabel.isHidden ? 1.0 : 0.94
                titleLabel.font = .systemFont(ofSize: fontSize * scale, weight: .regular)
            case .number:
                titleLabel.font = .systemFont(ofSize: fontSize, weight: .regular)
            case .symbol:
                titleLabel.font = .systemFont(ofSize: fontSize * 0.88, weight: .regular)
            case .returnKey:
                titleLabel.font = .systemFont(ofSize: fontSize * 0.72, weight: .semibold)
            case .switchToEmoji:
                titleLabel.font = .systemFont(ofSize: fontSize * 0.95)
            case .switchToSymbols, .toggleLanguage:
                titleLabel.font = .systemFont(ofSize: fontSize * 0.62, weight: .medium)
            default:
                titleLabel.font = .systemFont(ofSize: fontSize * 0.68, weight: .medium)
            }
        }
        updateSecondaryVisual()
        setNeedsLayout()
    }

    private func resolvedForeground() -> UIColor {
        guard let palette = palette else { return .label }
        if spec.isAccentKey || (spec.action == .shift && isShiftActive) {
            return palette.candidateSelectedText
        }
        return palette.keyText
    }

    private func resolvedBackground() -> UIColor {
        guard let palette = palette else { return .systemBackground }
        if spec.isAccentKey {
            return isPressedState ? palette.accent.withAlphaComponent(0.82) : palette.accent
        }
        if spec.action == .shift && isShiftActive {
            return isPressedState ? palette.accent.withAlphaComponent(0.82) : palette.accent
        }
        if spec.isFunctionKey {
            return isPressedState ? palette.keyPressed : palette.functionKeyBackground
        }
        return isPressedState ? palette.keyPressed : palette.keyBackground
    }

    private func updateSecondaryVisual() {
        let active = didSwipeUp
        secondaryLabel.textColor = active ? (palette?.accent ?? .systemPink) : (palette?.textSecondary ?? .secondaryLabel)
        titleLabel.alpha = active ? 0.35 : 1.0
        secondaryLabel.transform = active ? CGAffineTransform(scaleX: 1.12, y: 1.12) : .identity
    }

    private func refreshColors() {
        backgroundColor = resolvedBackground()
        let fg = resolvedForeground()
        if spec.action != .toggleLanguage {
            titleLabel.textColor = fg
        } else if titleLabel.attributedText == nil {
            titleLabel.textColor = fg
        }
        iconView.tintColor = fg
        updateSecondaryVisual()
    }

    private func setPressed(_ pressed: Bool) {
        guard isPressedState != pressed else { return }
        isPressedState = pressed
        refreshColors()
        if pressed {
            layer.shadowOpacity = 0
            UIView.animate(withDuration: 0.06, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
            }
        } else {
            layer.shadowOpacity = 1
            UIView.animate(withDuration: 0.08, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = .identity
            }
        }
    }

    // MARK: - 触摸处理

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isUserInteractionEnabled else { return }
        isTracking = true
        didFireTap = false
        didSwipeUp = false
        touchStartPoint = touches.first?.location(in: self) ?? .zero
        setPressed(true)
        onPressBegan?(spec)
        if spec.action == .backspace {
            // 退格按下即删除一次，长按进入连发
            fireTap()
            scheduleRepeat()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isTracking, let touch = touches.first else { return }
        let point = touch.location(in: self)
        let dy = point.y - touchStartPoint.y
        let dx = point.x - touchStartPoint.x
        if spec.secondaryAction != nil {
            let threshold = max(8, bounds.height * 0.26)
            let swiped = dy <= -threshold && abs(dy) >= abs(dx) * 0.75
            if swiped != didSwipeUp {
                didSwipeUp = swiped
                updateSecondaryVisual()
            }
        }
        // 上划识别后不再按越界取消；未上划时保持原有宽容的越界取消逻辑。
        if !didSwipeUp && !bounds.insetBy(dx: -16, dy: -16).contains(point) {
            cancelTracking()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isTracking else { return }
        isTracking = false
        stopRepeat()
        let swiped = didSwipeUp
        didSwipeUp = false
        setPressed(false)
        if swiped, let action = spec.secondaryAction {
            updateSecondaryVisual()
            onSecondaryAction?(spec, action)
        } else if !didFireTap {
            fireTap()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelTracking()
    }

    private func cancelTracking() {
        guard isTracking else { return }
        isTracking = false
        stopRepeat()
        didSwipeUp = false
        setPressed(false)
    }

    /// 诊断/冒烟测试钩子：模拟上划触发次键位（与 `touchesEnded` 的上划分支走同一回调）。
    @discardableResult
    func simulateSwipeUpForDiagnostics() -> Bool {
        guard let action = spec.secondaryAction else { return false }
        onSecondaryAction?(spec, action)
        return true
    }

    private func fireTap() {
        didFireTap = true
        onTap?(spec)
    }

    private func scheduleRepeat() {
        stopRepeat()
        let delayTimer = Timer(timeInterval: Self.repeatDelay, repeats: false) { [weak self] _ in
            self?.startRepeating()
        }
        RunLoop.main.add(delayTimer, forMode: .common)
        repeatTimer = delayTimer
    }

    private func startRepeating() {
        guard isTracking else { return }
        let timer = Timer(timeInterval: Self.repeatInterval, repeats: true) { [weak self] _ in
            guard let self = self, self.isTracking else { return }
            self.onRepeat?(self.spec)
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}
