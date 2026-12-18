// CLI.swift
// macOS helper 命令行入口：permission / list / capture。

import Foundation
import ScreenCaptureKit
import VideoToolbox
import CoreMedia
import CoreVideo
import CoreGraphics
import AppKit

let helperVersion = "0.1.0"
let permissionExitCode: Int32 = 3

func printJSON(_ object: Any) throws {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([0x0A]))
}

func writeStderr(_ text: String) {
    if let data = (text + "\n").data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

func screenRecordingGranted() -> Bool {
    return CGPreflightScreenCaptureAccess()
}

func permissionHint() -> String {
    return "屏幕录制权限未授予：请在 系统设置 > 隐私与安全性 > 屏幕与系统音频录制 中授权当前终端/宿主 App（或运行 `window_capture_helper permission --request` 触发系统弹窗），授权后需重启终端/helper"
}

func requirePermission() throws {
    if !screenRecordingGranted() {
        throw HelperError.permissionDenied(permissionHint())
    }
}


func takeValue(_ args: [String], _ index: inout Int, _ flag: String) throws -> String {
    guard index + 1 < args.count else {
        throw HelperError.message("\(flag) requires a value")
    }
    index += 1
    return args[index]
}

func parseCaptureOptions(_ args: [String]) throws -> CaptureOptions {
    var options = CaptureOptions()
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--window-id":
            let text = try takeValue(args, &i, "--window-id")
            guard let value = UInt32(text) else {
                throw HelperError.message("invalid --window-id '\(text)'")
            }
            options.windowId = value
        case "--duration":
            let text = try takeValue(args, &i, "--duration")
            guard let value = Double(text), value > 0, value <= 86400 else {
                throw HelperError.message("invalid --duration '\(text)'")
            }
            options.duration = value
        case "--fps":
            let text = try takeValue(args, &i, "--fps")
            guard let value = Int(text), value >= 1, value <= 120 else {
                throw HelperError.message("invalid --fps '\(text)'")
            }
            options.fps = value
        case "--bitrate":
            let text = try takeValue(args, &i, "--bitrate")
            guard let value = Int(text), value > 0 else {
                throw HelperError.message("invalid --bitrate '\(text)'")
            }
            options.bitrateKbps = value
        case "--output":
            options.outputPath = try takeValue(args, &i, "--output")
        default:
            throw HelperError.message("unknown option for capture: \(args[i])")
        }
        i += 1
    }
    guard options.windowId != 0 else {
        throw HelperError.message("capture requires --window-id")
    }
    guard !options.outputPath.isEmpty else {
        throw HelperError.message("capture requires --output <file.h264>")
    }
    return options
}


// MARK: - ScreenCaptureKit 查询

func fetchShareableContent(onScreenOnly: Bool) throws -> SCShareableContent {
    var contentResult: Result<SCShareableContent, Error>?
    let semaphore = DispatchSemaphore(value: 0)
    SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: onScreenOnly) { content, error in
        if let content = content {
            contentResult = .success(content)
        } else {
            contentResult = .failure(error ?? HelperError.message("unknown ScreenCaptureKit error"))
        }
        semaphore.signal()
    }
    guard semaphore.wait(timeout: .now() + 20) == .success, let result = contentResult else {
        throw HelperError.message("timed out querying SCShareableContent")
    }
    return try result.get()
}

func listShareableWindows() -> [[String: Any]] {
    let content: SCShareableContent
    do {
        content = try fetchShareableContent(onScreenOnly: false)
    } catch {
        writeStderr("查询可共享窗口失败（请检查屏幕录制权限）: \(error.localizedDescription)")
        return []
    }
    var windows: [[String: Any]] = []
    for window in content.windows {
        guard let app = window.owningApplication else { continue }
        let title = (window.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, window.frame.width >= 2, window.frame.height >= 2 else { continue }
        // 只列出普通应用窗口层（layer 0），避免菜单/桌面/浮层干扰。
        guard window.windowLayer == 0 else { continue }
        windows.append([
            "id": UInt64(window.windowID),
            "pid": UInt32(app.processID),
            "app_name": app.applicationName,
            "title": title,
            "width": UInt32(max(1, window.frame.width.rounded())),
            "height": UInt32(max(1, window.frame.height.rounded())),
            "is_minimized": false,
            "is_on_screen": window.isOnScreen,
        ])
    }
    return windows
}


// MARK: - 命令入口

func printUsage() {
    print("""
    window_capture_helper \(helperVersion) - macOS 12.3+ ScreenCaptureKit + VideoToolbox helper

    USAGE:
      window_capture_helper list
      window_capture_helper capture --window-id <id> --duration <secs> --fps <fps> --bitrate <kbps> --output <file.h264>
      window_capture_helper permission [--request]
      window_capture_helper --version | --help
    """)
}

func runMain() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first else {
        printUsage()
        return 1
    }
    do {
        switch command {
        case "-h", "--help", "help":
            printUsage()
            return 0
        case "-V", "--version", "version":
            print("window_capture_helper \(helperVersion)")
            return 0
        case "permission":
            let request = args.dropFirst().contains("--request")
            var granted = screenRecordingGranted()
            if !granted && request {
                granted = CGRequestScreenCaptureAccess()
            }
            if !granted {
                writeStderr(permissionHint())
            }
            try printJSON(["granted": granted, "requested": request])
            return granted ? 0 : permissionExitCode
        case "list":
            try requirePermission()
            let windows = listShareableWindows()
            try printJSON(windows)
            return 0
        case "capture":
            try requirePermission()
            let options = try parseCaptureOptions(Array(args.dropFirst()))
            let engine = CaptureEngine(options: options)
            let summary = try engine.run()
            try printJSON(summary)
            return 0
        default:
            throw HelperError.message("unknown command '\(command)'; use --help")
        }
    } catch let error as HelperError {
        writeStderr(error.description)
        return error.exitCode
    } catch {
        writeStderr("helper failed: \(error.localizedDescription)")
        return 2
    }
}
