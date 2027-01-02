import QuartzCore
import UIKit

/// 黑猫吉祥物的「黑色手臂（手）伸出按压 + 灰色小爪印」动画器（Core Animation 自绘，不引入第三方依赖）。
///
/// 像素级参考视频：连接猫身体的那条粗黑线是猫的「手」——纯黑粗圆头手臂，无白芯、无主题色、无落点波纹。
/// 动画分解（单次按键）：
/// 1. 黑色手臂沿三次贝塞尔曲线从猫身体一侧快速伸向目标键帽中心；
/// 2. 末端黑色小爪沿曲线移动并在落点做一次下压弹跳；
/// 3. 按键附近留下少量灰色小爪印，依次淡入、停留、缩小消散；
/// 4. 手臂保持片刻后淡出回缩。
///
/// 内存治理：
/// - 固定 4 个专属图层（手臂、内芯、猫爪、落点波纹）+ 最多 8 个爪印粒子复用池，绝不新增图层；
/// - `releaseParticleCaches()` 在内存告警时移除粒子池，此后只保留手臂/猫爪描边；
/// - `isReducedMotion == true` 时不产生任何手臂/猫爪/粒子动画。
/// 拍键阶段：idle（无手臂）→ holding（爪按在键上，等手指抬起）→ retracting（甩尾回收）。
private enum StrikePhase {
    case idle
    case holding
    case retracting
}

/// 单手通道：每只手独立的 4 个专属图层（手臂、内芯、猫爪、落点波纹）与拍键阶段/代际号。
/// 左右手各一条通道，因此双指同时按住左右两个键时两只手能同时伸出、互不覆盖。
private final class ArmChannel {
    let hand: MascotHand
    let armLayer = CAShapeLayer()
    let armCoreLayer = CAShapeLayer()
    let pawLayer = CAShapeLayer()
    let impactLayer = CAShapeLayer()
    var phase: StrikePhase = .idle
    /// 出击代际号：每次 `triggerArm` / `cancelAll` 递增。`releaseArm` 的完成块只允许清理
    /// 「同一代」的出击——否则上一轮的回收收尾（~0.19s 后触发）会把紧接着按下的新手臂
    /// 误清掉并把 phase 归零（快速连按 / 长按退格时稳定出现丢臂与闲置手）。
    var generation = 0
    var from: CGPoint = .zero
    var to: CGPoint = .zero
    var extendPath: UIBezierPath?

    init(hand: MascotHand) {
        self.hand = hand
    }
}

final class MascotAnimator {
    static let maxParticles = 8
    static let particlesPerTrigger = 6
    /// 黑色手臂线宽（参考 cat-keyboard pawStrokeWidth 6.8×scale0.94 ≈ 6.4pt，与吉祥物短臂一致）。
    static let armLineWidth: CGFloat = 6.4
    static let armCoreWidth: CGFloat = 0.1
    /// 参考黑猫本体色（CatSkin.black bodyColor）。
    static let handColor = UIColor(hex: "#141518") ?? UIColor.black
    /// 按键时出现在键帽附近的灰色小爪印。
    static let pawPrintColor = UIColor(hex: "#8E8E93") ?? UIColor.systemGray
    private static let pawSize: CGFloat = 13
    private static let impactSize: CGFloat = 22

    struct ArmCurve {
        let p0: CGPoint
        let p1: CGPoint
        let p2: CGPoint
        let p3: CGPoint
    }

    private weak var hostLayer: CALayer?
    /// 左右手各一条独立通道（每通道 4 个专属图层：手臂、内芯、猫爪、落点波纹）。
    private let leftChannel = ArmChannel(hand: .left)
    private let rightChannel = ArmChannel(hand: .right)
    private var channels: [ArmChannel] { [leftChannel, rightChannel] }
    private var particlePool: [CAShapeLayer] = []
    private var nextParticleIndex = 0
    private var didAttach = false

    private func channel(for hand: MascotHand) -> ArmChannel {
        hand == .left ? leftChannel : rightChannel
    }

    private(set) var isReducedMotion = false
    private(set) var cachesReleased = false
    private(set) var armTriggerCount = 0
    private(set) var particleTriggerCount = 0

    /// 当前常驻图层数（左右手各 4：手臂 + 内芯 + 猫爪 + 落点波纹，共 8；外加爪印粒子池），用于内存回归检查。
    var residentLayerCount: Int { (didAttach ? 8 : 0) + particlePool.count }

    // MARK: - 挂载

