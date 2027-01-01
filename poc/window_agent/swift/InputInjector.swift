// InputInjector.swift
// macOS 输入注入：从 stdin 读取 NDJSON 输入事件（与 Rust 侧 InputEvent 同构），
// 将归一化窗口坐标换算为屏幕坐标并用 CGEvent 注入。需要「辅助功能」权限。

import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

let inputPermissionExitCode: Int32 = 4

/// 输出一行 JSON 到 stdout（供 Rust 侧解析回执）。
func emitInputLine(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
    var line = data
    line.append(0x0A)
    FileHandle.standardOutput.write(line)
}

struct TargetWindowBounds {
    var frame: CGRect
    var pid: pid_t
}

/// 通过窗口列表查询目标窗口的屏幕位置（全局左上原点，单位 point）。
func queryWindowBounds(_ windowId: UInt32) -> TargetWindowBounds? {
    let options: CGWindowListOption = [.optionIncludingWindow]
    guard let list = CGWindowListCopyWindowInfo(options, CGWindowID(windowId)) as? [[String: Any]] else {
        return nil
    }
    for info in list {
        guard let number = info[kCGWindowNumber as String] as? UInt32, number == windowId else { continue }
        guard let bounds = info[kCGWindowBounds as String] as? [String: Any] else { continue }
        let x = (bounds["X"] as? NSNumber)?.doubleValue ?? 0
        let y = (bounds["Y"] as? NSNumber)?.doubleValue ?? 0
        let w = (bounds["Width"] as? NSNumber)?.doubleValue ?? 0
        let h = (bounds["Height"] as? NSNumber)?.doubleValue ?? 0
        guard w >= 2, h >= 2 else { return nil }
        let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
        return TargetWindowBounds(frame: CGRect(x: x, y: y, width: w, height: h), pid: pid)
    }
    return nil
}

func clampUnit(_ value: Double) -> Double {
    return min(1.0, max(0.0, value))
}

func mouseButtonInfo(_ name: String) -> (down: CGEventType, up: CGEventType, button: CGMouseButton)? {
    switch name {
    case "left":
        return (.leftMouseDown, .leftMouseUp, .left)
    case "right":
        return (.rightMouseDown, .rightMouseUp, .right)
    case "middle":
        return (.otherMouseDown, .otherMouseUp, .center)
    default:
        return nil
    }
}

func modifierFlags(_ names: [String]) -> CGEventFlags {
    var flags: CGEventFlags = []
    for name in names {
        switch name {
        case "shift": flags.insert(.maskShift)
        case "ctrl": flags.insert(.maskControl)
        case "alt": flags.insert(.maskAlternate)
        case "meta": flags.insert(.maskCommand)
        default: break
        }
    }
    return flags
}

