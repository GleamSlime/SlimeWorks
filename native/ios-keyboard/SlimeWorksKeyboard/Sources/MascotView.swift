import QuartzCore
import UIKit

/// 吉祥物事件输入（由 KeyboardView 在按键/发送/清空时调用）。
enum MascotInput {
    case keyPress(target: CGPoint?, nowMs: Int)
    case backspace(target: CGPoint?, nowMs: Int)
    case submit(nowMs: Int)
    case clear
}

/// 黑猫吉祥物视图：位于候选栏上方的独立条带内，纯 Core Animation 矢量自绘（无位图资源）。
///
/// 状态驱动（`MascotStateMachine`）：idle 待机眨眼/轻扫视/呼吸起伏、typing 流汗+眼睛跟随最近按键+头部微倾、
/// backspace 眯眼流汗+头部微倾、submit 眯眼开心；底部有两只搭着的小猫爪（右爪即长臂锚点）；
/// `mascot_enabled=false` 时条带高度为 0 整体隐藏；`reduceMotion` 或内存告警后降级为静态图标
/// （不跑定时器、不做动画、不变形）。
final class MascotView: UIView {
    private var machine = MascotStateMachine()
    private let catLayer = CALayer()
    private let earsLayer = CAShapeLayer()
    private let faceLayer = CAShapeLayer()
    private let innerEarLayer = CAShapeLayer()
    private let pawRestLayer = CAShapeLayer()
    private let pawPadLayer = CAShapeLayer()
    private let mouthLayer = CAShapeLayer()
    private let sweatLayer = CAShapeLayer()
    private let leftEye = CAShapeLayer()
    private let rightEye = CAShapeLayer()
    private let leftPupil = CAShapeLayer()
    private let rightPupil = CAShapeLayer()
    private let leftGlint = CAShapeLayer()
    private let rightGlint = CAShapeLayer()
    private let noseLayer = CAShapeLayer()

    private var timer: Timer?
    private var idlePhase: CGFloat = 0
    private var tiltCurrent: CGFloat = 0
    private var palette: KeyboardPalette?
    private var isDarkTheme = false
    private var reduceMotion = false
    private var isStaticMode = false
    private var catRect: CGRect = .zero
    private var eyeSize: CGSize = .zero
    private var pupilSize: CGFloat = 0

    private let furLight = UIColor(hex: "#1C1C1E") ?? UIColor.black
    private let furDark = UIColor(hex: "#3A3A3C") ?? UIColor.darkGray
    private let pupilColor = UIColor(hex: "#0B0B0D") ?? UIColor.black
    private let sweatColor = UIColor(hex: "#5AC8FA") ?? UIColor.systemTeal
    private let mouthPink = UIColor(hex: "#FF8FA3") ?? UIColor.systemPink

