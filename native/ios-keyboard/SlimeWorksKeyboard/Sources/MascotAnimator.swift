import QuartzCore
import UIKit

/// 黑猫吉祥物的「猫爪伸臂 + 落点按压 + 爪印轨迹」动画器（Core Animation 自绘，不引入第三方依赖）。
///
/// 动画分解（单次按键）：
/// 1. 猫臂沿三次贝塞尔曲线从猫肩/猫爪锚点快速伸向目标键帽（主描边 + 浅色内芯）；
/// 2. 末端猫爪沿曲线移动并在落点做一次下压弹跳，同时叠加落点波纹；
/// 3. 沿曲线左右交替留下大号爪印，按猫爪经过顺序依次淡入、停留、缩小消散；
/// 4. 手臂/猫爪保持片刻后淡出回缩。
///
/// 内存治理：
/// - 固定 4 个专属图层（手臂、内芯、猫爪、落点波纹）+ 最多 8 个爪印粒子复用池，绝不新增图层；
/// - `releaseParticleCaches()` 在内存告警时移除粒子池，此后只保留手臂/猫爪描边；
/// - `isReducedMotion == true` 时不产生任何手臂/猫爪/粒子动画。
final class MascotAnimator {
    static let maxParticles = 8
    static let particlesPerTrigger = 6
    static let armLineWidth: CGFloat = 5.0
    static let armCoreWidth: CGFloat = 1.8
    private static let pawSize: CGFloat = 13
    private static let impactSize: CGFloat = 22

    struct ArmCurve {
        let p0: CGPoint
        let p1: CGPoint
        let p2: CGPoint
        let p3: CGPoint
    }

    private weak var hostLayer: CALayer?
    private let armLayer = CAShapeLayer()
    private let armCoreLayer = CAShapeLayer()
    private let pawLayer = CAShapeLayer()
    private let impactLayer = CAShapeLayer()
    private var particlePool: [CAShapeLayer] = []
    private var nextParticleIndex = 0
    private var didAttach = false

    private(set) var isReducedMotion = false
    private(set) var cachesReleased = false
    private(set) var armTriggerCount = 0
    private(set) var particleTriggerCount = 0

    /// 当前常驻图层数（手臂 + 内芯 + 猫爪 + 落点波纹 + 爪印粒子池），用于内存回归检查。
    var residentLayerCount: Int { (didAttach ? 4 : 0) + particlePool.count }

    // MARK: - 挂载

