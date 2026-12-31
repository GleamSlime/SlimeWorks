import CoreGraphics
import Foundation

/// 吉祥物状态（PRD §3.4：待机 / 输入 / 退格 / 发送）。
enum MascotState: String, Equatable {
    case idle
    case typing
    case backspace
    case submit
}

/// 吉祥物纯逻辑状态机：不依赖 UIKit/QuartzCore，可独立单测。
///
/// 渲染层（`MascotView` / `MascotAnimator`）只读取 `state`、`eyeTarget`、`isSweating`、`blink`，
/// 并调用 `tick(nowMs:)` 推进时间；所有时间均为毫秒时间戳（注入以便测试确定性）。
struct MascotStateMachine {
    /// 最后一次输入后保持「输入/退格」状态并流汗的时长。
    static let idleTimeoutMs = 900
    /// 发送/选词后「发送」状态的保持时长，随后复位待机。
    static let submitHoldMs = 520
    /// 待机眨眼间隔与眨眼持续时长。
    static let blinkIntervalMs = 3200
    static let blinkDurationMs = 140

    private(set) var state: MascotState = .idle
    private(set) var lastInputAtMs: Int
    /// 最近一次按键中心在键盘区域内的归一化坐标（0...1），nil 表示无目标（回到平视）。
    private(set) var eyeTarget: CGPoint?
    private(set) var isSweating = false
    private(set) var blink = false
    private var nextBlinkAtMs: Int
    private var blinkEndsAtMs: Int = 0

    init(nowMs: Int = 0) {
        lastInputAtMs = nowMs
        nextBlinkAtMs = nowMs + Self.blinkIntervalMs
    }

    /// 普通按键按下：进入输入态、开始流汗、眼睛看向按键。
    @discardableResult
    mutating func handleKeyPress(target: CGPoint?, nowMs: Int) -> MascotState {
        state = .typing
        eyeTarget = target
        isSweating = true
        lastInputAtMs = nowMs
        blink = false
        return state
    }

    /// 退格按下：进入退格态（伸臂按删除键）。
    @discardableResult
    mutating func handleBackspace(target: CGPoint?, nowMs: Int) -> MascotState {
        state = .backspace
        eyeTarget = target
        isSweating = true
        lastInputAtMs = nowMs
        blink = false
        return state
    }

    /// 发送 / 选词确认：进入发送态，停止流汗；保持 `submitHoldMs` 后复位待机。
    @discardableResult
    mutating func handleSubmit(nowMs: Int) -> MascotState {
        state = .submit
        isSweating = false
        lastInputAtMs = nowMs
        blink = false
        return state
    }

    /// 清空组合串 / 取消输入：立即复位待机（眼睛回平视）。
    mutating func handleClear() {
        state = .idle
        isSweating = false
        eyeTarget = nil
        blink = false
    }

    /// 推进时间：超时回待机、发送保持结束复位、待机眨眼。返回本次是否有可见状态变化（供渲染层判断是否重绘）。
    @discardableResult
    mutating func tick(nowMs: Int) -> Bool {
        let previousState = state
        let previousBlink = blink
        let previousTarget = eyeTarget
        let previousSweating = isSweating

        if blink && nowMs >= blinkEndsAtMs {
            blink = false
        }
        switch state {
        case .typing, .backspace:
            if nowMs - lastInputAtMs >= Self.idleTimeoutMs {
                state = .idle
                isSweating = false
            }
        case .submit:
            if nowMs - lastInputAtMs >= Self.submitHoldMs {
                state = .idle
                eyeTarget = nil
            }
        case .idle:
            break
        }
        if nowMs >= nextBlinkAtMs {
            blink = true
            blinkEndsAtMs = nowMs + Self.blinkDurationMs
            nextBlinkAtMs = nowMs + Self.blinkIntervalMs
        }
        return state != previousState || blink != previousBlink || eyeTarget != previousTarget || isSweating != previousSweating
    }

    /// 将键盘内坐标归一化到 0...1（超出范围钳制），用于眼睛注视方向。
    static func normalizedTarget(point: CGPoint, in bounds: CGRect) -> CGPoint {
        guard bounds.width > 0, bounds.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let x = (point.x - bounds.minX) / bounds.width
        let y = (point.y - bounds.minY) / bounds.height
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }
}
