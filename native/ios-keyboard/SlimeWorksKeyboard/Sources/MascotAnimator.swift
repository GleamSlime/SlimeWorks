import QuartzCore
import UIKit

/// 黑猫吉祥物的「长臂描边 + 爪印粒子」动画器（Core Animation 自绘，不引入第三方依赖）。
///
/// 内存治理：
/// - 仅 1 条手臂 `CAShapeLayer` + 固定 8 个粒子 `CAShapeLayer` 组成的复用池（`maxParticles`），
///   每次触发只重设几何与动画，绝不新增图层；图层数有硬上限。
/// - `releaseParticleCaches()` 在内存告警时移除并释放粒子池；此后不再生成粒子（降级）。
/// - `isReducedMotion == true` 时不产生任何手臂/粒子动画。
final class MascotAnimator {
    static let maxParticles = 8
    static let particlesPerTrigger = 5
    static let armLineWidth: CGFloat = 3.2
    private static let pawSize: CGFloat = 10

    struct ArmCurve {
        let p0: CGPoint
        let p1: CGPoint
        let p2: CGPoint
        let p3: CGPoint
    }

    private weak var hostLayer: CALayer?
    private let armLayer = CAShapeLayer()
    private var particlePool: [CAShapeLayer] = []
    private var nextParticleIndex = 0
    private var didAttach = false

    private(set) var isReducedMotion = false
    private(set) var cachesReleased = false
    private(set) var armTriggerCount = 0
    private(set) var particleTriggerCount = 0

    /// 当前常驻图层数（手臂 + 粒子池），用于内存回归检查。
    var residentLayerCount: Int { (didAttach ? 1 : 0) + particlePool.count }

    // MARK: - 挂载

    /// 挂载到宿主图层（KeyboardView 顶层的 effectLayer）；重复调用安全。
    func attach(to layer: CALayer) {
        if didAttach && hostLayer === layer { return }
        detach()
        hostLayer = layer
        armLayer.fillColor = UIColor.clear.cgColor
        armLayer.strokeColor = UIColor.white.cgColor
        armLayer.lineWidth = Self.armLineWidth
        armLayer.lineCap = .round
        armLayer.lineJoin = .round
        armLayer.opacity = 0
        armLayer.shadowOpacity = 0.55
        armLayer.shadowRadius = 4
        armLayer.shadowOffset = .zero
        armLayer.actions = Self.staticActions()
        layer.addSublayer(armLayer)
        didAttach = true
        if !cachesReleased { ensureParticlePool() }
    }

    func detach() {
        cancelAll()
        armLayer.removeFromSuperlayer()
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
        // 手臂在粒子下方：每次重建池后把手臂移到最上层之下（粒子之上不再调整，保持简单）。
        if armLayer.superlayer === host {
            host.insertSublayer(armLayer, below: particlePool.first)
        }
    }