    /// 挂载到宿主图层（KeyboardView 顶层的 effectLayer）；重复调用安全。
    func attach(to layer: CALayer) {
        if didAttach && hostLayer === layer { return }
        detach()
        hostLayer = layer
        configureArmLayer(armLayer, lineWidth: Self.armLineWidth)
        configureArmLayer(armCoreLayer, lineWidth: Self.armCoreWidth)
        armCoreLayer.shadowOpacity = 0
        armCoreLayer.strokeColor = UIColor.white.withAlphaComponent(0.75).cgColor

        pawLayer.bounds = CGRect(x: 0, y: 0, width: Self.pawSize, height: Self.pawSize)
        pawLayer.path = Self.pawPath().cgPath
        pawLayer.strokeColor = UIColor.white.withAlphaComponent(0.45).cgColor
        pawLayer.lineWidth = 0.7
        pawLayer.shadowOpacity = 0.45
        pawLayer.shadowRadius = 2.5
        pawLayer.shadowOffset = .zero
        pawLayer.opacity = 0
        pawLayer.actions = Self.staticActions()

        impactLayer.bounds = CGRect(x: 0, y: 0, width: Self.impactSize, height: Self.impactSize)
        impactLayer.path = UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: Self.impactSize - 6, height: Self.impactSize - 6)).cgPath
        impactLayer.fillColor = UIColor.clear.cgColor
        impactLayer.lineWidth = 1.6
        impactLayer.opacity = 0
        impactLayer.actions = Self.staticActions()

        for layer in [armLayer, armCoreLayer, pawLayer, impactLayer] {
            layer.removeFromSuperlayer()
            layer.opacity = 0
            layer.removeAllAnimations()
        }
        hostLayer?.addSublayer(armLayer)
        hostLayer?.addSublayer(armCoreLayer)
        hostLayer?.addSublayer(pawLayer)
        hostLayer?.addSublayer(impactLayer)
        didAttach = true
        if !cachesReleased { ensureParticlePool() }
    }

    private func configureArmLayer(_ layer: CAShapeLayer, lineWidth: CGFloat) {
        layer.fillColor = UIColor.clear.cgColor
        layer.strokeColor = UIColor.white.cgColor
        layer.lineWidth = lineWidth
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.opacity = 0
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 4
        layer.shadowOffset = .zero
        layer.actions = Self.staticActions()
    }

    func detach() {
        cancelAll()
        for layer in [armLayer, armCoreLayer, pawLayer, impactLayer] {
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
        }
        for layer in particlePool {
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
        }
        particlePool.removeAll()
        nextParticleIndex = 0
        hostLayer = nil
        didAttach = false
    }

    private func ensureParticlePool() {
        guard let host = hostLayer else { return }
        while particlePool.count < Self.maxParticles {
            let layer = CAShapeLayer()
            layer.bounds = CGRect(x: 0, y: 0, width: Self.pawSize, height: Self.pawSize)
            layer.path = Self.pawPath().cgPath
            layer.fillColor = UIColor.white.cgColor
            layer.opacity = 0
            layer.actions = Self.staticActions()
            host.addSublayer(layer)
            particlePool.append(layer)
        }
        reorderSublayers(in: host)
    }

    /// 保持 z 序：爪印粒子在最底层，其上依次为手臂、内芯、猫爪、落点波纹。
    private func reorderSublayers(in host: CALayer) {
        for layer in particlePool { host.addSublayer(layer) }
        for layer in [armLayer, armCoreLayer, pawLayer, impactLayer] { host.addSublayer(layer) }
    }

    private static func staticActions() -> [String: any CAAction] {
        ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "opacity": NSNull(),
         "transform": NSNull(), "hidden": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull(),
         "strokeEnd": NSNull(), "lineWidth": NSNull(), "shadowOpacity": NSNull()]
    }

    // MARK: - 触发

    func setReducedMotion(_ reduced: Bool) {
        isReducedMotion = reduced
        if reduced { cancelAll() }
    }

    /// 从猫肩/猫爪锚点向目标键帽中心伸出猫爪：手臂描边伸展 → 猫爪落键按压 → 爪印依次出现消散。
    func triggerArm(
        from start: CGPoint,
        to end: CGPoint,
        accent: UIColor,
        duration: CFTimeInterval = 0.16,
        hold: CFTimeInterval = 0.12,
        fade: CFTimeInterval = 0.20
    ) {
        guard !isReducedMotion, let host = hostLayer else { return }
        armTriggerCount += 1
        let hostBounds = host.bounds
        let built = Self.armCurve(from: start, to: end)
        let total = duration + hold + fade
        let travelFrac = CGFloat(duration / total)
        let holdEndFrac = CGFloat((duration + hold) / total)
        let landFrac = travelFrac

        armLayer.frame = hostBounds
        armCoreLayer.frame = hostBounds
        armLayer.removeAllAnimations()
        armCoreLayer.removeAllAnimations()
        armLayer.path = built.path.cgPath
        armCoreLayer.path = built.path.cgPath
        armLayer.strokeColor = accent.cgColor
        armLayer.shadowColor = accent.cgColor
        armCoreLayer.strokeColor = UIColor.white.withAlphaComponent(0.75).cgColor
        armLayer.opacity = 0
        armCoreLayer.opacity = 0

        let stroke = CABasicAnimation(keyPath: "strokeEnd")
        stroke.fromValue = 0
        stroke.toValue = 1
        stroke.duration = duration
        stroke.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let armOpacity = CAKeyframeAnimation(keyPath: "opacity")
        armOpacity.values = [0.0, 1.0, 1.0, 0.0]
        armOpacity.keyTimes = [0, 0.05, NSNumber(value: Double(holdEndFrac)), 1]
        let armGroup = CAAnimationGroup()
        armGroup.animations = [stroke, armOpacity]
        armGroup.duration = total
        armGroup.isRemovedOnCompletion = true
        armLayer.add(armGroup, forKey: "arm")

        let coreStroke = CABasicAnimation(keyPath: "strokeEnd")
        coreStroke.fromValue = 0
        coreStroke.toValue = 1
        coreStroke.duration = duration
        coreStroke.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let coreOpacity = CAKeyframeAnimation(keyPath: "opacity")
        coreOpacity.values = [0.0, 0.9, 0.9, 0.0]
        coreOpacity.keyTimes = [0, 0.05, NSNumber(value: Double(holdEndFrac)), 1]
        let coreGroup = CAAnimationGroup()
        coreGroup.animations = [coreStroke, coreOpacity]
        coreGroup.duration = total
        coreGroup.isRemovedOnCompletion = true
        armCoreLayer.add(coreGroup, forKey: "armCore")

        animatePaw(curve: built.curve, path: built.path, to: end, accent: accent, duration: duration, hold: hold, fade: fade, landFrac: landFrac, holdEndFrac: holdEndFrac)
        if !cachesReleased, particlePool.isEmpty { ensureParticlePool() }
        spawnPawTrail(curve: built.curve, accent: accent, travelDuration: duration)
    }

    /// 末端猫爪：沿路径移动到键帽中心 → 落点下压弹跳 → 停留 → 回缩淡出。
    private func animatePaw(
        curve: ArmCurve,
        path: UIBezierPath,
        to end: CGPoint,
        accent: UIColor,
        duration: CFTimeInterval,
        hold: CFTimeInterval,
        fade: CFTimeInterval,
        landFrac: CGFloat,
        holdEndFrac: CGFloat
    ) {
        let total = duration + hold + fade
        pawLayer.removeAllAnimations()
        pawLayer.bounds = CGRect(x: 0, y: 0, width: Self.pawSize, height: Self.pawSize)
        pawLayer.path = Self.pawPath().cgPath
        pawLayer.fillColor = accent.cgColor
        pawLayer.shadowColor = accent.cgColor
        pawLayer.position = end
        pawLayer.opacity = 0
        pawLayer.setAffineTransform(.identity)

        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path.cgPath
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pawLayer.add(move, forKey: "pawMove")

        let startTangent = Self.cubicTangent(curve, t: 0.02)
        let endTangent = Self.cubicTangent(curve, t: 0.98)
        let startRotation = atan2(startTangent.y, startTangent.x) + .pi / 2
        let endRotation = atan2(endTangent.y, endTangent.x) + .pi / 2
        let rotate = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        rotate.values = [startRotation, endRotation]
        rotate.duration = duration
        rotate.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pawLayer.add(rotate, forKey: "pawRotate")

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.0, 1.0, 1.0, 0.0]
        opacity.keyTimes = [0, 0.08, NSNumber(value: Double(holdEndFrac)), 1]
        opacity.duration = total
        opacity.fillMode = .backwards
        pawLayer.add(opacity, forKey: "pawOpacity")

        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.35, 1.0, 1.18, 0.86, 1.0, 0.72]
        scale.keyTimes = [
            0,
            NSNumber(value: Double(landFrac * 0.88)),
            NSNumber(value: Double(landFrac * 1.02)),
            NSNumber(value: Double(landFrac + 0.09)),
            NSNumber(value: Double(holdEndFrac - 0.04)),
            1,
        ]
        scale.duration = total
        scale.fillMode = .backwards
        pawLayer.add(scale, forKey: "pawScale")

        // 落点波纹：猫爪按下的瞬间从落点扩散淡出。
        impactLayer.removeAllAnimations()
        impactLayer.bounds = CGRect(x: 0, y: 0, width: Self.impactSize, height: Self.impactSize)
        impactLayer.position = end
        impactLayer.strokeColor = accent.withAlphaComponent(0.85).cgColor
        impactLayer.opacity = 0
        let pulseScale = CABasicAnimation(keyPath: "transform.scale")
        pulseScale.fromValue = 0.25
        pulseScale.toValue = 1.5
        let pulseOpacity = CAKeyframeAnimation(keyPath: "opacity")
        pulseOpacity.values = [0.0, 0.9, 0.0]
        pulseOpacity.keyTimes = [0, 0.2, 1]
        let pulseGroup = CAAnimationGroup()
        pulseGroup.animations = [pulseScale, pulseOpacity]
        pulseGroup.duration = 0.30
        pulseGroup.beginTime = CACurrentMediaTime() + duration * 0.9
        pulseGroup.fillMode = .backwards
        pulseGroup.isRemovedOnCompletion = true
        impactLayer.add(pulseGroup, forKey: "impact")
    }

    /// 立即停止并隐藏手臂、猫爪、波纹与全部爪印（切换键盘/清空/退场时调用）。
    func cancelAll() {
        for layer in [armLayer, armCoreLayer, pawLayer, impactLayer] {
            layer.removeAllAnimations()
            layer.opacity = 0
            layer.setAffineTransform(.identity)
        }
        for layer in particlePool {
            layer.removeAllAnimations()
            layer.opacity = 0
            layer.setAffineTransform(.identity)
        }
    }

    /// 内存告警：释放粒子池并禁止后续生成（降级为仅保留手臂/猫爪描边）。
    func releaseParticleCaches() {
        cachesReleased = true
        for layer in particlePool {
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
        }
        particlePool.removeAll()
        nextParticleIndex = 0
        for layer in [armLayer, armCoreLayer, pawLayer, impactLayer] {
            layer.removeAllAnimations()
            layer.opacity = 0
        }
    }

    // MARK: - 爪印粒子

    /// 沿曲线左右交替生成爪印：按猫爪经过的时间依次淡入、停留、缩小消散。
    private func spawnPawTrail(curve: ArmCurve, accent: UIColor, travelDuration: CFTimeInterval) {
        guard !cachesReleased, !particlePool.isEmpty else { return }
        let now = CACurrentMediaTime()
        let count = Self.particlesPerTrigger
        for index in 0..<count {
            let frac = (CGFloat(index) + 0.7) / CGFloat(count)
            let t = 0.18 + 0.76 * frac
            let point = Self.cubicPoint(curve, t: t)
            let tangent = Self.cubicTangent(curve, t: t)
            let length = max(0.001, hypot(tangent.x, tangent.y))
            let nx = -tangent.y / length
            let ny = tangent.x / length
            let side: CGFloat = index % 2 == 0 ? 1 : -1
            let offset: CGFloat = 4.0 * side
            let position = CGPoint(x: point.x + nx * offset, y: point.y + ny * offset)
            let rotation = atan2(tangent.y, tangent.x) + .pi / 2

            let layer = particlePool[nextParticleIndex % particlePool.count]
            nextParticleIndex = (nextParticleIndex + 1) % particlePool.count
            layer.removeAllAnimations()
            layer.bounds = CGRect(x: 0, y: 0, width: Self.pawSize, height: Self.pawSize)
            layer.path = Self.pawPath().cgPath
            layer.position = position
            layer.fillColor = accent.withAlphaComponent(0.9).cgColor
            layer.opacity = 0
            layer.isHidden = false
            layer.setAffineTransform(CGAffineTransform(rotationAngle: rotation))

            let begin = now + Double(t) * travelDuration
            let fadeDuration: CFTimeInterval = 0.62
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.95, 0.95, 0.0]
            opacity.keyTimes = [0, 0.08, 0.55, 1]
            opacity.duration = fadeDuration
            opacity.beginTime = begin
            opacity.fillMode = .backwards
            layer.add(opacity, forKey: "pawTrailOpacity")

            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.3, 1.0, 0.9]
            scale.keyTimes = [0, 0.24, 1]
            scale.duration = fadeDuration
            scale.beginTime = begin
            scale.fillMode = .backwards
            layer.add(scale, forKey: "pawTrailScale")
            particleTriggerCount += 1
        }
    }

    // MARK: - 几何

    /// 猫肩/猫爪 → 目标键帽中心的三次贝塞尔曲线：先略微上拱再落到键帽上方。
    static func armCurve(from start: CGPoint, to end: CGPoint) -> (path: UIBezierPath, curve: ArmCurve) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lift = max(16, min(72, abs(dx) * 0.20 + abs(dy) * 0.30))
        let c1 = CGPoint(x: start.x + dx * 0.30, y: start.y - lift * 0.30)
        let c2 = CGPoint(x: end.x - dx * 0.20, y: end.y - lift * 0.65)
        let curve = ArmCurve(p0: start, p1: c1, p2: c2, p3: end)
        let path = UIBezierPath()
        path.move(to: start)
        path.addCurve(to: end, controlPoint1: c1, controlPoint2: c2)
        return (path, curve)
    }

    /// 三次贝塞尔参数方程取点（用于沿路径布置爪印）。
    static func cubicPoint(_ curve: ArmCurve, t: CGFloat) -> CGPoint {
        let mt = 1 - t
        let a = mt * mt * mt
        let b = 3 * mt * mt * t
        let c = 3 * mt * t * t
        let d = t * t * t
        return CGPoint(
            x: a * curve.p0.x + b * curve.p1.x + c * curve.p2.x + d * curve.p3.x,
            y: a * curve.p0.y + b * curve.p1.y + c * curve.p2.y + d * curve.p3.y
        )
    }

    /// 三次贝塞尔切线（用于猫爪朝向与爪印旋转）。
    static func cubicTangent(_ curve: ArmCurve, t: CGFloat) -> CGPoint {
        let mt = 1 - t
        let dx = 3 * mt * mt * (curve.p1.x - curve.p0.x)
            + 6 * mt * t * (curve.p2.x - curve.p1.x)
            + 3 * t * t * (curve.p3.x - curve.p2.x)
        let dy = 3 * mt * mt * (curve.p1.y - curve.p0.y)
            + 6 * mt * t * (curve.p2.y - curve.p1.y)
            + 3 * t * t * (curve.p3.y - curve.p2.y)
        return CGPoint(x: dx, y: dy)
    }

    /// 13×13 单位框内的猫爪印（掌垫 + 4 个脚趾），也是末端猫爪的造型。
    static func pawPath() -> UIBezierPath {
        let path = UIBezierPath()
        path.append(UIBezierPath(ovalIn: CGRect(x: 3.0, y: 6.5, width: 7.0, height: 5.8)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 0.9, y: 4.4, width: 2.3, height: 2.9)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 3.4, y: 2.0, width: 2.4, height: 3.1)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 6.2, y: 2.0, width: 2.4, height: 3.1)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 8.9, y: 4.4, width: 2.2, height: 2.9)))
        return path
    }
}
