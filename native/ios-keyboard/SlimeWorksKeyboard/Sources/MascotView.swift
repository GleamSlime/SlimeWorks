import QuartzCore
import UIKit

/// 吉祥物事件输入（由 KeyboardView 在按键/发送/清空时调用）。
enum MascotInput {
    case keyPress(target: CGPoint?, nowMs: Int)
    case backspace(target: CGPoint?, nowMs: Int)
    case submit(nowMs: Int)
    case clear
}

/// 吉祥物左右手（从猫肩伸出的黑色粗圆头手臂）。
enum MascotHand {
    case left
    case right
}

/// 黑猫吉祥物视图：像素级参考 cat-keyboard（MaobaoCat）iOS 版 `CatOverlayView`/`CatVectorDrawer` 的
/// 「钟形斗篷剪影坐姿猫」——纯黑本体 + 尖耳 + 白椭圆眼黑瞳（±6° 微转）+ 左右各三根浅灰胡须。
///
/// 姿态（与参考一致）：
/// - 静止（无输入）：**没有手臂**，身体底部露出两只「小豆脚」（bean feet）；
/// - 输入中：进入 activeHang 姿态，两只短臂从猫肩垂下（postureBlend 渐入渐出），
///   同时 `MascotAnimator` 从肩锚点伸出单只手臂拍向被按的键；
/// - 约 0.9s 无输入后回落 idleSit，手臂消失、豆脚重新出现。
///
/// 表情：待机轻眨眼与扫视；输入时头部随按键方向微倾、头侧出现蓝色汗滴（最多 2 滴）；
/// 长时间连续输入后眼睛变为半闭「斜眼」平板眼；发送/选词时眯眼。
/// 纯 Core Animation 矢量自绘（无位图资源）；`reduceMotion` 或内存告警后降级为静态图标。
final class MascotView: UIView {
    private var machine = MascotStateMachine()
    private let faceContainer = CALayer()
    private let bodyLayer = CAShapeLayer()
    private let whiskerLayer = CAShapeLayer()
    private let beanFeetLayer = CAShapeLayer()
    private let hangArmLayer = CAShapeLayer()
    private let leftEye = CAShapeLayer()
    private let rightEye = CAShapeLayer()
    private let leftPupil = CAShapeLayer()
    private let rightPupil = CAShapeLayer()
    private let leftGlint = CAShapeLayer()
    private let rightGlint = CAShapeLayer()
    private let sweatLayer = CAShapeLayer()
    private let sweatLayer2 = CAShapeLayer()

    private var timer: Timer?
    private var idlePhase: CGFloat = 0
    private var tiltCurrent: CGFloat = 0
    private var palette: KeyboardPalette?
    private var isDarkTheme = false
    private var reduceMotion = false
    private var isStaticMode = false
    private var catRect: CGRect = .zero
    private var eyeSize: CGSize = .zero
    private var pupilSizeW: CGFloat = 0
    private var pupilSizeH: CGFloat = 0

    /// 姿态混合：0 = idleSit（无手臂、豆脚完整）；1 = activeHang（短臂完全垂下、豆脚收起）。
    private var postureBlend: CGFloat = 0

    /// 正在拍键的手集合：该侧的垂臂隐藏（那只手已伸出拍键，避免出现「三只手」）。
    /// 左右手可同时各伸一只（双指同时按住左右两个键），互不覆盖。
    private var strikingHands: Set<MascotHand> = []
    /// 每只手抬手后延迟恢复垂臂的时刻（回收动画结束后才让该侧垂臂重现）。
    private var strikeRestoreAtMs: [MascotHand: Int] = [:]
    /// 是否有任意一只手仍按在键上（beginStrike → endStrike 之间）。按住期间：
    /// ① 状态机保活（不回待机、不消失垂臂/豆脚抖动）；② 清空通知不清手臂（等抬手再收）。
    private var isHoldActive: Bool { !strikingHands.isEmpty }

