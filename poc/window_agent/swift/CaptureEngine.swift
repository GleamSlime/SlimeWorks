// CaptureEngine.swift
// macOS 12.3+ ScreenCaptureKit 单窗口捕获 + VideoToolbox 低延迟 H.264 编码引擎。

import Foundation
import ScreenCaptureKit
import VideoToolbox
import CoreMedia
import CoreVideo
import CoreGraphics
import AppKit

enum HelperError: Error, CustomStringConvertible {
    case message(String)
    case permissionDenied(String)

    var description: String {
        switch self {
        case .message(let text):
            return text
        case .permissionDenied(let text):
            return text
        }
    }

    var exitCode: Int32 {
        switch self {
        case .permissionDenied:
            return permissionExitCode
        case .message:
            return 2
        }
    }
}

func monotonicUs() -> UInt64 {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000
}

func unixMs() -> UInt64 {
    return UInt64(Date().timeIntervalSince1970 * 1000.0)
}

// MARK: - 参数解析

struct CaptureOptions {
    var windowId: UInt32 = 0
    var duration: Double = 5.0
    var fps: Int = 15
    var bitrateKbps: Int = 2000
    var outputPath: String = ""
}


// MARK: - Annex-B 与延迟统计辅助

func avccToAnnexB(_ raw: Data, headerLength: Int) -> Data {
    var out = Data()
    var offset = 0
    let header = max(1, min(4, headerLength))
    while offset + header <= raw.count {
        var nalLength = 0
        for i in 0..<header {
            nalLength = (nalLength << 8) | Int(raw[offset + i])
        }
        offset += header
        if nalLength <= 0 || offset + nalLength > raw.count {
            break
        }
        out.append(contentsOf: [0x00, 0x00, 0x00, 0x01])
        out.append(raw.subdata(in: offset..<(offset + nalLength)))
        offset += nalLength
    }
    return out
}

func hasNalType(_ data: Data, nalType: UInt8) -> Bool {
    let bytes = [UInt8](data)
    var i = 0
    while i + 3 < bytes.count {
        if bytes[i] == 0x00 && bytes[i + 1] == 0x00 && (bytes[i + 2] == 0x01 || (bytes[i + 2] == 0x00 && i + 4 < bytes.count && bytes[i + 3] == 0x01)) {
            let headerIndex = bytes[i + 2] == 0x01 ? i + 3 : i + 4
            if headerIndex < bytes.count && (bytes[headerIndex] & 0x1F) == nalType {
                return true
            }
        }
        i += 1
    }
    return false
}

func latencyStats(_ samples: [Double]) -> [String: Any] {
    guard !samples.isEmpty else {
        return ["samples": 0, "p50_ms": 0.0, "p95_ms": 0.0, "mean_ms": 0.0, "max_ms": 0.0]
    }
    let sorted = samples.sorted()
    let count = sorted.count
    func nearestRank(_ ratio: Double) -> Double {
        let index = min(count - 1, max(0, Int(ceil(ratio * Double(count))) - 1))
        return sorted[index]
    }
    let mean = sorted.reduce(0.0, +) / Double(count)
    return [
        "samples": count,
        "p50_ms": nearestRank(0.50),
        "p95_ms": nearestRank(0.95),
        "mean_ms": mean,
        "max_ms": sorted[count - 1],
    ]
}

// MARK: - 捕获与编码引擎

let compressionOutputCallback: VTCompressionOutputCallback = { refCon, _, status, infoFlags, sampleBuffer in
    guard let refCon = refCon else { return }
    let engine = Unmanaged<CaptureEngine>.fromOpaque(refCon).takeUnretainedValue()
    engine.handleEncodedSample(status: status, infoFlags: infoFlags, sampleBuffer: sampleBuffer)
}

final class CaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate {
    private let options: CaptureOptions
    private let outputURL: URL
    private let lock = NSLock()
    private let captureQueue = DispatchQueue(label: "window-capture-helper.capture")
    private let startedUnixMs: UInt64
    private let startedMonoUs: UInt64

    private var stream: SCStream?
    private var session: VTCompressionSession?
    private var outputHandle: FileHandle?
    private var outputError: String?
    private var stopped = false
    private var stopReason: String?

    private var width = 0
    private var height = 0
    private var frameSeq: Int64 = 0
    private var parameterSets: [Data] = []
    private var parameterSetPrefix = Data()
    private var nalHeaderLength = 4

