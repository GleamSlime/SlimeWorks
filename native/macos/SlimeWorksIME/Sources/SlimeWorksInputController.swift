import AppKit
import Carbon
import InputMethodKit

/// SlimeWorks 拼音的 IMK 输入控制器。
///
/// 职责：接收系统按键事件 → 交给 `EngineHost`（librime 或内置兜底）→ 同步 marked text / 上屏文本，
/// 并驱动自绘候选窗跟随光标。控制器本身不做任何拼音解码。
@objc(SlimeWorksInputController)
final class SlimeWorksInputController: IMKInputController {
    // MARK: - 状态

    private var config: ImeSharedConfig = .default
    private var configStampKey: String?
    private var skinOverride: String?
    private var asciiMode = false

    private var currentOutput = EngineOutput()
    private var cursorRectForPanel: NSRect?

    // Shift 轻按切换中英文：记录按下时刻，若期间按过其他键则不触发切换。
    private var shiftPressedAt: TimeInterval?
    private var shiftConsumedByOtherKey = false
    private static let shiftTapMaxDuration: TimeInterval = 0.5

    private var panelStorage: CandidatePanelController?
    private var panelController: CandidatePanelController {
        if let existing = panelStorage { return existing }
        let controller = CandidatePanelController()
        controller.onHit = { [weak self] target in
            self?.handlePanelHit(target)
        }
        panelStorage = controller
        return controller
    }

    /// 中文模式下直接输出的全角标点（非组合状态）。
    private static let chinesePunctuation: [Character: String] = [
        ",": "，", ".": "。", "?": "？", "!": "！", ":": "：", ";": "；",
        "(": "（", ")": "）", "[": "【", "]": "】", "\\": "、",
    ]