    /// 参考配色（cat-keyboard `CatSkin.black`）：本体 #141518 / 深色模式描边 #3D424F / 胡须 #B5B9C2。
    private let furBlack = UIColor(hex: "#141518") ?? UIColor.black
    private let darkOutline = UIColor(hex: "#3D424F") ?? UIColor.darkGray
    private let eyeWhite = UIColor(hex: "#FFFFFF") ?? UIColor.white
    private let pupilColor = UIColor(hex: "#141518") ?? UIColor.black
    private let whiskerColor = UIColor(hex: "#B5B9C2") ?? UIColor.lightGray
    private let sweatColor = UIColor(hex: "#5AC8FA") ?? UIColor.systemTeal

    /// 系统时间注入点；测试可替换（当前仅用于时间戳）。
    var nowProvider: () -> Int = { PinyinEngine.nowMs() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = false
        layer.masksToBounds = false

        faceContainer.actions = Self.staticActions()
        layer.addSublayer(faceContainer)
        // z 序与参考一致：爪/豆脚在最底，本体压住臂根，其上为胡须与五官。
        let sublayers: [CALayer] = [
            hangArmLayer, beanFeetLayer, bodyLayer, whiskerLayer,
            leftEye, rightEye, leftPupil, rightPupil, leftGlint, rightGlint,
            sweatLayer, sweatLayer2,
        ]
        for sub in sublayers {
            sub.actions = Self.staticActions()
            faceContainer.addSublayer(sub)
        }
        sweatLayer.isHidden = true
        sweatLayer2.isHidden = true
        leftPupil.isHidden = true
        rightPupil.isHidden = true
        leftGlint.isHidden = true
        rightGlint.isHidden = true
        hangArmLayer.isHidden = true
        beanFeetLayer.isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    deinit {
        timer?.invalidate()
    }

    private static func staticActions() -> [String: any CAAction] {
        ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "opacity": NSNull(),
         "transform": NSNull(), "hidden": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull(),
         "sublayers": NSNull(), "contents": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull(),
         "anchorPoint": NSNull(), "lineWidth": NSNull()]
    }

    // MARK: - 外观配置

    func apply(palette: KeyboardPalette, isDark: Bool) {
        self.palette = palette
        self.isDarkTheme = isDark
        // 黑猫本体在浅色背景无描边（同色描边保持耳尖圆角）；深色背景加浅描边保证可辨（与参考 isDarkMode 一致）。
        let outline = isDark ? darkOutline : furBlack
        bodyLayer.fillColor = furBlack.cgColor
        bodyLayer.strokeColor = outline.cgColor
        bodyLayer.lineWidth = max(1.0, unit * 1.15)
        beanFeetLayer.fillColor = furBlack.cgColor
        beanFeetLayer.strokeColor = outline.cgColor
        beanFeetLayer.lineWidth = max(0.9, unit)
        hangArmLayer.strokeColor = outline.cgColor
        whiskerLayer.strokeColor = whiskerColor.cgColor
        whiskerLayer.fillColor = UIColor.clear.cgColor
        for eye in [leftEye, rightEye] { eye.fillColor = eyeWhite.cgColor }
        for pupil in [leftPupil, rightPupil] { pupil.fillColor = pupilColor.cgColor }
        for glint in [leftGlint, rightGlint] { glint.fillColor = UIColor.white.withAlphaComponent(0.95).cgColor }
        for drop in [sweatLayer, sweatLayer2] { drop.fillColor = sweatColor.cgColor }
        rebuildPaths()
        refreshVisuals()
    }

    // MARK: - 事件

