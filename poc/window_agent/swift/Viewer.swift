// Viewer.swift
// 远端窗口查看器（macOS）：从 stdin 读取帧记录，用 AVSampleBufferDisplayLayer 解码渲染，
// 把窗口内鼠标/键盘/滚轮事件写成 NDJSON 到 stdout（字段与 Rust 侧 InputEvent 同构）。
// 该解码/渲染思路与 iOS 端一致（AVSampleBufferDisplayLayer 为两端通用 API）。

import Foundation
import AppKit
import AVFoundation
import CoreMedia
import CoreVideo

func emitViewerLine(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
    var line = data
    line.append(0x0A)
    FileHandle.standardOutput.write(line)
}

// MARK: - Annex-B 解析与 H.264 解码封装

func splitAnnexBNALUnits(_ data: Data) -> [Data] {
    let bytes = [UInt8](data)
    var nals: [Data] = []
    var start: Int?
    var i = 0
    func flush(upTo end: Int) {
        if let s = start, end > s {
            nals.append(Data(bytes[s..<end]))
        }
    }
    while i + 2 < bytes.count {
        if bytes[i] == 0 && bytes[i + 1] == 0 && (bytes[i + 2] == 1 || (i + 3 < bytes.count && bytes[i + 2] == 0 && bytes[i + 3] == 1)) {
            let scLen = bytes[i + 2] == 1 ? 3 : 4
            flush(upTo: i)
            i += scLen
            start = i
        } else {
            i += 1
        }
    }
    flush(upTo: bytes.count)
    return nals
}

/// 把 Annex-B 帧体转成 CMSampleBuffer（H.264，4 字节长度前缀）。
final class H264FrameDecoder {
    private var formatDescription: CMVideoFormatDescription?
    var framesWithoutParameterSets = 0

    func reset() {
        formatDescription = nil
    }

    func makeSampleBuffer(body: Data) -> CMSampleBuffer? {
        let bytes = [UInt8](body)
        guard bytes.count >= 17 else { return nil }
        let flags = bytes[0]
        let seq = (UInt32(bytes[1]) << 24) | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 8) | UInt32(bytes[4])
        let annexB = Data(bytes[17...])
        let keyframe = (flags & 1) != 0
        let nals = splitAnnexBNALUnits(annexB)
        if nals.isEmpty { return nil }

        var sps: Data?
        var pps: Data?
        for nal in nals {
            guard let first = nal.first else { continue }
            switch first & 0x1F {
            case 7: sps = nal
            case 8: pps = nal
            default: break
            }
        }
        if let sps = sps, let pps = pps {
            _ = rebuildFormatDescription(sps: sps, pps: pps)
        }
        guard let format = formatDescription else {
            // 还没有 SPS/PPS：丢弃直到关键帧带来参数集（与解码端“等 IDR”语义一致）。
            framesWithoutParameterSets += 1
            return nil
        }
        if keyframe && sps == nil && pps == nil {
            // 关键帧不带参数集时沿用缓存参数集，属正常情况。
        }