    private static func staticActions() -> [String: any CAAction] {
        ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "opacity": NSNull(),
         "transform": NSNull(), "hidden": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull()]
    }

    // MARK: - 触发

    func setReducedMotion(_ reduced: Bool) {
        isReducedMotion = reduced
        if reduced { cancelAll() }
    }

    /// 从猫肩锚点向目标键帽中心生成贝塞尔曲线手臂描边动画，并沿路径生成爪印粒子。
    func triggerArm(
        from start: CGPoint,
        to end: CGPoint,
        accent: UIColor,
        duration: CFTimeInterval = 0.14,
        hold: CFTimeInterval = 0.06,
        fade: CFTimeInterval = 0.18
    ) {
        guard !isReducedMotion, let host = hostLayer else { return }
        armTriggerCount += 1
        armLayer.frame = host.bounds
        let built = Self.armCurve(from: start, to: end)
        armLayer.removeAllAnimations()
        armLayer.path = built.path.cgPath
        armLayer.strokeColor = accent.cgColor
        armLayer.shadowColor = accent.cgColor
        armLayer.opacity = 0

        let total = duration + hold + fade
        let stroke = CABasicAnimation(keyPath: "strokeEnd")
        stroke.fromValue = 0
        stroke.toValue = 1
        stroke.duration = duration
        stroke.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.0, 1.0, 1.0, 0.0]
        opacity.keyTimes = [0, 0.08, NSNumber(value: (duration + hold) / total), 1]
        opacity.duration = total

        let group = CAAnimationGroup()
        group.animations = [stroke, opacity]
        group.duration = total
        group.isRemovedOnCompletion = true
        armLayer.add(group, forKey: "arm")

        guard !cachesReleased else {
            // 内存告警后不再生成粒子，仅保留单层手臂描边。
            return
        }
        if particlePool.isEmpty { ensureParticlePool() }
        spawnParticles(curve: built.curve, accent: accent)
    }

    /// 立即停止并隐藏手臂与全部粒子（切换键盘/清空/退场时调用）。
    func cancelAll() {
        armLayer.removeAllAnimations()
        armLayer.opacity = 0
        for layer in particlePool {
            layer.removeAllAnimations()
            layer.opacity = 0
        }
    }

    /// 内存告警：释放粒子池图层并禁止后续生成（降级为无粒子）。
    func releaseParticleCaches() {
        cachesReleased = true
        for layer in particlePool {
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
        }
        particlePool.removeAll()
        nextParticleIndex = 0
        armLayer.removeAllAnimations()
        armLayer.opacity = 0
    }

    // MARK: - 粒子

    private func spawnParticles(curve: ArmCurve, accent: UIColor) {
        guard !particlePool.isEmpty else { return }
        let now = CACurrentMediaTime()
        for index in 0..<Self.particlesPerTrigger {
            let t = 0.22 + 0.72 * (Double(index) + 0.5) / Double(Self.particlesPerTrigger)
            let point = Self.cubicPoint(curve, t: CGFloat(t))
            let layer = particlePool[nextParticleIndex % particlePool.count]
            nextParticleIndex = (nextParticleIndex + 1) % particlePool.count
            layer.removeAllAnimations()
            layer.bounds = CGRect(x: 0, y: 0, width: Self.pawSize, height: Self.pawSize)
            layer.position = point
            layer.fillColor = accent.withAlphaComponent(0.85).cgColor
            layer.opacity = 0
            layer.isHidden = false

            let delay = Double(index) * 0.04
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0.0, 0.95, 0.0]
            opacity.keyTimes = [0, 0.15, 1]
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.45, 1.0, 1.35]
            scale.keyTimes = [0, 0.3, 1]
            let group = CAAnimationGroup()
            group.animations = [opacity, scale]
            group.beginTime = now + delay
            group.duration = 0.46
            group.fillMode = .backwards
            group.isRemovedOnCompletion = true
            layer.add(group, forKey: "paw")
            particleTriggerCount += 1
        }
    }

    // MARK: - 几何

    /// 猫肩 → 目标键帽中心的三次贝塞尔曲线：先向上拱起再落向键帽。
    static func armCurve(from start: CGPoint, to end: CGPoint) -> (path: UIBezierPath, curve: ArmCurve) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lift = max(14, min(46, abs(dx) * 0.18 + abs(dy) * 0.28))
        let c1 = CGPoint(x: start.x + dx * 0.30, y: start.y - lift)
        let c2 = CGPoint(x: end.x - dx * 0.12, y: end.y - max(8, lift * 0.55))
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

    /// 10×10 单位框内的爪印（掌垫 + 4 个脚趾）。
    static func pawPath() -> UIBezierPath {
        let path = UIBezierPath()
        path.append(UIBezierPath(ovalIn: CGRect(x: 2.3, y: 4.5, width: 5.4, height: 4.4)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 0.5, y: 2.9, width: 2.2, height: 2.5)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 2.6, y: 1.1, width: 2.2, height: 2.6)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 5.2, y: 1.1, width: 2.2, height: 2.6)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 7.3, y: 2.9, width: 2.2, height: 2.5)))
        return path
    }
}
