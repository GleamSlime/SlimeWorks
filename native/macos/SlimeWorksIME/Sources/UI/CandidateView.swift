import AppKit

/// 候选窗一次刷新所需的全部展示数据。
struct CandidatePanelState {
    var preedit: String = ""
    var candidates: [String] = []
    /// 当前页在多页候选中的页码（0 起）。
    var pageIndex: Int = 0
    var pageCount: Int = 1
    /// 引擎降级/错误提示（例如「引擎不可用 · 内置词表」）；为空表示正常。
    var notice: String?
    var theme: ResolvedTheme
    var mascotEnabled: Bool = true
    var reduceMotion: Bool = false

    /// 当前页首候选始终高亮（符合 PRD「首候选为强调色胶囊高亮」）。
    var highlightedIndex: Int? { candidates.isEmpty ? nil : 0 }
}

/// 候选窗内的可点击区域。
enum CandidateHitTarget: Equatable {
    case candidate(Int)
    case previousPage
    case nextPage
}

/// 候选窗自绘视图：圆角候选栏、preedit、横向候选、首候选强调色胶囊、翻页箭头、静态吉祥物挂件。
/// 所有颜色、圆角、阴影与字号均取自 `ResolvedTheme`（主题 JSON 单点定义）。
final class CandidateCanvasView: NSView {
    /// 单个候选胶囊的布局信息。
    private struct Capsule {
        let index: Int
        let rect: NSRect
        let numberRect: NSRect
        let textRect: NSRect
        let text: String
        let isFirst: Bool
        let textFont: NSFont
        let numberFont: NSFont
    }

    /// 整窗布局结果。
    private struct Layout {
        var width: CGFloat = 0
        var avatarRect: NSRect?
        var noticeRect: NSRect?
        var notice: String?
        var preeditRect: NSRect?
        var preedit: String = ""
        var separatorX: CGFloat?
        var capsules: [Capsule] = []
        var prevRect: NSRect?
        var pageRect: NSRect?
        var pageLabel: String = ""
        var nextRect: NSRect?
        var hitRects: [(CandidateHitTarget, NSRect)] = []
    }

    /// 候选栏固定高度与间距（布局参数，不属于皮肤色板）。
    static let barHeight: CGFloat = 40
    static let maxWidth: CGFloat = 640
    private let hPad: CGFloat = 10
    private let capsuleHeight: CGFloat = 28
    private let capsulePadH: CGFloat = 9
    private let itemGap: CGFloat = 6
    private let avatarSize: CGFloat = 24
    private let preeditMaxWidth: CGFloat = 170
    private let arrowWidth: CGFloat = 22

    var state: CandidatePanelState? {
        didSet { needsDisplay = true }
    }
    var onHit: ((CandidateHitTarget) -> Void)?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - 布局

    private func measure(_ text: String, font: NSFont) -> CGSize {
        (text as NSString).size(withAttributes: [.font: font])
    }

    private func computeLayout(for state: CandidatePanelState, widthLimit: CGFloat) -> Layout {
        var layout = Layout()
        let midY = Self.barHeight / 2
        var x = hPad
        let theme = state.theme

        // 1. 吉祥物挂件位（P0 仅静态猫头像，可关闭；不画整把虚拟键盘）。
        if state.mascotEnabled {
            let rect = NSRect(x: x, y: midY - avatarSize / 2, width: avatarSize, height: avatarSize)
            layout.avatarRect = rect
            x += avatarSize + itemGap + 2
        }

        // 2. 引擎降级提示。
        if let notice = state.notice, !notice.isEmpty {
            let font = NSFont.systemFont(ofSize: max(11, theme.preeditFontSize - 1), weight: .medium)
            let size = measure(notice, font: font)
            layout.notice = notice
            layout.noticeRect = NSRect(x: x, y: midY - size.height / 2, width: size.width, height: size.height)
            x += size.width + 8
        }

        // 3. preedit（超长截断）。
        if !state.preedit.isEmpty {
            let font = NSFont.systemFont(ofSize: theme.preeditFontSize, weight: .regular)
            let size = measure(state.preedit, font: font)
            let w = min(size.width, preeditMaxWidth)
            layout.preedit = state.preedit
            layout.preeditRect = NSRect(x: x, y: midY - size.height / 2, width: w, height: size.height)
            x += w + 8
            layout.separatorX = x - 4
            x += 6
        }

        // 4. 横向候选。
        let candidateFont = NSFont.systemFont(ofSize: theme.candidateFontSize, weight: .regular)
        let firstFont = NSFont.systemFont(ofSize: theme.candidateFontSize, weight: .semibold)
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: max(10, theme.candidateFontSize - 4), weight: .medium)
        var capsules: [Capsule] = []
        for (i, text) in state.candidates.enumerated() {
            let isFirst = (state.highlightedIndex == i)
            let font = isFirst ? firstFont : candidateFont
            let textSize = measure(text, font: font)
            let number = "\(i + 1)"
            let numberSize = measure(number, font: numberFont)
            let capsuleW = capsulePadH + numberSize.width + 4 + textSize.width + capsulePadH
            let nextX = x + capsuleW
            // 超出宽度上限：保留已排下的候选，后续候选通过翻页查看（不改变页大小语义）。
            if nextX + hPad > widthLimit, !capsules.isEmpty {
                break
            }
            let rect = NSRect(x: x, y: midY - capsuleHeight / 2, width: capsuleW, height: capsuleHeight)
            let numberRect = NSRect(x: x + capsulePadH, y: midY - numberSize.height / 2,
                                    width: numberSize.width, height: numberSize.height)
            let textRect = NSRect(x: numberRect.maxX + 4, y: midY - textSize.height / 2,
                                  width: textSize.width, height: textSize.height)
            let capsule = Capsule(index: i, rect: rect, numberRect: numberRect, textRect: textRect,
                                  text: text, isFirst: isFirst, textFont: font, numberFont: numberFont)
            capsules.append(capsule)
            layout.hitRects.append((.candidate(i), rect.insetBy(dx: 0, dy: -3)))
            x = nextX + itemGap
        }
        layout.capsules = capsules

