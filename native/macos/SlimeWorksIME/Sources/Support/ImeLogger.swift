import Foundation

/// 轻量文件日志。
///
/// 安全底线：只记录耗时、候选数量、状态与错误码；**不记录** preedit 原文、候选文本、
/// 上屏内容、上下文或任何凭据。日志写入用户数据目录的 `logs/ime.log`。
final class ImeLogger {
    static let shared = ImeLogger()

    private let queue = DispatchQueue(label: "com.gleamslime.works.ime.logger")
    private let maxBytes: UInt64 = 512 * 1024

    private init() {}

    func info(_ message: String) { write("INFO", message) }
    func warn(_ message: String) { write("WARN", message) }
    func error(_ message: String) { write("ERROR", message) }

    private func write(_ level: String, _ message: String) {
        queue.async {
            let fm = FileManager.default
            let fileURL = ImePaths.logFile
            let dir = fileURL.deletingLastPathComponent()
            // 目录不可写（例如沙箱受限）时静默丢弃，避免日志拖垮输入。
            if !fm.fileExists(atPath: dir.path) {
                guard ImePaths.ensureDirectory(dir) else { return }
            }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let line = "\(formatter.string(from: Date())) [\(level)] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }

            self.rotateIfNeeded(fileURL: fileURL)

            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    /// 超过上限时滚动为 `ime.log.1`，只保留一份历史，避免无限增长。
    private func rotateIfNeeded(fileURL: URL) {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? UInt64, size > maxBytes else { return }
        let old = fileURL.deletingLastPathComponent().appendingPathComponent("ime.log.1")
        try? fm.removeItem(at: old)
        try? fm.moveItem(at: fileURL, to: old)
    }

    /// 同步等待队列中的日志落盘（自测/退出前使用）。
    func flush() {
        queue.sync {}
    }
}
