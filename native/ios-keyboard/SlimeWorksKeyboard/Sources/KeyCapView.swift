import UIKit

/// 上滑气泡 / 长按可选面板（参考图：白色胶囊气泡 → 长按 0.5s 切为横向多格面板，中间项蓝底高亮）。
final class KeyPopupView: UIView {
    enum Mode {
        case bubble
        case panel
    }

    private var labels: [UILabel] = []
    private var highlightView: UIView?
    private var tailView: UIView?
    private var mode: Mode = .bubble
    private var palette: KeyboardPalette?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func show(variants: [KeyVariant], selected: Int, mode: Mode, keyFrameInContainer: CGRect, containerSize: CGSize, palette: KeyboardPalette) {
        self.mode = mode
        self.palette = palette
        labels.forEach { $0.removeFromSuperview() }
        labels.removeAll()
        highlightView?.removeFromSuperview()
        highlightView = nil

        let safeSelected = min(max(selected, 0), max(0, variants.count - 1))
        if mode == .bubble {
            let label = variantLabel(variants.indices.contains(safeSelected) ? variants[safeSelected].label : "", large: true)
            addSubview(label)
            labels.append(label)
            let width: CGFloat = max(52, min(84, keyFrameInContainer.width * 1.06))
            let height: CGFloat = 76
            let centerX = min(max(keyFrameInContainer.midX, width / 2 + 4), max(width / 2 + 4, containerSize.width - width / 2 - 4))
            let frame = CGRect(x: centerX - width / 2, y: keyFrameInContainer.minY - height + 6, width: width, height: height)
            self.frame = frame
            label.frame = bounds.insetBy(dx: 4, dy: 6)
            layer.cornerRadius = min(width, height) * 0.32
            layer.cornerCurve = .continuous
            backgroundColor = .white
        } else {
            let count = max(1, variants.count)
            let cellWidth: CGFloat = 46
            let width = CGFloat(count) * cellWidth + 14
            let height: CGFloat = 62
            let centerX = min(max(keyFrameInContainer.midX, width / 2 + 4), max(width / 2 + 4, containerSize.width - width / 2 - 4))
            let frame = CGRect(x: centerX - width / 2, y: keyFrameInContainer.minY - height + 4, width: width, height: height)
            self.frame = frame
            layer.cornerRadius = 14
            layer.cornerCurve = .continuous
            backgroundColor = .white

            let highlight = UIView()
            highlight.backgroundColor = palette.accent == UIColor.clear ? UIColor(red: 0.204, green: 0.471, blue: 0.965, alpha: 1) : Self.variantHighlightColor
            highlight.layer.cornerRadius = 9
            highlight.layer.cornerCurve = .continuous
            highlight.frame = CGRect(x: 7 + CGFloat(safeSelected) * cellWidth + 4, y: 7, width: cellWidth - 8, height: height - 14)
            addSubview(highlight)
            highlightView = highlight

            for (index, variant) in variants.enumerated() {
                let isSelected = index == safeSelected
                let label = variantLabel(variant.label, large: false)
                label.textColor = isSelected ? .white : UIColor(white: 0.12, alpha: 1)
                label.font = .systemFont(ofSize: 24, weight: isSelected ? .semibold : .regular)
                label.frame = CGRect(x: 7 + CGFloat(index) * cellWidth + 4, y: 7, width: cellWidth - 8, height: height - 14)
                addSubview(label)
                labels.append(label)
            }
        }
    }

    /// 参考图中间上划符号的蓝色高亮（#3478F6）。
    static let variantHighlightColor = UIColor(red: 0.204, green: 0.471, blue: 0.965, alpha: 1)

    private func variantLabel(_ text: String, large: Bool) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.textColor = UIColor(white: 0.1, alpha: 1)
        label.font = .systemFont(ofSize: large ? 36 : 24, weight: large ? .semibold : .regular)
        return label
    }
}

/// 自绘键帽：圆角、轻阴影、按压缩放/变色反馈；支持退格长按连发与字母键上划输入次要符号。
/// 上划：先显示白色胶囊气泡（内容为待输入字符），继续长按 0.5s 切换为多格可选面板，左右滑动切换选中项，松手提交选中内容。
/// 图标使用 SF Symbols（缺失时退回文字）。
final class KeyCapView: UIView {
    private(set) var spec: KeySpec

    /// 按下瞬间（touchesBegan）：用于触发吉祥物状态与手臂动画。
    var onPressBegan: ((KeySpec) -> Void)?
    /// 手指抬起/取消（touchesEnded / touchesCancelled）：吉祥物的手此时才从键上收回。
    var onPressEnded: ((KeySpec) -> Void)?
    /// 触发一次键位语义（普通键在抬手时、退格在按下瞬间）。
    var onTap: ((KeySpec) -> Void)?
    /// 长按连发（仅退格）。
    var onRepeat: ((KeySpec) -> Void)?
    /// 上划触发次要动作（字母键顶部的数字/符号，或长按面板选中项）。
    var onSecondaryAction: ((KeySpec, KeyboardKeyAction) -> Void)?
    /// 空格横向滑动：每累计 step 点位移回调一次（正数向右/后，负数向左/前）。
    var onHorizontalSlide: ((Int) -> Void)?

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
    private var longPressTimer: Timer?

