import UIKit

/// 自绘键盘视图：顶部工具栏 + 吉祥物条 + 候选栏 + 键帽区 + 顶层动画/浮层/提示。
///
/// 视图层级（自上而下）：toolbarView → candidateBar → keyArea → mascotView（含溢出到候选栏/键区的黑猫与黑色手臂）；
/// `effectLayer` 位于所有键帽之上，用于吉祥物手臂与爪印粒子；`sheetView`/`toastLabel` 位于最上层。
/// 仅本视图与 `view.safeAreaLayoutGuide` 之间使用 Auto Layout，内部统一手动 frame 布局，避免每次按键触发约束重建。
final class KeyboardView: UIView {
    // 回调（由 KeyboardViewController 注入）
    var onKeyAction: ((KeySpec) -> Void)?
    var onToolAction: ((ToolbarTool) -> Void)?
    var onCandidateSelected: ((Int) -> Void)?
    var onExpandCandidates: (() -> Void)?
    var onStatusTap: (() -> Void)?
    /// 空格横向滑动移动光标（正数向右，负数向左）。
    var onCursorMove: ((Int) -> Void)?

    private(set) var panel: KeyboardPanel = .letters
    private(set) var isShifted = false
    private(set) var isEnglishMode = false
    /// 符号面板当前分类（0 常用 / 1 中文 / 2 英文 / 3 表情）、页码与锁定状态。
    private(set) var symbolCategory = 0
    private(set) var symbolPage = 0
    private(set) var symbolLocked = false
    private(set) var palette: KeyboardPalette?
    private var isDarkTheme = false

    /// 系统是否要求显示地球键（`needsInputModeSwitchKey`）。
    var needsGlobe = false {
        didSet { if oldValue != needsGlobe { setNeedsLayout() } }
    }
    /// 回车键文案（发送 / 搜索 / 换行…）。
    var returnLabel = "换行" {
        didSet { if oldValue != returnLabel { setNeedsLayout() } }
    }
    private(set) var mascotEnabled = true
    /// 当前被手指按住的键 → 负责该键的手（左右手可同时各按一个键：双指同时按住两个键时两只手都伸出）。
    private var activeStrikes: [String: MascotHand] = [:]
    private(set) var reduceMotion = false

    let toolbarView = ToolbarView()
    let mascotView = MascotView()
    let candidateBar = CandidateBarView()
    private let keyArea = UIView()
    private let effectLayer = CALayer()
    private let animator = MascotAnimator()

    private var keyViews: [String: KeyCapView] = [:]
    private var keyCenterCache: [String: CGPoint] = [:]
    private var keyAreaRectInKeyboard: CGRect = .zero
    private var effectAttached = false
    private var compactHeight = false
    private var appliedKeyFontSize: CGFloat = 20

    private(set) var sheetView: OverlaySheetView?
    private let toastLabel = UILabel()
    private var toastTimer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false

        addSubview(toolbarView)
        addSubview(candidateBar)
        keyArea.backgroundColor = .clear
        addSubview(keyArea)
        // 吉祥物最后加：参考视频中黑猫与伸出的黑色手臂绘制在候选栏与键帽之上（不拦截触摸）。
        addSubview(mascotView)

        effectLayer.frame = bounds
        effectLayer.actions = ["position": NSNull(), "bounds": NSNull()]
        layer.addSublayer(effectLayer)

        toastLabel.isHidden = true
        toastLabel.textAlignment = .center
        toastLabel.numberOfLines = 0
        toastLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        toastLabel.layer.cornerRadius = 12
        toastLabel.layer.masksToBounds = true
        toastLabel.alpha = 0
        addSubview(toastLabel)

        toolbarView.onSelect = { [weak self] tool in self?.onToolAction?(tool) }
        candidateBar.onSelect = { [weak self] index in self?.onCandidateSelected?(index) }
        candidateBar.onExpand = { [weak self] in self?.onExpandCandidates?() }
        candidateBar.onPlaceholderTap = { [weak self] in self?.onStatusTap?() }

        animator.attach(to: effectLayer)
        effectAttached = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    deinit {
        toastTimer?.invalidate()
        animator.detach()
    }

    // MARK: - 主题与外观

    func apply(palette: KeyboardPalette, isDark: Bool) {
        self.palette = palette
        self.isDarkTheme = isDark
        toolbarView.apply(palette: palette)
        candidateBar.apply(palette: palette)
        candidateBar.rerender()
        mascotView.apply(palette: palette, isDark: isDark)
        applyToastStyle()
        restyleAllKeys()
        setNeedsLayout()
    }

