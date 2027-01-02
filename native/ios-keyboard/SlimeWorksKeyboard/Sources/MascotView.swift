import QuartzCore
import UIKit

/// 吉祥物事件输入（由 KeyboardView 在按键/发送/清空时调用）。
enum MascotInput {
    case keyPress(target: CGPoint?, nowMs: Int)
    case backspace(target: CGPoint?, nowMs: Int)
    case submit(nowMs: Int)
    case clear
}

/// 吉祥物左右手（从猫身体两侧伸出的黑色粗圆头手臂）。
enum MascotHand {
    case left
    case right
}

/// 黑猫吉祥物视图：像素级参考视频还原的「通体纯黑坐姿猫」——圆方头 + 尖圆耳 + 大白圆眼黑瞳 + 左右各三根白胡须、
/// 无粉色内耳/无粉色嘴、较窄小身体；两只手为黑色粗圆头手臂，静止时从身体两侧垂下搭在下方候选栏上。
///
/// 表情：待机轻眨眼与扫视；输入时头部随按键方向微倾、头侧出现蓝色汗滴（最多 2 滴）；
/// 长时间连续输入后眼睛变为半闭「斜眼」平板眼；发送/选词时眯眼。
/// 纯 Core Animation 矢量自绘（无位图资源）；`reduceMotion` 或内存告警后降级为静态图标。
final class MascotView: UIView {
    private var machine = MascotStateMachine()
    private let faceContainer = CALayer()
    private let blackShapeLayer = CAShapeLayer()
    private let whiskerLayer = CAShapeLayer()
    private let leftEye = CAShapeLayer()
    private let rightEye = CAShapeLayer()
    private let leftPupil = CAShapeLayer()
    private let rightPupil = CAShapeLayer()
    private let leftGlint = CAShapeLayer()
    private let rightGlint = CAShapeLayer()
    private let sweatLayer = CAShapeLayer()
    private let sweatLayer2 = CAShapeLayer()
    private let restArmLayer = CAShapeLayer()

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

    /// 视频参考色：纯黑猫咪 / 白眼球 / 黑瞳孔 / 白胡须 / 蓝色汗滴 / 灰色爪印。
    private let furBlack = UIColor(hex: "#0B0B0D") ?? UIColor.black
    private let eyeWhite = UIColor(hex: "#FFFFFF") ?? UIColor.white
    private let pupilColor = UIColor(hex: "#000000") ?? UIColor.black
    private let whiskerColor = UIColor(hex: "#FFFFFF") ?? UIColor.white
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
        layer.addSublayer(restArmLayer)
        layer.addSublayer(faceContainer)
        let sublayers: [CALayer] = [
            blackShapeLayer, whiskerLayer, leftEye, rightEye, leftPupil, rightPupil,
            leftGlint, rightGlint, sweepLayer(sweatLayer), sweepLayer(sweatLayer2),
        ]
        for sub in sublayers {
            sub.actions = Self.staticActions()
            if sub === sweatLayer || sub === sweatLayer2 {
                sub.actions = Self.staticActions()
                faceContainer.addSublayer(sub)
            } else {
                faceContainer.addSublayer(sub)
            }
        }
        restArmLayer.actions = Self.staticActions()
        sweatLayer.isHidden = true
        sweatLayer2.isHidden = true
        leftPupil.isHidden = true
        rightPupil.isHidden = true
        leftGlint.isHidden = true
        rightGlint.isHidden = true
        for layer in [leftEye, rightEye, leftPupil, rightPupil] { layer.actions = Self.staticActions() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }

    deinit {
        timer?.invalidate()
    }

