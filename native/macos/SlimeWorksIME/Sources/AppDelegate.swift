import AppKit
import InputMethodKit

/// 输入法常驻进程（LSBackgroundOnly）：注册 IMKServer 命名连接，并后台预热引擎。
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var server: IMKServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
            ?? "com.gleamslime.works.ime.macos_Connection"
        let bundleID = Bundle.main.bundleIdentifier ?? "com.gleamslime.works.ime.macos"

        ThemeManager.shared.reload()
        let loaded = ImeSharedConfig.load()
        ImeLogger.shared.info("SlimeWorksIME 启动 connection=\(connectionName) 配置=\(loaded.sourcePath == nil ? "默认值" : "共享配置") skin=\(loaded.config.skinId)")

        server = IMKServer(name: connectionName, bundleIdentifier: bundleID)
        if server == nil {
            ImeLogger.shared.error("IMKServer 创建失败，检查 Info.plist 的 InputMethodConnectionName")
        }

        // 后台预热 librime（首次部署会构建 prism/table）；失败自动回退内置全拼表。
        DispatchQueue.global(qos: .utility).async {
            _ = EngineHost.shared.prepare()
            ImeLogger.shared.info("引擎预热完成：\(EngineHost.shared.engineDescription)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ImeLogger.shared.info("SlimeWorksIME 退出")
        ImeLogger.shared.flush()
    }
}
