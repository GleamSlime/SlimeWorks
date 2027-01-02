import AppKit

/// 浮动虚拟键盘的按键种类。
enum FloatingKeyKind: Equatable {
    case letter(Character)
    case shift
    case backspace
    case space
    case returnKey
}

/// 单个虚拟键位定义（纯值类型，便于无 UI 单测）。
struct FloatingKeySpec: Equatable {
    let id: String
    let label: String
    let secondaryLabel: String?
    let kind: FloatingKeyKind
    let widthFactor: CGFloat

    init(id: String, label: String, secondaryLabel: String? = nil, kind: FloatingKeyKind, widthFactor: CGFloat = 1) {
        self.id = id
        self.label = label
        self.secondaryLabel = secondaryLabel
        self.kind = kind
        self.widthFactor = widthFactor
    }
}

/// 浮动虚拟键盘的纯逻辑模型：QWERTY 四行布局、几何分配（decoder 用于绘制/命中测试/单元测试）。
enum FloatingKeyboardModel {
    static let defaultSize = CGSize(width: 390, height: 230)
    static let keySpacing: CGFloat = 6
    static let horizontalPadding: CGFloat = 6
    static let topPadding: CGFloat = 34
    static let bottomPadding: CGFloat = 8
    static let rowSpacing: CGFloat = 6

    static let topNumbers = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    static func rows(shifted: Bool) -> [[FloatingKeySpec]] {
        func letter(_ ch: Character, _ secondary: String) -> FloatingKeySpec {
            let upper = String(ch).uppercased()
            return FloatingKeySpec(
                id: "fk_letter_\(ch)",
                label: shifted ? upper : String(ch),
                secondaryLabel: secondary,
                kind: .letter(ch),
                widthFactor: 1
            )
        }
        let top = Array("qwertyuiop").enumerated().map { index, ch in letter(ch, topNumbers[index]) }
        let middle = Array("asdfghjkl").enumerated().map { index, ch in
            letter(ch, ["~", "!", "@", "#", "%", "\"", "&", "*", "?"][index])
        }
        var bottom: [FloatingKeySpec] = [
            FloatingKeySpec(id: "fk_shift", label: shifted ? "⇧" : "⇧", secondaryLabel: nil, kind: .shift, widthFactor: 1.3),
        ]
        let bottomLetters = Array("zxcvbnm")
        let bottomSecondary = ["(", ")", "-", "_", ":", ";", "'"]
        bottom += bottomLetters.enumerated().map { index, ch in letter(ch, bottomSecondary[index]) }
        bottom.append(FloatingKeySpec(id: "fk_backspace", label: "⌫", secondaryLabel: nil, kind: .backspace, widthFactor: 1.3))

        let lastRow: [FloatingKeySpec] = [
            FloatingKeySpec(id: "fk_shift_toggle", label: "⇧", secondaryLabel: nil, kind: .shift, widthFactor: 1.3),
            FloatingKeySpec(id: "fk_space", label: "空格", secondaryLabel: nil, kind: .space, widthFactor: 5.0),
            FloatingKeySpec(id: "fk_return", label: "换行", secondaryLabel: nil, kind: .returnKey, widthFactor: 1.6),
        ]
        // 4 行：字母三行（第 3 行含 Shift/退格）+ 底行（Shift/空格/换行）。
        return [top, middle, bottom, lastRow]
    }

    struct KeyFrame: Equatable {
        let spec: FloatingKeySpec
        let frame: CGRect
    }

    /// 计算各键在给定尺寸内的 frame（Flipped 坐标系：原点左上）。
    static func layout(in size: CGSize, shifted: Bool = false) -> [KeyFrame] {
        let rowSpecs = rows(shifted: shifted)
        let count = rowSpecs.count
        guard count > 0, size.width > 0, size.height > 0 else { return [] }
        let usableHeight = size.height - topPadding - bottomPadding - CGFloat(count - 1) * rowSpacing
        let rowHeight = max(18, floor(usableHeight / CGFloat(count)))
        var result: [KeyFrame] = []
        for (rowIndex, row) in rowSpecs.enumerated() {
            let totalFactor = row.reduce(CGFloat(0)) { $0 + $1.widthFactor }
            let spacing = keySpacing * CGFloat(row.count - 1)
            let usableWidth = size.width - 2 * horizontalPadding - spacing
            let unit = totalFactor > 0 ? max(0, usableWidth / totalFactor) : 0
            var x = horizontalPadding
            let y = topPadding + CGFloat(rowIndex) * (rowHeight + rowSpacing)
            for spec in row {
                let width = unit * spec.widthFactor
                let frame = CGRect(x: x, y: y, width: width, height: rowHeight).integral
                result.append(KeyFrame(spec: spec, frame: frame))
                x += width + keySpacing
            }
        }
        return result
    }