    private func sweepLayer(_ layer: CALayer) -> CALayer { layer }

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
        // 深色主题下黑猫与背景对比不足：黑色本体保留，轮廓加极浅描边保证可辨（仍为纯黑手/纯黑猫）。
        // 猫耳耳尖圆角依赖同色描边；始终保留纯黑描边。
        blackShapeLayer.fillColor = furBlack.cgColor
        blackShapeLayer.strokeColor = furBlack.cgColor
        blackShapeLayer.lineWidth = max(1.2, catRect.width * 0.055)
        restArmLayer.strokeColor = furBlack.cgColor
        restArmLayer.lineWidth = max(4.4, catRect.height * 0.118)
        restArmLayer.strokeColor = furBlack.cgColor
        whiskerLayer.strokeColor = whiskerColor.cgColor
        whiskerLayer.fillColor = UIColor.clear.cgColor
        for eye in [leftEye, rightEye] { eye.fillColor = eyeWhite.cgColor }
        for pupil in [leftPupil, rightPupil] { pupil.fillColor = pupilColor.cgColor }
        for glint in [leftGlint, rightGlint] { glint.fillColor = UIColor.white.withAlphaComponent(0.95).cgColor }
        for drop in [sweatLayer, sweatLayer2] { drop.fillColor = sweatColor.cgColor }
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
        let changed = machine.tick(nowMs: now)
        if machine.state == .idle { idlePhase += 0.07 }
        updatePupils()
        applyCatTransform()
        if changed { refreshVisuals() }
    }

    /// 猫肩锚点：指定手（左/右）的手臂根部，供 `MascotAnimator` 绘制按键伸出的黑色手臂。
    func shoulderAnchor(for hand: MascotHand, in view: UIView) -> CGPoint {
        guard catRect.width > 0 else {
            return convert(CGPoint(x: bounds.midX, y: bounds.maxY), to: view)
        }
        let point: CGPoint
        switch hand {
        case .right: point = CGPoint(x: catRect.minX + catRect.width * 0.74, y: catRect.minY + catRect.height * 0.90)
        case .left: point = CGPoint(x: catRect.minX + catRect.width * 0.26, y: catRect.minY + catRect.height * 0.90)
        }
        return convert(point, to: view)
    }

    /// 兼容旧签名（默认右手）。
    func shoulderAnchor(in view: UIView) -> CGPoint {
        shoulderAnchor(for: .right, in: view)
    }

    // MARK: - 几何

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        // 参考视频：黑猫位于条带右侧（约 0.78 宽度处），体型大于条带高度，向下叠在候选栏上沿。
        let side = bounds.height >= 30 ? max(34, min(bounds.height + 14, 54)) : 28
        let width = side * 1.04
        let centerX = max(width / 2 + 16, bounds.width - max(64, side * 1.35))
        catRect = CGRect(x: centerX - width / 2, y: (bounds.height - side) / 2 - 2, width: width, height: side)
        faceContainer.frame = bounds
        let headCenter = CGPoint(x: catRect.midX, y: catRect.minY + catRect.height * 0.40)
        faceContainer.anchorPoint = CGPoint(x: headCenter.x / bounds.width, y: headCenter.y / bounds.height)
        faceContainer.position = headCenter
        faceContainer.bounds = bounds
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

    private func roundedTriangle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, corner: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: a)
        path.addLine(to: b)
        path.addLine(to: c)
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = corner
        return path
    }

    private func rebuildPaths() {
        // —— 纯黑本体：圆方头 + 两只尖圆耳 + 较窄小躯干 + 两只垂下的黑色粗手臂 ——
        let body = UIBezierPath()
        // 躯干（头下方较窄）
        body.append(UIBezierPath(roundedRect: ur(0.26, 0.58, 0.48, 0.42), cornerRadius: catRect.width * 0.16))
        // 头（近圆偏方）
        body.append(UIBezierPath(roundedRect: ur(0.03, 0.10, 0.94, 0.60), cornerRadius: catRect.width * 0.30))
        // 左耳：尖三角、耳尖圆
        body.append(roundedTriangle(u(0.20, 0.22), u(0.10, 0.01), u(0.44, 0.14), corner: catRect.width * 0.09))
        // 右耳
        body.append(roundedTriangle(u(0.80, 0.22), u(0.90, 0.01), u(0.56, 0.14), corner: catRect.width * 0.09))
        blackShapeLayer.path = body.cgPath
        blackShapeLayer.frame = bounds
        blackShapeLayer.fillColor = furBlack.cgColor
        blackShapeLayer.lineJoin = .round
        blackShapeLayer.lineCap = .round
        blackShapeLayer.lineWidth = max(1.2, catRect.width * 0.055)
        blackShapeLayer.strokeColor = furBlack.cgColor

        // —— 两只手：从身体两侧垂下的黑色粗圆头手臂（静止姿态，搭在下方候选栏上） ——
        let arms = UIBezierPath()
        let lineWidth = max(4.4, catRect.height * 0.118)
        // 参考视频握手姿态：右臂从身体右侧垂直垂下搭在候选栏上沿；左臂从身体左下斜伸到左下方键区（静置）。
        arms.move(to: u(0.72, 0.88))
        arms.addQuadCurve(
            to: CGPoint(x: catRect.maxX - 1.5, y: catRect.maxY + lineWidth * 5.4),
            controlPoint: CGPoint(x: catRect.maxX + 1.0, y: catRect.maxY + lineWidth * 2.0)
        )
        arms.move(to: u(0.30, 0.88))
        arms.addQuadCurve(
            to: CGPoint(x: catRect.minX - lineWidth * 11.0, y: catRect.maxY + lineWidth * 13.5),
            controlPoint: CGPoint(x: catRect.minX - lineWidth * 2.5, y: catRect.maxY + lineWidth * 2.0)
        )
        restArmLayer.frame = bounds
        restArmLayer.path = arms.cgPath
        restArmLayer.fillColor = UIColor.clear.cgColor
        restArmLayer.strokeColor = furBlack.cgColor
        restArmLayer.lineWidth = lineWidth
        restArmLayer.lineCap = .round
        restArmLayer.lineJoin = .round

        // —— 左右各 3 根白色胡须 ——
        let whiskers = UIBezierPath()
        let pairs: [(CGPoint, CGPoint)] = [
            (u(0.24, 0.47), CGPoint(x: catRect.minX - 5, y: catRect.minY + catRect.height * 0.42)),
            (u(0.24, 0.52), CGPoint(x: catRect.minX - 6, y: catRect.minY + catRect.height * 0.54)),
            (u(0.24, 0.57), CGPoint(x: catRect.minX - 4, y: catRect.minY + catRect.height * 0.67)),
            (u(0.76, 0.47), CGPoint(x: catRect.maxX + 5, y: catRect.minY + catRect.height * 0.42)),
            (u(0.76, 0.52), CGPoint(x: catRect.maxX + 6, y: catRect.minY + catRect.height * 0.54)),
            (u(0.76, 0.57), CGPoint(x: catRect.maxX + 4, y: catRect.minY + catRect.height * 0.67)),
        ]
        for (start, end) in pairs {
            whiskers.move(to: start)
            whiskers.addLine(to: end)
        }
        whiskerLayer.path = whiskers.cgPath
        whiskerLayer.frame = bounds
        whiskerLayer.strokeColor = whiskerColor.cgColor
        whiskerLayer.fillColor = UIColor.clear.cgColor
        whiskerLayer.lineWidth = max(0.7, catRect.width * 0.026)
        whiskerLayer.lineCap = .round

        // —— 两只大白圆眼 + 黑瞳孔 + 高光 ——
        let leftFrame = ur(0.20, 0.28, 0.24, 0.27)
        let rightFrame = ur(0.56, 0.28, 0.24, 0.27)
        eyeSize = leftFrame.size
        pupilSize = leftFrame.width * 0.50
        for (eye, frame) in [(leftEye, leftFrame), (rightEye, rightFrame)] {
            eye.frame = frame
            eye.path = UIBezierPath(ovalIn: CGRect(origin: .zero, size: frame.size)).cgPath
            eye.fillColor = eyeWhite.cgColor
        }
        for pupil in [leftPupil, rightPupil] {
            pupil.bounds = CGRect(x: 0, y: 0, width: pupilSize, height: pupilSize)
            pupil.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: pupilSize, height: pupilSize)).cgPath
            pupil.fillColor = pupilColor.cgColor
        }
        let glintSize = pupilSize * 0.32
        for glint in [leftGlint, rightGlint] {
            glint.bounds = CGRect(x: 0, y: 0, width: glintSize, height: glintSize)
            glint.path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: glintSize, height: glintSize)).cgPath
            glint.fillColor = UIColor.white.withAlphaComponent(0.95).cgColor
        }

        // —— 蓝色汗滴（头部两侧，最多 2 滴） ——
        buildSweatDrop(sweatLayer, origin: u(0.92, -0.04), size: catRect.width * 0.17)
        buildSweatDrop(sweatLayer2, origin: u(0.99, 0.10), size: catRect.width * 0.145)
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

        // 眼睛开合：眨眼 / 发送眯眼 / 长时间输入半闭斜眼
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
        for eye in [leftEye, rightEye] {
            eye.setAffineTransform(CGAffineTransform(scaleX: eyeScaleX, y: eyeScaleY))
        }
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
        let maxOffsetX = max(1, (eyeSize.width - pupilSize) / 2)
        let maxOffsetY = max(1, (eyeSize.height - pupilSize) / 2)
        let dx = gx * maxOffsetX
        let dy = gy * maxOffsetY
        let glintOffset = pupilSize * 0.24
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
