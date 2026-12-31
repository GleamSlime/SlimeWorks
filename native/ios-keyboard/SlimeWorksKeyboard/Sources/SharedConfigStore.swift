import Foundation

/// 共享容器（App Group `group.com.gleamslime.works.widgets`）只读访问层。
///
/// 约定（PRD §3 边界状态）：
/// - 键盘扩展**只读**共享容器，不写入 `ime_config.json` / 词频 / 剪切板缓存；写操作由主应用负责。
/// - 未开「允许完全访问」时仍尝试只读（按 Apple 规则此时对 App Group 可读、不可联网），读取失败或容器不可用时回退默认配置，不崩溃。
/// - 所有文件读取有大小/条数上限，避免损坏或异常大的文件拖垮扩展内存。
final class SharedConfigStore {
    static let maxConfigBytes = 128 * 1024
    static let maxJSONBytes = 1024 * 1024
    static let maxDictionaryBytes = 4 * 1024 * 1024
    static let maxDictionaryLines = 20_000

    let appGroupId: String
    private let fileManager = FileManager.default

    init(appGroupId: String = ImeSharedConfig.appGroupIdentifier) {
        self.appGroupId = appGroupId
    }

    /// App Group 容器根目录；缺少 entitlement 或未签名模拟器环境下返回 nil。
    func containerURL() -> URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupId)
    }

    private func readBounded(_ url: URL, limit: Int) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true else { return nil }
        if let size = values.fileSize, size > limit { return nil }
        guard let data = try? Data(contentsOf: url), data.count <= limit else { return nil }
        return data
    }

    /// 读取 `ime_config.json`；缺失/损坏/schema 不兼容时回退默认配置。
    func loadConfig() -> (config: ImeSharedConfig, loadedFromShared: Bool) {
        guard let root = containerURL() else { return (ImeSharedConfig.defaults, false) }
        let url = root.appendingPathComponent(ImeSharedConfig.configFileName)
        guard let data = readBounded(url, limit: Self.maxConfigBytes),
              let config = ImeSharedConfig.parse(data: data) else {
            return (ImeSharedConfig.defaults, false)
        }
        return (config, true)
    }

    /// 读取 lite 词库文本行（`ime/dict/lite/current.txt`）；缺失/过大返回 nil。
    func loadLiteDictionaryLines() -> [String]? {
        guard let root = containerURL() else { return nil }
        let url = root.appendingPathComponent(ImeSharedConfig.liteDictRelativePath)
        guard let data = readBounded(url, limit: Self.maxDictionaryBytes),
              let text = String(data: data, encoding: .utf8) else { return nil }
        var lines: [String] = []
        lines.reserveCapacity(1024)
        text.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { return }
            lines.append(trimmed)
            if lines.count >= Self.maxDictionaryLines { stop = true }
        }
        return lines.isEmpty ? nil : lines
    }

    /// 读取个人词频只读快照（`ime/personal_freq.json`）；缺失/损坏返回 nil。
    func loadPersonalFrequency() -> PersonalFrequencySnapshot? {
        guard let root = containerURL() else { return nil }
        let url = root.appendingPathComponent(ImeSharedConfig.personalFrequencyRelativePath)
        guard let data = readBounded(url, limit: Self.maxJSONBytes) else { return nil }
        return PersonalFrequencySnapshot.parse(data: data)
    }

    /// 读取剪切板本地只读缓存（`ime_clipboard_cache.json`）；缺失/损坏返回 nil。
    func loadClipboardCache() -> ClipboardCacheSnapshot? {
        guard let root = containerURL() else { return nil }
        let url = root.appendingPathComponent(ImeSharedConfig.clipboardCacheFileName)
        guard let data = readBounded(url, limit: Self.maxJSONBytes) else { return nil }
        return ClipboardCacheSnapshot.parse(data: data)
    }
}
