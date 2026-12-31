import AppKit

/// 候选窗面板：无边框、非激活、可浮于全屏应用之上的 NSPanel。
/// 不抢占键盘焦点（`canBecomeKey = false`），点击候选不会让当前 App 失去焦点。
final class CandidatePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: CandidateCanvasView.barHeight),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // 阴影颜色由主题 token 控制，通过内容层 layer 绘制
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = true
    }
}

/// 候选窗控制器：维护 NSPanel 生命周期、主题样式与跟随光标的屏幕定位（含边缘翻转）。
final class CandidatePanelController {
    private let panel: CandidatePanel
    private let container: NSView
    private let canvas: CandidateCanvasView
    private(set) var isVisible = false
    private var appliedThemeID: String?

    /// 点击候选/翻页箭头时回调（由输入控制器处理选词与翻页）。
    var onHit: ((CandidateHitTarget) -> Void)?

    init() {
        panel = CandidatePanel()
        container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: CandidateCanvasView.barHeight))
        canvas = CandidateCanvasView(frame: container.bounds)
        container.wantsLayer = true
        container.autoresizingMask = [.width, .height]
        canvas.autoresizingMask = [.width, .height]
        container.addSubview(canvas)
        panel.contentView = container
        canvas.onHit = { [weak self] target in
            self?.onHit?(target)
        }
    }

    /// 更新并显示候选窗；无 preedit、无候选且无提示时自动隐藏。
    func update(state: CandidatePanelState, cursorRect: NSRect?) {
        let hasContent = !state.preedit.isEmpty || !state.candidates.isEmpty || state.notice != nil
        guard hasContent else { hide(); return }

        apply(theme: state.theme)
        canvas.state = state

        let width = CandidateCanvasView.preferredWidth(for: state)
        let size = NSSize(width: width, height: CandidateCanvasView.barHeight)
        let origin = Self.origin(for: size, cursorRect: cursorRect)
        let frame = NSRect(origin: origin, size: size)
        panel.setFrame(frame, display: true)
        canvas.frame = NSRect(origin: .zero, size: size)

        if !isVisible {
            panel.orderFrontRegardless()
            isVisible = true
        } else {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        guard isVisible else { return }
        panel.orderOut(nil)
        isVisible = false
    }

    /// 刷新主题（系统外观切换时由输入控制器调用）。
    func refreshTheme(_ theme: ResolvedTheme, state: CandidatePanelState?, cursorRect: NSRect?) {
        appliedThemeID = nil
        apply(theme: theme)
        if let state = state {
            var updated = state
            updated.theme = theme
            update(state: updated, cursorRect: cursorRect)
        }
    }

    private func apply(theme: ResolvedTheme) {
        guard let layer = container.layer else { return }
        let key = "\(theme.id)-\(theme.isDark)"
        guard appliedThemeID != key else { return }
        appliedThemeID = key
        layer.backgroundColor = theme.candidateBackground.cgColor
        layer.cornerRadius = theme.cornerRadiusCandidate
        layer.borderWidth = 0.5
        layer.borderColor = theme.border.cgColor
        layer.masksToBounds = false
        layer.shadowColor = theme.shadow.cgColor
        layer.shadowOpacity = 1.0
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: -3)
    }

    /// 计算候选窗在屏幕坐标系中的原点：默认贴在光标行下方，靠底自动翻转到上方，靠右/左自动收拢。
    static func origin(for size: NSSize, cursorRect: NSRect?, screens: [NSScreen]? = nil) -> NSPoint {
        let gap: CGFloat = 6
        let availableScreens = screens ?? NSScreen.screens
        var anchor = cursorRect ?? .zero
        if anchor.width <= 0 && anchor.height <= 0 {
            // 无法从客户端取得光标矩形时退回鼠标位置。
            let mouse = NSEvent.mouseLocation
            anchor = NSRect(x: mouse.x, y: mouse.y - 18, width: 1, height: 18)
        }
        let anchorCenter = NSPoint(x: anchor.midX, y: anchor.midY)
        let screen = availableScreens.first(where: { $0.frame.contains(anchorCenter) })
            ?? availableScreens.first(where: { $0.frame.intersects(anchor) })
            ?? NSScreen.main
        if let target = screen {
            return clampedOrigin(size: size, cursor: anchor, visibleFrame: target.visibleFrame)
        }
        return NSPoint(x: anchor.minX, y: anchor.minY - gap - size.height)
    }

    /// 纯计算的光标定位：默认贴在光标行下方，底部空间不足翻转到上方，左右贴边时向内收拢。
    static func clampedOrigin(size: NSSize, cursor anchor: NSRect, visibleFrame vf: NSRect) -> NSPoint {
        let gap: CGFloat = 6
        let edge: CGFloat = 8

        var x = anchor.minX
        if x + size.width > vf.maxX - edge { x = vf.maxX - edge - size.width }
        if x < vf.minX + edge { x = vf.minX + edge }

        // 默认位于光标行下方（AppKit 屏幕坐标 y 向上，下方即更小的 y）。
        var y = anchor.minY - gap - size.height
        if y < vf.minY + edge {
            // 底部空间不足：翻转到光标行上方。
            y = anchor.maxY + gap
        }
        if y + size.height > vf.maxY - edge { y = vf.maxY - edge - size.height }
        if y < vf.minY + edge { y = vf.minY + edge }
        return NSPoint(x: x.rounded(), y: y.rounded())
    }
}