/// 输入注入主循环。返回进程退出码。
func runInputInjector(_ args: [String]) -> Int32 {
    var windowId: UInt32 = 0
    var dryRun = false
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--window-id":
            i += 1
            guard i < args.count, let value = UInt32(args[i]) else {
                writeStderr("invalid --window-id for input")
                return 2
            }
            windowId = value
        case "--dry-run":
            dryRun = true
        default:
            writeStderr("unknown option for input: \(args[i])")
            return 2
        }
        i += 1
    }
    guard windowId != 0 else {
        writeStderr("input requires --window-id")
        return 2
    }

    let trusted = CGPreflightPostEventAccess()
    if !trusted && !dryRun {
        // 不静默假装注入成功：明确返回权限错误，由 Rust 侧决定降级 dry-run 并告知控制端。
        emitInputLine([
            "event": "error",
            "code": "accessibility_denied",
            "message": "辅助功能权限未授予：请在 系统设置 > 隐私与安全性 > 辅助功能 中授权后重试",
        ])
        return inputPermissionExitCode
    }

    let source = CGEventSource(stateID: .hidSystemState)
    var lastActivation = Date.distantPast
    var lastPoint: CGPoint?
    emitInputLine([
        "event": "ready",
        "window_id": windowId,
        "dry_run": dryRun,
        "accessibility_granted": trusted,
    ])

    func activateIfNeeded(_ bounds: TargetWindowBounds) {
        guard let app = NSRunningApplication(processIdentifier: bounds.pid), !app.isActive else { return }
        // 限制激活频率，避免每个事件都抢焦点。
        if Date().timeIntervalSince(lastActivation) < 0.3 { return }
        lastActivation = Date()
        app.activate(options: [.activateIgnoringOtherApps])
        usleep(20_000)
    }

    func post(_ event: CGEvent?) {
        guard !dryRun else { return }
        event?.post(tap: .cghidEventTap)
    }

    while let line = readLine(strippingNewline: true) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { continue }
        guard let data = trimmed.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = event["type"] as? String else {
            emitInputLine(["event": "error", "code": "bad_event", "message": "invalid input event JSON"])
            continue
        }

        guard let bounds = queryWindowBounds(windowId) else {
            emitInputLine(["event": "error", "code": "window_not_found", "type": type])
            continue
        }
        let frame = bounds.frame
        func point() -> CGPoint {
            let u = clampUnit((event["u"] as? NSNumber)?.doubleValue ?? 0)
            let v = clampUnit((event["v"] as? NSNumber)?.doubleValue ?? 0)
            return CGPoint(x: frame.minX + CGFloat(u) * frame.width,
                           y: frame.minY + CGFloat(v) * frame.height)
        }
        func moveCursor(_ target: CGPoint) {
            guard lastPoint != target else { return }
            let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)
            post(move)
            lastPoint = target
        }

        switch type {
        case "mouse_move":
            let target = point()
            moveCursor(target)
        case "mouse_button":
            let buttonName = (event["button"] as? String) ?? "left"
            guard let info = mouseButtonInfo(buttonName) else {
                emitInputLine(["event": "error", "code": "bad_button", "button": buttonName])
                continue
            }
            let down = (event["down"] as? Bool) ?? false
            let target = point()
            if down {
                activateIfNeeded(bounds)
                // 先用 mouseMoved 定位，再发按键事件，减少“点在旧鼠标位置”的偏差。
                lastPoint = nil
                moveCursor(target)
                let press = CGEvent(mouseEventSource: source, mouseType: info.down, mouseCursorPosition: target, mouseButton: info.button)
                press?.setIntegerValueField(.mouseEventClickState, value: 1)
                post(press)
            } else {
                let release = CGEvent(mouseEventSource: source, mouseType: info.up, mouseCursorPosition: target, mouseButton: info.button)
                release?.setIntegerValueField(.mouseEventClickState, value: 1)
                post(release)
                lastPoint = target
            }
        case "scroll":
            let target = point()
            lastPoint = nil
            moveCursor(target)
            let dx = (event["dx"] as? NSNumber)?.doubleValue ?? 0
            let dy = (event["dy"] as? NSNumber)?.doubleValue ?? 0
            let scroll = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)
            post(scroll)
        case "key":
            let keycode = (event["keycode"] as? NSNumber)?.uint16Value ?? 0
            let down = (event["down"] as? Bool) ?? false
            let modifiers = (event["modifiers"] as? [String]) ?? []
            if down { activateIfNeeded(bounds) }
            let keyEvent = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keycode), keyDown: down)
            keyEvent?.flags = modifierFlags(modifiers)
            post(keyEvent)
        case "text":
            let text = (event["text"] as? String) ?? ""
            if text.isEmpty { continue }
            activateIfNeeded(bounds)
            let units = Array(text.utf16)
            if let downEvent = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                units.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress {
                        downEvent.keyboardSetUnicodeString(stringLength: units.count, unicodeString: base)
                    }
                }
                post(downEvent)
            }
            if let upEvent = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                units.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress {
                        upEvent.keyboardSetUnicodeString(stringLength: units.count, unicodeString: base)
                    }
                }
                post(upEvent)
            }
        default:
            emitInputLine(["event": "error", "code": "unknown_type", "type": type])
            continue
        }
        emitInputLine(["event": dryRun ? "dry_run" : "injected", "type": type])
    }
    return 0
}
