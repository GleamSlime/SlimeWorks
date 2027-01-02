import AppKit
import InputMethodKit

/// 输入法常驻进程（LSBackgroundOnly）：注册 IMKServer 命名连接，并后台预热引擎。
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var server: IMKServer?
    private var statusItem: NSStatusItem?
    private var floatingKeyboard: FloatingKeyboardPanelController?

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

        setupFloatingKeyboard()

        // 后台预热 librime（首次部署会构建 prism/table）；失败自动回退内置全拼表。
        DispatchQueue.global(qos: .utility).async {
            _ = EngineHost.shared.prepare()
            ImeLogger.shared.info("引擎预热完成：\(EngineHost.shared.engineDescription)")
        }
    }

    // MARK: - 可选浮动虚拟键盘（P1）

    /// 状态栏菜单 + 分布式通知入口；默认隐藏，可通过状态栏或 `SLIME_FLOATING_KEYBOARD=1` 打开。
    private func setupFloatingKeyboard() {
        let controller = FloatingKeyboardPanelController()
        let loaded = ImeSharedConfig.load()
        let dark = ThemeManager.systemIsDark()
        controller.apply(theme: ThemeManager.shared.theme(skinID: loaded.config.skinId, isDark: dark))
        controller.onInsert = { text in Self.postUnicodeText(text) }
        controller.onBackspace = { Self.postBackspace() }
        floatingKeyboard = controller

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.gleamslime.works.ime.toggleFloatingKeyboard"),
            object: nil, queue: .main
        ) { [weak self] _ in self?.toggleFloatingKeyboard() }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "⌨️"
        item.button?.toolTip = "SlimeWorks 浮动虚拟键盘"
        let menu = NSMenu()
        let toggle = NSMenuItem(title: "显示 / 隐藏浮动虚拟键盘", action: #selector(menuToggleFloating), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 SlimeWorksIME", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        statusItem = item

        if ProcessInfo.processInfo.environment["SLIME_FLOATING_KEYBOARD"] == "1" {
            controller.show()
        }
    }

    @objc private func menuToggleFloating() {
        toggleFloatingKeyboard()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    private func toggleFloatingKeyboard() {
        guard let controller = floatingKeyboard else { return }
        let loaded = ImeSharedConfig.load()
        controller.apply(theme: ThemeManager.shared.theme(skinID: loaded.config.skinId, isDark: ThemeManager.systemIsDark()))
        controller.toggle()
    }

    /// 把虚拟键盘/候选文本注入当前焦点应用（需辅助功能权限；无权限时仅记录日志）。
    static func postUnicodeText(_ text: String) {
        guard CGPreflightPostEventAccess() else {
            ImeLogger.shared.warn("浮动虚拟键盘上屏被拒绝：未授予辅助功能权限（系统设置 → 隐私与安全性 → 辅助功能）")
            return
        }
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        for unit in text.utf16 {
            var utf16 = unit
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &utf16)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &utf16)
                up.post(tap: .cghidEventTap)
            }
        }
    }

    static func postBackspace() {
        guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .hidSystemState) else {
            ImeLogger.shared.warn("浮动虚拟键盘退格被拒绝：未授予辅助功能权限")
            return
        }
        if let down = CGEvent(keyboardEventSource: source, virtualKey: 51, keyDown: true) { down.post(tap: .cghidEventTap) }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: 51, keyDown: false) { up.post(tap: .cghidEventTap) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ImeLogger.shared.info("SlimeWorksIME 退出")
        ImeLogger.shared.flush()
    }
}
