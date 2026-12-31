import Foundation

/// 引擎宿主：进程内单例，首次使用时初始化 librime；失败则回退内置全拼表并记录降级提示。
/// 所有引擎调用经同一把锁串行化（librime 会话非线程安全）。
final class EngineHost {
    static let shared = EngineHost()

    /// 候选窗上显示的降级提示。
    static let fallbackNotice = "引擎不可用 · 内置词表"

    private let lock = NSLock()
    private var engine: InputEngine?
    private var usingFallback = false
    private var didPrepare = false

    private init() {}

    /// 是否已回退到内置词表。
    var isUsingFallback: Bool {
        lock.lock(); defer { lock.unlock() }
        return didPrepare && usingFallback
    }

    /// 候选窗提示：仅在已初始化且回退时返回可读错误提示。
    var notice: String? {
        lock.lock(); defer { lock.unlock() }
        return (didPrepare && usingFallback) ? Self.fallbackNotice : nil
    }

    /// 当前引擎版本描述（诊断/自测用）。
    var engineDescription: String {
        lock.lock(); defer { lock.unlock() }
        if let engine = engine, didPrepare {
            return usingFallback ? "内置全拼表（降级）" : "\(engine.displayName) \(RimeEngine.version)"
        }
        return "未初始化"
    }

    /// 后台预热（App 启动时调用，避免首次按键等待部署）。
    @discardableResult
    func prepare() -> InputEngine {
        lock.lock(); defer { lock.unlock() }
        return prepareLocked()
    }

    /// 串行执行一次引擎操作；闭包内不要做 UI 或耗时操作。
    func perform<T>(_ body: (InputEngine) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        let engine = prepareLocked()
        return body(engine)
    }

    private func prepareLocked() -> InputEngine {
        if let engine = engine, didPrepare { return engine }
        didPrepare = true

        let userDir = ImePaths.rimeUserDir
        let logDir = ImePaths.logDir
        _ = ImePaths.ensureDirectory(userDir)
        _ = ImePaths.ensureDirectory(logDir)

        let shared = Self.resolveSharedDir()
        let schema = ProcessInfo.processInfo.environment["SLIME_IME_SCHEMA"].flatMap { $0.isEmpty ? nil : $0 } ?? ImePaths.schemaID
        do {
            let rime = try RimeEngine(sharedDir: shared.dir, userDir: userDir, logDir: logDir, schemaID: schema)
            ImeLogger.shared.info("librime 初始化成功 version=\(RimeEngine.version) 词库来源=\(shared.source) schema=\(schema)")
            engine = rime
            usingFallback = false
            return rime
        } catch {
            // 只记录错误原因（不含输入原文/凭据）。
            ImeLogger.shared.error("librime 初始化失败，回退内置全拼表：\(error.localizedDescription) 词库来源=\(shared.source)")
            let builtin = BuiltinPinyinEngine()
            engine = builtin
            usingFallback = true
            return builtin
        }
    }

    /// 词库目录解析顺序：`SLIME_IME_SHARED_DIR` → App Group `ime_dict` → `Application Support/.../shared` → bundle 内置 fallback。
    static func resolveSharedDir() -> (dir: URL, source: String) {
        for candidate in ImePaths.sharedDirCandidates {
            if ImePaths.containsRimeData(candidate) {
                return (candidate, "shared:\(candidate.lastPathComponent)")
            }
        }
        if let bundled = ImePaths.bundledRimeDir {
            return (bundled, "bundle-fallback")
        }
        return (ImePaths.dataDir.appendingPathComponent("shared", isDirectory: true), "missing")
    }
}
