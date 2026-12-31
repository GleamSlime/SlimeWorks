import Foundation

/// 输入法路径与资源定位。
///
/// 运行期目录约定：
/// - 用户数据目录：`SLIME_IME_DATA_DIR` 覆盖；默认 `~/Library/Application Support/SlimeWorks/ime`
/// - 共享词库目录：`SLIME_IME_SHARED_DIR` 覆盖；默认 App Group 容器内 `ime_dict`，其次 `Application Support/SlimeWorks/ime/shared`
/// - 共享运行配置：`SLIME_IME_CONFIG_PATH` 覆盖；默认 App Group 内 `ime_config.json`，其次 `Application Support/SlimeWorks/ime_config.json`
/// - 主题目录：`SLIME_IME_THEME_DIR` 覆盖；默认 bundle `Contents/Resources/themes`
enum ImePaths {
    /// 与主应用共用的 App Group（见 `lib/core/services/widget/widget_snapshot.dart`）。
    static let appGroupID = "group.com.gleamslime.works.widgets"
    static let configFileName = "ime_config.json"
    static let schemaID = "luna_pinyin"

    static var home: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    private static func envPath(_ key: String) -> URL? {
        guard let raw = ProcessInfo.processInfo.environment[key], !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: raw, isDirectory: true)
    }

    /// 输入法进程可写的用户数据根目录（词库用户目录、日志、诊断输出）。
    static var dataDir: URL {
        envPath("SLIME_IME_DATA_DIR")
            ?? home.appendingPathComponent("Library/Application Support/SlimeWorks/ime", isDirectory: true)
    }

    /// librime 的用户数据目录（编译后的 prism/table/userdb 与日志）。
    static var rimeUserDir: URL {
        dataDir.appendingPathComponent("rime", isDirectory: true)
    }

    static var logDir: URL {
        dataDir.appendingPathComponent("logs", isDirectory: true)
    }

    static var logFile: URL {
        logDir.appendingPathComponent("ime.log")
    }

    /// 主应用下发的共享配置候选路径（按优先级）。
    static var configCandidates: [URL] {
        if let override = envPath("SLIME_IME_CONFIG_PATH") { return [override] }
        return [
            home.appendingPathComponent("Library/Group Containers/\(appGroupID)/\(configFileName)"),
            home.appendingPathComponent("Library/Application Support/SlimeWorks/\(configFileName)"),
        ]
    }

    /// 共享词库数据目录候选（按优先级；仅当目录内存在 Rime 配置时才采用）。
    static var sharedDirCandidates: [URL] {
        if let override = envPath("SLIME_IME_SHARED_DIR") { return [override] }
        return [
            home.appendingPathComponent("Library/Group Containers/\(appGroupID)/ime_dict", isDirectory: true),
            dataDir.appendingPathComponent("shared", isDirectory: true),
        ]
    }

    /// bundle 内置的最小 Rime 数据（首次/离线兜底）。
    static var bundledRimeDir: URL? {
        guard let res = Bundle.main.resourceURL else { return nil }
        return res.appendingPathComponent("rime", isDirectory: true)
    }

    /// 主题 JSON 所在目录候选。
    static var themeDirCandidates: [URL] {
        if let override = envPath("SLIME_IME_THEME_DIR") { return [override] }
        guard let res = Bundle.main.resourceURL else { return [] }
        return [res.appendingPathComponent("themes", isDirectory: true)]
    }

    /// 确保目录存在（失败时返回 false，由调用方降级）。
    @discardableResult
    static func ensureDirectory(_ url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }

    /// 判断目录是否包含可用的 Rime 配置（`default.yaml` 或任意 `*.schema.yaml`）。
    static func containsRimeData(_ dir: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.appendingPathComponent("default.yaml").path) { return true }
        let contents = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return contents.contains { $0.hasSuffix(".schema.yaml") }
    }
}