    // MARK: - 生命周期

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        reloadConfigIfNeeded(force: true)
    }

    deinit {
        panelStorage?.hide()
        EngineHost.shared.perform { $0.clearComposition() }
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        reloadConfigIfNeeded(force: true)
        asciiMode = false
        currentOutput = EngineOutput()
        cursorRectForPanel = nil
        panelController.hide()
    }

    override func deactivateServer(_ sender: Any!) {
        // 失焦/切换输入源：清空未完成的组合并隐藏候选窗。
        let out = EngineHost.shared.perform { engine -> EngineOutput in
            engine.clearComposition()
            return EngineOutput()
        }
        currentOutput = out
        if let client = sender as? IMKTextInput {
            clearMarkedText(client: client)
        }
        panelController.hide()
        super.deactivateServer(sender)
    }

    override func commitComposition(_ sender: Any!) {
        guard let client = (sender as? IMKTextInput) ?? client() else { return }
        guard currentOutput.isComposing else { return }
        let out = EngineHost.shared.perform { $0.handleReturn() }
        apply(out, client: client)
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue | NSEvent.EventTypeMask.flagsChanged.rawValue)
    }

    // MARK: - 事件入口

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event = event, let client = sender as? IMKTextInput else { return false }
        // 系统安全输入（密码框等）启用期间不拦截按键、不保留组合、不显示候选窗，
        // 避免任何输入进入引擎或候选统计。由系统把按键直接交给安全字段。
        if IsSecureEventInputEnabled() {
            if currentOutput.isComposing {
                cancelComposition(client: client)
            } else if panelStorage != nil {
                panelController.hide()
            }
            return false
        }
        switch event.type {
        case .keyDown:
            return handleKeyDown(event, client: client)
        case .flagsChanged:
            return handleFlagsChanged(event, client: client)
        default:
            return false
        }
    }

    private func handleFlagsChanged(_ event: NSEvent, client: IMKTextInput) -> Bool {
        let shiftDown = event.modifierFlags.contains(.shift)
        if shiftDown {
            if shiftPressedAt == nil {
                shiftPressedAt = event.timestamp
                shiftConsumedByOtherKey = false
            }
            return false
        }
        guard let pressedAt = shiftPressedAt else { return false }
        let consumed = shiftConsumedByOtherKey
        shiftPressedAt = nil
        shiftConsumedByOtherKey = false
        let duration = event.timestamp - pressedAt
        guard !consumed, duration < Self.shiftTapMaxDuration else { return false }
        // 轻按 Shift：中英文切换。
        asciiMode.toggle()
        if asciiMode {
            cancelComposition(client: client)
        }
        return true
    }

    private func handleKeyDown(_ event: NSEvent, client: IMKTextInput) -> Bool {
        // Command/Control/Option 组合键一律放行给系统（复制、粘贴、切换输入源等）。
        let commandLike = event.modifierFlags.intersection([.command, .control, .option])
        if !commandLike.isEmpty { return false }

        if event.modifierFlags.contains(.shift) {
            shiftConsumedByOtherKey = true
        }

        let composing = currentOutput.isComposing

        // 1. Esc：取消组合；非组合状态放行。
        if event.keyCode == 53 {
            guard composing else { return false }
            cancelComposition(client: client)
            return true
        }

        // 2. 退格（Delete / Backspace）。
        if event.keyCode == 51 || event.keyCode == 117 {
            guard composing else { return false }
            let out = EngineHost.shared.perform { $0.handleBackspace() }
            apply(out, client: client)
            return true
        }

        // 3. 回车：提交原始输入（不选词）。
        if event.keyCode == 36 || event.keyCode == 76 {
            guard composing else { return false }
            let out = EngineHost.shared.perform { $0.handleReturn() }
            apply(out, client: client)
            return true
        }

        // 4. 空格：有候选时上屏首选。
        if event.keyCode == 49 {
            guard composing else { return false }
            let out = EngineHost.shared.perform { $0.handleSpace() }
            apply(out, client: client)
            return true
        }

        // 5. 数字 1-9：选择当前页对应候选。
        if let chars = event.charactersIgnoringModifiers, let first = chars.first,
           first.isASCII, first.isNumber, let digit = first.wholeNumberValue, digit >= 1, digit <= 9 {
            guard composing else { return false }
            let out = EngineHost.shared.perform { $0.selectCandidateOnCurrentPage(digit - 1) }
            if out.handled { apply(out, client: client) }
            return true
        }

        guard let chars = event.charactersIgnoringModifiers, let first = chars.first else {
            return false
        }

        // 6. 组合中：`,` `.`（以及 PageUp/PageDown）翻页。
        if composing {
            if first == "," || event.keyCode == 116 {
                let out = EngineHost.shared.perform { $0.changePage(backward: true) }
                apply(out, client: client)
                return true
            }
            if first == "." || event.keyCode == 121 {
                let out = EngineHost.shared.perform { $0.changePage(backward: false) }
                apply(out, client: client)
                return true
            }
        }

        // 7. 字母：英文模式直通；中文模式交给引擎。
        let lowered = String(first).lowercased()
        if lowered.count == 1, let letter = lowered.first, letter.isASCII, letter.isLetter {
            if asciiMode { return false }
            let out = EngineHost.shared.perform { $0.appendLetter(letter) }
            if out.handled || out.isComposing {
                apply(out, client: client)
                return true
            }
            return false
        }

        // 8. 非组合状态的中文标点。
        if !composing && !asciiMode, let fullWidth = Self.chinesePunctuation[first] {
            client.insertText(fullWidth, replacementRange: NSRange(location: NSNotFound, length: 0))
            return true
        }

        // 9. 组合中的音节分隔符（'）交给引擎；其余不可见控制字符放行。
        if composing && first == "'" {
            let out = EngineHost.shared.perform { $0.appendLetter(first) }
            apply(out, client: client)
            return true
        }
        if composing, let scalar = first.unicodeScalars.first, scalar.value < 0x20 {
            return false
        }
        // 组合中的其他符号：吞掉，避免把标点直接插入 marked text 造成状态错乱。
        return composing
    }

    // MARK: - 结果应用

    private func apply(_ out: EngineOutput, client: IMKTextInput) {
        currentOutput = out
        reloadConfigIfNeeded(force: false)

        if out.preedit.isEmpty {
            clearMarkedText(client: client)
        } else {
            let marked = NSAttributedString(string: out.preedit, attributes: [
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: currentTheme().accent,
            ])
            client.setMarkedText(marked,
                                 selectionRange: NSRange(location: out.preedit.utf16.count, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
        }

        if !out.commit.isEmpty {
            client.insertText(out.commit, replacementRange: NSRange(location: NSNotFound, length: 0))
        }

        if out.preedit.isEmpty && out.candidates.isEmpty {
            panelController.hide()
            cursorRectForPanel = nil
            return
        }

        let rect = cursorRect(for: client)
        cursorRectForPanel = rect
        let theme = currentTheme()
        let state = CandidatePanelState(preedit: out.preedit,
                                        candidates: out.candidates,
                                        pageIndex: out.pageIndex,
                                        pageCount: out.pageCount,
                                        notice: EngineHost.shared.notice,
                                        theme: theme,
                                        mascotEnabled: config.mascotEnabled,
                                        reduceMotion: config.reduceMotion)
        panelController.update(state: state, cursorRect: rect)
    }

    private func clearMarkedText(client: IMKTextInput) {
        client.setMarkedText("",
                             selectionRange: NSRange(location: 0, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func cancelComposition(client: IMKTextInput) {
        EngineHost.shared.perform { $0.clearComposition() }
        currentOutput = EngineOutput()
        clearMarkedText(client: client)
        panelController.hide()
        cursorRectForPanel = nil
    }

    // MARK: - 候选窗交互

    private func handlePanelHit(_ target: CandidateHitTarget) {
        guard let client = client() else { return }
        let out: EngineOutput
        switch target {
        case .candidate(let index):
            out = EngineHost.shared.perform { $0.selectCandidateOnCurrentPage(index) }
        case .previousPage:
            out = EngineHost.shared.perform { $0.changePage(backward: true) }
        case .nextPage:
            out = EngineHost.shared.perform { $0.changePage(backward: false) }
        }
        apply(out, client: client)
    }

    /// 从客户端读取光标插入点矩形（屏幕坐标，AppKit 左下原点）。
    private func cursorRect(for client: IMKTextInput) -> NSRect? {
        var rect = NSRect.zero
        _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
        if rect.width > 0 || rect.height > 0 || rect.origin != .zero {
            return rect
        }
        return nil
    }

    // MARK: - 配置与主题

    private func currentSkinID() -> String {
        skinOverride ?? config.skinId
    }

    private func currentTheme() -> ResolvedTheme {
        ThemeManager.shared.theme(skinID: currentSkinID(), isDark: ThemeManager.systemIsDark())
    }

    /// 主应用可能随时更新共享配置；在激活、组合开始与刷新时检查文件修改时间后按需重载。
    private func reloadConfigIfNeeded(force: Bool) {
        let fm = FileManager.default
        var stamp = "none"
        var latest: Date?
        var latestPath: String?
        for url in ImePaths.configCandidates where fm.fileExists(atPath: url.path) {
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let modified = attrs[.modificationDate] as? Date {
                if latest == nil || modified > latest! {
                    latest = modified
                    latestPath = url.path
                }
            }
        }
        if let latest = latest {
            stamp = "\(latestPath ?? "")|\(latest.timeIntervalSince1970)"
        }
        if !force && stamp == configStampKey { return }
        configStampKey = stamp
        let loaded = ImeSharedConfig.load()
        config = loaded.config
        if let warning = loaded.warning {
            ImeLogger.shared.warn(warning)
        }
        ImeLogger.shared.info("配置已加载 skin=\(config.skinId) mascot=\(config.mascotEnabled) 来源=\(loaded.sourcePath == nil ? "默认值" : "共享配置")")
    }

    private func refreshPanelForCurrentState() {
        guard currentOutput.isComposing || !currentOutput.preedit.isEmpty else { return }
        guard let client = client() else { return }
        let theme = currentTheme()
        let state = CandidatePanelState(preedit: currentOutput.preedit,
                                        candidates: currentOutput.candidates,
                                        pageIndex: currentOutput.pageIndex,
                                        pageCount: currentOutput.pageCount,
                                        notice: EngineHost.shared.notice,
                                        theme: theme,
                                        mascotEnabled: config.mascotEnabled,
                                        reduceMotion: config.reduceMotion)
        panelController.refreshTheme(theme, state: state, cursorRect: cursorRectForPanel ?? cursorRect(for: client))
    }

    // MARK: - 输入菜单

    override func menu() -> NSMenu! {
        reloadConfigIfNeeded(force: false)
        let menu = NSMenu(title: "SlimeWorks")
        menu.autoenablesItems = false

        let toggle = NSMenuItem(title: asciiMode ? "切换到中文" : "切换到英文",
                                action: #selector(menuToggleAscii(_:)), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        let skins = NSMenu(title: "皮肤")
        let options: [(String, String)] = [("slime_works", "SlimeWorks 协调"), ("black_cat_pink", "黑猫粉灰")]
        for (id, title) in options {
            let item = NSMenuItem(title: title + (currentSkinID() == id ? "（当前）" : ""),
                                  action: #selector(menuSelectSkin(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            skins.addItem(item)
        }
        let skinRoot = NSMenuItem(title: "皮肤", action: nil, keyEquivalent: "")
        menu.addItem(skinRoot)
        menu.setSubmenu(skins, for: skinRoot)

        let reload = NSMenuItem(title: "重新加载配置与主题",
                                action: #selector(menuReload(_:)), keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)
        return menu
    }

    @objc private func menuToggleAscii(_ sender: Any?) {
        asciiMode.toggle()
        if asciiMode, let client = client() {
            cancelComposition(client: client)
        }
    }

    @objc private func menuSelectSkin(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        // 本次会话内临时覆盖皮肤（不写共享配置；主应用/重启后以 ime_config.json 为准）。
        skinOverride = id
        refreshPanelForCurrentState()
    }

    @objc private func menuReload(_ sender: Any?) {
        skinOverride = nil
        reloadConfigIfNeeded(force: true)
        ThemeManager.shared.reload()
        refreshPanelForCurrentState()
    }
}