    /// 命中测试：返回点击位置对应的键位。
    static func hitTest(point: CGPoint, in size: CGSize, shifted: Bool = false) -> FloatingKeySpec? {
        layout(in: size, shifted: shifted).first { $0.frame.contains(point) }?.spec
    }

    /// 物理按键 → 虚拟键位 ID（用于把键盘输入映射到虚拟键位并触发猫爪按压动效）。
    static func keyID(forCharacter character: String) -> String? {
        let lower = character.lowercased()
        guard lower.count == 1, let ch = lower.first, ch.isASCII, ch.isLetter else { return nil }
        return "fk_letter_\(ch)"
    }

    /// 将要上屏的文本（字母键按 Shift 状态返回大小写，其它键返回空字符串由动作处理）。
    static func outputText(for spec: FloatingKeySpec, shifted: Bool) -> String? {
        switch spec.kind {
        case .letter(let ch): return shifted ? String(ch).uppercased() : String(ch)
        case .space: return " "
        case .returnKey: return "\n"
        case .shift, .backspace: return nil
        }
    }
}

/// 浮动虚拟键盘视图：黑猫 + 猫爪伸长按压动效 + QWERTY 键帽（主题色取自 ResolvedTheme）。
final class FloatingKeyboardView: NSView {
    var theme: ResolvedTheme = .systemFallback(isDark: false) {
        didSet { needsDisplay = true }
    }
    var shifted = false {
        didSet { needsDisplay = true }
    }
    /// 点击/物理按键触发上屏时回调（字母/空格/换行文本）。
    var onInsert: ((String) -> Void)?
    var onBackspace: (() -> Void)?

    private(set) var activeKeyID: String?
    private(set) var pawTarget: CGPoint = .zero
    private var pawStartTime: TimeInterval = 0
    private var animationTimer: Timer?
    private var flashKeyID: String?
    private var flashUntil: TimeInterval = 0

