import AppKit
import Foundation

/// 无 UI 自测（`--self-test`）：覆盖共享配置、主题解析、候选窗布局/定位、内置兜底与 librime 真实出词。
/// 任一断言失败以非零退出码结束，供构建脚本与 CI 使用。
enum SelfTest {
    private static var passed = 0
    private static var failed: [String] = []

    private static func check(_ condition: Bool, _ name: String, _ detail: String = "") {
        if condition {
            passed += 1
            print("[PASS] \(name)\(detail.isEmpty ? "" : " :: \(detail)")")
        } else {
            failed.append(name)
            print("[FAIL] \(name)\(detail.isEmpty ? "" : " :: \(detail)")")
        }
    }

    static func run() -> Bool {
        print("== SlimeWorksIME self-test ==")
        print("[INFO] bundle=\(Bundle.main.bundlePath)")
        print("[INFO] librime=\(RimeEngine.version)")
        print("[INFO] 用户数据目录=\(ImePaths.dataDir.path)")

        testSharedConfig()
        testThemes()
        testCandidatePanel()
        testCandidatePanelRendering()
        testBuiltinFallback()
        testRimeEngine()
        testFloatingKeyboard()

        ImeLogger.shared.flush()
        print("== 结果：\(passed) 项通过，\(failed.count) 项失败 ==")
        if !failed.isEmpty {
            print("失败项：\(failed.joined(separator: "; "))")
        }
        return failed.isEmpty
    }

    // MARK: - 共享配置

    private static func testSharedConfig() {
        print("-- 共享配置 --")
        let sample = """
        {"schema_version":1,"node_mode":"remote","node_id":"node-A","node_endpoint":"http://127.0.0.1:9",
         "node_predict_enabled":false,"predict_timeout_ms":250,"skin_id":"black_cat_pink",
         "mascot_enabled":false,"reduce_motion":true,"dict_version":"1.2.3"}
        """
        if let parsed = ImeSharedConfig.parse(Data(sample.utf8)) {
            check(parsed.skinId == "black_cat_pink" && parsed.nodeId == "node-A" && parsed.nodeMode == "remote"
                  && parsed.nodePredictEnabled == false && parsed.predictTimeoutMs == 250
                  && parsed.mascotEnabled == false && parsed.reduceMotion == true && parsed.dictVersion == "1.2.3",
                  "共享配置 JSON 解析")
        } else {
            check(false, "共享配置 JSON 解析", "parse 返回 nil")
        }
        check(ImeSharedConfig.parse(Data("{not json".utf8)) == nil, "损坏配置被拒绝")
        check(ImeSharedConfig.parse(Data("{\"schema_version\":99}".utf8)) == nil, "不兼容 schema_version 被拒绝")
        check(ImeSharedConfig.default.skinId == "slime_works" && ImeSharedConfig.default.nodePredictEnabled,
              "默认配置：skin=slime_works 且节点联想开启")
        let clamped = ImeSharedConfig.parse(Data("{\"schema_version\":1,\"predict_timeout_ms\":9999}".utf8))
        check(clamped?.predictTimeoutMs == 500, "predict_timeout_ms 超界收敛", "value=\(clamped?.predictTimeoutMs ?? -1)")
        let unknownSkin = ImeSharedConfig.parse(Data("{\"schema_version\":1,\"skin_id\":\"no_such\"}".utf8))
        check(unknownSkin?.skinId == "slime_works", "未知皮肤回退 slime_works")

        let loaded = ImeSharedConfig.load()
        let source = loaded.sourcePath ?? "默认值（未找到共享配置）"
        print("[INFO] 实际配置来源=\(source) skin=\(loaded.config.skinId)")
    }

    // MARK: - 主题