    // 上滑气泡 / 面板状态
    private var popupView: KeyPopupView?
    private var popupMode: KeyPopupView.Mode = .bubble
    private var popupVariants: [KeyVariant] = []
    private var popupSelected = 0
    private var popupAnchorX: CGFloat = 0
    private var slideTracker = HorizontalSlideTracker()

    private static let repeatDelay: TimeInterval = 0.42
    private static let repeatInterval: TimeInterval = 0.085
    /// 上滑气泡出现后继续长按切换多格面板的时长。
    static let popupLongPressDelay: TimeInterval = 0.5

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
        isUserInteractionEnabled = !spec.isDisabled
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    deinit {
        repeatTimer?.invalidate()
        longPressTimer?.invalidate()
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        super.willMove(toSuperview: newSuperview)
        if newSuperview == nil {
            stopRepeat()
            stopLongPress()
            dismissPopup()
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
        isUserInteractionEnabled = !newSpec.isDisabled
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
        case .nineDigit(let digit): base = "数字键 \(digit)"
        case .selectSymbolCategory(let index): base = "符号分类 \(KeyboardLayoutCalculator.symbolCategory(at: index).title)"
        case .symbolPage(let delta): base = delta < 0 ? "上一页符号" : "下一页符号"
        case .toggleSymbolLock: base = spec.isSelected ? "解锁符号面板" : "锁定符号面板"
        }
        if spec.isDisabled { return "\(base)，不可用" }
        if let secondary = spec.secondaryLabel, !secondary.isEmpty {
            return "\(base)，上划输入 \(secondary)"
        }
        return base
    }

    /// 计算图标文件名：退格/Shift/地球/数字面板回车/符号面板功能键优先使用 SF Symbol，其它键使用文字。
    private func symbolName() -> String? {
        // 符号面板底行直接以 SF Symbol 名称作为 label（lock.fill / lock.open / chevron.up / chevron.down）。
        switch spec.label {
        case "lock.fill", "lock.open", "chevron.up", "chevron.down":
            return spec.label
        default:
            break
        }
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
            case .nineDigit:
                titleLabel.font = .systemFont(ofSize: fontSize * 0.72, weight: .medium)
            case .selectSymbolCategory:
                titleLabel.font = .systemFont(ofSize: max(11, fontSize * 0.60), weight: spec.isSelected ? .semibold : .medium)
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
        if spec.isSelected && spec.action == .toggleSymbolLock {
            return palette.candidateSelectedText
        }
        if spec.isAccentKey || (spec.action == .shift && isShiftActive) {
            return palette.candidateSelectedText
        }
        return palette.keyText
    }

    private func resolvedBackground() -> UIColor {
        guard let palette = palette else { return .systemBackground }
        if spec.isSelected && spec.action == .toggleSymbolLock {
            return isPressedState ? palette.accent.withAlphaComponent(0.82) : palette.accent
        }
        if spec.isAccentKey {
            return isPressedState ? palette.accent.withAlphaComponent(0.82) : palette.accent
        }
        if spec.action == .shift && isShiftActive {
            return isPressedState ? palette.accent.withAlphaComponent(0.82) : palette.accent
        }
        if didSwipeUp {
            // 上划中：键帽呈灰底高亮，突出键面上的上划符号（参考图 `j` → `&` 灰底态）。
            return palette.keyPressed
        }
        if spec.isSelected {
            return isPressedState ? palette.keyPressed : palette.functionKeyBackground
        }
        if spec.isFunctionKey {
            return isPressedState ? palette.keyPressed : palette.functionKeyBackground
        }
        return isPressedState ? palette.keyPressed : palette.keyBackground
    }

    private func updateSecondaryVisual() {
        let active = didSwipeUp
        secondaryLabel.textColor = active ? (palette?.accent ?? .systemPink) : (palette?.textSecondary ?? .secondaryLabel)
        if spec.isSelected, case .selectSymbolCategory = spec.action {
            titleLabel.textColor = palette?.accent ?? resolvedForeground()
        }
        if didSwipeUp {
            // 上划时主字符弱化，上划符号成为视觉重点。
            titleLabel.alpha = 0.25
            secondaryLabel.transform = CGAffineTransform(scaleX: 1.25, y: 1.25)
        } else {
            titleLabel.alpha = 1.0
            secondaryLabel.transform = .identity
        }
    }