    func handle(_ input: MascotInput) {
        switch input {
        case .keyPress(let target, let now):
            machine.handleKeyPress(target: target, nowMs: now)
        case .backspace(let target, let now):
            machine.handleBackspace(target: target, nowMs: now)
        case .submit(let now):
            machine.handleSubmit(nowMs: now)
        case .clear:
            // 手指还按在键上（如长按退格把组合串删空触发「清空」）：不打断按住的手臂与姿态，
            // 等抬手后由 endStrike / 正常超时收尾；否则清空会瞬间收臂并让闲置手冒出来。
            guard !isHoldActive else { break }
            machine.handleClear()
            // 清空/退场：拍键侧立即复位（垂臂恢复），由宿主同步 cancelAll 收回伸出臂。
            strikingHands.removeAll()
            strikeRestoreAtMs.removeAll()
            rebuildHangArms()
        }
        refreshVisuals()
    }

    /// 减弱动效 / 关闭动画：不跑定时器、无流汗与变形，眼睛静止平视；姿态回落 idleSit。
    func setReduceMotion(_ reduced: Bool) {
        reduceMotion = reduced
        if reduced {
            stopAnimations()
            machine.handleClear()
            removeSweatAnimation()
            tiltCurrent = 0
            postureBlend = 0
            strikingHands.removeAll()
            strikeRestoreAtMs.removeAll()
            rebuildPostureLayers()
        } else {
            startAnimations()
        }
        refreshVisuals()
    }

    /// 内存告警降级：停止定时器与所有动画，冻结为静态图标（无流汗、无注视跟随、无变形）。
    func degradeToStatic() {
        isStaticMode = true
        stopAnimations()
        machine.handleClear()
        removeSweatAnimation()
        tiltCurrent = 0
        postureBlend = 0
        strikingHands.removeAll()
        strikeRestoreAtMs.removeAll()
        rebuildPostureLayers()
        refreshVisuals()
    }

    var isStatic: Bool { isStaticMode }
    var isAnimating: Bool { timer != nil }