    /// 挂载到宿主图层（KeyboardView 顶层的 effectLayer）；重复调用安全。
    func attach(to layer: CALayer) {
        if didAttach && hostLayer === layer { return }
        detach()
        hostLayer = layer
        for ch in channels {
            configureArmLayer(ch.armLayer, lineWidth: Self.armLineWidth)
            configureArmLayer(ch.armCoreLayer, lineWidth: Self.armCoreWidth)
            ch.armCoreLayer.shadowOpacity = 0
            ch.armCoreLayer.strokeColor = UIColor.clear.cgColor
            ch.armCoreLayer.isHidden = true

            ch.pawLayer.bounds = CGRect(x: 0, y: 0, width: Self.pawSize, height: Self.pawSize)
            ch.pawLayer.path = Self.pawPath().cgPath
            ch.pawLayer.strokeColor = UIColor.clear.cgColor
            ch.pawLayer.lineWidth = 0
            ch.pawLayer.shadowOpacity = 0.25
            ch.pawLayer.shadowRadius = 1.5
            ch.pawLayer.shadowOffset = .zero
            ch.pawLayer.opacity = 0
            ch.pawLayer.actions = Self.staticActions()

            ch.impactLayer.bounds = CGRect(x: 0, y: 0, width: Self.impactSize, height: Self.impactSize)
            ch.impactLayer.path = UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: Self.impactSize - 6, height: Self.impactSize - 6)).cgPath
            ch.impactLayer.fillColor = UIColor.clear.cgColor
            ch.impactLayer.lineWidth = 1.6
            ch.impactLayer.opacity = 0
            ch.impactLayer.actions = Self.staticActions()
        }

        for ch in channels {
            for layer in [ch.armLayer, ch.armCoreLayer, ch.pawLayer, ch.impactLayer] {
                layer.removeFromSuperlayer()
                layer.opacity = 0
                layer.removeAllAnimations()
            }
            hostLayer?.addSublayer(ch.armLayer)
            hostLayer?.addSublayer(ch.armCoreLayer)
            hostLayer?.addSublayer(ch.pawLayer)
            hostLayer?.addSublayer(ch.impactLayer)
        }
        didAttach = true
        if !cachesReleased { ensureParticlePool() }
    }

    private func configureArmLayer(_ layer: CAShapeLayer, lineWidth: CGFloat) {
        layer.fillColor = UIColor.clear.cgColor
        layer.strokeColor = Self.handColor.cgColor
        layer.lineWidth = lineWidth
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.opacity = 0
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1.5)
        layer.actions = Self.staticActions()
    }

    func detach() {
        cancelAll()
        for ch in channels {
            for layer in [ch.armLayer, ch.armCoreLayer, ch.pawLayer, ch.impactLayer] {
                layer.removeAllAnimations()
                layer.removeFromSuperlayer()
            }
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
            layer.fillColor = Self.pawPrintColor.cgColor
            layer.opacity = 0
            layer.actions = Self.staticActions()
            host.addSublayer(layer)
            particlePool.append(layer)
        }
        reorderSublayers(in: host)
    }

    /// 保持 z 序：爪印粒子在最底层，其上为黑色手臂与末端猫爪。
    private func reorderSublayers(in host: CALayer) {
        for layer in particlePool { host.addSublayer(layer) }
        for ch in channels {
            for layer in [ch.armLayer, ch.armCoreLayer, ch.pawLayer, ch.impactLayer] { host.addSublayer(layer) }
        }
    }

    private static func staticActions() -> [String: any CAAction] {
        ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "opacity": NSNull(),
         "transform": NSNull(), "hidden": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull(),
         "strokeEnd": NSNull(), "lineWidth": NSNull(), "shadowOpacity": NSNull()]
    }

    // MARK: - 触发 / 保持 / 回收

    /// 手臂甩尾回收参考：38ms 出击后爪保持在键上，直到手指抬起（`releaseArm(hand:)`）才沿二次贝塞尔
    /// 甩尾弧线收回；连发键每次输出调用 `pulsePaw(hand:)` 做按压弹跳。

    func setReducedMotion(_ reduced: Bool) {
        isReducedMotion = reduced
        if reduced { cancelAll() }
    }

    /// 从指定手的猫肩向目标键帽中心伸出黑色手臂（~60ms 强 easeOut 出击）：末端黑色小爪落键按压、
    /// 沿线+落点留下灰色小爪印，随后**爪保持按在键上**，直到 `releaseArm(hand:)` 才回收。
    /// 左右手各走独立通道：双指同时按住左右两个键时两只手同时伸出、互不覆盖。
    func triggerArm(
        hand: MascotHand,
        from start: CGPoint,
        to end: CGPoint,
        accent: UIColor,
        duration: CFTimeInterval = 0.06
    ) {
        guard !isReducedMotion, let host = hostLayer else { return }
        armTriggerCount += 1
        let hostBounds = host.bounds
        let built = Self.armCurve(from: start, to: end)
        let ch = channel(for: hand)

        ch.phase = .holding
        ch.generation += 1
        ch.from = start
        ch.to = end
        ch.extendPath = built.path

        ch.armLayer.frame = hostBounds
        ch.armCoreLayer.isHidden = true
        ch.armLayer.removeAllAnimations()
        ch.armCoreLayer.removeAllAnimations()
        ch.armLayer.path = built.path.cgPath
        ch.armLayer.strokeColor = accent.cgColor
        ch.armLayer.shadowColor = UIColor.black.cgColor
        // 模型值 1：出击动画结束后手臂保持可见（不再自动淡出）。
        ch.armLayer.strokeEnd = 1
        ch.armLayer.opacity = 1
        let stroke = CABasicAnimation(keyPath: "strokeEnd")
        stroke.fromValue = 0
        stroke.toValue = 1
        stroke.duration = duration
        stroke.timingFunction = CAMediaTimingFunction(name: .easeOut)
        stroke.isRemovedOnCompletion = true
        ch.armLayer.add(stroke, forKey: "armStroke")
        let armIn = CABasicAnimation(keyPath: "opacity")
        armIn.fromValue = 0
        armIn.toValue = 1
        armIn.duration = duration * 0.5
        armIn.isRemovedOnCompletion = true
        ch.armLayer.add(armIn, forKey: "armIn")

        // 无白芯、无落点波纹：保持 impact 层静止隐藏。
        ch.impactLayer.removeAllAnimations()
        ch.impactLayer.opacity = 0

        animatePawLanding(channel: ch, curve: built.curve, path: built.path, to: end, accent: accent, duration: duration)
        if !cachesReleased, particlePool.isEmpty { ensureParticlePool() }
        spawnPawTrail(curve: built.curve, accent: accent, travelDuration: duration)
        // 落点爪印：猫爪落到键帽中心的瞬间，在点击位置原地弹出 2 枚小爪印。
        spawnLandingPrints(at: end, landDelay: duration)
    }

    /// 末端黑色小爪沿出击路径落到键帽中心并保持（不自动回收）。
    private func animatePawLanding(
        channel ch: ArmChannel,
        curve: ArmCurve,
        path: UIBezierPath,
        to end: CGPoint,
        accent: UIColor,
        duration: CFTimeInterval
    ) {
        let pawLayer = ch.pawLayer
        pawLayer.removeAllAnimations()
        pawLayer.isHidden = false
        pawLayer.bounds = CGRect(x: 0, y: 0, width: Self.pawSize, height: Self.pawSize)
        pawLayer.path = Self.pawPath().cgPath
        pawLayer.fillColor = accent.cgColor
        pawLayer.shadowColor = UIColor.black.cgColor
        pawLayer.position = end
        pawLayer.opacity = 1
        pawLayer.setAffineTransform(.identity)

        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path.cgPath
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        move.fillMode = .backwards
        move.isRemovedOnCompletion = true
        pawLayer.add(move, forKey: "pawMove")

        let startTangent = Self.cubicTangent(curve, t: 0.02)
        let endTangent = Self.cubicTangent(curve, t: 0.98)
        let startRotation = atan2(startTangent.y, startTangent.x) + .pi / 2
        let endRotation = atan2(endTangent.y, endTangent.x) + .pi / 2
        let rotate = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        rotate.values = [startRotation, endRotation]
        rotate.duration = duration
        rotate.timingFunction = CAMediaTimingFunction(name: .easeOut)
        rotate.isRemovedOnCompletion = true
        pawLayer.add(rotate, forKey: "pawRotate")

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0
        opacity.toValue = 1
        opacity.duration = duration * 0.4
        opacity.isRemovedOnCompletion = true
        pawLayer.add(opacity, forKey: "pawOpacity")

        // 落键按压弹跳：到位后快速下压回弹（1 → 1.18 → 0.94 → 1）。
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.4, 1.0, 1.18, 0.94, 1.0]
        scale.keyTimes = [0, 0.7, 0.82, 0.92, 1]
        scale.duration = duration
        scale.isRemovedOnCompletion = true
        pawLayer.add(scale, forKey: "pawScale")
    }

    /// 指定手的手指抬起：爪沿二次贝塞尔甩尾弧线收回猫肩下方（参考 `CatOverlayView` retract 相位，
    /// 垂直于回收方向的甩尾弯曲 + smoothstep 缓动），随后该手的手臂与爪淡出。另一只手不受影响。
    func releaseArm(hand: MascotHand) {
        let ch = channel(for: hand)
        guard ch.phase == .holding, hostLayer != nil, let extendPath = ch.extendPath else {
            cancelChannel(ch)
            return
        }
        ch.phase = .retracting
        let generation = ch.generation
        let start = ch.from
        let end = ch.to
        let armLayer = ch.armLayer
        let pawLayer = ch.pawLayer
        // 静息垂点：猫肩正下方 ~26pt（与吉祥物垂臂末端一致）。
        let restTip = CGPoint(x: start.x, y: start.y + 26.0)
        let whipSign: CGFloat = end.x < start.x ? -1 : 1
        let mid = CGPoint(x: (start.x + restTip.x) * 0.5, y: (start.y + restTip.y) * 0.5)
        let dx = restTip.x - start.x
        let dy = restTip.y - start.y
        let len = max(1.0, hypot(dx, dy))
        let nx = -dy / len
        let ny = dx / len
        let bend = min(24.0, len * 0.30) * whipSign
        let ctrl = CGPoint(x: mid.x + nx * bend, y: mid.y + ny * bend)

        let retract = UIBezierPath()
        retract.move(to: start)
        retract.addQuadCurve(to: restTip, controlPoint: ctrl)

        let duration: CFTimeInterval = 0.13
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else { return }
            let target = self.channel(for: hand)
            // 已被新一次出击/取消取代：收尾交给新一轮，绝不能清掉它的手臂或归零 phase。
            guard target.generation == generation else { return }
            target.phase = .idle
            target.armLayer.removeAllAnimations()
            target.armLayer.path = nil
            target.armLayer.opacity = 0
            target.pawLayer.removeAllAnimations()
            target.pawLayer.opacity = 0
            target.pawLayer.setAffineTransform(.identity)
        }

        // 手臂形状：出击弧线 → 甩尾回收弧线（同控制点数的 path morph）。
        let armMorph = CABasicAnimation(keyPath: "path")
        armMorph.fromValue = extendPath.cgPath
        armMorph.toValue = retract.cgPath
        armMorph.duration = duration
        armMorph.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        armMorph.isRemovedOnCompletion = false
        armMorph.fillMode = .forwards
        armLayer.add(armMorph, forKey: "armRetract")

        // 爪沿回收路径回到静息垂点（从当前呈现位置起步，避免快捷点按时跳变）。
        let currentPos = pawLayer.presentation()?.position ?? end
        let pawReturn = CAKeyframeAnimation(keyPath: "position")
        pawReturn.values = [currentPos, ctrl, restTip]
        pawReturn.duration = duration
        pawReturn.timingFunction = CAMediaTimingFunction(name: .easeIn)
        pawReturn.isRemovedOnCompletion = false
        pawReturn.fillMode = .forwards
        pawLayer.add(pawReturn, forKey: "pawReturn")

        let pawOut = CABasicAnimation(keyPath: "opacity")
        pawOut.fromValue = 1
        pawOut.toValue = 0
        pawOut.beginTime = CACurrentMediaTime() + duration
        pawOut.duration = 0.06
        pawOut.isRemovedOnCompletion = false
        pawOut.fillMode = .forwards
        pawLayer.add(pawOut, forKey: "pawOut")

        let armOut = CABasicAnimation(keyPath: "opacity")
        armOut.fromValue = 1
        armOut.toValue = 0
        armOut.beginTime = CACurrentMediaTime() + duration
        armOut.duration = 0.06
        armOut.isRemovedOnCompletion = false
        armOut.fillMode = .forwards
        armLayer.add(armOut, forKey: "armOut")

        CATransaction.commit()
    }

    /// 连发键（退格/空格长按）每次输出的按压物理：指定手的爪在键上快速下压回弹一次，并原地补落点爪印。
    func pulsePaw(hand: MascotHand) {
        let ch = channel(for: hand)
        guard ch.phase == .holding else { return }
        let pawLayer = ch.pawLayer
        let dip = CAKeyframeAnimation(keyPath: "transform.translation.y")
        dip.values = [0, 2.6, 0]
        dip.keyTimes = [0, 0.4, 1]
        dip.duration = 0.10
        dip.isRemovedOnCompletion = true
        pawLayer.add(dip, forKey: "pawDip")

        let squash = CAKeyframeAnimation(keyPath: "transform.scale")
        squash.values = [1.0, 1.14, 0.94, 1.0]
        squash.keyTimes = [0, 0.35, 0.7, 1]
        squash.duration = 0.10
        squash.isRemovedOnCompletion = true
        pawLayer.add(squash, forKey: "pawSquash")

        spawnLandingPrints(at: ch.to, landDelay: 0.02)
    }

    private func cancelChannel(_ ch: ArmChannel) {
        ch.phase = .idle
        ch.generation += 1
        ch.extendPath = nil
        for layer in [ch.armLayer, ch.armCoreLayer, ch.pawLayer, ch.impactLayer] {
            layer.removeAllAnimations()
            layer.opacity = 0
            layer.setAffineTransform(.identity)
        }
    }

    /// 立即停止并隐藏两只手的全部手臂、猫爪、波纹与全部爪印（切换键盘/清空/退场时调用）。
    func cancelAll() {
        for ch in channels { cancelChannel(ch) }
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
        for ch in channels {
            for layer in [ch.armLayer, ch.armCoreLayer, ch.pawLayer, ch.impactLayer] {
                layer.removeAllAnimations()
                layer.opacity = 0
            }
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
            let begin = now + Double(t) * travelDuration
            activateParticle(at: position, rotation: rotation, beginTime: begin, life: 0.62)
        }
    }

    /// 落点爪印：猫爪落到键帽中心瞬间，在点击位置左右原地弹出 2 枚小爪印。
    private func spawnLandingPrints(at point: CGPoint, landDelay: CFTimeInterval) {
        guard !cachesReleased, !particlePool.isEmpty else { return }
        let now = CACurrentMediaTime()
        for index in 0..<2 {
            let side: CGFloat = index == 0 ? -1 : 1
            let position = CGPoint(x: point.x + side * 4.5, y: point.y + 1.5)
            let rotation = CGFloat.random(in: -0.32...0.32)
            activateParticle(at: position, rotation: rotation, beginTime: now + landDelay, life: 0.55)
        }
    }

    /// 激活一枚爪印粒子：淡入 → 停留 → 缩小消散（固定池复用，不新增图层）。
    private func activateParticle(at position: CGPoint, rotation: CGFloat, beginTime: CFTimeInterval, life: CFTimeInterval) {
        guard !particlePool.isEmpty else { return }
        let target = particlePool[nextParticleIndex % particlePool.count]
        nextParticleIndex = (nextParticleIndex + 1) % particlePool.count
        target.removeAllAnimations()
        target.bounds = CGRect(x: 0, y: 0, width: Self.pawSize, height: Self.pawSize)
        target.path = Self.pawPath().cgPath
        target.position = position
        target.fillColor = Self.pawPrintColor.withAlphaComponent(0.9).cgColor
        target.opacity = 0
        target.isHidden = false
        target.setAffineTransform(CGAffineTransform(rotationAngle: rotation))

        let fadeDuration: CFTimeInterval = life
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.0, 0.95, 0.95, 0.0]
        opacity.keyTimes = [0, 0.08, 0.55, 1]
        opacity.duration = fadeDuration
        opacity.beginTime = beginTime
        opacity.fillMode = .backwards
        target.add(opacity, forKey: "pawTrailOpacity")

        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.3, 1.0, 0.9]
        scale.keyTimes = [0, 0.24, 1]
        scale.duration = fadeDuration
        scale.beginTime = beginTime
        scale.fillMode = .backwards
        target.add(scale, forKey: "pawTrailScale")
        particleTriggerCount += 1
    }

    // MARK: - 几何

    /// 猫肩/猫爪 → 目标键帽中心的浅弧三次贝塞尔：贴着键面走的「滑翔」弧线（先沿出膛方向平伸、
    /// 后段下沉落键），绝不高架桥式拱起——弦长仅 ~10% 的轻微弯度（参考用户标注的期望曲线）。
    static func armCurve(from start: CGPoint, to end: CGPoint) -> (path: UIBezierPath, curve: ArmCurve) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        // 控制点几乎贴住弦：c1 沿弦 45% 且只抬 ~8% 弦长，c2 距终点 12% 且压低，形成先平后沉的浅 S 弧。
        let c1 = CGPoint(x: start.x + dx * 0.45, y: start.y + dy * 0.10)
        let c2 = CGPoint(x: end.x - dx * 0.12, y: end.y - dy * 0.30)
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