    private static func testThemes() {
        print("-- 主题 --")
        ThemeManager.shared.reload()
        let ids = ThemeManager.shared.availableSkinIDs
        check(ids.contains("slime_works") && ids.contains("black_cat_pink"), "主题资源加载", "ids=\(ids.joined(separator: ","))")

        guard let themesDir = Bundle.main.resourceURL?.appendingPathComponent("themes") else {
            check(false, "主题目录定位")
            return
        }
        let decoder = JSONDecoder()
        for id in ["slime_works", "black_cat_pink"] {
            let url = themesDir.appendingPathComponent("\(id).json")
            guard let data = try? Data(contentsOf: url), let definition = try? decoder.decode(ThemeDefinition.self, from: data) else {
                check(false, "主题 JSON 读取 \(id)")
                continue
            }
            for isDark in [false, true] {
                let resolved = ThemeManager.shared.theme(skinID: id, isDark: isDark)
                let expected = isDark ? definition.dark : definition.light
                let bgOK = resolved.candidateBackground == NSColor(hexString: expected.candidateBackground)
                let selectedOK = resolved.candidateSelectedBackground == NSColor(hexString: expected.candidateSelectedBackground)
                let textOK = resolved.candidateSelectedText == NSColor(hexString: expected.candidateSelectedText)
                let radiusOK = resolved.cornerRadiusCandidate == CGFloat(expected.cornerRadiusCandidate)
                check(bgOK && selectedOK && textOK && radiusOK && resolved.id == id && resolved.isDark == isDark,
                      "主题解析 \(id)/\(isDark ? "dark" : "light")",
                      "selected=\(expected.candidateSelectedBackground) radius=\(Int(expected.cornerRadiusCandidate))")
            }
        }
        let light = ThemeManager.shared.theme(skinID: "black_cat_pink", isDark: false)
        let dark = ThemeManager.shared.theme(skinID: "black_cat_pink", isDark: true)
        let other = ThemeManager.shared.theme(skinID: "slime_works", isDark: false)
        check(light.candidateBackground != dark.candidateBackground, "黑猫粉灰 light/dark 背景不同")
        check(light.candidateSelectedBackground != other.candidateSelectedBackground, "两套主题强调色不同")
        let fallback = ThemeManager.shared.theme(skinID: "missing_skin", isDark: true)
        check(fallback.id == "slime_works" && fallback.isDark, "未知皮肤回退默认主题")
    }

    // MARK: - 候选窗布局与定位

    private static func testCandidatePanel() {
        print("-- 候选窗布局 --")
        let theme = ThemeManager.shared.theme(skinID: "black_cat_pink", isDark: true)
        let state = CandidatePanelState(preedit: "shilaimu",
                                        candidates: ["史莱姆", "史莱姆酱", "是来木"],
                                        pageIndex: 0, pageCount: 2, notice: nil,
                                        theme: theme, mascotEnabled: true)
        let width = CandidateCanvasView.preferredWidth(for: state)
        check(width > 200 && width <= CandidateCanvasView.maxWidth, "候选窗宽度计算", "width=\(Int(width))")
        let withoutMascot = CandidatePanelState(preedit: "shilaimu",
                                                candidates: ["史莱姆", "史莱姆酱", "是来木"],
                                                pageIndex: 0, pageCount: 2, notice: EngineHost.fallbackNotice,
                                                theme: theme, mascotEnabled: false)
        let width2 = CandidateCanvasView.preferredWidth(for: withoutMascot)
        check(width2 > 0 && width2 <= CandidateCanvasView.maxWidth, "带降级提示的候选窗宽度", "width=\(Int(width2))")

        let size = NSSize(width: width, height: CandidateCanvasView.barHeight)
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let normal = CandidatePanelController.clampedOrigin(size: size, cursor: NSRect(x: 300, y: 420, width: 2, height: 22), visibleFrame: visible)
        check(normal.x == 300 && normal.y == 420 - 6 - CandidateCanvasView.barHeight, "候选窗默认位于光标下方", "origin=\(normal)")
        let bottom = CandidatePanelController.clampedOrigin(size: size, cursor: NSRect(x: 300, y: 12, width: 2, height: 22), visibleFrame: visible)
        check(bottom.y == 12 + 22 + 6, "靠底时翻转到光标上方", "origin=\(bottom)")
        let right = CandidatePanelController.clampedOrigin(size: size, cursor: NSRect(x: 1430, y: 420, width: 2, height: 22), visibleFrame: visible)
        check(right.x == (1440 - 8 - width).rounded(), "靠右时向左收拢", "x=\(right.x)")
        // 下方放不下 → 翻转到上方；上方也超出 → 再向内收拢到顶边以内。
        let tallCursor = NSRect(x: 300, y: 5, width: 2, height: 860)
        let top = CandidatePanelController.clampedOrigin(size: size, cursor: tallCursor, visibleFrame: visible)
        check(top.y == 875 - 8 - CandidateCanvasView.barHeight, "靠顶时向内收拢", "y=\(top.y)")

        // 超长候选列表按最大宽度截断，不越界。
        let longState = CandidatePanelState(preedit: "averyveryverylongpreedit",
                                            candidates: Array(repeating: "史莱姆史莱姆史莱姆", count: 9),
                                            pageIndex: 0, pageCount: 3, notice: nil, theme: theme, mascotEnabled: true)
        let clampedWidth = CandidateCanvasView.preferredWidth(for: longState)
        check(clampedWidth <= CandidateCanvasView.maxWidth, "超宽候选栏收敛到上限", "width=\(Int(clampedWidth))")
    }