    func startAnimations() {
        guard !isStaticMode, !reduceMotion, timer == nil, window != nil else { return }
        let newTimer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.step()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    func stopAnimations() {
        timer?.invalidate()
        timer = nil
    }

    private func step() {
        let now = nowProvider()
        // 长按期间保活：按住多久都维持输入/退格态与视线目标，不回落待机。
        if isHoldActive { machine.keepAlive(nowMs: now) }
        let changed = machine.tick(nowMs: now)
        if machine.state == .idle { idlePhase += 0.07 }
        if !strikeRestoreAtMs.isEmpty {
            let due = strikeRestoreAtMs.filter { now >= $0.value }.map(\.key)
            if !due.isEmpty {
                for hand in due { strikeRestoreAtMs.removeValue(forKey: hand) }
                rebuildHangArms()
            }
        }
        updatePosture()
        updatePupils()
        applyCatTransform()
        if changed { refreshVisuals() }
    }

    // MARK: - 姿态（activeHang / idleSit）

    /// 参考实现：输入/退格/发送态 → activeHang（目标 1），否则 idleSit（目标 0）；
    /// 以 dt/140 的步长插值，模拟参考的 postureBlend 过渡。
    private func updatePosture() {
        let staticPose = isStaticMode || reduceMotion
        let active = !staticPose
            && (machine.state == .typing || machine.state == .backspace || machine.state == .submit)
        let target: CGFloat = active ? 1 : 0
        if abs(postureBlend - target) > 0.004 {
            postureBlend += (target - postureBlend) * 0.32
            if abs(postureBlend - target) <= 0.004 { postureBlend = target }
            rebuildPostureLayers()
        } else if postureBlend != target {
            postureBlend = target
            rebuildPostureLayers()
        }
    }

    /// 猫肩锚点：指定手（左/右）的手臂根部（参考肩位 cx ∓ 8.8u, cy + 11.5u），供 `MascotAnimator` 绘制拍键手臂。
    func shoulderAnchor(for hand: MascotHand, in view: UIView) -> CGPoint {
        guard catRect.width > 0 else {
            return convert(CGPoint(x: bounds.midX, y: bounds.maxY), to: view)
        }
        let dx: CGFloat = hand == .right ? 8.8 : -8.8
        return convert(CGPoint(x: refX(dx), y: refY(11.5)), to: view)
    }

    /// 兼容旧签名（默认右手）。
    func shoulderAnchor(in view: UIView) -> CGPoint {
        shoulderAnchor(for: .right, in: view)
    }

    /// 标记某侧手正在拍键：该侧垂臂随即隐藏（那只手已伸出），直到 `endStrike(hand:)` 或清空复位。
    /// 左右手各自独立——双指同时按住左右两个键时两只手都能伸出。
    func beginStrike(hand: MascotHand, nowMs: Int) {
        strikingHands.insert(hand)
        strikeRestoreAtMs.removeValue(forKey: hand)
        rebuildHangArms()
    }

    /// 指定手的手指抬起：该侧手臂收回；该侧垂臂延迟 ~240ms 恢复（等回收动画走完，避免三只手闪烁）。
    /// 与 `MascotAnimator.releaseArm(hand:)` 配对调用；另一只手仍按着时不受影响。
    func endStrike(hand: MascotHand) {
        guard strikingHands.remove(hand) != nil else { return }
        let now = nowProvider()
        strikeRestoreAtMs[hand] = now + 240
        // 抬手即视为最近一次输入，按住时长不缩短抬手后的停留窗口。
        machine.keepAlive(nowMs: now)
    }

    /// 强制复位拍键态（宿主停止动画/切换键盘时调用）：立即恢复垂臂，不留残留状态。
    func resetStrike() {
        strikingHands.removeAll()
        strikeRestoreAtMs.removeAll()
        rebuildHangArms()
    }

    // MARK: - 几何

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        // 参考 cat-keyboard iOS 版：猫坐在顶栏右侧舞台（宽度约 0.812×键盘宽），此处为右侧悬浮窗的 0.30 处。
        // 本体（含斗篷下摆）占 37.2×39.2 参考单位；小豆脚与垂臂可越过 catRect 底部（clipsToBounds 已关）。
        let width = max(30, min(38, bounds.width * 0.34))
        let height = width * 39.2 / 37.2
        let centerX = bounds.width * 0.30
        catRect = CGRect(x: centerX - width / 2, y: bounds.height * 0.40, width: width, height: height)
        faceContainer.frame = bounds
        let headCenter = CGPoint(x: catRect.midX, y: refY(-8.0))
        faceContainer.anchorPoint = CGPoint(x: headCenter.x / bounds.width, y: headCenter.y / bounds.height)
        faceContainer.position = headCenter
        faceContainer.bounds = bounds
        rebuildPaths()
        refreshVisuals()
    }

    /// 参考单位：本体宽 37.2 单位 → 1 unit。
    private var unit: CGFloat { catRect.width / 37.2 }

    /// 参考坐标系 x：本体水平中心 ±dx 单位。
    private func refX(_ dx: CGFloat) -> CGFloat { catRect.midX + dx * unit }

    /// 参考坐标系 y：本体顶部为 -23 单位（catRect.minY），cy=0 为参考猫身中心。
    private func refY(_ dy: CGFloat) -> CGFloat { catRect.minY + (dy + 23.0) * unit }

    private func rebuildPaths() {
        guard catRect.width > 0 else { return }
        rebuildBody()
        rebuildWhiskers()
        rebuildEyes()
        rebuildSweat()
        rebuildPostureLayers()
    }

    /// 本体：参考 `CatVectorDrawer.drawCatBodyAndFace` 的钟形斗篷剪影（逐贝塞尔移植，sitScale 随姿态收放）。
    private func rebuildBody() {
        let s = unit
        let cx = catRect.midX
        let cy = refY(0)
        let sit = 1.0 - postureBlend
        let bottomY = cy + (12.2 + 4.0 * sit) * s
        let flareX = cx + (15.2 + 2.4 * sit) * s

        func p(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: cx + dx * s, y: cy + dy * s) }