    private func applyToastStyle() {
        guard let palette = palette else { return }
        toastLabel.backgroundColor = palette.keyText.withAlphaComponent(0.9)
        toastLabel.textColor = palette.background
    }

    func setMascotEnabled(_ enabled: Bool) {
        guard mascotEnabled != enabled else { return }
        mascotEnabled = enabled
        if !enabled {
            activeStrikes.removeAll()
            mascotView.resetStrike()
            mascotView.handle(.clear)
            mascotView.stopAnimations()
            animator.cancelAll()
        }
        setNeedsLayout()
    }

    func setReduceMotion(_ reduced: Bool) {
        guard reduceMotion != reduced else { return }
        reduceMotion = reduced
        animator.setReducedMotion(reduced)
        mascotView.setReduceMotion(reduced)
    }

    func setShifted(_ active: Bool) {
        guard isShifted != active else { return }
        isShifted = active
        for view in keyViews.values {
            switch view.spec.action {
            case .shift:
                view.setShiftActive(active)
            case .letter(let ch):
                view.setLetterLabel(active ? ch.uppercased() : ch.lowercased())
            default:
                break
            }
        }
    }

    func setPanel(_ newPanel: KeyboardPanel) {
        guard panel != newPanel else { return }
        panel = newPanel
        if newPanel != .letters { isShifted = false }
        setNeedsLayout()
    }

    /// 中英文模式切换：更新「中/英」键高亮，并重排字母面板（上划符号切到中/英文对应表）。
    func setEnglishMode(_ active: Bool) {
        guard isEnglishMode != active else { return }
        isEnglishMode = active
        for view in keyViews.values {
            if case .toggleLanguage = view.spec.action {
                view.setLanguageActive(active)
            }
        }
        // 字母键上划符号分中/英两套，需重新布局更新键位提示与次动作。
        if panel == .letters { setNeedsLayout() }
    }

    /// 更新符号面板状态（分类 / 页码 / 锁定）。
    func setSymbolPanel(category: Int, page: Int, locked: Bool) {
        let safeCategory = min(max(category, 0), KeyboardLayoutCalculator.symbolCategoryCount - 1)
        let maxPage = KeyboardLayoutCalculator.symbolPageCount(category: safeCategory) - 1
        let safePage = min(max(page, 0), max(0, maxPage))
        guard symbolCategory != safeCategory || symbolPage != safePage || symbolLocked != locked else { return }
        symbolCategory = safeCategory
        symbolPage = safePage
        symbolLocked = locked
        if panel == .symbols { setNeedsLayout() }
    }

    // MARK: - 吉祥物 / 动画

    /// 状态机与动画入口：按键按下瞬间由键帽触发（手指按下即反应，不等抬手）。
    private func handlePressBegan(_ spec: KeySpec) {
        guard mascotEnabled else { return }
        let now = PinyinEngine.nowMs()
        let center = keyCenterInKeyboard(spec.id) ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let normalized = MascotStateMachine.normalizedTarget(point: center, in: keyAreaRectInKeyboard)
        switch spec.action {
        case .backspace:
            mascotView.handle(.backspace(target: normalized, nowMs: now))
        case .returnKey:
            mascotView.handle(.submit(nowMs: now))
        case .shift, .globe, .switchToNumbers, .switchToLetters, .switchToSymbols, .switchToEmoji, .toggleLanguage,
             .selectSymbolCategory, .symbolPage, .toggleSymbolLock:
            // 面板/修饰键不驱动吉祥物，但仍有键帽按压反馈
            return
        default:
            mascotView.handle(.keyPress(target: normalized, nowMs: now))
        }
        if !reduceMotion && !mascotView.isStatic {
            // 左手负责左半屏键盘、右手负责右半屏（按目标键相对键盘中线分配）；
            // 拍键侧的垂臂随即隐藏（那只手已伸出），两只手各自独立——双指同时按住左右各一键两只手同时伸出。
            let hand: MascotHand = center.x < bounds.midX ? .left : .right
            // 同一只手同一时刻只负责一个键：若这只手还登记着别的键（另一根手指快速连点同一半屏），
            // 由本次按键接管这只手；旧键之后抬起时不再回收这只手（映射已移除）。
            let sameHandKeys = activeStrikes.filter { $0.value == hand }.map(\.key)
            for keyId in sameHandKeys { activeStrikes.removeValue(forKey: keyId) }
            let from = mascotView.shoulderAnchor(for: hand, in: self)
            mascotView.beginStrike(hand: hand, nowMs: now)
            animator.triggerArm(hand: hand, from: from, to: center, accent: MascotAnimator.handColor)
            activeStrikes[spec.id] = hand
        }
        mascotView.startAnimations()
    }

