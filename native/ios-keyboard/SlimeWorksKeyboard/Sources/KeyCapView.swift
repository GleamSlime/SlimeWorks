import UIKit

/// 自绘键帽：圆角、轻阴影、按压缩放/变色反馈；支持退格长按连发；图标使用 SF Symbols（缺失时退回文字）。
final class KeyCapView: UIView {
    let spec: KeySpec

    /// 按下瞬间（touchesBegan）：用于触发吉祥物状态与手臂动画。
    var onPressBegan: ((KeySpec) -> Void)?
    /// 触发一次键位语义（普通键在抬手时、退格在按下瞬间）。
    var onTap: ((KeySpec) -> Void)?
    /// 长按连发（仅退格）。
    var onRepeat: ((KeySpec) -> Void)?

    private let titleLabel = UILabel()
    private let iconView = UIImageView()
    private var palette: KeyboardPalette?
    private var fontSize: CGFloat = 20
    private var isShiftActive = false
    private var isPressedState = false
    private var isTracking = false
    private var didFireTap = false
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
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(titleLabel)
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
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.frame = bounds
        iconView.frame = bounds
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

    /// 面板重建时兜底更新显示文本。
    func setDisplayLabel(_ text: String) {
        titleLabel.text = text
    }

    private static func accessibilityText(for spec: KeySpec) -> String {
        switch spec.action {
        case .letter(let ch): return ch
        case .number(let d): return d
        case .symbol(let s): return s
        case .emoji(let e): return e
        case .shift: return "大小写切换"
        case .backspace: return "退格"
        case .space: return "空格"
        case .returnKey: return spec.label
        case .switchToNumbers: return "数字符号键盘"
        case .switchToLetters: return "字母键盘"
        case .switchToEmoji: return "表情键盘"
        case .globe: return "切换输入法"
        }
    }

    /// 计算图标文件名：退格/Shift/地球优先使用 SF Symbol，其它键使用文字。
    private func symbolName() -> String? {
        switch spec.action {
        case .shift: return isShiftActive ? "shift.fill" : "shift"
        case .backspace: return "delete.left"
        case .globe: return "globe"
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
            return
        }
        iconView.isHidden = true
        titleLabel.isHidden = false
        titleLabel.textColor = fg
        // 默认显示键位标签（字母键随后会由 setLetterLabel 按 Shift 状态覆盖大小写）
        titleLabel.text = spec.label
        switch spec.action {
        case .emoji:
            titleLabel.font = .systemFont(ofSize: fontSize * 1.12)
        case .letter:
            titleLabel.font = .systemFont(ofSize: fontSize, weight: .regular)
        case .number:
            titleLabel.font = .systemFont(ofSize: fontSize, weight: .regular)
        case .symbol:
            titleLabel.font = .systemFont(ofSize: fontSize * 0.88, weight: .regular)
        case .returnKey:
            titleLabel.font = .systemFont(ofSize: fontSize * 0.72, weight: .semibold)
        case .switchToEmoji:
            titleLabel.font = .systemFont(ofSize: fontSize * 0.95)
        default:
            titleLabel.font = .systemFont(ofSize: fontSize * 0.68, weight: .medium)
        }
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

    private func refreshColors() {
        backgroundColor = resolvedBackground()
        let fg = resolvedForeground()
        titleLabel.textColor = fg
        iconView.tintColor = fg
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
        if !bounds.insetBy(dx: -12, dy: -12).contains(point) {
            cancelTracking()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isTracking else { return }
        isTracking = false
        stopRepeat()
        setPressed(false)
        if !didFireTap { fireTap() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelTracking()
    }

    private func cancelTracking() {
        guard isTracking else { return }
        isTracking = false
        stopRepeat()
        setPressed(false)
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