    private var framesCaptured: UInt64 = 0
    private var framesEncoded: UInt64 = 0
    private var framesDropped: UInt64 = 0
    private var idleFrames: UInt64 = 0
    private var blankFrames: UInt64 = 0
    private var keyframes: UInt64 = 0
    private var bytesWritten: UInt64 = 0

    private struct PendingFrame {
        var captureUs: UInt64
        var feedUs: UInt64
    }
    private var pending: [Int64: PendingFrame] = [:]
    private var queueSamples: [Double] = []
    private var encodeSamples: [Double] = []
    private var writeSamples: [Double] = []
    private var endToEndSamples: [Double] = []

    private var encoderHardware = false
    private var encoderSoftwareFallback = false
    private var encoderFallbackReason: String?
    private var encoderImplementation = ""
    private var encoderNote: String?
    private var warnings: [String] = []
    private var notes: [String] = []

    init(options: CaptureOptions) {
        self.options = options
        self.outputURL = URL(fileURLWithPath: options.outputPath)
        self.startedUnixMs = unixMs()
        self.startedMonoUs = monotonicUs()
        super.init()
    }

    // 根据窗口所在屏幕估算像素尺寸，输出宽高取偶数。
    private func outputPixelSize(for frame: CGRect) -> (Int, Int) {
        var scale: CGFloat = 2.0
        let center = CGPoint(x: frame.midX, y: frame.midY)
        for screen in NSScreen.screens {
            if screen.frame.contains(center) {
                scale = screen.backingScaleFactor
                break
            }
        }
        let pixelWidth = Int((frame.width * scale).rounded()) & ~1
        let pixelHeight = Int((frame.height * scale).rounded()) & ~1
        return (max(16, pixelWidth), max(16, pixelHeight))
    }

    private func appendWarning(_ text: String) {
        if !warnings.contains(text) && warnings.count < 16 {
            warnings.append(text)
        }
    }

    private func appendNote(_ text: String) {
        if !notes.contains(text) && notes.count < 24 {
            notes.append(text)
        }
    }