    /// 手指抬起：该键对应的那只手从键上沿甩尾弧线收回（按下期间一直按在键上）；
    /// 另一只手若还按着别的键，保持不动。
    private func handlePressEnded(_ spec: KeySpec) {
        guard let hand = activeStrikes.removeValue(forKey: spec.id) else { return }
        animator.releaseArm(hand: hand)
        mascotView.endStrike(hand: hand)
    }

    /// 选词/发送确认：吉祥物进入「发送」态，保持片刻后自动复位待机。
    func notifyConfirmed() {
        guard mascotEnabled else { return }
        mascotView.handle(.submit(nowMs: PinyinEngine.nowMs()))
        mascotView.startAnimations()
    }

    /// 组合串清空：吉祥物立即复位待机，取消未完成的手臂/粒子动画。
    func notifyCompositionCleared() {
        guard mascotEnabled else { return }
        // 手指还按在键上（如长按退格把组合串删空）：保留按住的手臂与姿态，
        // 等抬手由 handlePressEnded 正常走「松手 → 甩尾回收」，避免收臂后残留闲置手。
        if !activeStrikes.isEmpty { return }
        mascotView.handle(.clear)
        animator.cancelAll()
    }

    func startAnimations() {
        mascotView.startAnimations()
    }

    func stopAnimations() {
        mascotView.stopAnimations()
        animator.cancelAll()
        activeStrikes.removeAll()
        mascotView.resetStrike()
        toastTimer?.invalidate()
        toastTimer = nil
        if !toastLabel.isHidden {
            toastLabel.alpha = 0
            toastLabel.isHidden = true
        }
    }

    /// 内存告警：释放粒子图层、吉祥物降级为静态图标、收起浮层、清理提示定时器。
    func enterLowMemoryMode() {
        animator.releaseParticleCaches()
        mascotView.degradeToStatic()
        toastTimer?.invalidate()
        toastTimer = nil
        toastLabel.isHidden = true
        toastLabel.alpha = 0
        sheetView?.releaseForMemoryWarning()
        sheetView?.removeFromSuperview()
        sheetView = nil
    }

    /// 调试/诊断：动画器常驻图层数与触发计数。
    var animatorResidentLayerCount: Int { animator.residentLayerCount }
    var mascotIsStatic: Bool { mascotView.isStatic }
    var mascotIsAnimating: Bool { mascotView.isAnimating }

    // MARK: - 布局

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0 else { return }
        compactHeight = traitCollection.verticalSizeClass == .compact
        let mascotVisible = mascotEnabled && !compactHeight
        let metrics = KeyboardLayoutCalculator.metrics(for: bounds.size, mascotVisible: mascotVisible, compactHeight: compactHeight)

        var y: CGFloat = 0
        toolbarView.frame = CGRect(x: 0, y: 0, width: width, height: metrics.toolbarHeight)
        y += metrics.toolbarHeight

        candidateBar.frame = CGRect(x: 0, y: y, width: width, height: metrics.candidateHeight)
        y += metrics.candidateHeight

        keyArea.frame = CGRect(x: 0, y: y, width: width, height: max(0, height - y))

        // 吉祥物悬浮层：不占独立条带，黑猫坐在候选栏内右侧（参考视频约 0.78 宽度处），
        // 黑色手臂从身体垂下、末端搭进键区第一行。compact 时隐藏。
        let mascotOverlayHeight = y + 16
        mascotView.isHidden = !mascotVisible
        mascotView.frame = CGRect(x: max(0, width - 120), y: 0, width: min(120, width), height: mascotOverlayHeight)