        // 5. 翻页控件（仅多页时显示）。
        if state.pageCount > 1 {
            x += 2
            if let _ = layout.separatorX { x += 0 }
            let prevRect = NSRect(x: x, y: midY - 11, width: arrowWidth, height: 22)
            layout.prevRect = prevRect
            if state.pageIndex > 0 { layout.hitRects.append((.previousPage, prevRect)) }
            x += arrowWidth
            let label = "\(state.pageIndex + 1)/\(state.pageCount)"
            let labelFont = NSFont.monospacedDigitSystemFont(ofSize: max(10, theme.preeditFontSize - 2), weight: .regular)
            let labelSize = measure(label, font: labelFont)
            layout.pageLabel = label
            layout.pageRect = NSRect(x: x, y: midY - labelSize.height / 2, width: labelSize.width, height: labelSize.height)
            x += labelSize.width + 4
            let nextRect = NSRect(x: x, y: midY - 11, width: arrowWidth, height: 22)
            layout.nextRect = nextRect
            if state.pageIndex < state.pageCount - 1 { layout.hitRects.append((.nextPage, nextRect)) }
            x += arrowWidth
        }

        layout.width = max(80, x + hPad)
        return layout
    }

    /// 计算给定状态下的最终宽度（自然宽度超过 `maxWidth` 时按上限收窄）。
    static func preferredWidth(for state: CandidatePanelState) -> CGFloat {
        let probe = CandidateCanvasView(frame: .zero)
        let natural = probe.computeLayout(for: state, widthLimit: .greatestFiniteMagnitude)
        if natural.width <= maxWidth { return natural.width }
        let clamped = probe.computeLayout(for: state, widthLimit: maxWidth)
        return min(maxWidth, max(clamped.width, 120))
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        guard let state = state, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let theme = state.theme
        let layout = computeLayout(for: state, widthLimit: bounds.width)

        // 背景圆角底板 + 主题边框。
        let bgPath = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                            cornerWidth: theme.cornerRadiusCandidate,
                            cornerHeight: theme.cornerRadiusCandidate, transform: nil)
        ctx.addPath(bgPath)
        ctx.setFillColor(theme.candidateBackground.cgColor)
        ctx.fillPath()
        ctx.addPath(bgPath)
        ctx.setStrokeColor(theme.border.cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()

        // 吉祥物静态头像。
        if let rect = layout.avatarRect {
            drawMascot(in: rect, theme: theme)
        }

        // 引擎降级提示。
        if let notice = layout.notice, let rect = layout.noticeRect {
            let font = NSFont.systemFont(ofSize: max(11, theme.preeditFontSize - 1), weight: .medium)
            (notice as NSString).draw(at: rect.origin, withAttributes: [.font: font, .foregroundColor: theme.accent])
        }

        // preedit（超长尾部截断）。
        if let rect = layout.preeditRect, !layout.preedit.isEmpty {
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingTail
            let font = NSFont.systemFont(ofSize: theme.preeditFontSize, weight: .regular)
            (layout.preedit as NSString).draw(in: rect, withAttributes: [
                .font: font, .foregroundColor: theme.textSecondary, .paragraphStyle: p,
            ])
        }

        // preedit 与候选之间的小圆点分隔。
        if let sx = layout.separatorX {
            let dot = NSBezierPath(ovalIn: NSRect(x: sx - 1.5, y: bounds.midY - 1.5, width: 3, height: 3))
            theme.border.setFill()
            dot.fill()
        }

        // 候选胶囊。
        for capsule in layout.capsules {
            if capsule.isFirst {
                let path = NSBezierPath(roundedRect: capsule.rect,
                                        xRadius: min(theme.cornerRadiusKey, capsule.rect.height / 2),
                                        yRadius: min(theme.cornerRadiusKey, capsule.rect.height / 2))
                theme.candidateSelectedBackground.setFill()
                path.fill()
                ("\(capsule.index + 1)" as NSString).draw(at: capsule.numberRect.origin, withAttributes: [
                    .font: capsule.numberFont,
                    .foregroundColor: theme.candidateSelectedText.withAlphaComponent(0.8),
                ])
                (capsule.text as NSString).draw(at: capsule.textRect.origin, withAttributes: [
                    .font: capsule.textFont, .foregroundColor: theme.candidateSelectedText,
                ])
            } else {
                ("\(capsule.index + 1)" as NSString).draw(at: capsule.numberRect.origin, withAttributes: [
                    .font: capsule.numberFont, .foregroundColor: theme.textSecondary,
                ])
                (capsule.text as NSString).draw(at: capsule.textRect.origin, withAttributes: [
                    .font: capsule.textFont, .foregroundColor: theme.keyText,
                ])
            }
        }

        // 翻页箭头与页码。
        if state.pageCount > 1 {
            let arrowFont = NSFont.systemFont(ofSize: 17, weight: .medium)
            let prevColor = state.pageIndex > 0 ? theme.textSecondary : theme.border.withAlphaComponent(0.5)
            let nextColor = state.pageIndex < state.pageCount - 1 ? theme.textSecondary : theme.border.withAlphaComponent(0.5)
            if let rect = layout.prevRect {
                drawCentered("‹", font: arrowFont, color: prevColor, in: rect)
            }
            if let rect = layout.pageRect {
                let labelFont = NSFont.monospacedDigitSystemFont(ofSize: max(10, theme.preeditFontSize - 2), weight: .regular)
                (layout.pageLabel as NSString).draw(at: rect.origin, withAttributes: [
                    .font: labelFont, .foregroundColor: theme.textSecondary,
                ])
            }
            if let rect = layout.nextRect {
                drawCentered("›", font: arrowFont, color: nextColor, in: rect)
            }
        }
    }

    private func drawCentered(_ text: String, font: NSFont, color: NSColor, in rect: NSRect) {
        let size = measure(text, font: font)
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        (text as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: color])
    }

    /// 静态猫头像挂件：脸底色取功能键色，耳朵/胡须取键文字色，鼻尖取强调色。
    private func drawMascot(in rect: NSRect, theme: ResolvedTheme) {
        let face = rect.insetBy(dx: 1, dy: 3)
        let earColor = theme.keyText
        // 两只三角耳。
        for isLeft in [true, false] {
            let path = NSBezierPath()
            let baseX = isLeft ? face.minX + 1 : face.maxX - 1
            let dir: CGFloat = isLeft ? 1 : -1
            path.move(to: NSPoint(x: baseX, y: face.minY + 4))
            path.line(to: NSPoint(x: baseX + 5 * dir, y: face.minY + 4))
            path.line(to: NSPoint(x: baseX + 2 * dir, y: face.minY - 2))
            path.close()
            earColor.setFill()
            path.fill()
        }
        let circle = NSBezierPath(ovalIn: face)
        theme.functionKeyBackground.setFill()
        circle.fill()
        // 眼睛。
        for isLeft in [true, false] {
            let ex = isLeft ? face.minX + face.width * 0.34 : face.maxX - face.width * 0.34
            let eye = NSBezierPath(ovalIn: NSRect(x: ex - 1.4, y: face.midY - 2.2, width: 2.8, height: 3.4))
            theme.keyText.setFill()
            eye.fill()
        }
        // 鼻尖（强调色）。
        let nose = NSBezierPath(ovalIn: NSRect(x: face.midX - 1.2, y: face.midY + 1.5, width: 2.4, height: 1.8))
        theme.accent.setFill()
        nose.fill()
    }

    // MARK: - 交互

    override func mouseDown(with event: NSEvent) {
        guard let state = state else { return }
        let point = convert(event.locationInWindow, from: nil)
        let natural = computeLayout(for: state, widthLimit: .greatestFiniteMagnitude)
        let layout = natural.width <= bounds.width
            ? natural
            : computeLayout(for: state, widthLimit: bounds.width)
        for (target, rect) in layout.hitRects where rect.contains(point) {
            onHit?(target)
            return
        }
    }
}