        let body = UIBezierPath()
        body.move(to: p(0, -12.8))
        body.addQuadCurve(to: p(11.6, -21.6), controlPoint: p(5.2, -13.2))
        body.addQuadCurve(to: p(14.0, -20.8), controlPoint: p(13.2, -23.0))
        body.addCurve(to: p(18.2, 2.8), controlPoint1: p(15.2, -14.0), controlPoint2: p(18.6, -5.5))
        body.addQuadCurve(to: p(14.6, 11.4), controlPoint: p(17.8, 8.8))
        body.addLine(to: CGPoint(x: flareX, y: bottomY))
        body.addLine(to: CGPoint(x: cx - (flareX - cx), y: bottomY))
        body.addLine(to: p(-14.6, 11.4))
        body.addQuadCurve(to: p(-18.2, 2.8), controlPoint: p(-17.8, 8.8))
        body.addCurve(to: p(-14.0, -20.8), controlPoint1: p(-18.6, -5.5), controlPoint2: p(-15.2, -14.0))
        body.addQuadCurve(to: p(-11.6, -21.6), controlPoint: p(-13.2, -23.0))
        body.addQuadCurve(to: p(0, -12.8), controlPoint: p(-5.2, -13.2))
        body.close()
        bodyLayer.frame = bounds
        bodyLayer.path = body.cgPath
        bodyLayer.fillColor = furBlack.cgColor
        bodyLayer.lineJoin = .round
        bodyLayer.lineCap = .round
        bodyLayer.lineWidth = max(1.0, s * 1.15)
        bodyLayer.strokeColor = (isDarkTheme ? darkOutline : furBlack).cgColor
    }

    /// 待机小豆脚：参考 `drawIdleBeanFeet`（脚踝短矩形 + 椭圆脚掌，随 sitScale 收放）。
    private func rebuildBeanFeet() {
        let s = unit
        let cx = catRect.midX
        let cy = refY(0)
        let sit = 1.0 - postureBlend
        guard sit > 0.05 else {
            beanFeetLayer.isHidden = true
            beanFeetLayer.path = nil
            return
        }
        let bottomY = cy + (12.2 + 4.0 * sit) * s
        let ankleW = 3.0 * sit * s
        let footRx = 4.0 * sit * s
        let footRy = 4.6 * sit * s
        let footCenterY = bottomY + 4.2 * sit * s

        let feet = UIBezierPath()
        for dx in [-8.6, 8.6] {
            let fx = cx + dx * s
            feet.append(UIBezierPath(rect: CGRect(
                x: fx - ankleW * 0.7,
                y: bottomY - 1.2 * s,
                width: ankleW * 1.4,
                height: footCenterY - (bottomY - 1.2 * s)
            )))
            feet.append(UIBezierPath(ovalIn: CGRect(
                x: fx - footRx,
                y: footCenterY - footRy,
                width: footRx * 2,
                height: footRy * 2
            )))
        }
        beanFeetLayer.isHidden = false
        beanFeetLayer.frame = bounds
        beanFeetLayer.path = feet.cgPath
        beanFeetLayer.fillColor = furBlack.cgColor
        beanFeetLayer.strokeColor = (isDarkTheme ? darkOutline : furBlack).cgColor
        beanFeetLayer.lineWidth = max(0.9, s)
        beanFeetLayer.lineJoin = .round
    }

    /// 输入态短臂：参考 `drawElasticPaw` rest 相位——肩位 ±8.8u / cy+11.5u，垂 26.5u，随 postureBlend 伸缩。
    /// 正在拍键的一侧不画（那只手已伸出拍键，避免三只手）。
    private func rebuildHangArms() {
        let s = unit
        let anchorY = refY(11.5)
        let hangLen = 26.5 * s * postureBlend
        guard postureBlend > 0.02, hangLen > 1 else {
            hangArmLayer.isHidden = true
            hangArmLayer.path = nil
            return
        }
        let arms = UIBezierPath()
        for (dx, dir) in [(-8.8, CGFloat(-1)), (8.8, CGFloat(1))] {
            let side: MascotHand = dx < 0 ? .left : .right
            // 该手正在拍键、或刚抬手还在回收动画窗口内 → 不画这一侧的垂臂。
            if strikingHands.contains(side) || strikeRestoreAtMs[side] != nil { continue }
            let anchorX = refX(dx)
            arms.move(to: CGPoint(x: anchorX, y: anchorY))
            arms.addQuadCurve(
                to: CGPoint(x: anchorX + dir * 0.6 * s, y: anchorY + hangLen),
                controlPoint: CGPoint(x: anchorX + dir * 1.8 * s, y: anchorY + hangLen * 0.52)
            )
        }
        guard !arms.isEmpty else {
            hangArmLayer.isHidden = true
            hangArmLayer.path = nil
            return
        }
        hangArmLayer.isHidden = false
        hangArmLayer.frame = bounds
        hangArmLayer.path = arms.cgPath
        hangArmLayer.fillColor = UIColor.clear.cgColor
        hangArmLayer.strokeColor = (isDarkTheme ? darkOutline : furBlack).cgColor
        hangArmLayer.lineWidth = 6.8 * s
        hangArmLayer.lineCap = .round
        hangArmLayer.lineJoin = .round
    }

    private func rebuildPostureLayers() {
        guard catRect.width > 0 else { return }
        rebuildBody()
        rebuildBeanFeet()
        rebuildHangArms()
    }

    /// 胡须：参考 `drawEyes` 后的 3 根/侧（浅灰 #B5B9C2，线宽 1.05 单位）。
    private func rebuildWhiskers() {
        let s = unit
        let cx = catRect.midX
        let cy = refY(0)
        let whiskers = UIBezierPath()
        let segments: [(x0: CGFloat, y0: CGFloat, x1: CGFloat, y1: CGFloat)] = [
            (-10.8, 6.8, -19.2, 7.2),
            (-10.8, 8.7, -19.8, 10.1),
            (-10.6, 10.5, -18.6, 13.0),
            (10.8, 6.8, 19.2, 7.2),
            (10.8, 8.7, 19.8, 10.1),
            (10.6, 10.5, 18.6, 13.0),
        ]
        for seg in segments {
            whiskers.move(to: CGPoint(x: cx + seg.x0 * s, y: cy + seg.y0 * s))
            whiskers.addLine(to: CGPoint(x: cx + seg.x1 * s, y: cy + seg.y1 * s))
        }
        whiskerLayer.frame = bounds
        whiskerLayer.path = whiskers.cgPath
        whiskerLayer.fillColor = UIColor.clear.cgColor
        whiskerLayer.lineWidth = max(0.8, s * 1.05)
        whiskerLayer.lineCap = .round
    }

    /// 眼睛：参考几何——眼白椭圆 5.15×5.65 单位 @ cx ∓ 6.8u / cy−1u，±6° 微转；瞳孔竖椭圆 2.05×3.45 单位。
    private func rebuildEyes() {
        let s = unit
        let cx = catRect.midX
        let eyeY = refY(-1.0)
        let eyeW = 10.3 * s
        let eyeH = 11.3 * s
        eyeSize = CGSize(width: eyeW, height: eyeH)
        pupilSizeW = 4.1 * s
        pupilSizeH = 6.9 * s
        for (eye, dx) in [(leftEye, CGFloat(-6.8)), (rightEye, CGFloat(6.8))] {
            let ex = cx + dx * s
            // 用 bounds/position 而非 frame：眼上残留 ±6° 旋转变换时 frame 未定义，会导致左右眼大小不一。
            eye.setAffineTransform(.identity)
            eye.bounds = CGRect(x: 0, y: 0, width: eyeW, height: eyeH)
            eye.position = CGPoint(x: ex, y: eyeY)
            eye.path = UIBezierPath(ovalIn: CGRect(origin: .zero, size: eye.bounds.size)).cgPath
            eye.fillColor = eyeWhite.cgColor
        }
        for pupil in [leftPupil, rightPupil] {
            pupil.bounds = CGRect(x: 0, y: 0, width: pupilSizeW, height: pupilSizeH)
            pupil.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: pupilSizeW, height: pupilSizeH)).cgPath
            pupil.fillColor = pupilColor.cgColor
        }
        let glintSize = pupilSizeW * 0.45
        for glint in [leftGlint, rightGlint] {
            glint.bounds = CGRect(x: 0, y: 0, width: glintSize, height: glintSize)
            glint.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: glintSize, height: glintSize)).cgPath
            glint.fillColor = UIColor.white.withAlphaComponent(0.95).cgColor
        }
    }

    private func rebuildSweat() {
        let s = unit
        buildSweatDrop(sweatLayer, origin: CGPoint(x: refX(16.5), y: refY(-11.5)), size: 4.6 * s)
        buildSweatDrop(sweatLayer2, origin: CGPoint(x: refX(21.5), y: refY(-4.0)), size: 4.0 * s)
    }

    private func buildSweatDrop(_ layer: CAShapeLayer, origin: CGPoint, size: CGFloat) {
        // 💧 形：下方圆 + 上方尖角
        let path = UIBezierPath()
        let circleRect = CGRect(x: origin.x - size * 0.5, y: origin.y + size * 0.35, width: size, height: size)
        path.append(UIBezierPath(ovalIn: circleRect))
        let tip = UIBezierPath()
        tip.move(to: CGPoint(x: origin.x, y: origin.y - size * 0.15))
        tip.addLine(to: CGPoint(x: origin.x - size * 0.42, y: origin.y + size * 0.62))
        tip.addLine(to: CGPoint(x: origin.x + size * 0.42, y: origin.y + size * 0.62))
        tip.close()
        path.append(tip)
        layer.frame = bounds
        layer.path = path.cgPath
        layer.fillColor = sweatColor.cgColor
        layer.actions = Self.staticActions()
    }

    // MARK: - 状态渲染

    private func refreshVisuals() {
        guard catRect.width > 0 else { return }
        let staticPose = isStaticMode || reduceMotion
        let state = machine.state
        let tired = machine.isTired && !staticPose

        // 眼睛开合：眨眼 / 发送眯眼 / 长时间输入半闭斜眼（叠加参考的 ±6° 基础微转）
        let eyeScaleY: CGFloat
        if staticPose {
            eyeScaleY = 1.0
        } else if machine.blink {
            eyeScaleY = 0.12
        } else if tired {
            eyeScaleY = 0.30
        } else if state == .submit {
            eyeScaleY = 0.55
        } else if state == .backspace {
            eyeScaleY = 0.82
        } else {
            eyeScaleY = 1.0
        }
        let eyeScaleX: CGFloat = tired ? 1.06 : 1.0
        let baseRotation: CGFloat = 6.0 * .pi / 180.0
        leftEye.setAffineTransform(CGAffineTransform(rotationAngle: -baseRotation)
            .scaledBy(x: eyeScaleX, y: eyeScaleY))
        rightEye.setAffineTransform(CGAffineTransform(rotationAngle: baseRotation)
            .scaledBy(x: eyeScaleX, y: eyeScaleY))
        let showPupils = !staticPose && !machine.blink && eyeScaleY > 0.2
        for layer in [leftPupil, rightPupil, leftGlint, rightGlint] { layer.isHidden = !showPupils }
        leftEye.isHidden = false
        rightEye.isHidden = false

        // 流汗：输入/退格时显示，最多 2 滴（长时间输入时两滴都出现）。
        let sweating = machine.isSweating && !staticPose
        sweatLayer.isHidden = !sweating
        sweatLayer2.isHidden = !(sweating && (tired || machine.sweatLevel >= 2))
        if sweating {
            addSweatAnimationIfNeeded()
        } else {
            removeSweatAnimation()
        }
        updatePosture()
        updatePupils()
        applyCatTransform()
    }

    private func applyCatTransform() {
        guard catRect.width > 0 else { return }
        let staticPose = isStaticMode || reduceMotion
        if staticPose {
            tiltCurrent = 0
            faceContainer.setAffineTransform(.identity)
            return
        }
        let state = machine.state
        var targetTilt: CGFloat = 0
        if state == .typing || state == .backspace, let target = machine.eyeTarget {
            // 头随输入方向轻微倾斜
            targetTilt = max(-1, min(1, (target.x - 0.5) * 2)) * 0.12
        } else if state == .submit {
            targetTilt = 0.05
        }
        tiltCurrent += (targetTilt - tiltCurrent) * 0.22
        let breathing: CGFloat
        if state == .idle {
            breathing = 1.0 + sin(idlePhase * 0.55) * 0.012
        } else {
            breathing = 0.99
        }
        let transform = CGAffineTransform(rotationAngle: tiltCurrent).scaledBy(x: 1.0, y: breathing)
        faceContainer.setAffineTransform(transform)
    }

    private func updatePupils() {
        guard catRect.width > 0, !leftPupil.isHidden else { return }
        let staticPose = isStaticMode || reduceMotion
        var gx: CGFloat = 0
        var gy: CGFloat = 0
        if staticPose {
            gx = 0
            gy = 0
        } else if let target = machine.eyeTarget {
            gx = max(-1, min(1, (target.x - 0.5) * 2.0))
            gy = max(-1, min(1, (target.y - 0.5) * 2.0))
        } else {
            // 待机：缓慢左右扫视
            gx = sin(idlePhase) * 0.55
            gy = sin(idlePhase * 0.6) * 0.18
        }
        if machine.isTired && !staticPose {
            // 斜眼：视线偏向一侧
            gx = machine.eyeTarget.map { max(-1, min(1, ($0.x - 0.5) * 2)) } ?? 0.75
            gy = 0.1
        }
        let maxOffsetX = max(1, (eyeSize.width - pupilSizeW) / 2)
        let maxOffsetY = max(1, (eyeSize.height - pupilSizeH) / 2)
        let dx = gx * maxOffsetX
        let dy = gy * maxOffsetY
        let glintOffset = pupilSizeW * 0.24
        leftPupil.position = CGPoint(x: leftEye.frame.midX + dx, y: leftEye.frame.midY + dy)
        rightPupil.position = CGPoint(x: rightEye.frame.midX + dx, y: rightEye.frame.midY + dy)
        leftGlint.position = CGPoint(x: leftPupil.position.x - glintOffset, y: leftPupil.position.y - glintOffset)
        rightGlint.position = CGPoint(x: rightPupil.position.x - glintOffset, y: rightPupil.position.y - glintOffset)
    }

    private func addSweatAnimationIfNeeded() {
        guard sweatLayer.animation(forKey: "sweat") == nil else { return }
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.25, 1.0, 0.25]
        opacity.keyTimes = [0, 0.5, 1]
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = 0
        slide.toValue = 1.5
        let group = CAAnimationGroup()
        group.animations = [opacity, slide]
        group.duration = 0.9
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        sweatLayer.add(group, forKey: "sweat")
        sweatLayer2.add(group, forKey: "sweat")
    }

    private func removeSweatAnimation() {
        sweatLayer.removeAnimation(forKey: "sweat")
        sweatLayer2.removeAnimation(forKey: "sweat")
    }
}