    /// 猫在右上角（参考视频：黑猫位于候选栏/键位上方右侧，一只手臂垂下，另一只手臂伸向按键）。
    private var catRect: CGRect {
        let side: CGFloat = 46
        return CGRect(x: bounds.width - side - 26, y: 2, width: side, height: side)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = bounds
        // 面板背景
        let bgPath = CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.addPath(bgPath)
        ctx.setFillColor(theme.background.withAlphaComponent(0.97).cgColor)
        ctx.fillPath()
        ctx.addPath(bgPath)
        ctx.setStrokeColor(theme.border.cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()

        drawCat(in: ctx)
        drawKeys(in: ctx)
    }

    private func drawKeys(in ctx: CGContext) {
        let now = CACurrentMediaTime()
        for item in FloatingKeyboardModel.layout(in: bounds.size, shifted: shifted) {
            let spec = item.spec
            let rect = item.frame
            let isActive = spec.id == activeKeyID || (spec.id == flashKeyID && now < flashUntil)
            let isFn = {
                switch spec.kind {
                case .letter: return false
                case .shift, .backspace, .space, .returnKey: return true
                }
            }()
            let fill: NSColor
            if spec.kind == .returnKey {
                fill = theme.accent
            } else if isActive {
                fill = theme.keyPressed
            } else {
                fill = isFn ? theme.functionKeyBackground : theme.keyBackground
            }
            let path = CGPath(roundedRect: rect, cornerWidth: theme.cornerRadiusKey, cornerHeight: theme.cornerRadiusKey, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            if isActive && spec.kind != .returnKey {
                ctx.addPath(path)
                ctx.setStrokeColor(theme.accent.withAlphaComponent(0.65).cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokePath()
            }
            let fg = spec.kind == .returnKey ? theme.candidateSelectedText : theme.keyText
            let mainFontSize: CGFloat = {
                switch spec.kind {
                case .letter: return 19
                default: return 13
                }
            }()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: mainFontSize, weight: .regular),
                .foregroundColor: fg,
            ]
            let text = spec.label as NSString
            let size = text.size(withAttributes: attrs)
            let mainY = spec.secondaryLabel == nil ? rect.midY - size.height / 2 : rect.midY - size.height / 2 + 4
            text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: mainY), withAttributes: attrs)
            if let secondary = spec.secondaryLabel {
                let sAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
                    .foregroundColor: theme.textSecondary,
                ]
                let sSize = (secondary as NSString).size(withAttributes: sAttrs)
                (secondary as NSString).draw(at: CGPoint(x: rect.midX - sSize.width / 2, y: rect.minY + 2), withAttributes: sAttrs)
            }
        }
    }

    private func drawCat(in ctx: CGContext) {
        let rect = catRect
        let black = NSColor(calibratedRed: 0.043, green: 0.043, blue: 0.051, alpha: 1)
        ctx.saveGState()

        // 两只手臂：右臂垂下搭在候选/键区上沿；左臂在未按压时静置斜伸。
        let shoulderRight = CGPoint(x: rect.minX + rect.width * 0.74, y: rect.minY + rect.height * 0.9)
        let shoulderLeft = CGPoint(x: rect.minX + rect.width * 0.26, y: rect.minY + rect.height * 0.9)
        ctx.setStrokeColor(black.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(6)

        // 左臂（静置/或伸向按键）
        let pawProgress = currentPawProgress()
        if activeKeyID != nil && pawProgress < 1.0 {
            let start = shoulderLeft
            let end = pawTarget
            let current = CGPoint(x: start.x + (end.x - start.x) * pawProgress, y: start.y + (end.y - start.y) * pawProgress)
            let control = CGPoint(x: start.x - 4, y: start.y + (end.y - start.y) * 0.35)
            ctx.move(to: start)
            ctx.addQuadCurve(to: current, control: control)
            ctx.strokePath()
            // 末端黑色小爪
            ctx.setFillColor(black.cgColor)
            ctx.fillEllipse(in: CGRect(x: current.x - 5, y: current.y - 5, width: 10, height: 10))
        } else {
            ctx.move(to: shoulderLeft)
            ctx.addQuadCurve(
                to: CGPoint(x: rect.minX - 56, y: rect.maxY + 84),
                control: CGPoint(x: rect.minX - 12, y: rect.maxY + 12)
            )
            ctx.strokePath()
        }
        // 右臂：始终垂下搭在候选栏/键区上沿
        ctx.move(to: shoulderRight)
        ctx.addQuadCurve(
            to: CGPoint(x: rect.maxX - 2, y: rect.maxY + 30),
            control: CGPoint(x: rect.maxX + 1, y: rect.maxY + 12)
        )
        ctx.strokePath()

        // 身体与头
        ctx.setFillColor(black.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: rect.minX + rect.width * 0.26, y: rect.minY + rect.height * 0.58,
                                               width: rect.width * 0.48, height: rect.height * 0.42),
                           cornerWidth: rect.width * 0.16, cornerHeight: rect.width * 0.16, transform: nil))
        ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: CGRect(x: rect.minX + rect.width * 0.03, y: rect.minY + rect.height * 0.10,
                                               width: rect.width * 0.94, height: rect.height * 0.60),
                           cornerWidth: rect.width * 0.30, cornerHeight: rect.width * 0.30, transform: nil))
        ctx.fillPath()
        // 两只尖圆耳
        ctx.setStrokeColor(black.cgColor)
        ctx.setLineWidth(3)
        for sign: CGFloat in [-1, 1] {
            let baseX = rect.midX + sign * rect.width * 0.28
            let apex = CGPoint(x: rect.midX + sign * rect.width * 0.40, y: rect.minY - 1)
            ctx.move(to: CGPoint(x: baseX - sign * rect.width * 0.16, y: rect.minY + rect.height * 0.20))
            ctx.addLine(to: apex)
            ctx.addLine(to: CGPoint(x: baseX + sign * rect.width * 0.14, y: rect.minY + rect.height * 0.18))
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
        }
        // 白圆眼 + 黑瞳
        ctx.setFillColor(NSColor.white.cgColor)
        let eyeW = rect.width * 0.24, eyeH = rect.height * 0.27
        let leftEye = CGRect(x: rect.minX + rect.width * 0.20, y: rect.minY + rect.height * 0.29, width: eyeW, height: eyeH)
        let rightEye = CGRect(x: rect.minX + rect.width * 0.56, y: rect.minY + rect.height * 0.29, width: eyeW, height: eyeH)
        ctx.fillEllipse(in: leftEye)
        ctx.fillEllipse(in: rightEye)
        ctx.setFillColor(NSColor.black.cgColor)
        let pupil = eyeW * 0.5
        for eye in [leftEye, rightEye] {
            ctx.fillEllipse(in: CGRect(x: eye.midX - pupil / 2 + 1.5, y: eye.midY - pupil / 2 + 1, width: pupil, height: pupil))
        }
        // 胡须
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(0.8)
        for (index, dy) in [-2.0, 1.0, 4.0].enumerated() {
            let y = rect.minY + rect.height * 0.50 + CGFloat(dy)
            let spread = CGFloat(index) * 1.2
            ctx.move(to: CGPoint(x: rect.minX + rect.width * 0.24, y: y))
            ctx.addLine(to: CGPoint(x: rect.minX - 5, y: y - spread))
            ctx.move(to: CGPoint(x: rect.maxX - rect.width * 0.24, y: y))
            ctx.addLine(to: CGPoint(x: rect.maxX + 5, y: y - spread))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func currentPawProgress() -> CGFloat {
        guard activeKeyID != nil else { return 0 }
        let elapsed = CACurrentMediaTime() - pawStartTime
        let duration: TimeInterval = 0.28
        if elapsed >= duration { return 1.0 }
        let t = max(0, min(1, elapsed / duration))
        // easeOutCubic
        return 1 - pow(1 - t, 3)
    }

    // MARK: - 交互

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let spec = FloatingKeyboardModel.hitTest(point: point, in: bounds.size, shifted: shifted) else { return }
        trigger(spec: spec, animatePaw: true)
    }

    /// 触发某个虚拟键：更新高亮与猫爪动画，并执行对应语义。
    func trigger(spec: FloatingKeySpec, animatePaw: Bool) {
        switch spec.kind {
        case .shift:
            shifted.toggle()
            flash(keyID: spec.id)
            return
        case .backspace:
            flash(keyID: spec.id)
            startPawAnimation(to: keyCenter(spec.id))
            onBackspace?()
            return
        case .letter, .space, .returnKey:
            flash(keyID: spec.id)
            startPawAnimation(to: keyCenter(spec.id))
            if let output = FloatingKeyboardModel.outputText(for: spec, shifted: shifted) {
                onInsert?(output)
            }
        }
    }

    /// 物理按键映射：按下字符对应的虚拟键位并触发猫爪动效。
    @discardableResult
    func flashPhysicalCharacter(_ character: String) -> Bool {
        guard let keyID = FloatingKeyboardModel.keyID(forCharacter: character),
              let frame = FloatingKeyboardModel.layout(in: bounds.size, shifted: shifted).first(where: { $0.spec.id == keyID }) else {
            return false
        }
        flashKeyID = keyID
        flashUntil = CACurrentMediaTime() + 0.18
        activeKeyID = keyID
        pawTarget = CGPoint(x: frame.frame.midX, y: frame.frame.midY)
        pawStartTime = CACurrentMediaTime()
        startTimer()
        needsDisplay = true
        return true
    }

    private func flash(keyID: String) {
        flashKeyID = keyID
        flashUntil = CACurrentMediaTime() + 0.18
        needsDisplay = true
    }

    private func startPawAnimation(to target: CGPoint) {
        activeKeyID = flashKeyID
        pawTarget = target
        pawStartTime = CACurrentMediaTime()
        startTimer()
    }

    private func keyCenter(_ keyID: String) -> CGPoint {
        guard let frame = FloatingKeyboardModel.layout(in: bounds.size, shifted: shifted).first(where: { $0.spec.id == keyID }) else {
            return CGPoint(x: bounds.midX, y: bounds.midY)
        }
        return CGPoint(x: frame.frame.midX, y: frame.frame.midY)
    }

    private func startTimer() {
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let elapsed = CACurrentMediaTime() - self.pawStartTime
            self.needsDisplay = true
            if elapsed > 0.36 {
                self.activeKeyID = nil
                self.animationTimer?.invalidate()
                self.animationTimer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    deinit {
        animationTimer?.invalidate()
    }

    /// 离屏渲染预览 PNG（用于无头验证外观）：`--render-floating-preview <path>`。
    @discardableResult
    func renderPreview(to path: String, highlightKeyID: String? = nil) -> Bool {
        frame = NSRect(origin: .zero, size: FloatingKeyboardModel.defaultSize)
        if let highlightKeyID = highlightKeyID {
            flashKeyID = highlightKeyID
            flashUntil = CACurrentMediaTime() + 60
            activeKeyID = highlightKeyID
            if let item = FloatingKeyboardModel.layout(in: bounds.size).first(where: { $0.spec.id == highlightKeyID }) {
                pawTarget = CGPoint(x: item.frame.midX, y: item.frame.midY)
            }
            pawStartTime = CACurrentMediaTime() - 0.29
        }
        layoutSubtreeIfNeeded()
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return false }
        cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}

/// 浮动虚拟键盘面板：无边框非激活 NSPanel，浮于所有 App 之上，不抢焦点。
final class FloatingKeyboardPanelController {
    private let panel: NSPanel
    private let view: FloatingKeyboardView
    private(set) var isVisible = false
    private var theme: ResolvedTheme = .systemFallback(isDark: false)
    private var globalMonitor: Any?
    private var localMonitor: Any?

    /// 上屏回调：文本插入（AppDelegate 以 CGEvent 注入当前焦点应用）。
    var onInsert: ((String) -> Void)?
    var onBackspace: (() -> Void)?

    init() {
        view = FloatingKeyboardView(frame: NSRect(origin: .zero, size: FloatingKeyboardModel.defaultSize))
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: FloatingKeyboardModel.defaultSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = view
        view.onInsert = { [weak self] text in self?.onInsert?(text) }
        view.onBackspace = { [weak self] in self?.onBackspace?() }
    }

    func apply(theme: ResolvedTheme) {
        self.theme = theme
        view.theme = theme
    }

    func show() {
        if !isVisible {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let size = FloatingKeyboardModel.defaultSize
            let origin = CGPoint(x: screen.midX - size.width / 2, y: screen.minY + 40)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
            panel.orderFrontRegardless()
            isVisible = true
            installMonitors()
        }
    }

    func hide() {
        guard isVisible else { return }
        panel.orderOut(nil)
        isVisible = false
        removeMonitors()
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    /// 物理按键映射：把键盘输入映射到虚拟键位并触发猫爪伸长按压动效。
    func handlePhysicalKey(character: String) {
        guard isVisible else { return }
        view.flashPhysicalCharacter(character)
    }

    private func installMonitors() {
        removeMonitors()
        // 本地监听（面板所在 App 内）与全局监听（其它 App 输入时）都需要辅助功能/输入监控权限，失败时静默降级。
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if let chars = event.charactersIgnoringModifiers?.lowercased(), chars.count == 1 {
                self?.view.flashPhysicalCharacter(chars)
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if let chars = event.charactersIgnoringModifiers?.lowercased(), chars.count == 1 {
                DispatchQueue.main.async { self?.view.flashPhysicalCharacter(chars) }
            }
        }
    }

    private func removeMonitors() {
        if let localMonitor = localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor = globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
    }

    /// 无头渲染预览（用于验收/CI 截图）。
    func renderPreview(to path: String, highlightKeyID: String? = nil) -> Bool {
        view.theme = theme
        return view.renderPreview(to: path, highlightKeyID: highlightKeyID)
    }
}
