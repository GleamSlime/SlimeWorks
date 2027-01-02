import UIKit

/// 可视化冒烟页：上方为「已上屏文本」预览，下方为真实 `KeyboardView`（304pt 高，与扩展竖屏内容高度一致）。
final class HarnessViewController: UIViewController {
    private let themeStore = ThemeStore(bundle: Bundle.main)
    private let engine = PinyinEngine()
    private var keyboardView: KeyboardView!
    private let previewLabel = UILabel()
    private let hintLabel = UILabel()

    private var skinId = "slime_works"
    private var isDark = false
    private var palette: KeyboardPalette?
    private var committed = ""
    private var displayed: [Candidate] = []
    private var demoStarted = false
    private var isEnglishMode = false
    private var basePanel: KeyboardPanel = .letters

    override func viewDidLoad() {
        super.viewDidLoad()
        let args = ProcessInfo.processInfo.arguments
        if args.contains("black_cat_pink") { skinId = "black_cat_pink" }
        isDark = args.contains("dark")
        if isDark { overrideUserInterfaceStyle = .dark }

        let palette = themeStore.palette(for: skinId, isDark: isDark)
        self.palette = palette
        view.backgroundColor = palette.background

        previewLabel.font = .systemFont(ofSize: 20, weight: .medium)
        previewLabel.textColor = palette.keyText
        previewLabel.numberOfLines = 0
        previewLabel.text = "（已上屏文本预览）"
        view.addSubview(previewLabel)

        hintLabel.font = .systemFont(ofSize: 12, weight: .regular)
        hintLabel.textColor = palette.textSecondary
        hintLabel.numberOfLines = 0
        hintLabel.text = "Harness · 皮肤 \(themeStore.displayName(for: skinId)) · \(isDark ? "dark" : "light") · 仅冒烟渲染用"
        view.addSubview(hintLabel)

        keyboardView = KeyboardView()
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardView)
        let keyboardHeight = keyboardView.heightAnchor.constraint(equalToConstant: 304)
        keyboardHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            keyboardView.heightAnchor.constraint(equalToConstant: 304),
        ])
        keyboardView.setMascotEnabled(true)
        keyboardView.setReduceMotion(false)
        keyboardView.apply(palette: palette, isDark: isDark)

        keyboardView.onKeyAction = { [weak self] spec in self?.handleKey(spec) }
        keyboardView.onToolAction = { [weak self] tool in self?.handleTool(tool) }
        keyboardView.onCandidateSelected = { [weak self] index in self?.selectCandidate(at: index) }
        keyboardView.onExpandCandidates = { [weak self] in self?.showCandidatesSheet() }
        keyboardView.onStatusTap = { [weak self] in self?.keyboardView.showToast("状态提示被点击") }
        keyboardView.onCursorMove = { [weak self] steps in self?.keyboardView.showToast("光标移动 \(steps)") }
        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = view.safeAreaInsets.top + 12
        previewLabel.frame = CGRect(x: 16, y: top, width: view.bounds.width - 32, height: 72)
        hintLabel.frame = CGRect(x: 16, y: top + 76, width: view.bounds.width - 32, height: 34)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        keyboardView.startAnimations()
        guard !demoStarted else { return }
        demoStarted = true
        let args = ProcessInfo.processInfo.arguments
        if args.contains("numbers") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "key_numbers")
            }
        }
        if args.contains("emoji") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "key_emoji")
            }
        }
        if args.contains("symbols") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "key_symbols")
            }
        }
        if args.contains("english") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "key_language")
            }
        }
        if args.contains("swipeup") {
            // 模拟在 q 键上划输入次符号「1」，验证上划回调到键位动作链路
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.keyboardView.simulateSwipeUpForDiagnostics(keyId: "letter_q")
            }
        }
        if args.contains("popup") || args.contains("popuppanel") {
            let showPanel = args.contains("popuppanel")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.keyboardView.showKeyPopupForDiagnostics(keyId: "letter_j", panel: showPanel)
            }
        }
        if args.contains("zheyang") || args.contains("longsentence") {
            let phrase = Array("zheyangshurumeiwenti")
            for (index, ch) in phrase.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 + Double(index) * 0.03) { [weak self] in
                    self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_\(ch)")
                }
            }
        }
        if args.contains("rawreturn") {
            let phrase = Array("zheyang")
            for (index, ch) in phrase.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 + Double(index) * 0.04) { [weak self] in
                    self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_\(ch)")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "key_return")
            }
        }
        if args.contains("ninekey") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self = self else { return }
                self.engine.clearComposition()
                self.engine.setNineKeyMode(true)
                self.keyboardView.setPanel(.nineKey)
                self.refresh()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.keyboardView.simulatePressForDiagnostics(keyId: "nine_9")
                    self?.keyboardView.simulatePressForDiagnostics(keyId: "nine_4")
                    self?.keyboardView.simulatePressForDiagnostics(keyId: "nine_8")
                }
            }
        }
        if args.contains("shuangpin") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self = self else { return }
                self.engine.clearComposition()
                self.engine.setNineKeyMode(false)
                self.engine.schema = .xiaohe
                self.keyboardView.setPanel(.letters)
                for (index, ch) in Array("veyh").enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 + Double(index) * 0.05) { [weak self] in
                        self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_\(ch)")
                    }
                }
            }
        }
        if args.contains("arm") {
            // 按住 t 键 1.2s（爪保持按在键上），随后抬手看甩尾回收。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_t", autoReleaseAfter: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.keyboardView.simulateReleaseForDiagnostics(keyId: "letter_t")
            }
        }
        if args.contains("longhold") {
            // 长按 3s 回归：按住期间吉祥物始终只应有「伸出的那只手」，不得冒出闲置垂臂。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_t", autoReleaseAfter: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.8) { [weak self] in
                self?.keyboardView.simulateReleaseForDiagnostics(keyId: "letter_t")
            }
        }
        if args.contains("longdel") {
            // 长按退格 3s 回归：删除清空组合串（notifyCompositionCleared）后不得冒出闲置垂臂。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_n")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_i")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "key_backspace", autoReleaseAfter: nil)
            }
            // 长按连发：每 0.45s 输出一次（删空组合串触发清空通知）。
            for step in 1...4 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4 + Double(step) * 0.45) { [weak self] in
                    self?.keyboardView.simulateRepeatForDiagnostics(keyId: "key_backspace")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.5) { [weak self] in
                self?.keyboardView.simulateReleaseForDiagnostics(keyId: "key_backspace")
            }
        }
        if args.contains("twohands") {
            // 双指同时按住左右各一键：两只手应同时伸出各按一个键（互不覆盖）。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_e", autoReleaseAfter: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_p", autoReleaseAfter: nil)
            }
            // 先松开左手键：只收回左手，右手继续按住 p。
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.keyboardView.simulateReleaseForDiagnostics(keyId: "letter_e")
            }
            // 再松开右手键。
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) { [weak self] in
                self?.keyboardView.simulateReleaseForDiagnostics(keyId: "letter_p")
            }
        }
        if args.contains("symbols_cn") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.keyboardView.simulatePressForDiagnostics(keyId: "key_symbols")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    self?.keyboardView.simulatePressForDiagnostics(keyId: "sym_cat_1")
                }
            }
        }
        if args.contains("demo") {
            let keys = ["letter_n", "letter_i", "letter_h", "letter_a", "letter_o"]
            for (index, keyId) in keys.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(index) * 0.08) { [weak self] in
                    self?.keyboardView.simulatePressForDiagnostics(keyId: keyId)
                }
            }
            if args.contains("select") {
                // 选首候选上屏，再输入 nh → 验证词频覆盖（你好 带 ×1 徽标排首位）与下一词联想
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
                    self?.selectCandidate(at: 0)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) { [weak self] in
                    self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_n")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.78) { [weak self] in
                    self?.keyboardView.simulatePressForDiagnostics(keyId: "letter_h")
                }
            }
            if args.contains("sheet") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.showCandidatesSheet() }
            }
            if args.contains("clipboard") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self = self else { return }
                    let content = KeyboardSheetBuilder.clipboard(snapshot: nil, config: ImeSharedConfig.defaults, hasFullAccess: false, nowMs: PinyinEngine.nowMs())
                    self.keyboardView.showSheet(content, onSelect: { _ in })
                }
            }
            if args.contains("theme_pink") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self = self else { return }
                    let palette = self.themeStore.palette(for: "black_cat_pink", isDark: false)
                    self.view.backgroundColor = palette.background
                    self.keyboardView.apply(palette: palette, isDark: false)
                }
            }
        }
    }

    // MARK: - 与 KeyboardViewController 等价的简化按键逻辑（仅用于渲染冒烟）

    private func handleKey(_ spec: KeySpec) {
        switch spec.action {
        case .letter(let ch):
            if isEnglishMode {
                let text = keyboardView.isShifted ? ch.uppercased() : ch.lowercased()
                if keyboardView.isShifted { keyboardView.setShifted(false) }
                insertDirect(text)
                return
            }
            let text = keyboardView.isShifted ? ch.uppercased() : ch.lowercased()
            if engine.appendLetter(text) {
                if keyboardView.isShifted { keyboardView.setShifted(false) }
                refresh()
            }
        case .number(let digit):
            commitCompositionIfNeeded()
            insertDirect(digit)
        case .symbol(let symbol):
            commitCompositionIfNeeded()
            insertDirect(symbol)
            if keyboardView.panel == .symbols && !keyboardView.symbolLocked {
                keyboardView.setPanel(basePanel == .nineKey ? .nineKey : .letters)
            }
        case .emoji(let emoji):
            commitCompositionIfNeeded()
            insertDirect(emoji)
        case .shift:
            keyboardView.setShifted(!keyboardView.isShifted)
        case .backspace:
            if engine.backspace() {
                if engine.preedit.isEmpty { keyboardView.notifyCompositionCleared() }
                refresh()
            } else if !committed.isEmpty {
                committed.removeLast()
                previewLabel.text = committed.isEmpty ? "（已上屏文本预览）" : committed
                refresh()
            }
        case .space:
            if !engine.preedit.isEmpty { commitFirstCandidate() } else { insertDirect(" ") }
        case .returnKey:
            if !engine.preedit.isEmpty {
                let raw = engine.commitRawPreedit()
                keyboardView.notifyCompositionCleared()
                insertDirect(raw)
            } else {
                insertDirect("\n")
            }
        case .switchToNumbers:
            if keyboardView.panel != .numbers { basePanel = engine.isNineKeyMode ? .nineKey : .letters }
            keyboardView.setPanel(.numbers)
        case .switchToLetters:
            if keyboardView.panel == .letters || keyboardView.panel == .nineKey {
                keyboardView.setPanel(.letters)
            } else {
                keyboardView.setPanel(basePanel == .nineKey ? .nineKey : .letters)
            }
        case .switchToSymbols:
            if keyboardView.panel != .symbols {
                if keyboardView.panel != .numbers && keyboardView.panel != .emoji {
                    basePanel = engine.isNineKeyMode ? .nineKey : .letters
                }
                keyboardView.setPanel(.symbols)
            }
        case .switchToEmoji:
            if keyboardView.panel == .emoji {
                keyboardView.setPanel(basePanel == .nineKey ? .nineKey : .letters)
            } else {
                if keyboardView.panel != .numbers && keyboardView.panel != .symbols {
                    basePanel = engine.isNineKeyMode ? .nineKey : .letters
                }
                keyboardView.setPanel(.emoji)
            }
        case .nineDigit(let digit):
            if engine.appendNineDigit(digit) { refresh() }
        case .selectSymbolCategory(let index):
            keyboardView.setSymbolPanel(category: index, page: 0, locked: keyboardView.symbolLocked)
        case .symbolPage(let delta):
            keyboardView.setSymbolPanel(category: keyboardView.symbolCategory, page: keyboardView.symbolPage + delta, locked: keyboardView.symbolLocked)
        case .toggleSymbolLock:
            keyboardView.setSymbolPanel(category: keyboardView.symbolCategory, page: keyboardView.symbolPage, locked: !keyboardView.symbolLocked)
            keyboardView.showToast(keyboardView.symbolLocked ? "符号面板已锁定" : "符号面板已解锁")
        case .toggleLanguage:
            if !isEnglishMode { commitCompositionIfNeeded() }
            isEnglishMode.toggle()
            keyboardView.setEnglishMode(isEnglishMode)
            keyboardView.showToast(isEnglishMode ? "英文模式" : "中文模式")
            refresh()
        case .globe:
            keyboardView.showToast("地球键：扩展内调用 advanceToNextInputMode()")
        }
    }

    private func handleTool(_ tool: ToolbarTool) {
        if tool == .clipboard {
            let content = KeyboardSheetBuilder.clipboard(
                snapshot: nil, config: ImeSharedConfig.defaults, hasFullAccess: false, nowMs: PinyinEngine.nowMs()
            )
            keyboardView.showSheet(content, onSelect: { [weak self] _ in self?.keyboardView.showToast("请先在 SlimeWorks 主应用同步剪切板") })
        } else if tool == .kaomoji {
            keyboardView.showSheet(KeyboardSheetBuilder.kaomoji(), onSelect: { [weak self] rowId in
                guard let self = self, rowId.hasPrefix("kaomoji:"), let index = Int(rowId.dropFirst("kaomoji:".count)),
                      index < KeyboardSheetBuilder.kaomojiList.count else { return }
                self.commitCompositionIfNeeded()
                self.insertDirect(KeyboardSheetBuilder.kaomojiList[index])
            })
        } else {
            keyboardView.showToast("工具栏：\(tool.title)")
        }
    }

    private func selectCandidate(at index: Int) {
        guard index >= 0, index < displayed.count else { return }
        select(displayed[index])
    }

    private func select(_ candidate: Candidate) {
        let text = engine.select(candidate, context: committed, nowMs: PinyinEngine.nowMs())
        keyboardView.notifyConfirmed()
        insertDirect(text)
    }

    private func commitFirstCandidate() {
        guard !engine.preedit.isEmpty else { return }
        if let first = displayed.first {
            select(first)
        } else {
            let raw = engine.preedit
            engine.clearComposition()
            insertDirect(raw)
        }
    }

    private func commitCompositionIfNeeded() {
        guard !engine.preedit.isEmpty else { return }
        commitFirstCandidate()
    }

    private func insertDirect(_ text: String) {
        committed += text
        previewLabel.text = committed.isEmpty ? "（已上屏文本预览）" : committed
        refresh()
    }

    private func refresh() {
        let ctx = String(committed.suffix(20))
        var state = CandidateBarState()
        state.preedit = engine.preeditDisplay
        if engine.preedit.isEmpty {
            let predictions = engine.predictCandidates(preedit: "", context: ctx)
            displayed = predictions
            state.candidates = predictions
            state.isPrediction = !predictions.isEmpty
            if predictions.isEmpty {
                state.placeholder = isEnglishMode ? "英文模式 · 点击「中/英」切回中文" : "内置离线词库 · 输入拼音开始"
                state.placeholderIsHint = false
            }
        } else {
            let candidates = engine.candidates(for: engine.preedit, context: ctx)
            displayed = candidates
            state.candidates = candidates
        }
        keyboardView.candidateBar.render(state)
    }

    private func showCandidatesSheet() {
        guard !displayed.isEmpty else { return }
        let snapshot = displayed
        let sheet = KeyboardSheetBuilder.candidates(snapshot, preedit: engine.preedit, topCandidate: snapshot.first)
        keyboardView.showSheet(sheet, onSelect: { [weak self] rowId in
            guard let self = self else { return }
            if rowId == KeyboardSheetBuilder.addUserWordRowId {
                guard let top = snapshot.first else { return }
                if self.engine.addUserWord(pinyin: self.engine.preedit, word: top.text) {
                    self.keyboardView.showToast("已添加自造词：\(top.text)")
                    self.select(top)
                } else {
                    self.keyboardView.showToast("自造词保存失败")
                }
                return
            }
            guard rowId.hasPrefix("cand:"), let index = Int(rowId.dropFirst("cand:".count)),
                  index < snapshot.count else { return }
            self.select(snapshot[index])
        })
    }
}
