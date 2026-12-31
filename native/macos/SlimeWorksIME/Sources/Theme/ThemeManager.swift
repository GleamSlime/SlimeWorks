import AppKit

/// 主题仓库：读取 bundle（或 `SLIME_IME_THEME_DIR`）中的全部 `*.json` 主题，
/// 按 `skin_id` 与当前系统外观（light/dark）解析为 `ResolvedTheme`。
final class ThemeManager {
    static let shared = ThemeManager()

    private var definitions: [String: ThemeDefinition] = [:]
    private let lock = NSLock()
    private var loaded = false

    private init() {}

    /// 重新扫描主题目录（主应用更新主题包后可再次调用）。
    func reload() {
        lock.lock()
        defer { lock.unlock() }
        definitions.removeAll()
        loaded = true
        let decoder = JSONDecoder()
        for dir in ImePaths.themeDirCandidates {
            let fm = FileManager.default
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for name in names where name.hasSuffix(".json") {
                let url = dir.appendingPathComponent(name)
                guard let data = try? Data(contentsOf: url) else { continue }
                guard let def = try? decoder.decode(ThemeDefinition.self, from: data) else {
                    ImeLogger.shared.warn("主题文件解析失败：\(name)")
                    continue
                }
                guard def.schemaVersion == 1 else {
                    ImeLogger.shared.warn("主题 schema_version 不兼容：\(name)")
                    continue
                }
                definitions[def.id] = def
            }
            // 找到第一个提供主题的目录后即停止，避免不同目录同 id 混用。
            if !definitions.isEmpty { break }
        }
        if definitions.isEmpty {
            ImeLogger.shared.warn("未找到可用主题 JSON，候选窗将使用系统语义色兜底")
        }
    }

    /// 当前系统是否处于深色外观。
    static func systemIsDark(_ appearance: NSAppearance? = nil) -> Bool {
        let resolved = appearance ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        return resolved.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// 按皮肤 id 与外观解析主题；皮肤不存在时依次回退 `slime_works`、任意已加载主题、系统语义色。
    func theme(skinID: String, isDark: Bool) -> ResolvedTheme {
        lock.lock()
        if !loaded { lock.unlock(); reload(); lock.lock() }
        var def = definitions[skinID]
        if def == nil { def = definitions["slime_works"] ?? definitions.values.first }
        lock.unlock()
        guard let definition = def else { return .systemFallback(isDark: isDark) }
        return ResolvedTheme(definition: definition, isDark: isDark)
    }

    /// 已加载的主题 id 列表（设置/诊断用）。
    var availableSkinIDs: [String] {
        lock.lock()
        if !loaded { lock.unlock(); reload(); lock.lock() }
        let ids = definitions.keys.sorted()
        lock.unlock()
        return ids
    }
}