        var avcc = Data()
        for nal in nals {
            guard let first = nal.first else { continue }
            let type = first & 0x1F
            if type == 7 || type == 8 { continue }
            let len = UInt32(nal.count)
            avcc.append(UInt8((len >> 24) & 0xFF))
            avcc.append(UInt8((len >> 16) & 0xFF))
            avcc.append(UInt8((len >> 8) & 0xFF))
            avcc.append(UInt8(len & 0xFF))
            avcc.append(nal)
        }
        guard !avcc.isEmpty else { return nil }
        return makeSampleBuffer(avcc: avcc, format: format, seq: seq)
    }

    private func rebuildFormatDescription(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        let spsBytes = [UInt8](sps)
        let ppsBytes = [UInt8](pps)
        guard !spsBytes.isEmpty, !ppsBytes.isEmpty else { return nil }
        var description: CMVideoFormatDescription?
        let status = spsBytes.withUnsafeBufferPointer { spsBuf -> OSStatus in
            ppsBytes.withUnsafeBufferPointer { ppsBuf -> OSStatus in
                let pointers: [UnsafePointer<UInt8>] = [spsBuf.baseAddress!, ppsBuf.baseAddress!]
                let sizes: [Int] = [spsBytes.count, ppsBytes.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: 2,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &description
                )
            }
        }
        guard status == noErr, let description = description else { return nil }
        formatDescription = description
        return description
    }

    private func makeSampleBuffer(avcc: Data, format: CMVideoFormatDescription, seq: UInt32) -> CMSampleBuffer? {
        var blockBuffer: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: avcc.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: avcc.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard blockStatus == kCMBlockBufferNoErr, let block = blockBuffer else { return nil }
        let replaceStatus = avcc.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard replaceStatus == kCMBlockBufferNoErr else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: CMTimeValue(seq), timescale: 1000000),
            decodeTimeStamp: .invalid
        )
        var sampleSize = avcc.count
        var sampleBuffer: CMSampleBuffer?
        let createStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard createStatus == noErr, let sb = sampleBuffer else { return nil }
        CMSetAttachment(sb, key: "DisplayImmediately" as CFString, value: kCFBooleanTrue, attachmentMode: kCMAttachmentMode_ShouldPropagate)
        return sb
    }
}

// MARK: - 渲染视图与事件转发

final class VideoLayerView: NSView {
    let displayLayer = AVSampleBufferDisplayLayer()
    var onEvent: (([String: Any]) -> Void)?
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        layer = displayLayer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { return true }
    override var isFlipped: Bool { return true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    private func normalized(_ event: NSEvent) -> (Double, Double) {
        let p = convert(event.locationInWindow, from: nil)
        let w = max(1.0, bounds.width)
        let h = max(1.0, bounds.height)
        return (Double(p.x / w), Double(p.y / h))
    }

    private func emitMove(_ event: NSEvent) {
        let (u, v) = normalized(event)
        onEvent?(["type": "mouse_move", "u": u, "v": v])
    }

    private func emitButton(_ button: String, down: Bool, event: NSEvent) {
        let (u, v) = normalized(event)
        onEvent?(["type": "mouse_button", "button": button, "down": down, "u": u, "v": v])
    }

    private func modifierNames(_ flags: NSEvent.ModifierFlags) -> [String] {
        var names: [String] = []
        if flags.contains(.shift) { names.append("shift") }
        if flags.contains(.control) { names.append("ctrl") }
        if flags.contains(.option) { names.append("alt") }
        if flags.contains(.command) { names.append("meta") }
        return names
    }

    override func mouseMoved(with event: NSEvent) { emitMove(event) }
    override func mouseDragged(with event: NSEvent) { emitMove(event) }
    override func mouseDown(with event: NSEvent) { emitButton("left", down: true, event: event) }
    override func mouseUp(with event: NSEvent) { emitButton("left", down: false, event: event) }
    override func rightMouseDown(with event: NSEvent) { emitButton("right", down: true, event: event) }
    override func rightMouseUp(with event: NSEvent) { emitButton("right", down: false, event: event) }
    override func otherMouseDown(with event: NSEvent) { emitButton("middle", down: true, event: event) }
    override func otherMouseUp(with event: NSEvent) { emitButton("middle", down: false, event: event) }

    override func scrollWheel(with event: NSEvent) {
        let (u, v) = normalized(event)
        onEvent?(["type": "scroll", "dx": Double(event.scrollingDeltaX), "dy": Double(event.scrollingDeltaY), "u": u, "v": v])
    }

    override func keyDown(with event: NSEvent) {
        onEvent?(["type": "key", "keycode": Int(event.keyCode), "down": true, "modifiers": modifierNames(event.modifierFlags)])
    }

    override func keyUp(with event: NSEvent) {
        onEvent?(["type": "key", "keycode": Int(event.keyCode), "down": false, "modifiers": modifierNames(event.modifierFlags)])
    }
}

// MARK: - 查看器应用

final class ViewerAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let titleText: String
    let contentWidth: CGFloat
    let contentHeight: CGFloat
    var window: NSWindow?
    var view: VideoLayerView?
    let decoder = H264FrameDecoder()
    let videoQueue = DispatchQueue(label: "window-viewer.video")
    var framesReceived = 0
    var framesRendered = 0
    var framesSkipped = 0