    /// 系统时间注入点；测试可替换（当前仅用于时间戳）。
    var nowProvider: () -> Int = { PinyinEngine.nowMs() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.addSublayer(catLayer)
        let sublayers: [CALayer] = [
            earsLayer, faceLayer, innerEarLayer, pawRestLayer, pawPadLayer, mouthLayer,
            leftEye, rightEye, leftPupil, rightPupil, leftGlint, rightGlint, noseLayer, sweatLayer,
        ]
        for sub in sublayers {
            sub.actions = Self.staticActions()
            catLayer.addSublayer(sub)
        }
        catLayer.actions = Self.staticActions()
        sweatLayer.isHidden = true
        leftPupil.isHidden = true
        rightPupil.isHidden = true
        leftGlint.isHidden = true
        rightGlint.isHidden = true
        mouthLayer.opacity = 0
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
         "anchorPoint": NSNull()]
    }

    // MARK: - 外观配置

    func apply(palette: KeyboardPalette, isDark: Bool) {
        self.palette = palette
        self.isDarkTheme = isDark
        let fur = isDark ? furDark : furLight
        for layer in [earsLayer, faceLayer, pawRestLayer, leftPupil, rightPupil] {
            layer.fillColor = fur.cgColor
        }
        leftPupil.fillColor = pupilColor.cgColor
        rightPupil.fillColor = pupilColor.cgColor
        innerEarLayer.fillColor = palette.accent.withAlphaComponent(0.55).cgColor
        pawPadLayer.fillColor = mouthPink.withAlphaComponent(0.85).cgColor
        leftEye.fillColor = palette.accent.cgColor
        rightEye.fillColor = palette.accent.cgColor
        for glint in [leftGlint, rightGlint] {
            glint.fillColor = UIColor.white.withAlphaComponent(0.92).cgColor
        }
        noseLayer.fillColor = mouthPink.cgColor
        sweatLayer.fillColor = sweatColor.cgColor
        // 深色主题下黑猫与背景对比不足，加一圈浅色描边保证轮廓可辨。
        let stroke = isDark ? palette.textSecondary.withAlphaComponent(0.55).cgColor : UIColor.clear.cgColor
        for layer in [faceLayer, earsLayer, pawRestLayer] {
            layer.strokeColor = stroke
            layer.lineWidth = isDark ? 0.8 : 0
        }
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
            machine.handleClear()
        }
        refreshVisuals()
    }

    /// 减弱动效 / 关闭动画：不跑定时器、无流汗与变形，眼睛静止平视。
    func setReduceMotion(_ reduced: Bool) {
        reduceMotion = reduced
        if reduced {
            stopAnimations()
            machine.handleClear()
            removeSweatAnimation()
            tiltCurrent = 0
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
        refreshVisuals()
    }

    /// 当前是否处于静态降级模式。
    var isStatic: Bool { isStaticMode }

    /// 定时器是否在运行（仅动画可见时运行）。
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
        let changed = machine.tick(nowMs: now)
        if machine.state == .idle { idlePhase += 0.07 }
        updatePupils()
        applyCatTransform()
        if changed { refreshVisuals() }
    }

    /// 猫肩/猫爪锚点：右前爪位置，供 `MascotAnimator` 绘制手臂起点。
    func shoulderAnchor(in view: UIView) -> CGPoint {
        guard catRect.width > 0 else {
            return convert(CGPoint(x: bounds.maxX - 8, y: bounds.maxY - 2), to: view)
        }
        let point = CGPoint(x: catRect.minX + catRect.width * 0.68, y: catRect.minY + catRect.height * 0.94)
        return convert(point, to: view)
    }

    // MARK: - 几何

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let side = min(bounds.height - 3, 28)
        catRect = CGRect(x: bounds.width - side - 14, y: (bounds.height - side) / 2, width: side, height: side)
        catLayer.bounds = bounds
        // 以猫头中心为锚点，便于做轻微倾斜/呼吸缩放而不漂移。
        catLayer.anchorPoint = CGPoint(x: catRect.midX / bounds.width, y: catRect.midY / bounds.height)
        catLayer.position = CGPoint(x: catRect.midX, y: catRect.midY)
        rebuildPaths()
        refreshVisuals()
    }

    private func u(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: catRect.minX + x * catRect.width, y: catRect.minY + y * catRect.height)
    }

    private func ur(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: catRect.minX + x * catRect.width, y: catRect.minY + y * catRect.height,
               width: w * catRect.width, height: h * catRect.height)
    }

    private func triangle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: a)
        path.addLine(to: b)
        path.addLine(to: c)
        path.close()
        return path
    }

    private func rebuildPaths() {
        // 耳朵：左右各一三角形
        let ears = UIBezierPath()
        ears.append(triangle(u(0.10, 0.50), u(0.19, 0.03), u(0.45, 0.27)))
        ears.append(triangle(u(0.90, 0.50), u(0.81, 0.03), u(0.55, 0.27)))
        earsLayer.path = ears.cgPath
        earsLayer.frame = bounds
        earsLayer.fillRule = .nonZero

        // 内耳：小三角，主题强调色半透明
        let inner = UIBezierPath()
        inner.append(triangle(u(0.18, 0.42), u(0.235, 0.14), u(0.38, 0.29)))
        inner.append(triangle(u(0.82, 0.42), u(0.765, 0.14), u(0.62, 0.29)))
        innerEarLayer.path = inner.cgPath
        innerEarLayer.frame = bounds

        // 脸：椭圆，覆盖耳朵下部形成猫头轮廓
        faceLayer.path = UIBezierPath(ovalIn: ur(0.06, 0.24, 0.88, 0.72)).cgPath
        faceLayer.frame = bounds

        // 两只搭在身前的小猫爪（右爪为伸臂锚点）+ 粉色肉垫
        let paws = UIBezierPath()
        paws.append(UIBezierPath(ovalIn: ur(0.24, 0.85, 0.18, 0.135)))
        paws.append(UIBezierPath(ovalIn: ur(0.58, 0.85, 0.18, 0.135)))
        pawRestLayer.path = paws.cgPath
        pawRestLayer.frame = bounds

        let pads = UIBezierPath()
        pads.append(UIBezierPath(ovalIn: ur(0.295, 0.895, 0.05, 0.045)))
        pads.append(UIBezierPath(ovalIn: ur(0.635, 0.895, 0.05, 0.045)))
        pawPadLayer.path = pads.cgPath
        pawPadLayer.frame = bounds

        // 眼睛
        let leftFrame = ur(0.24, 0.45, 0.19, 0.20)
        let rightFrame = ur(0.57, 0.45, 0.19, 0.20)
        eyeSize = leftFrame.size
        pupilSize = leftFrame.width * 0.62
        leftEye.frame = leftFrame
        leftEye.path = UIBezierPath(ovalIn: CGRect(origin: .zero, size: leftFrame.size)).cgPath
        rightEye.frame = rightFrame
        rightEye.path = UIBezierPath(ovalIn: CGRect(origin: .zero, size: rightFrame.size)).cgPath

        for pupil in [leftPupil, rightPupil] {
            pupil.bounds = CGRect(x: 0, y: 0, width: pupilSize, height: pupilSize)
            pupil.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: pupilSize, height: pupilSize)).cgPath
        }
        let glintSize = pupilSize * 0.34
        for glint in [leftGlint, rightGlint] {
            glint.bounds = CGRect(x: 0, y: 0, width: glintSize, height: glintSize)
            glint.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: glintSize, height: glintSize)).cgPath
        }

        // 鼻子：小三角
        let nose = UIBezierPath()
        nose.move(to: u(0.455, 0.69))
        nose.addLine(to: u(0.545, 0.69))
        nose.addLine(to: u(0.50, 0.735))
        nose.close()
        noseLayer.path = nose.cgPath
        noseLayer.frame = bounds

        mouthLayer.frame = bounds
        mouthLayer.lineCap = .round
        mouthLayer.lineJoin = .round
        mouthLayer.fillColor = UIColor.clear.cgColor
        mouthLayer.strokeColor = mouthPink.cgColor
        mouthLayer.lineWidth = max(1.0, catRect.width * 0.045)

        // 汗珠：右上角水滴（圆 + 上方尖角）
        let drop = UIBezierPath(ovalIn: ur(0.82, 0.20, 0.10, 0.12))
        drop.move(to: u(0.87, 0.11))
        drop.addLine(to: u(0.84, 0.21))
        drop.addLine(to: u(0.90, 0.21))
        drop.close()
        sweatLayer.path = drop.cgPath
        sweatLayer.frame = bounds
    }

    // MARK: - 状态渲染

    private func refreshVisuals() {
        guard catRect.width > 0 else { return }
        let staticPose = isStaticMode || reduceMotion
        let state = machine.state

        // 眨眼 / 发送 / 退格的眼睛开合
        let eyeScaleY: CGFloat
        if staticPose {
            eyeScaleY = 1.0
        } else if machine.blink {
            eyeScaleY = 0.15
        } else if state == .submit {
            eyeScaleY = 0.5
        } else if state == .backspace {
            eyeScaleY = 0.78
        } else {
            eyeScaleY = 1.0
        }
        leftEye.setAffineTransform(CGAffineTransform(scaleX: 1, y: eyeScaleY))
        rightEye.setAffineTransform(CGAffineTransform(scaleX: 1, y: eyeScaleY))
        let showPupils = !staticPose && !machine.blink && state != .submit && eyeScaleY > 0.3
        leftPupil.isHidden = !showPupils
        rightPupil.isHidden = !showPupils
        leftGlint.isHidden = !showPupils
        rightGlint.isHidden = !showPupils

        // 流汗：仅输入/退格时显示
        let sweating = machine.isSweating && !staticPose
        sweatLayer.isHidden = !sweating
        if sweating {
            addSweatAnimationIfNeeded()
        } else {
            removeSweatAnimation()
        }
        updateMouth(state: state, staticPose: staticPose)
        updatePupils()
        applyCatTransform()
    }

    /// 嘴型：待机「ω」、输入/退格张小嘴、发送微笑。
    private func updateMouth(state: MascotState, staticPose: Bool) {
        mouthLayer.opacity = 1
        mouthLayer.fillColor = UIColor.clear.cgColor
        mouthLayer.strokeColor = mouthPink.cgColor
        mouthLayer.lineWidth = max(1.0, catRect.width * 0.045)
        let path = UIBezierPath()
        if staticPose {
            path.move(to: u(0.45, 0.765))
            path.addQuadCurve(to: u(0.50, 0.765), controlPoint: u(0.475, 0.805))
            path.addQuadCurve(to: u(0.55, 0.765), controlPoint: u(0.525, 0.805))
            mouthLayer.path = path.cgPath
            return
        }
        switch state {
        case .typing:
            mouthLayer.fillColor = mouthPink.cgColor
            mouthLayer.strokeColor = UIColor.clear.cgColor
            mouthLayer.path = UIBezierPath(ovalIn: ur(0.465, 0.735, 0.07, 0.09)).cgPath
        case .backspace:
            mouthLayer.fillColor = mouthPink.cgColor
            mouthLayer.strokeColor = UIColor.clear.cgColor
            mouthLayer.path = UIBezierPath(ovalIn: ur(0.455, 0.73, 0.09, 0.105)).cgPath
        case .submit:
            path.move(to: u(0.42, 0.745))
            path.addQuadCurve(to: u(0.58, 0.745), controlPoint: u(0.50, 0.82))
            mouthLayer.path = path.cgPath
        case .idle:
            path.move(to: u(0.45, 0.765))
            path.addQuadCurve(to: u(0.50, 0.765), controlPoint: u(0.475, 0.805))
            path.addQuadCurve(to: u(0.55, 0.765), controlPoint: u(0.525, 0.805))
            mouthLayer.path = path.cgPath
        }
    }

    private func applyCatTransform() {
        guard catRect.width > 0 else { return }
        let staticPose = isStaticMode || reduceMotion
        if staticPose {
            tiltCurrent = 0
            catLayer.setAffineTransform(.identity)
            return
        }
        let state = machine.state
        var targetTilt: CGFloat = 0
        if state == .typing || state == .backspace, let target = machine.eyeTarget {
            targetTilt = max(-1, min(1, (target.x - 0.5) * 2)) * 0.075
        } else if state == .submit {
            targetTilt = 0.04
        }
        tiltCurrent += (targetTilt - tiltCurrent) * 0.22
        let breathing: CGFloat
        if state == .idle {
            breathing = 1.0 + sin(idlePhase * 0.55) * 0.014
        } else {
            breathing = 0.985
        }
        let transform = CGAffineTransform(rotationAngle: tiltCurrent).scaledBy(x: 1.0, y: breathing)
        catLayer.setAffineTransform(transform)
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
        let maxOffsetX = max(1, (eyeSize.width - pupilSize) / 2)
        let maxOffsetY = max(1, (eyeSize.height - pupilSize) / 2)
        let dx = gx * maxOffsetX
        let dy = gy * maxOffsetY
        let glintOffset = pupilSize * 0.22
        leftPupil.position = CGPoint(x: leftEye.frame.midX + dx, y: leftEye.frame.midY + dy)
        rightPupil.position = CGPoint(x: rightEye.frame.midX + dx, y: rightEye.frame.midY + dy)
        leftGlint.position = CGPoint(x: leftPupil.position.x - glintOffset, y: leftPupil.position.y - glintOffset)
        rightGlint.position = CGPoint(x: rightPupil.position.x - glintOffset, y: rightPupil.position.y - glintOffset)
    }

    private func addSweatAnimationIfNeeded() {
        guard sweatLayer.animation(forKey: "sweat") == nil else { return }
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.15, 1.0, 0.15]
        opacity.keyTimes = [0, 0.5, 1]
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = 0
        slide.toValue = 1.6
        let group = CAAnimationGroup()
        group.animations = [opacity, slide]
        group.duration = 0.9
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        sweatLayer.add(group, forKey: "sweat")
    }

    private func removeSweatAnimation() {
        sweatLayer.removeAnimation(forKey: "sweat")
    }
}
