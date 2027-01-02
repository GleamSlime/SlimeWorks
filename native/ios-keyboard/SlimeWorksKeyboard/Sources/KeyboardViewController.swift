import UIKit

/// SlimeWorks 拼音键盘扩展主控制器（`UIInputViewController`）。
///
/// 职责：系统键盘生命周期、共享配置只读加载、主题应用、按键语义、候选栏刷新、浮层（剪切板/颜文字/展开候选/引导）、
/// 吉祥物联动、横竖屏/安全区高度约束与内存告警降级。所有业务状态在扩展进程内，不写共享容器。
final class KeyboardViewController: UIInputViewController {
    private let configStore = SharedConfigStore()
    private let themeStore = ThemeStore()
    /// 个人词频与自造词持久化到扩展进程本地 UserDefaults（跨会话保留；节点快照仍由主应用写入共享容器）。
    private static let personalStorage = UserDefaultsPersonalStorage(defaults: .standard)
    private let engine = PinyinEngine(
        personal: PersonalFrequencyStore(storage: KeyboardViewController.personalStorage),
        userDictionary: UserDictionaryStore(storage: KeyboardViewController.personalStorage)
    )
    private let keyboardView = KeyboardView()
    private var heightConstraint: NSLayoutConstraint?

    private var sharedConfig = ImeSharedConfig.defaults
    private var loadedFromShared = false
    private var activeSkinId = ImeSharedConfig.defaults.skinId
    private var mascotEnabled = true
    private var isReduceMotion = false
    private var hasFullAccessFlag = false
    private var isEnglishMode = false
    /// 从哪个输入面板进入符号/数字/Emoji 浮层（用于返回时回到九宫格或字母键盘）。
    private var basePanel: KeyboardPanel = .letters
    private var dictTag = "builtin"
    private var displayedCandidates: [Candidate] = []
    /// 长句纠错（P1）：异步请求 Ollama / 云拼音网关，结果只对应当前组合串。
    private let llmService = LLMCorrectionService()
    private var llmCandidate: Candidate?
    private var llmPreeditKey = ""
    private var contextText: String = ""
    private var lowMemoryMode = false
    private var lastLayoutSignature = ""
    private var lastAppliedDark = false
    private var isVisible = false

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        setupKeyboardView()
        loadInitialState()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasFullAccessFlag = hasFullAccess
        keyboardView.needsGlobe = needsInputModeSwitchKey
        keyboardView.returnLabel = currentReturnLabel()
        applyCurrentTheme()
        refreshCandidateBar()
        view.setNeedsUpdateConstraints()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisible = true
        refreshContextFromProxy()
        refreshCandidateBar()
        keyboardView.startAnimations()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        // 停止吉祥物定时器、手臂/粒子动画与提示定时器，避免退到后台后持续占用 CPU/内存。
        keyboardView.stopAnimations()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // 低内存：释放粒子图层、降级静态吉祥物、清理预测/词频缓存与非当前皮肤。
        lowMemoryMode = true
        keyboardView.enterLowMemoryMode()
        engine.handleMemoryWarning()
        themeStore.purge(keeping: activeSkinId)
        refreshCandidateBar()
    }

    override func updateViewConstraints() {
        super.updateViewConstraints()
        let desired = desiredKeyboardHeight()
        if let constraint = heightConstraint {
            if abs(constraint.constant - desired) > 0.5 {
                constraint.constant = desired
            }
        } else if desired > 0 {
            // 请求高度 = 内容推荐高度 + 上下安全区；优先级 999 允许系统按可用空间微调。
            let constraint = view.heightAnchor.constraint(equalToConstant: desired)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            heightConstraint = constraint
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let insets = view.safeAreaInsets
        let compact = traitCollection.verticalSizeClass == .compact
        let isDark = traitCollection.userInterfaceStyle == .dark
        let signature = "\(Int(view.bounds.width.rounded()))-\(Int(insets.top.rounded()))-\(Int(insets.bottom.rounded()))-\(Int(insets.left.rounded()))-\(compact)-\(isDark)-\(mascotEnabled)"
        if signature != lastLayoutSignature {
            lastLayoutSignature = signature
            if isDark != lastAppliedDark {
                applyCurrentTheme()
            }
            view.setNeedsUpdateConstraints()
        }
        let desired = desiredKeyboardHeight()
        if abs((heightConstraint?.constant ?? 0) - desired) > 0.5 {
            view.setNeedsUpdateConstraints()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        let darkChanged = previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle
        let sizeChanged = previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        if darkChanged || sizeChanged {
            applyCurrentTheme()
            view.setNeedsUpdateConstraints()
            view.setNeedsLayout()
        }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshContextFromProxy()
        keyboardView.returnLabel = currentReturnLabel()
        if engine.preedit.isEmpty {
            refreshCandidateBar()
        }
    }

    // MARK: - 初始化与共享配置

    private func setupKeyboardView() {
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardView)
        // 键盘内容固定在安全区之内：底部避开 Home 指示条，横屏时避开左右安全区。
        NSLayoutConstraint.activate([
            keyboardView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            keyboardView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        keyboardView.onKeyAction = { [weak self] spec in self?.handleKey(spec) }
        keyboardView.onToolAction = { [weak self] tool in self?.handleTool(tool) }
        keyboardView.onCandidateSelected = { [weak self] index in self?.selectCandidate(at: index) }
        keyboardView.onExpandCandidates = { [weak self] in self?.showCandidatesSheet() }
        keyboardView.onStatusTap = { [weak self] in self?.handleStatusTap() }
        keyboardView.onCursorMove = { [weak self] steps in self?.moveCursor(by: steps) }
    }

    /// 读取共享容器（只读）并初始化主题、吉祥物、词库与个人词频；任何缺失/损坏都回退默认值。
    private func loadInitialState() {
        let now = PinyinEngine.nowMs()
        let loaded = configStore.loadConfig()
        sharedConfig = loaded.config
        loadedFromShared = loaded.loadedFromShared
        activeSkinId = ThemeCatalog.normalizedSkinId(sharedConfig.skinId)
        mascotEnabled = sharedConfig.mascotEnabled
        isReduceMotion = sharedConfig.reduceMotion || UIAccessibility.isReduceMotionEnabled
        hasFullAccessFlag = hasFullAccess

        // 个人词频只读快照：仅当 node_id 与当前配置一致时载入（按节点隔离，不混用旧节点词频）。
        if let personal = configStore.loadPersonalFrequency(), personal.nodeId == sharedConfig.nodeId {
            engine.personal.load(personal, nowMs: now)
        }
        dictTag = engine.dictionaryTag
        if let lines = configStore.loadLiteDictionaryLines() {
            let count = engine.loadDictionary(lines: lines, versionTag: "lite-\(sharedConfig.dictVersion)")
            if count > 0 { dictTag = "lite-\(sharedConfig.dictVersion)" }
        }

        keyboardView.returnLabel = currentReturnLabel()
        keyboardView.needsGlobe = needsInputModeSwitchKey
        keyboardView.setMascotEnabled(mascotEnabled)
        keyboardView.setReduceMotion(isReduceMotion)
        keyboardView.setPanel(.letters)
        keyboardView.toolbarView.setToolDimmed(.mascot, dimmed: !mascotEnabled)
        applyCurrentTheme()
        refreshCandidateBar()
        view.setNeedsUpdateConstraints()
    }

    /// 依据当前 trait 应用主题（light/dark）；会话内切换主题只改内存。
    private func applyCurrentTheme() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        lastAppliedDark = isDark
        let palette = themeStore.palette(for: activeSkinId, isDark: isDark)
        view.backgroundColor = palette.background
        keyboardView.apply(palette: palette, isDark: isDark)
        keyboardView.toolbarView.setToolDimmed(.mascot, dimmed: !mascotEnabled)
    }

    // MARK: - 高度与安全区

    /// 期望的扩展总高度：工具栏 + 吉祥物条（若显示）+ 候选栏 + 4 行键位 + 上下安全区。
    private func desiredKeyboardHeight() -> CGFloat {
        let insets = view.safeAreaInsets
        let compact = traitCollection.verticalSizeClass == .compact
        let mascotVisible = mascotEnabled && !compact
        let metrics = KeyboardLayoutCalculator.metrics(for: .zero, mascotVisible: mascotVisible, compactHeight: compact)
        return ceil(metrics.preferredHeight + insets.top + insets.bottom)
    }

    // MARK: - 按键语义

    private func handleKey(_ spec: KeySpec) {
        switch spec.action {
        case .letter(let ch):
            if isEnglishMode {
                // 英文模式：字母直接上屏，不进入拼音组合串；Shift 单次生效。
                let text = keyboardView.isShifted ? ch.uppercased() : ch.lowercased()
                if keyboardView.isShifted { keyboardView.setShifted(false) }
                insertDirect(text)
                return
            }
            let text = keyboardView.isShifted ? ch.uppercased() : ch.lowercased()
            if engine.appendLetter(text) {
                if keyboardView.isShifted { keyboardView.setShifted(false) }
                refreshCandidateBar()
            }
        case .number(let digit):
            // 数字小键盘直接上屏；若仍有拼音组合串先提交首候选。
            commitCompositionIfNeeded()
            insertDirect(digit)
        case .symbol(let symbol):
            commitCompositionIfNeeded()
            insertDirect(symbol)
            // 符号面板输入后：未锁定时自动返回来源面板（字母 / 九宫格）。
            if keyboardView.panel == .symbols && !keyboardView.symbolLocked {
                returnToBasePanel()
            }
        case .emoji(let emoji):
            commitCompositionIfNeeded()
            insertDirect(emoji)
        case .shift:
            keyboardView.setShifted(!keyboardView.isShifted)
        case .backspace:
            handleBackspace()
        case .space:
            handleSpace()
        case .returnKey:
            handleReturn()
        case .switchToNumbers:
            if keyboardView.panel != .numbers { basePanel = currentBasePanel() }
            keyboardView.setPanel(.numbers)
        case .switchToLetters:
            if keyboardView.panel == .symbols || keyboardView.panel == .numbers || keyboardView.panel == .emoji {
                returnToBasePanel()
            } else {
                keyboardView.setPanel(.letters)
            }
        case .switchToSymbols:
            if keyboardView.panel != .symbols {
                if keyboardView.panel != .numbers && keyboardView.panel != .emoji { basePanel = currentBasePanel() }
                keyboardView.setPanel(.symbols)
            }
        case .switchToEmoji:
            if keyboardView.panel == .emoji {
                returnToBasePanel()
            } else {
                if keyboardView.panel != .numbers && keyboardView.panel != .symbols { basePanel = currentBasePanel() }
                keyboardView.setPanel(.emoji)
            }
        case .toggleLanguage:
            toggleLanguageMode()
        case .globe:
            advanceToNextInputMode()
        case .nineDigit(let digit):
            if isEnglishMode { toggleLanguageMode() }
            if engine.appendNineDigit(digit) {
                refreshCandidateBar()
            }
        case .selectSymbolCategory(let index):
            keyboardView.setSymbolPanel(category: index, page: 0, locked: keyboardView.symbolLocked)
        case .symbolPage(let delta):
            keyboardView.setSymbolPanel(
                category: keyboardView.symbolCategory,
                page: keyboardView.symbolPage + delta,
                locked: keyboardView.symbolLocked
            )
        case .toggleSymbolLock:
            keyboardView.setSymbolPanel(
                category: keyboardView.symbolCategory,
                page: keyboardView.symbolPage,
                locked: !keyboardView.symbolLocked
            )
            keyboardView.showToast(keyboardView.symbolLocked ? "符号面板已锁定" : "符号面板已解锁")
        }
    }

    /// 当前主输入面板（字母或九宫格）。
    private func currentBasePanel() -> KeyboardPanel {
        engine.isNineKeyMode ? .nineKey : .letters
    }

    /// 从符号/数字/Emoji 浮层返回主输入面板，并清理浮层占用状态。
    private func returnToBasePanel() {
        let target: KeyboardPanel = basePanel == .nineKey ? .nineKey : .letters
        keyboardView.setPanel(target)
        if target == .letters && engine.preedit.isEmpty { refreshCandidateBar() }
    }

    /// 空格横向滑动：按字符数移动光标。
    private func moveCursor(by steps: Int) {
        guard steps != 0, textDocumentProxy.hasText else { return }
        textDocumentProxy.adjustTextPosition(byCharacterOffset: steps)
        refreshContextFromProxy()
    }

    /// 中英文切换：切到英文前先提交当前拼音组合串；切回中文后恢复拼音输入。
    private func toggleLanguageMode() {
        if !isEnglishMode {
            commitCompositionIfNeeded()
        }
        isEnglishMode.toggle()
        keyboardView.setEnglishMode(isEnglishMode)
        keyboardView.showToast(isEnglishMode ? "英文模式" : "中文模式")
        if keyboardView.panel == .symbols { dashboardResetSymbolPanelIfNeeded() }
        refreshCandidateBar()
    }

    /// 中英文切换后符号面板分类保持不变（符号面板本身包含中/英两类），无需重置。
    private func dashboardResetSymbolPanelIfNeeded() {}

    private func handleBackspace() {
        if engine.backspace() {
            // 组合串被清空 → 吉祥物复位待机
            if engine.preedit.isEmpty {
                keyboardView.notifyCompositionCleared()
            }
            refreshCandidateBar()
        } else {
            textDocumentProxy.deleteBackward()
            refreshContextFromProxy()
            refreshCandidateBar()
        }
    }

    private func handleSpace() {
        if !engine.preedit.isEmpty {
            commitFirstCandidate()
        } else {
            insertDirect(" ")
        }
    }

    /// 回车：有组合串时直接上屏原始拼音（不选首候选）；无组合串时换行。
    private func handleReturn() {
        if !engine.preedit.isEmpty {
            let raw = engine.commitRawPreedit()
            keyboardView.notifyCompositionCleared()
            insertDirect(raw)
            return
        }
        insertDirect("\n")
    }

    private func commitFirstCandidate() {
        guard !engine.preedit.isEmpty else { return }
        if let first = displayedCandidates.first {
            selectCandidateObject(first)
        } else if let raw = engine.candidates(for: engine.preedit, context: contextText).first {
            selectCandidateObject(raw)
        } else {
            let original = engine.preedit
            engine.clearComposition()
            insertDirect(original)
        }
    }

    /// 直接插入上屏（符号/Emoji/空格/换行/剪切板文本）。
    private func insertDirect(_ text: String) {
        textDocumentProxy.insertText(text)
        refreshContextFromProxy()
        refreshCandidateBar()
    }

    /// 有组合串时先提交首候选（用于符号/Emoji/颜文字/剪切板文本插入之前）。
    private func commitCompositionIfNeeded() {
        guard !engine.preedit.isEmpty else { return }
        commitFirstCandidate()
    }

    private func selectCandidate(at index: Int) {
        guard index >= 0, index < displayedCandidates.count else { return }
        selectCandidateObject(displayedCandidates[index])
    }

    private func selectCandidateObject(_ candidate: Candidate) {
        let now = PinyinEngine.nowMs()
        let text = engine.select(candidate, context: contextText, nowMs: now)
        textDocumentProxy.insertText(text)
        keyboardView.notifyConfirmed()
        refreshContextFromProxy()
        refreshCandidateBar()
    }

    // MARK: - 候选栏与上下文

    private func refreshContextFromProxy() {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        contextText = String(before.suffix(40))
    }

    private func refreshCandidateBar() {
        let ctx = contextText.isEmpty ? String((textDocumentProxy.documentContextBeforeInput ?? "").suffix(40)) : contextText
        let preedit = engine.preedit
        var state = CandidateBarState()
        state.preedit = engine.preeditDisplay
        if preedit.isEmpty {
            llmService.cancel()
            llmCandidate = nil
            llmPreeditKey = ""
            // 无组合串：展示下一词联想候选；无联想时显示一行占位或权限引导。
            let predictions = engine.predictCandidates(preedit: "", context: ctx)
            displayedCandidates = Array(predictions.prefix(PinyinEngine.maxCandidates))
            state.candidates = displayedCandidates
            state.isPrediction = !displayedCandidates.isEmpty
            if displayedCandidates.isEmpty {
                let status = statusPlaceholder()
                state.placeholder = status.text
                state.placeholderIsHint = status.isHint
            }
        } else {
            let candidates = engine.candidates(for: preedit, context: ctx)
            // 长句纠错缓存命中：同一组合串直接复用，否则清空并视条件发起异步请求。
            let requestKey = preedit + "|" + (candidates.first?.text ?? "")
            if llmPreeditKey != requestKey {
                llmCandidate = nil
                llmPreeditKey = requestKey
            }
            var merged = candidates
            if let extra = llmCandidate, !merged.contains(where: { $0.text == extra.text }) {
                merged.insert(extra, at: 0)
            }
            displayedCandidates = merged
            state.candidates = merged
            state.isPrediction = false
            if merged.isEmpty {
                state.placeholder = "无候选，按空格输入首候选 / 回车输入原文"
                state.placeholderIsHint = false
            }
            let localChineseCount = candidates.filter { $0.kind == .chinese }.count
            maybeRequestLLMCorrection(
                preedit: preedit, localBest: candidates.first?.text ?? "", localChineseCount: localChineseCount
            )
        }
        keyboardView.candidateBar.render(state)
    }

    /// 长句纠错 / 本地无中文候选兜底：满足条件时异步请求，结果仍对应当前组合串才插入首候选并刷新候选栏。
    private func maybeRequestLLMCorrection(preedit: String, localBest: String, localChineseCount: Int) {
        guard hasFullAccessFlag else { return }
        let eligible = LLMCorrection.shouldRequest(config: sharedConfig, preedit: preedit)
            || (localChineseCount == 0 && LLMCorrection.shouldRequestFallback(config: sharedConfig, preedit: preedit))
        guard eligible else { return }
        if llmCandidate != nil, llmPreeditKey.hasPrefix(preedit + "|") { return }
        let expectedKey = preedit + "|" + localBest
        llmService.correct(config: sharedConfig, pinyin: preedit, localBest: localBest) { [weak self] candidate in
            guard let self = self, let candidate = candidate else { return }
            guard self.engine.preedit == preedit, self.llmPreeditKey == expectedKey else { return }
            self.llmCandidate = candidate
            if !self.displayedCandidates.contains(where: { $0.text == candidate.text }) {
                self.displayedCandidates.insert(candidate, at: 0)
            }
            self.refreshCandidateBar()
        }
    }

    private func statusPlaceholder() -> (text: String, isHint: Bool) {
        if !hasFullAccessFlag {
            return ("未开启「允许完全访问」· 仅本地输入（点此查看引导）", true)
        }
        if isEnglishMode {
            return ("英文模式 · 点击「中/英」切回中文", false)
        }
        if dictTag == "builtin" {
            return ("内置离线词库 · 输入拼音开始", false)
        }
        if dictTag == "builtin-lite" {
            return ("内置词库 · 输入拼音开始", false)
        }
        return ("已加载 lite 词库 · 输入拼音开始", false)
    }

    private func currentReturnLabel() -> String {
        switch textDocumentProxy.returnKeyType ?? .default {
        case .send: return "发送"
        case .go: return "前往"
        case .search: return "搜索"
        case .done: return "完成"
        case .next: return "下一项"
        default: return "换行"
        }
    }

    // MARK: - 工具栏

    private func handleTool(_ tool: ToolbarTool) {
        switch tool {
        case .settings:
            presentMessage(KeyboardSheetBuilder.settingsGuide(
                skinName: themeStore.displayName(for: activeSkinId),
                dictTag: dictTag,
                hasFullAccess: hasFullAccessFlag
            ))
        case .keyboard:
            keyboardView.setPanel(.letters)
            keyboardView.showToast("字母键盘")
        case .emoji:
            keyboardView.setPanel(keyboardView.panel == .emoji ? .letters : .emoji)
        case .textStyle:
            presentMessage(KeyboardSheetBuilder.message(
                title: "文字样式",
                message: "键盘字体、键帽圆角与配色由主题 Token 驱动（当前主题：\(themeStore.displayName(for: activeSkinId))）。\n\n主题与文字样式请在 SlimeWorks 主应用「设置 → 其他设置 → 输入法」中配置；本扩展只读。"
            ))
        case .kaomoji:
            showKaomojiSheet()
        case .chat:
            presentMessage(KeyboardSheetBuilder.message(
                title: "对话",
                message: "AI 对话候选尚未接入键盘扩展。\n\n当前仅支持本地离线输入与本地联想；节点在线联想（ime_predict）与对话能力待后续接入。",
                footer: "未开启「允许完全访问」时不会发起任何网络请求。"
            ))
        case .theme:
            toggleTheme()
        case .sticker:
            presentMessage(KeyboardSheetBuilder.message(title: "贴纸", message: "贴纸面板尚未接入键盘扩展（规划为 P1）。"))
        case .mascot:
            toggleMascot()
        case .layout:
            showLayoutSheet()
        case .clipboard:
            showClipboardSheet()
        }
    }

    /// 布局选择：标准全拼 / 九宫格 / 双拼（小鹤 / 自然码 / 微软）。
    private func showLayoutSheet() {
        let current = engine.isNineKeyMode ? "ninekey" : engine.schema.rawValue
        func mark(_ id: String) -> String { current == id ? " · 当前" : "" }
        let rows: [SheetRow] = [
            SheetRow(id: "layout:quanpin", title: "标准全拼 QWERTY" + mark("quanpin"), subtitle: "字母键上划输入数字与中/英文符号，空格横向滑动移动光标", symbolName: "keyboard", enabled: true),
            SheetRow(id: "layout:ninekey", title: "九宫格 T9" + mark("ninekey"), subtitle: "2-9 数字键按 T9 映射出拼音候选", symbolName: "square.grid.3x3", enabled: true),
            SheetRow(id: "layout:xiaohe", title: "小鹤双拼" + mark("xiaohe"), subtitle: "双拼方案：zh→v，ch→i，sh→u", symbolName: "character", enabled: true),
            SheetRow(id: "layout:ziranma", title: "自然码双拼" + mark("ziranma"), subtitle: "双拼方案：自然码键位", symbolName: "character", enabled: true),
            SheetRow(id: "layout:microsoft", title: "微软双拼" + mark("microsoft"), subtitle: "双拼方案：微软键位", symbolName: "character", enabled: true),
        ]
        let content = SheetContent(title: "键盘布局", notice: "选择后立即生效（本次会话）", rows: rows, emptyText: nil, footer: "九宫格与双拼候选均由本地离线词库驱动。")
        keyboardView.showSheet(content, onSelect: { [weak self] rowId in
            self?.applyLayoutRow(rowId)
        })
    }

    private func applyLayoutRow(_ rowId: String) {
        guard rowId.hasPrefix("layout:") else { return }
        let id = String(rowId.dropFirst("layout:".count))
        engine.clearComposition()
        if id == "ninekey" {
            engine.setNineKeyMode(true)
            engine.schema = .quanpin
            basePanel = .nineKey
            keyboardView.setPanel(.nineKey)
            keyboardView.showToast("九宫格 T9")
        } else if let schema = PinyinSchema(rawValue: id) {
            engine.setNineKeyMode(false)
            engine.schema = schema
            basePanel = .letters
            keyboardView.setPanel(.letters)
            keyboardView.showToast("布局：\(schema.displayName)")
        }
        keyboardView.notifyCompositionCleared()
        refreshCandidateBar()
    }

    /// 会话内切换主题（slime_works ↔ black_cat_pink），不写共享容器。
    private func toggleTheme() {
        activeSkinId = ThemeCatalog.nextSkinId(after: activeSkinId)
        applyCurrentTheme()
        keyboardView.showToast("主题：\(themeStore.displayName(for: activeSkinId))（仅本次会话）")
    }

    /// 会话内开关吉祥物（不写共享容器）；关闭后隐藏条带并重新申请键盘高度。
    private func toggleMascot() {
        mascotEnabled.toggle()
        keyboardView.setMascotEnabled(mascotEnabled)
        keyboardView.toolbarView.setToolDimmed(.mascot, dimmed: !mascotEnabled)
        view.setNeedsUpdateConstraints()
        view.updateConstraintsIfNeeded()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        if mascotEnabled && isVisible {
            keyboardView.startAnimations()
        }
        keyboardView.showToast(mascotEnabled ? "吉祥物已开启（仅本次会话）" : "吉祥物已关闭（仅本次会话）")
    }

    private func presentMessage(_ content: SheetContent) {
        keyboardView.showSheet(content, onSelect: nil)
    }

    private func handleStatusTap() {
        if !hasFullAccessFlag {
            presentMessage(KeyboardSheetBuilder.fullAccessGuide())
        } else {
            presentMessage(KeyboardSheetBuilder.settingsGuide(
                skinName: themeStore.displayName(for: activeSkinId),
                dictTag: dictTag,
                hasFullAccess: hasFullAccessFlag
            ))
        }
    }

    // MARK: - 浮层：展开候选 / 颜文字 / 剪切板

    private func showCandidatesSheet() {
        guard !displayedCandidates.isEmpty else { return }
        let snapshot = displayedCandidates
        let preedit = engine.preedit
        let sheet = KeyboardSheetBuilder.candidates(snapshot, preedit: preedit, topCandidate: snapshot.first)
        keyboardView.showSheet(sheet, onSelect: { [weak self] rowId in
            guard let self = self else { return }
            if rowId == KeyboardSheetBuilder.addUserWordRowId {
                self.addUserWordFromComposition(topCandidate: snapshot.first)
                return
            }
            guard let index = Self.parseIndex(rowId, prefix: "cand:"),
                  index < snapshot.count else { return }
            self.selectCandidateObject(snapshot[index])
        })
    }

    /// 把当前组合串与首候选保存为自造词（持久化并立即参与排序），随后按普通选词上屏。
    private func addUserWordFromComposition(topCandidate: Candidate?) {
        let preedit = engine.preedit
        guard !preedit.isEmpty, let topCandidate = topCandidate, topCandidate.kind == .chinese else {
            keyboardView.showToast("当前没有可保存的中文候选")
            return
        }
        guard engine.addUserWord(pinyin: preedit, word: topCandidate.text) else {
            keyboardView.showToast("自造词保存失败：请检查拼音格式")
            return
        }
        keyboardView.showToast("已添加自造词：\(topCandidate.text)")
        selectCandidateObject(topCandidate)
        refreshCandidateBar()
    }

    private func showKaomojiSheet() {
        keyboardView.showSheet(KeyboardSheetBuilder.kaomoji(), onSelect: { [weak self] rowId in
            guard let self = self,
                  let index = Self.parseIndex(rowId, prefix: "kaomoji:"),
                  index < KeyboardSheetBuilder.kaomojiList.count else { return }
            self.commitCompositionIfNeeded()
            self.insertDirect(KeyboardSheetBuilder.kaomojiList[index])
        })
    }

    /// 剪切板入口：读取共享容器只读缓存 `ime_clipboard_cache.json`；文本条目点击上屏，图片/密文条目给出引导。
    private func showClipboardSheet() {
        let snapshot = configStore.loadClipboardCache()
        let content = KeyboardSheetBuilder.clipboard(
            snapshot: snapshot, config: sharedConfig, hasFullAccess: hasFullAccessFlag, nowMs: PinyinEngine.nowMs()
        )
        let entries = Array((snapshot?.entries ?? []).prefix(KeyboardSheetBuilder.maxClipboardRows))
        keyboardView.showSheet(content, onSelect: { [weak self] rowId in
            self?.handleClipboardRow(rowId, entries: entries)
        })
    }

    private func handleClipboardRow(_ rowId: String, entries: [ClipboardCacheEntry]) {
        if let index = Self.parseIndex(rowId, prefix: "clip:"), index < entries.count {
            let entry = entries[index]
            if entry.isInsertableText, let text = entry.text {
                insertDirect(text)
                keyboardView.showToast("已从剪切板插入文本")
            } else {
                keyboardView.showToast("该条目需在 SlimeWorks 主应用中复制")
            }
        } else if rowId.hasPrefix("clip-image:") {
            keyboardView.showToast("图片条目请在 SlimeWorks 主应用中复制")
        } else if rowId.hasPrefix("clip-unavailable:") {
            keyboardView.showToast("条目已加密或仅含密文，请在 SlimeWorks 主应用中复制")
        } else if rowId.hasPrefix("clip-unknown:") {
            keyboardView.showToast("该条目类型暂不支持插入")
        }
    }

    private static func parseIndex(_ rowId: String, prefix: String) -> Int? {
        guard rowId.hasPrefix(prefix) else { return nil }
        return Int(rowId.dropFirst(prefix.count))
    }
}