    private func refreshColors() {
        backgroundColor = resolvedBackground()
        alpha = spec.isDisabled ? 0.35 : 1.0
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

    // MARK: - 上滑气泡 / 长按面板

    private func showPopup(mode: KeyPopupView.Mode, selected: Int) {
        guard let container = superview, let palette = palette else { return }
        let variants = popupVariants
        guard !variants.isEmpty else { return }
        popupMode = mode
        popupSelected = min(max(selected, 0), variants.count - 1)
        let popup: KeyPopupView
        if let existing = popupView {
            popup = existing
        } else {
            popup = KeyPopupView()
            container.addSubview(popup)
            popupView = popup
        }
        let keyFrame = container.convert(bounds, from: self)
        popup.show(
            variants: variants, selected: popupSelected, mode: mode,
            keyFrameInContainer: keyFrame, containerSize: container.bounds.size, palette: palette
        )
        if mode == .bubble { container.bringSubviewToFront(popup) } else { container.bringSubviewToFront(popup) }
    }

    private func dismissPopup() {
        popupView?.removeFromSuperview()
        popupView = nil
    }

    private func scheduleLongPress() {
        stopLongPress()
        let timer = Timer(timeInterval: Self.popupLongPressDelay, repeats: false) { [weak self] _ in
            guard let self = self, self.isTracking, self.didSwipeUp else { return }
            self.popupMode = .panel
            let preferred = self.popupVariants.firstIndex(where: { $0.action != nil && $0.label == (self.spec.secondaryLabel ?? "") }) ?? 0
            self.showPopup(mode: .panel, selected: preferred)
        }
        RunLoop.main.add(timer, forMode: .common)
        longPressTimer = timer
    }

    private func stopLongPress() {
        longPressTimer?.invalidate()
        longPressTimer = nil
    }

    /// 诊断/截图用：直接展示上滑气泡或长按三格面板（不依赖真实触摸序列）。
    func showPopupForDiagnostics(mode: KeyPopupView.Mode) {
        popupVariants = KeyboardLayoutCalculator.keyVariants(for: spec)
        guard !popupVariants.isEmpty else { return }
        didSwipeUp = true
        refreshColors()
        popupAnchorX = 0
        let preferred = popupVariants.firstIndex(where: { $0.action != nil && $0.label == (spec.secondaryLabel ?? "") }) ?? 0
        showPopup(mode: mode, selected: preferred)
    }

    func dismissPopupForDiagnostics() {
        didSwipeUp = false
        stopLongPress()
        dismissPopup()
        refreshColors()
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
        if spec.action == .space, let touch = touches.first {
            slideTracker.begin(at: touch.location(in: superview ?? self).x)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isTracking, let touch = touches.first else { return }
        let point = touch.location(in: self)
        let dy = point.y - touchStartPoint.y
        let dx = point.x - touchStartPoint.x
        if spec.action == .space, let container = superview {
            let steps = slideTracker.consume(x: touch.location(in: container).x)
            if steps != 0 { onHorizontalSlide?(steps) }
        }
        if spec.secondaryAction != nil {
            let threshold = max(8, bounds.height * 0.26)
            let swiped = didSwipeUp ? true : (dy <= -threshold && abs(dy) >= abs(dx) * 0.75)
            if swiped && !didSwipeUp {
                didSwipeUp = true
                popupVariants = KeyboardLayoutCalculator.keyVariants(for: spec)
                let preferred = popupVariants.firstIndex(where: { $0.action != nil && $0.label == (spec.secondaryLabel ?? "") }) ?? 0
                popupSelected = preferred
                popupAnchorX = point.x
                refreshColors()
                showPopup(mode: .bubble, selected: preferred)
                scheduleLongPress()
            } else if didSwipeUp {
                // 气泡 / 面板内左右滑动切换选中项。
                let stepWidth: CGFloat = popupMode == .panel ? 46 : 34
                let delta = point.x - popupAnchorX
                if abs(delta) >= stepWidth, !popupVariants.isEmpty {
                    let shift = Int((delta / stepWidth).rounded(.towardZero))
                    let next = min(max(popupSelected + shift, 0), popupVariants.count - 1)
                    if next != popupSelected {
                        popupSelected = next
                        popupAnchorX += CGFloat(shift) * stepWidth
                        showPopup(mode: popupMode, selected: popupSelected)
                    }
                }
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
        stopLongPress()
        let swiped = didSwipeUp
        didSwipeUp = false
        setPressed(false)
        slideTracker.reset()
        onPressEnded?(spec)
        if swiped {
            let variants = popupVariants
            let chosen = variants.indices.contains(popupSelected) ? variants[popupSelected] : nil
            dismissPopup()
            refreshColors()
            if let chosen = chosen, let action = chosen.action {
                onSecondaryAction?(spec, action)
            } else if chosen != nil {
                // 选中小写主字符：按普通点击处理。
                if !didFireTap { fireTap() }
            } else if let action = spec.secondaryAction {
                onSecondaryAction?(spec, action)
            }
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
        stopLongPress()
        didSwipeUp = false
        dismissPopup()
        slideTracker.reset()
        setPressed(false)
        onPressEnded?(spec)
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