    // MARK: - 候选窗离屏渲染（验证自绘路径与主题强调色确实落到像素）

    private static func testCandidatePanelRendering() {
        print("-- 候选窗离屏渲染 --")
        let theme = ThemeManager.shared.theme(skinID: "black_cat_pink", isDark: true)
        let state = CandidatePanelState(preedit: "shilaimu",
                                        candidates: ["史莱姆", "史莱姆酱", "是来木"],
                                        pageIndex: 0, pageCount: 2, notice: nil,
                                        theme: theme, mascotEnabled: true)
        let width = Int(CandidateCanvasView.preferredWidth(for: state).rounded(.up))
        let height = Int(CandidateCanvasView.barHeight)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            check(false, "离屏位图创建")
            return
        }
        let canvas = CandidateCanvasView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        canvas.state = state
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            canvas.draw(canvas.bounds)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else {
            check(false, "离屏渲染无像素数据")
            return
        }
        let selected = (theme.candidateSelectedBackground.usingColorSpace(.sRGB) ?? theme.candidateSelectedBackground)
        let targetR = Int((selected.redComponent * 255).rounded())
        let targetG = Int((selected.greenComponent * 255).rounded())
        let targetB = Int((selected.blueComponent * 255).rounded())
        var opaquePixels = 0
        var accentPixels = 0
        let bytesPerRow = rep.bytesPerRow
        let samples = rep.samplesPerPixel
        for y in 0..<height {
            let row = data + y * bytesPerRow
            for x in 0..<width {
                let px = row + x * samples
                if px[3] > 200 { opaquePixels += 1 }
                if abs(Int(px[0]) - targetR) <= 12 && abs(Int(px[1]) - targetG) <= 12 && abs(Int(px[2]) - targetB) <= 12 {
                    accentPixels += 1
                }
            }
        }
        check(opaquePixels > width * height / 2, "候选窗背景绘制", "opaque=\(opaquePixels) 总像素=\(width * height)")
        check(accentPixels > 40, "首候选使用主题强调色（#\(String(format: "%02X%02X%02X", targetR, targetG, targetB))）", "accentPixels=\(accentPixels)")
    }

    // MARK: - 浮动虚拟键盘（P1）

    private static func testFloatingKeyboard() {
        print("-- 浮动虚拟键盘 --")
        let rows = FloatingKeyboardModel.rows(shifted: false)
        check(rows.count == 4, "浮动键盘 4 行")
        check(rows[0].count == 10 && rows[1].count == 9 && rows[2].count == 9, "浮动键盘字母行 10/9/9")
        check(rows[0].first?.id == "fk_letter_q" && rows[0].first?.secondaryLabel == "1", "q 键带数字上标 1")
        check(rows[2].first?.kind == .shift && rows[2].last?.kind == .backspace, "第 3 行首尾 Shift/退格")
        let shiftedRows = FloatingKeyboardModel.rows(shifted: true)
        check(shiftedRows[0].first?.label == "Q", "Shift 时显示大写 Q")
        check(shiftedRows[0].first?.kind == .letter("q"), "Shift 时动作仍为小写 q")

        let size = FloatingKeyboardModel.defaultSize
        let layout = FloatingKeyboardModel.layout(in: size)
        check(!layout.isEmpty, "浮动键盘生成键位 frame")
        let bounds = CGRect(origin: .zero, size: size)
        check(layout.allSatisfy { bounds.contains($0.frame) }, "浮动键盘键位不越界")
        check(layout.allSatisfy { $0.frame.width > 10 && $0.frame.height > 12 }, "浮动键盘键位尺寸合理")
        var overlaps = 0
        for i in 0..<layout.count {
            for j in (i + 1)..<layout.count where layout[i].frame.intersection(layout[j].frame).width > 0.5 && layout[i].frame.intersection(layout[j].frame).height > 0.5 {
                overlaps += 1
            }
        }
        check(overlaps == 0, "浮动键盘键位不重叠", "overlaps=\(overlaps)")

        if let a = layout.first(where: { $0.spec.id == "fk_letter_a" }) {
            let hit = FloatingKeyboardModel.hitTest(point: CGPoint(x: a.frame.midX, y: a.frame.midY), in: size)
            check(hit?.id == "fk_letter_a", "命中测试返回 a 键")
        } else {
            check(false, "找不到 a 键")
        }
        check(FloatingKeyboardModel.hitTest(point: CGPoint(x: 2, y: 2), in: size) == nil, "空白处不命中")
        check(FloatingKeyboardModel.keyID(forCharacter: "J") == "fk_letter_j", "物理按键 J 映射到虚拟键位 fk_letter_j")
        check(FloatingKeyboardModel.keyID(forCharacter: "中") == nil, "非 ASCII 不映射虚拟键位")
        if let j = rows[1].first(where: { $0.id == "fk_letter_j" }) {
            check(FloatingKeyboardModel.outputText(for: j, shifted: false) == "j", "j 输出小写")
            check(FloatingKeyboardModel.outputText(for: j, shifted: true) == "J", "Shift 时 j 输出大写")
        } else {
            check(false, "找不到 j 键")
        }
        if let space = rows[3].first(where: { $0.kind == .space }) {
            check(FloatingKeyboardModel.outputText(for: space, shifted: false) == " ", "空格键输出空格")
        } else {
            check(false, "找不到空格键")
        }
        let controller = FloatingKeyboardPanelController()
        check(controller.isVisible == false, "浮动虚拟键盘默认隐藏")
        controller.toggle()
        check(controller.isVisible == true, "toggle 后显示")
        controller.toggle()
        check(controller.isVisible == false, "再次 toggle 后隐藏")
    }

    // MARK: - 内置兜底引擎

    private static func testBuiltinFallback() {
        print("-- 内置全拼兜底 --")
        let engine = BuiltinPinyinEngine()
        var out = EngineOutput()
        for ch in "nihao" { out = engine.appendLetter(ch) }
        check(out.preedit == "nihao" && out.candidates.first == "你好", "内置兜底 nihao 出词", "candidates=[\(out.candidates.joined(separator: ","))]")
        let committed = engine.handleSpace()
        check(committed.commit == "你好", "内置兜底空格上屏首选", "commit=\(committed.commit)")
        out = EngineOutput()
        for ch in "shilaimu" { out = engine.appendLetter(ch) }
        check(out.candidates.first == "史莱姆", "内置兜底 shilaimu 出词", "candidates=[\(out.candidates.joined(separator: ","))]")
        _ = engine.handleBackspace()
        check(engine.contextSnapshot().preedit == "shilaim", "内置兜底退格")
        let cancelled = engine.handleEscape()
        check(cancelled.preedit.isEmpty && cancelled.candidates.isEmpty, "内置兜底 Esc 取消")
        out = EngineOutput()
        for ch in "shi" { out = engine.appendLetter(ch) }
        let next = engine.changePage(backward: false)
        check(out.pageCount >= 2 && next.pageIndex == 1 && !next.candidates.isEmpty, "内置兜底翻页", "page=\(next.pageIndex + 1)/\(next.pageCount)")
    }

    // MARK: - librime 真实出词

    private static func testRimeEngine() {
        print("-- librime 真实出词 --")
        let shared = EngineHost.resolveSharedDir()
        print("[INFO] 词库目录=\(shared.dir.path) 来源=\(shared.source)")
        guard ImePaths.containsRimeData(shared.dir) else {
            check(false, "Rime 词库目录可用", "目录缺少 default.yaml / *.schema.yaml")
            return
        }
        let userDir = ImePaths.dataDir.appendingPathComponent("selftest-rime", isDirectory: true)
        let logDir = ImePaths.logDir
        _ = ImePaths.ensureDirectory(userDir)
        _ = ImePaths.ensureDirectory(logDir)

        do {
            let engine = try RimeEngine(sharedDir: shared.dir, userDir: userDir, logDir: logDir, schemaID: ImePaths.schemaID)
            check(engine.isReady, "librime 初始化", "version=\(RimeEngine.version)")

            // nihao
            var out = EngineOutput()
            for ch in "nihao" { out = engine.appendLetter(ch) }
            print("[INFO] nihao → preedit=\(out.preedit) candidates=[\(out.candidates.joined(separator: ", "))] page=\(out.pageIndex + 1)/\(out.pageCount)")
            check(out.preedit.replacingOccurrences(of: " ", with: "") == "nihao", "nihao 组合串", "preedit=\(out.preedit)")
            check(out.candidates.contains("你好"), "nihao 出词包含 你好")
            check(out.candidates.first == "你好", "nihao 首选 你好", "top=\(out.candidates.first ?? "nil")")
            let selected = engine.selectCandidateOnCurrentPage(0)
            check(selected.commit == "你好" && selected.preedit.isEmpty, "选首选上屏", "commit=\(selected.commit)")

            // nihao + 空格
            out = EngineOutput()
            for ch in "nihao" { out = engine.appendLetter(ch) }
            let spaceOut = engine.handleSpace()
            check(spaceOut.commit == "你好" && spaceOut.preedit.isEmpty, "空格上屏首选", "commit=\(spaceOut.commit)")

            // shilaimu
            out = EngineOutput()
            for ch in "shilaimu" { out = engine.appendLetter(ch) }
            print("[INFO] shilaimu → preedit=\(out.preedit) candidates=[\(out.candidates.joined(separator: ", "))] page=\(out.pageIndex + 1)/\(out.pageCount)")
            check(out.preedit.replacingOccurrences(of: " ", with: "") == "shilaimu", "shilaimu 组合串", "preedit=\(out.preedit)")
            check(out.candidates.contains("史莱姆"), "shilaimu 出词包含 史莱姆")
            check(out.candidates.first == "史莱姆", "shilaimu 首选 史莱姆", "top=\(out.candidates.first ?? "nil")")
            let selected2 = engine.selectCandidateOnCurrentPage(0)
            check(selected2.commit == "史莱姆", "史莱姆上屏", "commit=\(selected2.commit)")

            // 退格
            out = EngineOutput()
            for ch in "shil" { out = engine.appendLetter(ch) }
            out = engine.handleBackspace()
            check(out.preedit == "shi" && !out.candidates.isEmpty, "退格删除组合字母", "preedit=\(out.preedit) candidates=\(out.candidates.count)")

            // 翻页
            let paged = engine.changePage(backward: false)
            check(paged.pageIndex == 1 && paged.candidates.count > 0, "翻页到下一页", "page=\(paged.pageIndex + 1)/\(paged.pageCount) candidates=\(paged.candidates.count)")
            let back = engine.changePage(backward: true)
            check(back.pageIndex == 0 && !back.candidates.isEmpty, "翻页返回上一页", "page=\(back.pageIndex + 1)/\(back.pageCount)")

            // 回车提交原始输入
            let ret = engine.handleReturn()
            check(ret.commit == "shi" && ret.preedit.isEmpty, "回车提交原始输入", "commit=\(ret.commit)")
            check(engine.contextSnapshot().preedit.isEmpty, "回车后组合已清空")

            // Esc 取消组合
            out = EngineOutput()
            for ch in "ni" { out = engine.appendLetter(ch) }
            let esc = engine.handleEscape()
            check(esc.preedit.isEmpty && esc.candidates.isEmpty, "Esc 取消组合")

            print("[INFO] librime 自测用户目录=\(userDir.path)")
        } catch {
            check(false, "librime 初始化失败", error.localizedDescription)
        }
    }
}