    private func configureEncoder(width: Int, height: Int) throws {
        struct Attempt {
            let requireHardware: Bool
            let lowLatency: Bool
            let label: String
        }
        let attempts = [
            Attempt(requireHardware: true, lowLatency: true, label: "hardware + low-latency rate control"),
            Attempt(requireHardware: false, lowLatency: true, label: "hardware preferred + low-latency rate control"),
            Attempt(requireHardware: false, lowLatency: false, label: "hardware preferred + standard rate control"),
        ]
        var failures: [String] = []
        for attempt in attempts {
            var specification: [String: Any] = [:]
            specification[kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String] = true
            if attempt.requireHardware {
                specification[kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String] = true
            }
            if attempt.lowLatency {
                specification[kVTVideoEncoderSpecification_EnableLowLatencyRateControl as String] = true
            }
            let imageAttributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ]
            var created: VTCompressionSession?
            let status = VTCompressionSessionCreate(
                allocator: kCFAllocatorDefault,
                width: Int32(width),
                height: Int32(height),
                codecType: kCMVideoCodecType_H264,
                encoderSpecification: specification as CFDictionary,
                imageBufferAttributes: imageAttributes as CFDictionary,
                compressedDataAllocator: nil,
                outputCallback: compressionOutputCallback,
                refcon: Unmanaged.passUnretained(self).toOpaque(),
                compressionSessionOut: &created
            )
            guard status == noErr, let newSession = created else {
                failures.append("\(attempt.label): VTCompressionSessionCreate failed (\(status))")
                continue
            }
            setEncoderProperties(session: newSession)
            let usesHardware = queryUsingHardware(newSession) ?? attempt.requireHardware
            lock.lock()
            self.session = newSession
            self.encoderHardware = usesHardware
            self.encoderSoftwareFallback = !usesHardware
            if usesHardware {
                self.encoderImplementation = "VideoToolbox H.264 hardware encoder (H.264 High, \(attempt.label))"
                self.encoderFallbackReason = nil
                self.encoderNote = attempt.lowLatency ? nil : "low-latency rate control unavailable; using standard real-time rate control"
            } else {
                self.encoderImplementation = "VideoToolbox H.264 software encoder (H.264 High, \(attempt.label))"
                self.encoderFallbackReason = failures.isEmpty
                    ? "hardware-accelerated VideoToolbox H.264 encoder unavailable; software encoder selected"
                    : "hardware encoder unavailable (\(failures.joined(separator: "; "))); software encoder selected"
                self.encoderNote = attempt.lowLatency ? nil : "low-latency rate control unavailable; using standard real-time rate control"
            }
            if !usesHardware {
                appendNote("software fallback active: \(self.encoderFallbackReason ?? "")")
            }
            if !attempt.lowLatency {
                appendNote("low-latency rate control rejected by VideoToolbox; using standard rate control")
            }
            lock.unlock()
            return
        }
        throw HelperError.message("failed to create VideoToolbox H.264 encoder: \(failures.joined(separator: "; "))")
    }

    private func setEncoderProperties(session: VTCompressionSession) {
        let fps = max(1, options.fps)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxFrameDelayCount, value: NSNumber(value: 1))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: options.bitrateKbps * 1000))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: max(1, fps * 2)))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 2))
    }

    private func queryUsingHardware(_ session: VTCompressionSession) -> Bool? {
        var value: CFTypeRef?
        let status = VTSessionCopyProperty(
            session,
            key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
            allocator: kCFAllocatorDefault,
            valueOut: &value
        )
        guard status == noErr, let number = value as? NSNumber else {
            return nil
        }
        return number.boolValue
    }

    private func updateParameterSets(_ formatDescription: CMFormatDescription) {
        var count = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            formatDescription,
            parameterSetIndex: 0,
            parameterSetPointerOut: nil,
            parameterSetSizeOut: nil,
            parameterSetCountOut: &count,
            nalUnitHeaderLengthOut: &nalHeaderLength
        )
        guard count > 0 else { return }
        var sets: [Data] = []
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                formatDescription,
                parameterSetIndex: index,
                parameterSetPointerOut: &pointer,
                parameterSetSizeOut: &size,
                parameterSetCountOut: nil,
                nalUnitHeaderLengthOut: nil
            )
            if status == noErr, let pointer = pointer, size > 0 {
                var data = Data([0x00, 0x00, 0x00, 0x01])
                data.append(pointer, count: size)
                sets.append(data)
            }
        }
        guard !sets.isEmpty else { return }
        var prefix = Data()
        for set in sets {
            prefix.append(set)
        }
        lock.lock()
        parameterSets = sets
        parameterSetPrefix = prefix
        lock.unlock()
    }

    fileprivate func handleEncodedSample(status: OSStatus, infoFlags: VTEncodeInfoFlags, sampleBuffer: CMSampleBuffer?) {
        let nowUs = monotonicUs()
        if status != noErr {
            lock.lock()
            framesDropped += 1
            appendWarning("VideoToolbox encode callback error \(status)")
            lock.unlock()
            return
        }
        if infoFlags.contains(.frameDropped) {
            lock.lock()
            framesDropped += 1
            lock.unlock()
        }
        guard let sampleBuffer = sampleBuffer, CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }
        let presentation = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let seq = presentation.value
        if let format = CMSampleBufferGetFormatDescription(sampleBuffer) {
            updateParameterSets(format)
        }
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return
        }
        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let blockStatus = CMBlockBufferGetDataPointer(
            block,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &length,
            dataPointerOut: &dataPointer
        )
        guard blockStatus == kCMBlockBufferNoErr, let pointer = dataPointer, length > 0 else {
            return
        }
        let raw = Data(bytes: pointer, count: length)
        lock.lock()
        let headerLength = nalHeaderLength
        let prefix = parameterSetPrefix
        let pendingFrame = pending.removeValue(forKey: seq)
        lock.unlock()

        let annexB = avccToAnnexB(raw, headerLength: headerLength)
        guard !annexB.isEmpty else { return }
        let keyframe = hasNalType(annexB, nalType: 5)
        var packet = annexB
        if keyframe && !hasNalType(annexB, nalType: 7) && !prefix.isEmpty {
            var prefixed = Data()
            prefixed.append(prefix)
            prefixed.append(annexB)
            packet = prefixed
        }

        lock.lock()
        if let handle = outputHandle {
            let writeStart = monotonicUs()
            do {
                try handle.write(contentsOf: packet)
            } catch {
                if outputError == nil {
                    outputError = "write failed: \(error.localizedDescription)"
                }
            }
            let writeEnd = monotonicUs()
            bytesWritten += UInt64(packet.count)
            framesEncoded += 1
            if keyframe {
                keyframes += 1
            }
            if let frame = pendingFrame {
                queueSamples.append(Double(frame.feedUs > frame.captureUs ? frame.feedUs - frame.captureUs : 0) / 1000.0)
                encodeSamples.append(Double(nowUs > frame.feedUs ? nowUs - frame.feedUs : 0) / 1000.0)
                writeSamples.append(Double(writeEnd > writeStart ? writeEnd - writeStart : 0) / 1000.0)
                endToEndSamples.append(Double(writeEnd > frame.captureUs ? writeEnd - frame.captureUs : 0) / 1000.0)
            }
        }
        lock.unlock()
    }

    // SCStreamOutput：接收屏幕帧并按帧状态决定是否送编码器。
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .screen else { return }
        let captureUs = monotonicUs()
        var frameStatus: SCFrameStatus = .complete
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let first = attachments.first,
           let raw = first[.status] as? Int,
           let parsed = SCFrameStatus(rawValue: raw) {
            frameStatus = parsed
        }
        switch frameStatus {
        case .complete, .started:
            break
        case .idle:
            lock.lock()
            idleFrames += 1
            lock.unlock()
            return
        case .blank:
            lock.lock()
            blankFrames += 1
            lock.unlock()
            return
        case .suspended:
            lock.lock()
            framesDropped += 1
            lock.unlock()
            return
        case .stopped:
            lock.lock()
            stopped = true
            stopReason = "stream reported stopped frame status"
            lock.unlock()
            return
        @unknown default:
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        lock.lock()
        guard let session = session, !stopped else {
            lock.unlock()
            return
        }
        let seq = frameSeq
        frameSeq += 1
        framesCaptured += 1
        pending[seq] = PendingFrame(captureUs: captureUs, feedUs: 0)
        lock.unlock()

        let presentation = CMTime(value: seq, timescale: CMTimeScale(max(1, options.fps)))
        let duration = CMTime(value: 1, timescale: CMTimeScale(max(1, options.fps)))
        var frameProperties: CFDictionary?
        if seq == 0 {
            frameProperties = [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary
        }
        let feedUs = monotonicUs()
        lock.lock()
        if var entry = pending[seq] {
            entry.feedUs = feedUs
            pending[seq] = entry
        }
        lock.unlock()
        let encodeStatus = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: presentation,
            duration: duration,
            frameProperties: frameProperties,
            sourceFrameRefcon: nil,
            infoFlagsOut: nil
        )
        if encodeStatus != noErr {
            lock.lock()
            pending.removeValue(forKey: seq)
            framesDropped += 1
            appendWarning("VTCompressionSessionEncodeFrame failed: \(encodeStatus)")
            lock.unlock()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock()
        stopped = true
        stopReason = "stream stopped with error: \(error.localizedDescription)"
        appendWarning("ScreenCaptureKit stream stopped unexpectedly: \(error.localizedDescription)")
        lock.unlock()
    }

    func run() throws -> [String: Any] {
        let content = try fetchShareableContent(onScreenOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == options.windowId }) else {
            throw HelperError.message("window id \(options.windowId) not found in SCShareableContent (window closed or not shareable)")
        }
        let (pixelWidth, pixelHeight) = outputPixelSize(for: window.frame)
        width = pixelWidth
        height = pixelHeight
        appendNote("window frame points=\(Int(window.frame.width.rounded()))x\(Int(window.frame.height.rounded())), encoded pixels=\(pixelWidth)x\(pixelHeight), showsCursor=false")
        if !window.isOnScreen {
            appendNote("target window is not on screen (minimized or on another Space); ScreenCaptureKit may deliver no frames")
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let streamConfiguration = SCStreamConfiguration()
        streamConfiguration.width = pixelWidth
        streamConfiguration.height = pixelHeight
        streamConfiguration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, options.fps)))
        streamConfiguration.queueDepth = 2
        streamConfiguration.showsCursor = false
        streamConfiguration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        if #available(macOS 14.0, *) {
            streamConfiguration.ignoreShadowsSingleWindow = true
        }

        try configureEncoder(width: pixelWidth, height: pixelHeight)
        let parent = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if !FileManager.default.createFile(atPath: outputURL.path, contents: nil) {
            throw HelperError.message("failed to create output file \(outputURL.path)")
        }
        outputHandle = try FileHandle(forWritingTo: outputURL)

        let newStream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        stream = newStream

        var startError: Error?
        let startSemaphore = DispatchSemaphore(value: 0)
        newStream.startCapture { error in
            startError = error
            startSemaphore.signal()
        }
        guard startSemaphore.wait(timeout: .now() + 20) == .success else {
            throw HelperError.message("timed out starting SCStream capture")
        }
        if let error = startError {
            throw HelperError.message("startCapture failed (check screen recording permission): \(error.localizedDescription)")
        }

        let deadline = DispatchTime.now() + options.duration
        while DispatchTime.now() < deadline {
            lock.lock()
            let done = stopped
            lock.unlock()
            if done { break }
            Thread.sleep(forTimeInterval: 0.05)
        }

        let stopSemaphore = DispatchSemaphore(value: 0)
        newStream.stopCapture { _ in
            stopSemaphore.signal()
        }
        _ = stopSemaphore.wait(timeout: .now() + 10)

        lock.lock()
        let encoderSession = session
        lock.unlock()
        if let encoderSession = encoderSession {
            VTCompressionSessionCompleteFrames(encoderSession, untilPresentationTimeStamp: .invalid)
        }

        lock.lock()
        let unresolved = pending.count
        if unresolved > 0 {
            framesDropped += UInt64(unresolved)
            pending.removeAll()
            appendNote("\(unresolved) in-flight frame(s) were not emitted by the encoder before capture ended")
        }
        if let stopReason = stopReason {
            appendNote(stopReason)
        }
        if let handle = outputHandle {
            do {
                try handle.synchronize()
            } catch {
                if outputError == nil {
                    outputError = "flush failed: \(error.localizedDescription)"
                }
            }
            try? handle.close()
            outputHandle = nil
        }
        if let encoderSession = encoderSession {
            VTCompressionSessionInvalidate(encoderSession)
            session = nil
        }
        lock.unlock()

        return buildSummary()
    }

    private func buildSummary() -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }

        let durationMs = (monotonicUs() > startedMonoUs ? (monotonicUs() - startedMonoUs) : 0) / 1000
        var finalStatus: String
        if framesCaptured == 0 {
            finalStatus = "no_frames"
            appendWarning("no frames delivered by ScreenCaptureKit within \(Int(options.duration * 1000)) ms (minimized, protected, closed, or capture stopped)")
        } else if framesEncoded == 0 || outputError != nil {
            finalStatus = "encode_empty"
            if let error = outputError {
                appendWarning("output write failure: \(error)")
            } else {
                appendWarning("frames were captured but encoder produced no packets")
            }
        } else {
            finalStatus = "ok"
        }
        if blankFrames > 0 {
            appendWarning("\(blankFrames) blank frame(s) reported by ScreenCaptureKit (protected content or DRM window may appear black)")
        }
        if idleFrames > 0 {
            appendNote("\(idleFrames) idle frame(s) skipped (ScreenCaptureKit reported no screen change)")
        }
        if framesDropped > 0 {
            appendNote("\(framesDropped) frame(s) dropped inside helper (encoder backpressure or suspended stream)")
        }
        appendNote("ScreenCaptureKit queueDepth=2; frames dropped by the system before delivery are not observable")
        appendNote("macOS does not expose a minimized flag through SCShareableContent; is_minimized is always false and minimized windows normally yield no frames")

        return [
            "started_unix_ms": startedUnixMs,
            "duration_actual_ms": durationMs,
            "frames_captured": framesCaptured,
            "frames_encoded": framesEncoded,
            "frames_dropped": framesDropped,
            "idle_frames": idleFrames,
            "keyframes": keyframes,
            "bytes_written": bytesWritten,
            "encoder_implementation": encoderImplementation,
            "encoder_hardware": encoderHardware,
            "encoder_software_fallback": encoderSoftwareFallback,
            "encoder_fallback_reason": encoderFallbackReason ?? NSNull(),
            "encoder_note": encoderNote ?? NSNull(),
            "capture_queue_ms": latencyStats(queueSamples),
            "encode_ms": latencyStats(encodeSamples),
            "output_write_ms": latencyStats(writeSamples),
            "end_to_end_ms": latencyStats(endToEndSamples),
            "status": finalStatus,
            "warnings": warnings,
            "notes": notes,
        ]
    }
}