    init(title: String, width: CGFloat, height: CGFloat) {
        self.titleText = title
        self.contentWidth = width
        self.contentHeight = height
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let width = max(320, min(contentWidth, 1600))
        let height = max(240, min(contentHeight, 1000))
        let rect = NSRect(x: 140, y: 140, width: width, height: height)
        let w = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = titleText
        w.acceptsMouseMovedEvents = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        let v = VideoLayerView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        v.autoresizingMask = [.width, .height]
        v.onEvent = { event in emitViewerLine(event) }
        w.contentView = v
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(v)
        NSApp.activate(ignoringOtherApps: true)
        self.window = w
        self.view = v
        emitViewerLine(["event": "ready"])
        startFrameReader()
    }

    func windowWillClose(_ notification: Notification) {
        emitViewerLine(["event": "closed"])
        NSApp.terminate(nil)
    }

    private func startFrameReader() {
        Thread.detachNewThread { [weak self] in
            let stdin = FileHandle.standardInput
            func readExact(_ count: Int) -> Data? {
                var data = Data()
                while data.count < count {
                    let chunk = stdin.readData(ofLength: count - data.count)
                    if chunk.isEmpty { return nil }
                    data.append(chunk)
                }
                return data
            }
            while true {
                guard let header = readExact(5) else { break }
                let hb = [UInt8](header)
                let len = (Int(hb[0]) << 24) | (Int(hb[1]) << 16) | (Int(hb[2]) << 8) | Int(hb[3])
                let kind = hb[4]
                guard len >= 0, len <= 16 * 1024 * 1024, let payload = readExact(len) else { break }
                if kind == 1 {
                    self?.handleFrame(payload)
                }
            }
            DispatchQueue.main.async {
                emitViewerLine(["event": "stdin_closed"])
                NSApp.terminate(nil)
            }
        }
    }

    private func handleFrame(_ payload: Data) {
        framesReceived += 1
        videoQueue.async { [weak self] in
            guard let self = self else { return }
            guard let sample = self.decoder.makeSampleBuffer(body: payload) else {
                self.framesSkipped += 1
                if self.framesSkipped <= 3 {
                    writeStderr("decode failed: sample buffer nil (framesWithoutParameterSets=\(self.decoder.framesWithoutParameterSets))")
                }
                return
            }
            guard let layer = self.view?.displayLayer else { return }
            if layer.status == .failed {
                writeStderr("layer failed: \(String(describing: layer.error))")
                layer.flush()
            }
            // 积压时丢弃旧帧，只追最新画面（低延迟优先）。
            if !layer.isReadyForMoreMediaData {
                layer.flush()
                self.framesSkipped += 1
            }
            layer.enqueue(sample)
            self.framesRendered += 1
            if self.framesRendered == 1 {
                writeStderr("rendered=\(self.framesRendered) skipped=\(self.framesSkipped) status=\(layer.status.rawValue) ready=\(layer.isReadyForMoreMediaData) size=\(Int(layer.bounds.width))x\(Int(layer.bounds.height))")
            }
        }
    }
}

func runViewer(_ args: [String]) -> Int32 {
    var title = "Remote Window"
    var width = 1280.0
    var height = 800.0
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--title":
            i += 1
            if i < args.count { title = args[i] }
        case "--width":
            i += 1
            if i < args.count, let value = Double(args[i]) { width = value }
        case "--height":
            i += 1
            if i < args.count, let value = Double(args[i]) { height = value }
        default:
            writeStderr("unknown option for view: \(args[i])")
            return 2
        }
        i += 1
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = ViewerAppDelegate(title: title, width: CGFloat(width), height: CGFloat(height))
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
    return 0
}