        effectLayer.frame = bounds
        layoutKeys(metrics: metrics, mascotVisible: mascotVisible)
        layoutToast()
        sheetView?.frame = bounds
    }

    private func layoutKeys(metrics: KeyboardLayoutMetrics, mascotVisible: Bool) {
        let output = KeyboardLayoutCalculator.layoutForPanel(
            panel,
            shifted: isShifted,
            needsGlobe: needsGlobe,
            returnLabel: returnLabel,
            in: bounds.size,
            mascotVisible: mascotVisible,
            compactHeight: compactHeight,
            englishMode: isEnglishMode,
            symbolCategory: symbolCategory,
            symbolPage: symbolPage,
            symbolLocked: symbolLocked
        )
        keyAreaRectInKeyboard = keyArea.frame
        keyCenterCache.removeAll(keepingCapacity: true)
        var activeIds = Set<String>()
        activeIds.reserveCapacity(output.keys.count)
        let fontSize = max(14, floor(output.effectiveRowHeight * 0.48))
        appliedKeyFontSize = fontSize
        for item in output.keys {
            activeIds.insert(item.spec.id)
            let view: KeyCapView
            if let existing = keyViews[item.spec.id] {
                view = existing
                view.updateSpec(item.spec)
            } else {
                view = makeKeyView(spec: item.spec)
                keyViews[item.spec.id] = view
                keyArea.addSubview(view)
            }
            view.frame = item.frame
            keyCenterCache[item.spec.id] = CGPoint(x: item.frame.midX, y: item.frame.midY)
            styleKey(view, fontSize: fontSize)
        }
        // 释放当前面板不再使用的键帽（切换面板后不保留旧面板视图），控制视图数量上限。
        let staleIds = keyViews.keys.filter { !activeIds.contains($0) }
        for id in staleIds {
            keyViews[id]?.removeFromSuperview()
            keyViews.removeValue(forKey: id)
        }
    }

    private func makeKeyView(spec: KeySpec) -> KeyCapView {
        let view = KeyCapView(spec: spec)
        view.onPressBegan = { [weak self] spec in self?.handlePressBegan(spec) }
        view.onPressEnded = { [weak self] spec in self?.handlePressEnded(spec) }
        view.onTap = { [weak self] spec in self?.onKeyAction?(spec) }
        view.onRepeat = { [weak self] spec in
            // 连发输出（长按退格/空格）：按着这个键的那只手随每次输出做一次按压弹跳。
            if let self, let hand = self.activeStrikes[spec.id] {
                self.animator.pulsePaw(hand: hand)
            }
            self?.onKeyAction?(spec)
        }
        view.onSecondaryAction = { [weak self] spec, action in
            // 上划已在按下瞬间触发过吉祥物反应，这里只派发次要语义动作。
            let derived = KeySpec(id: spec.id, action: action, label: spec.secondaryLabel ?? "")
            self?.onKeyAction?(derived)
        }
        view.onHorizontalSlide = { [weak self] steps in
            self?.onCursorMove?(steps)
        }
        return view
    }

    private func styleKey(_ view: KeyCapView, fontSize: CGFloat) {
        guard let palette = palette else { return }
        view.apply(palette: palette, fontSize: fontSize)
        switch view.spec.action {
        case .shift:
            view.setShiftActive(isShifted)
        case .letter(let ch):
            view.setLetterLabel(isShifted ? ch.uppercased() : ch.lowercased())
        case .toggleLanguage:
            view.setLanguageActive(isEnglishMode)
        default:
            break
        }
    }

    private func restyleAllKeys() {
        for view in keyViews.values {
            styleKey(view, fontSize: appliedKeyFontSize)
        }
    }

    /// 键帽中心（KeyboardView 坐标系）；用于手臂动画终点与吉祥物注视。
    func keyCenterInKeyboard(_ keyId: String) -> CGPoint? {
        guard let point = keyCenterCache[keyId] else { return nil }
        return CGPoint(x: keyArea.frame.minX + point.x, y: keyArea.frame.minY + point.y)
    }

    /// 指定键帽中心（KeyboardView 坐标系）的只读查询，供诊断/测试使用。
    func keyCenterForDiagnostics(_ keyId: String) -> CGPoint? {
        keyCenterInKeyboard(keyId)
    }

    /// 诊断/冒烟测试钩子（供 Harness 使用）：模拟按下某个键，走与真实触摸相同的路径（状态机 + 手臂 + 键位动作）。
    /// 默认 0.35s 后自动抬手（模拟真实点击的按住时长）；传 `autoReleaseAfter: nil` 表示按住不放，
    /// 由 `simulateReleaseForDiagnostics` 手动抬手（用于演示按住/甩尾回收周期）。
    func simulatePressForDiagnostics(keyId: String, autoReleaseAfter: TimeInterval? = 0.35) {
        guard let view = keyViews[keyId] else { return }
        handlePressBegan(view.spec)
        onKeyAction?(view.spec)
        if let delay = autoReleaseAfter {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.handlePressEnded(view.spec)
            }
        }
    }

    /// 诊断/冒烟测试钩子（供 Harness 使用）：模拟抬手，吉祥物的手沿甩尾弧线从键上收回。
    func simulateReleaseForDiagnostics(keyId: String) {
        guard let view = keyViews[keyId] else { return }
        handlePressEnded(view.spec)
    }

    /// 诊断/冒烟测试钩子（供 Harness 使用）：模拟长按连发输出一次，与 `onRepeat` 同一路径
    /// （爪做一次按压回弹 + 键位动作），用于回归「长按退格删空组合串」。
    func simulateRepeatForDiagnostics(keyId: String) {
        guard let view = keyViews[keyId] else { return }
        if let hand = activeStrikes[keyId] {
            animator.pulsePaw(hand: hand)
        }
        onKeyAction?(view.spec)
    }

    /// 诊断/冒烟测试钩子（供 Harness 使用）：模拟在指定键帽上划输入次符号，走与真实上划相同的次键位回调。
    @discardableResult
    func simulateSwipeUpForDiagnostics(keyId: String) -> Bool {
        guard let view = keyViews[keyId] else { return false }
        return view.simulateSwipeUpForDiagnostics()
    }

    /// 诊断/截图钩子：直接展示指定键帽的上滑气泡或长按三格面板。
    @discardableResult
    func showKeyPopupForDiagnostics(keyId: String, panel: Bool) -> Bool {
        guard let view = keyViews[keyId] else { return false }
        view.showPopupForDiagnostics(mode: panel ? .panel : .bubble)
        return true
    }

    func dismissKeyPopupForDiagnostics(keyId: String) {
        keyViews[keyId]?.dismissPopupForDiagnostics()
    }

    // MARK: - 浮层与提示

    var isSheetShowing: Bool { sheetView?.isShowing ?? false }

    func showSheet(_ content: SheetContent, onSelect: ((String) -> Void)?, onClose: (() -> Void)? = nil) {
        guard let palette = palette else { return }
        let sheet: OverlaySheetView
        if let existing = sheetView {
            sheet = existing
        } else {
            sheet = OverlaySheetView(frame: bounds)
            sheet.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(sheet)
            sheetView = sheet
        }
        sheet.onSelect = { [weak self] rowId in
            self?.sheetView?.hide()
            onSelect?(rowId)
        }
        sheet.onClose = { [weak self] in
            self?.sheetView?.hide()
            onClose?()
        }
        sheet.frame = bounds
        sheet.show(content, palette: palette)
        sheet.frame = bounds
    }

    func hideSheet() {
        sheetView?.hide()
    }

    func showToast(_ text: String, duration: TimeInterval = 1.8) {
        guard let palette = palette, bounds.width > 0 else { return }
        toastTimer?.invalidate()
        toastLabel.text = text
        toastLabel.backgroundColor = palette.keyText.withAlphaComponent(0.9)
        toastLabel.textColor = palette.background
        toastLabel.isHidden = false
        toastLabel.alpha = 1
        setNeedsLayout()
        layoutIfNeeded()
        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
            self?.fadeToast()
        }
        RunLoop.main.add(timer, forMode: .common)
        toastTimer = timer
    }

    private func fadeToast() {
        toastTimer?.invalidate()
        toastTimer = nil
        UIView.animate(withDuration: 0.2, animations: {
            self.toastLabel.alpha = 0
        }, completion: { _ in
            if self.toastTimer == nil { self.toastLabel.isHidden = true }
        })
    }

    private func layoutToast() {
        guard !toastLabel.isHidden, let text = toastLabel.text, !text.isEmpty else { return }
        let maxWidth = max(40, bounds.width - 32)
        let fit = toastLabel.sizeThatFits(CGSize(width: maxWidth - 24, height: 80))
        let width = min(maxWidth, ceil(fit.width) + 24)
        let height = ceil(fit.height) + 12
        let top = toolbarView.frame.maxY + candidateBar.frame.height
        toastLabel.frame = CGRect(x: (bounds.width - width) / 2, y: top + 8, width: width, height: height)
    }
}
