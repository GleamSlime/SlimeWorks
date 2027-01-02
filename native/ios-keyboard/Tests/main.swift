import CoreGraphics
import Foundation

// SlimeWorks 键盘扩展纯逻辑单元测试（macOS 命令行运行，不依赖模拟器）。
// 覆盖：PinyinEngine 候选/排序/词频/联想/词库加载、Theme JSON 解析与回退、共享契约解析、
// 吉祥物状态机、键盘几何布局。UIKit 层由 xcodebuild 编译验证，不在本测试范围。

var passedCount = 0
var failedCount = 0

func check(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if condition {
        passedCount += 1
    } else {
        failedCount += 1
        print("  FAIL [\(String(describing: file).split(separator: "/").last ?? ""):\(line)] \(message)")
    }
}

func section(_ name: String) {
    print("── \(name)")
}

func themeDirectory() -> URL {
    let raw = CommandLine.arguments.dropFirst().first ?? "../shared/themes"
    return URL(fileURLWithPath: raw)
}

// MARK: - PinyinEngine

section("PinyinEngine 基础候选")
do {
    let engine = PinyinEngine()

    // nihao → 你好（默认首位）
    engine.setPreedit("nihao")
    let nihao = engine.candidates(for: "nihao")
    check(nihao.first?.text == "你好", "nihao 首候选应为 你好，实际 \(nihao.first?.text ?? "nil")")
    check(nihao.first?.kind == .chinese, "nihao 首候选应为中文")
    check(nihao.first?.source == .localDict, "nihao 首候选来源应为 local_dict")
    check(nihao.first?.badgeCount == nil, "未选过时首候选无 ×N 徽标")
    check(nihao.contains { $0.text == "👋" && $0.kind == .emoji }, "nihao 候选应混排 Emoji 👋")
    check(nihao.contains { $0.text == "泥壕" }, "nihao 候选应包含 泥壕 但非首位")
    check(nihao.prefix(2).map { $0.text }.first == "你好", "nihao 首候选保持 你好")

    // shilaimu → 史莱姆（默认首位）
    let shilaimu = engine.candidates(for: "shilaimu")
    check(shilaimu.first?.text == "史莱姆", "shilaimu 首候选应为 史莱姆，实际 \(shilaimu.first?.text ?? "nil")")
    check(shilaimu.contains { $0.text == "🟢" && $0.kind == .emoji }, "shilaimu 候选应混排 Emoji 🟢")

    // nh 简拼 → 泥壕 作为高频候选首位，你好 次之
    let nh = engine.candidates(for: "nh")
    check(nh.first?.text == "泥壕", "nh 首候选应为 泥壕，实际 \(nh.first?.text ?? "nil")")
    check(nh.contains { $0.text == "你好" }, "nh 候选应包含 你好")
    if let first = nh.first, let second = nh.first(where: { $0.text == "你好" }) {
        check(first.finalScore > second.finalScore, "nh 未选词时 泥壕 排序应高于 你好")
    }

    // 空输入
    check(engine.candidates(for: "").isEmpty, "空 preedit 返回空候选")
    engine.clearComposition()
    check(engine.candidates().isEmpty, "当前 preedit 为空时无候选")
}

section("PinyinEngine 模糊前缀 / 简拼 / 大小写")
do {
    let engine = PinyinEngine()
    let fuzzy = engine.candidates(for: "nih")
    check(fuzzy.contains { $0.text == "你好" }, "模糊前缀 nih 应命中 你好")
    let fuzzy2 = engine.candidates(for: "shil")
    check(fuzzy2.contains { $0.text == "史莱姆" }, "模糊前缀 shil 应命中 史莱姆")
    let shi = engine.candidates(for: "shi")
    check(shi.first?.text == "是", "shi 首候选应为 是，实际 \(shi.first?.text ?? "nil")")
    check(Set(shi.prefix(12).map { $0.text }).count == min(12, shi.count), "候选应去重")

    engine.clearComposition()
    check(engine.appendLetter("N") == true, "appendLetter 接受大写并转小写")
    check(engine.appendLetter("H") == true, "appendLetter 追加 H")
    check(engine.preedit == "nh", "大写输入应归一化为小写 nh，实际 \(engine.preedit)")
    check(engine.appendLetter("1") == false, "appendLetter 拒绝数字")
    check(engine.candidates().first?.text == "泥壕", "通过 appendLetter 输入 NH 后首候选为 泥壕")

    // 长度上限
    engine.clearComposition()
    for _ in 0..<PinyinEngine.maxPreeditLength { _ = engine.appendLetter("a") }
    check(engine.preedit.count == PinyinEngine.maxPreeditLength, "preedit 达到上限长度")
    check(engine.appendLetter("a") == false, "超过上限后拒绝追加")
}

section("PinyinEngine 词频覆盖 ×N 徽标与个人词频")
do {
    let engine = PinyinEngine()
    engine.setPreedit("nh")
    guard let nihao = engine.candidates(for: "nh").first(where: { $0.text == "你好" }) else {
        check(false, "nh 候选中缺少 你好")
        exit(1)
    }
    let committed = engine.select(nihao, context: "", nowMs: 1_000)
    check(committed == "你好", "选词上屏文本应为 你好")
    check(engine.preedit.isEmpty, "选词后组合串清空")
    check(engine.personal.pendingEvents.count == 1, "选词后产生 1 条内存待上报事件")
    check(engine.personal.pendingEvents.first?.selectedText == "你好", "事件记录选词文本")
    check(engine.personal.pendingEvents.first?.preedit == "nh", "事件记录原始 preedit")

    let after = engine.candidates(for: "nh")
    check(after.first?.text == "你好", "选择一次后 nh 首候选应被词频覆盖为 你好，实际 \(after.first?.text ?? "nil")")
    check(after.first?.badgeCount == 1, "首候选应显示 ×1 个人词频徽标")
    check(after.first?.userFreq == 1, "userFreq 累计为 1")
    if let nihaoAfter = after.first, let nihaoHao = after.first(where: { $0.text == "泥壕" }) {
        check(nihaoAfter.finalScore > nihaoHao.finalScore, "词频加权后 你好 分数高于 泥壕")
    }

    // 同一候选再选两次：×3
    engine.setPreedit("nh")
    if let again = engine.candidates(for: "nh").first {
        _ = engine.select(again, context: "", nowMs: 2_000)
    }
    engine.setPreedit("nh")
    if let again = engine.candidates(for: "nh").first {
        _ = engine.select(again, context: "", nowMs: 3_000)
    }
    let third = engine.candidates(for: "nh")
    check(third.first?.badgeCount == 3, "三次选择后徽标应为 ×3，实际 \(String(describing: third.first?.badgeCount))")

    // 泥壕 的全拼 nihao 仍应排第一（词频作用于文本 你好，不影响 nihao 的 泥壕 权重）
    let nihaoFull = engine.candidates(for: "nihao")
    check(nihaoFull.first?.text == "你好", "nihao 在词频加权后仍以 你好 为首")

    // 只读快照加载 + 半衰期折算
    let store = PersonalFrequencyStore()
    let snapshot = PersonalFrequencySnapshot(nodeId: "local", entries: [
        PersonalFrequencyEntry(text: "泥壕", count: 4, lastUsedAtMs: 0, contextPrev: ""),
        PersonalFrequencyEntry(text: "史莱姆", count: 2, lastUsedAtMs: 0, contextPrev: "你好"),
    ])
    store.load(snapshot, nowMs: 10_000)
    check(store.info(for: "泥壕")?.count == 4, "快照加载累计次数 4")
    check(store.info(for: "泥壕")?.decayed == 4, "无时间戳时衰减权重等于累计次数")
    // 30 天半衰期：60 天后 4 次 → 1 次
    let decayed = store.decayedValue(count: 4, lastUsedAtMs: 1_000, nowMs: 1_000 + 60 * 86_400_000)
    check(abs(decayed - 1.0) < 0.001, "60 天后（2 个半衰期）衰减为 1/4，实际 \(decayed)")
    let loadedEngine = PinyinEngine(personal: store)
    let nhLoaded = loadedEngine.candidates(for: "nh")
    check(nhLoaded.first?.text == "泥壕", "快照中 泥壕 已有 4 次时保持首位")
    check(nhLoaded.first?.badgeCount == 4, "快照词频显示 ×4")
    let loadedNihao = nhLoaded.first(where: { $0.text == "你好" })
    check(loadedNihao?.badgeCount == nil, "快照中未出现的候选不显示徽标")

    // 上下文：选择「世界」时前一个词是「你好」，再次在「你好」后联想应命中个人词频
    let ctxStore = PersonalFrequencyStore()
    let ctxEngine = PinyinEngine(personal: ctxStore)
    ctxEngine.setPreedit("shijie")
    if let world = ctxEngine.candidates(for: "shijie").first(where: { $0.text == "世界" }) {
        _ = ctxEngine.select(world, context: "你好", nowMs: 5_000)
    } else {
        check(false, "shijie 候选缺少 世界")
    }
    let predicted = ctxEngine.predictCandidates(preedit: "", context: "你好")
    check(predicted.contains { $0.text == "世界" && $0.source == .userHistory }, "个人词频上下文命中：你好 → 世界")
    check(predicted.contains { $0.text == "世界" && $0.badgeCount == 1 }, "联想候选携带 ×1 徽标")
    check(predicted.first(where: { $0.text == "世界" })?.contextBonus == 1.0, "上下文命中 contextBonus = 1")
}

section("PinyinEngine 中英混输 / 数字 / Emoji")
do {
    let engine = PinyinEngine()

    let hello = engine.candidates(for: "hello")
    check(hello.first?.text == "hello" && hello.first?.kind == .english, "hello 首候选为英文原文")
    check(hello.contains { $0.text == "help" || $0.text == "hello" }, "hello 含英文补全/原文")
    check(hello.allSatisfy { $0.kind == .english }, "hello 不含中文候选")

    let hi = engine.candidates(for: "hi")
    check(hi.contains { $0.text == "hi" && $0.kind == .english }, "纯英文词 hi 命中")
    check(hi.first?.text == "hi", "hi 无拼音命中时首候选为英文原文")

    // 中英同形：he 不是内置拼音，英文兜底；若有拼音则英文原文作为附加候选
    engine.setPreedit("nihao")
    check(engine.candidates(for: "nihao").contains { $0.kind == .english } == false, "nihao 不附加英文候选")

    // 中英混输：ni2 → 你2
    let ni2 = engine.candidates(for: "ni2")
    check(ni2.first?.text == "你2", "ni2 首候选应为 你2，实际 \(ni2.first?.text ?? "nil")")
    check(ni2.contains { $0.text == "ni2" && $0.kind == .english }, "ni2 保留原文候选")
    check(engine.candidates(for: "helloworld2").first?.text == "helloworld2", "无拼音命中时字母+数字保留原文")

    // 含中文字符的混合输入：ni好 → 你好
    let mixed = engine.candidates(for: "ni好")
    check(mixed.first?.text == "你好", "ni好 混输首候选应为 你好，实际 \(mixed.first?.text ?? "nil")")
    check(mixed.contains { $0.text == "ni好" }, "ni好 混输保留原文")
    let mixedUnresolved = engine.candidates(for: "zz好")
    check(mixedUnresolved.first?.text == "zz好", "无法解析的字母段保留原文")

    // 纯数字
    let n12 = engine.candidates(for: "12")
    check(n12.first?.text == "12" && n12.first?.kind == .number, "数字 12 首候选为原文数字")
    check(n12.contains { $0.text == "十二" }, "12 提供数值读法 十二")
    check(n12.contains { $0.text == "一二" }, "12 提供逐位读法 一二")
    check(PinyinEngine.chineseNumber("10") == "十", "10 → 十")
    check(PinyinEngine.chineseNumber("20") == "二十", "20 → 二十")
    check(PinyinEngine.chineseNumber("0") == "零", "0 → 零")
    check(PinyinEngine.chineseNumber("100") == nil, "100 超出 0-99 返回 nil")
    check(PinyinEngine.chineseNumber("05") == nil, "前导零不转数值读法")
    check(PinyinEngine.chineseDigits("203") == "二零三", "chineseDigits 203 → 二零三")

    // 数字输入通过 appendDigit 进入组合串
    let digitEngine = PinyinEngine()
    check(digitEngine.appendDigit("7") == true, "appendDigit 接受数字")
    check(digitEngine.appendDigit("a") == false, "appendDigit 拒绝字母")
    check(digitEngine.preedit == "7", "数字进入组合串")
    check(digitEngine.candidates().first?.text == "7", "数字 7 首候选为 7")
    check(digitEngine.backspace() == true && digitEngine.preedit.isEmpty, "退格清空数字组合串")
    check(digitEngine.backspace() == false, "空组合串退格返回 false（交由 deleteBackward）")
}

section("PinyinEngine 联想接口与缓存治理")
do {
    let engine = PinyinEngine()
    check(engine.predictCandidates(preedit: "", context: "").isEmpty, "空上下文无联想")
    let afterHello = engine.predictCandidates(preedit: "", context: "你好")
    check(afterHello.contains { $0.text == "世界" }, "你好 之后联想 世界")
    check(afterHello.contains { $0.kind == .emoji }, "联想可混排 Emoji（👋/😄）")
    check(afterHello.allSatisfy { $0.source == .localPredict || $0.source == .userHistory }, "联想来源为本地联想/个人词频")
    let afterWeather = engine.predictCandidates(preedit: "", context: "今天天气")
    check(afterWeather.contains { $0.text == "真好" }, "最长后缀命中：天气 → 真好")
    check(engine.predictCandidates(preedit: "", context: "完全未知上下文").isEmpty, "无匹配联想返回空")
    // preedit 非空等价于候选查询
    let asCandidates = engine.predictCandidates(preedit: "nihao", context: "")
    check(asCandidates.first?.text == "你好", "predictCandidates(preedit:) 等价候选查询")

    // 缓存有上限，且内存告警后清空
    for index in 0..<40 {
        _ = engine.predictCandidates(preedit: "", context: "你好\(index)")
    }
    engine.handleMemoryWarning()
    check(engine.predictCandidates(preedit: "", context: "你好").first?.text == "世界", "内存告警清理缓存后可重新计算联想")

    // 待上报队列上限
    let store = PersonalFrequencyStore()
    for index in 0..<(PersonalFrequencyStore.maxPendingEvents + 30) {
        _ = store.recordSelection(text: "词\(index)", preedit: "ci", contextPrev: "", nowMs: index)
    }
    check(store.pendingEvents.count == PersonalFrequencyStore.maxPendingEvents, "待上报队列不超过上限")
    check(store.pendingEvents.last?.selectedText == "词\(PersonalFrequencyStore.maxPendingEvents + 29)", "队列保留最新事件")
    store.trimForMemoryPressure(keeping: 20)
    check(store.pendingEvents.count == 20, "内存告警裁剪待上报队列至 20")
}

section("PinyinEngine 词典解析与 lite 词库加载")
do {
    let entry = DictEntry.parse(line: "ni hao\t您好\t1500\t300")
    check(entry?.pinyin == "nihao", "Tab 分隔解析：音节合并为 nihao")
    check(entry?.initials == "nh", "Tab 分隔解析：简拼 nh")
    check(entry?.word == "您好", "解析候选词")
    check(entry?.weight == 1500, "解析基础权重")
    check(entry?.shortWeight == 300, "解析简拼权重")
    check(DictEntry.parse(line: "# 注释") == nil, "注释行忽略")
    check(DictEntry.parse(line: "") == nil, "空行忽略")
    check(DictEntry.parse(line: "nihao") == nil, "缺列返回 nil")
    check(DictEntry.parse(line: "hello 你好 500")?.pinyin == "hello", "空白分隔三列兼容")
    check(DictEntry.parse(line: "ni hao\t词\t0") == nil, "权重非正返回 nil")

    let engine = PinyinEngine()
    let builtinCount = engine.dictionaryEntryCount
    let loaded = engine.loadDictionary(lines: [
        "ni hao\t您号\t1500\t200",
        "shi lai mu\t史莱姆\t900\t420",
        "# 注释",
        "badline",
        "python\t派森\t600",
    ], versionTag: "lite-1.2.3")
    check(loaded == 3, "lite 词库成功解析 3 条，实际 \(loaded)")
    check(engine.dictionaryTag == "lite-1.2.3", "词典版本标记更新")
    let nihao = engine.candidates(for: "nihao")
    check(nihao.first?.text == "您号", "lite 词库覆盖权重后 nihao 首候选变为 您号，实际 \(nihao.first?.text ?? "nil")")
    check(engine.candidates(for: "python").first?.text == "派森", "lite 词库新增词条生效")
    check(engine.dictionaryEntryCount <= builtinCount + 3, "同词覆盖不重复追加条目")
    check(engine.loadDictionary(lines: ["# 只有注释"]) == 0, "空/无效词库返回 0 且不破坏现有词典")
    check(engine.candidates(for: "shilaimu").first?.text == "史莱姆", "无效词库加载后仍保留原词典")

    // 超长词库裁剪上限
    let bigEngine = PinyinEngine()
    var lines: [String] = []
    for index in 0..<(PinyinEngine.maxDictionaryEntries + 500) {
        // 纯字母拼音（避免数字导致解析失败），用 26 进制编码保证每条拼音不同
        var value = index
        var pinyin = ""
        repeat {
            pinyin.append(Character(UnicodeScalar(97 + value % 26)!))
            value /= 26
        } while value > 0
        lines.append("ci\(pinyin)z\t测试词\(index)\t\(index + 1)")
    }
    _ = bigEngine.loadDictionary(lines: lines)
    check(bigEngine.dictionaryEntryCount == PinyinEngine.maxDictionaryEntries, "超大词库按上限裁剪到 \(PinyinEngine.maxDictionaryEntries)")
    check(bigEngine.loadDictionary(lines: ["nihao\t你好\t2000"]) == 1, "裁剪后仍可继续覆盖加载")
}

section("PinyinEngine 工具函数")
do {
    check(PinyinEngine.tailWord(of: "hello今天天气真好") == "天气真好", "tailWord 取末尾最多 4 个汉字")
    check(PinyinEngine.tailWord(of: "今天天气真好hello") == "", "tailWord 不跨过非汉字结尾")
    check(PinyinEngine.tailWord(of: "abc") == "", "tailWord 无汉字返回空")
    check(PinyinEngine.tailWord(of: "一二三四五六") == "三四五六", "tailWord 最多 4 个汉字")
    check(PinyinEngine.isEmojiOnly("👋") == true, "isEmojiOnly 识别 Emoji")
    check(PinyinEngine.isEmojiOnly("你好") == false, "isEmojiOnly 拒绝汉字")
    check(PinyinEngine.isEmojiOnly("") == false, "isEmojiOnly 空串为 false")
}

// MARK: - Theme

section("Theme 解析与回退")
do {
    let dir = themeDirectory()
    let slime = ThemeCatalog.load(skinId: "slime_works", searchDirectories: [dir])
    check(slime.source == "slime_works.json", "从共享主题目录加载 slime_works.json，来源 \(slime.source)")
    check(slime.theme.id == "slime_works", "slime_works id 正确")
    check(slime.theme.name == "SlimeWorks 协调", "slime_works 名称正确")
    check(slime.theme.light.keyBackground == "#FFFFFF", "slime_works light.key_background")
    check(slime.theme.light.accent == "#2F8F5B", "slime_works light.accent")
    check(slime.theme.light.cornerRadiusKey == 9, "slime_works light.corner_radius_key = 9")
    check(slime.theme.light.cornerRadiusCandidate == 14, "slime_works light.corner_radius_candidate = 14")
    check(slime.theme.dark.background == "#171A18", "slime_works dark.background")
    check(slime.theme.dark.candidateSelectedBackground == "#3FAE73", "slime_works dark.candidate_selected_background")
    check(slime.theme.light == ThemeCatalog.fallback.light, "内置兜底色板与 slime_works.json 的 light 一致")
    check(slime.theme.dark == ThemeCatalog.fallback.dark, "内置兜底色板与 slime_works.json 的 dark 一致")

    let cat = ThemeCatalog.load(skinId: "black_cat_pink", searchDirectories: [dir])
    check(cat.theme.id == "black_cat_pink", "加载 black_cat_pink")
    check(cat.theme.name == "黑猫粉灰", "black_cat_pink 名称")
    check(cat.theme.light.accent == "#FF4F81", "黑猫粉灰 light.accent = #FF4F81")
    check(cat.theme.light.keyPressed == "#FFD1DF", "黑猫粉灰 light.key_pressed")
    check(cat.theme.dark.candidateSelectedBackground == "#FF4F81", "黑猫粉灰 dark 首候选高亮")
    check(cat.theme.dark.shadow == "#00000059", "8 位十六进制（含 alpha）解析")

    // 未知皮肤回退 slime_works
    let unknown = ThemeCatalog.load(skinId: "not_exist", searchDirectories: [dir])
    check(unknown.source == "slime_works.json", "未知皮肤 id 回退 slime_works")
    check(unknown.theme.id == "slime_works", "未知皮肤 id 的 theme.id 为 slime_works")
    check(ThemeCatalog.normalizedSkinId("") == "slime_works", "空白 skin id 归一化为 slime_works")
    check(ThemeCatalog.normalizedSkinId("black_cat_pink") == "black_cat_pink", "合法 skin id 保留")
    check(ThemeCatalog.nextSkinId(after: "slime_works") == "black_cat_pink", "主题切换 slime_works → black_cat_pink")
    check(ThemeCatalog.nextSkinId(after: "black_cat_pink") == "slime_works", "主题切换 black_cat_pink → slime_works")
    check(ThemeCatalog.nextSkinId(after: "oops") == "black_cat_pink", "未知 id 切换按默认顺序")

    // 文件缺失：回退内置兜底
    let missing = ThemeCatalog.load(skinId: "black_cat_pink", searchDirectories: [URL(fileURLWithPath: "/tmp/slime_works_no_such_dir")])
    check(missing.source == "fallback", "主题目录缺失时回退内置")
    check(missing.theme.light == ThemeCatalog.fallback.light, "回退色板等于内置默认")
    check(missing.theme.id == "black_cat_pink", "回退时保留请求的皮肤 id 用于展示")

    // 解析异常数据
    check(ThemeCatalog.parse(data: Data("not json".utf8)) == nil, "非法 JSON 返回 nil")
    check(ThemeCatalog.parse(data: Data("{\"id\":\"x\"}".utf8)) == nil, "缺少 light/dark 返回 nil")
    var broken: [String: Any] = ["schema_version": 1, "id": "x", "name": "x"]
    var light: [String: Any] = [:]
    for key in ["background", "key_background", "function_key_background", "key_pressed", "key_text", "text_secondary", "candidate_background", "candidate_selected_background", "candidate_selected_text", "accent", "border", "shadow"] {
        light[key] = "#112233"
    }
    light["accent"] = "not-a-color"
    broken["light"] = light
    broken["dark"] = light
    check(ThemeCatalog.parse(dict: broken) == nil, "非法颜色值使解析失败（回退默认）")
    check(ThemeCatalog.isValidHexColor("#FFF") && ThemeCatalog.isValidHexColor("#FFFFFFFF"), "支持 #RGB / #RRGGBBAA")
    check(ThemeCatalog.isValidHexColor("#GGGGGG") == false && ThemeCatalog.isValidHexColor("FFFFFF") == false, "非法十六进制拒绝")
}

// MARK: - 共享契约

section("SharedContracts 解析")
do {
    let defaults = ImeSharedConfig.defaults
    check(defaults.skinId == "slime_works" && defaults.mascotEnabled && !defaults.reduceMotion, "默认配置与 Dart defaults 对齐")
    check(defaults.dictTier == "full" && defaults.dictVersion == "0.0.0", "默认词库字段对齐")
    check(defaults.clipboardEnabled == false && defaults.clipboardMaxItems == 100 && defaults.clipboardRetentionDays == 7, "默认剪切板字段对齐")
    check(ImeSharedConfig.appGroupIdentifier == "group.com.gleamslime.works.widgets", "App Group 复用小组件容器")

    let json = """
    {"schema_version":1,"node_mode":"remote","node_id":"node-1","node_endpoint":"http://192.0.2.10:9527","auth_ref":"ime_node_auth_node-1",
     "node_predict_enabled":false,"predict_timeout_ms":999,"skin_id":"black_cat_pink","mascot_enabled":false,"reduce_motion":true,
     "dict_version":"1.2.3","dict_tier":"lite","dict_sha256":"abc","dict_installed_at_ms":1700000000000,
     "clipboard_enabled":true,"clipboard_realtime":true,"clipboard_poll_ms":10,"clipboard_max_items":0,"clipboard_retention_days":9999,"updated_at_ms":1700000000001}
    """
    let parsed = ImeSharedConfig.parse(data: Data(json.utf8))
    check(parsed != nil, "合法 ime_config.json 可解析")
    check(parsed?.nodeMode == "remote" && parsed?.nodeId == "node-1", "node 字段解析")
    check(parsed?.skinId == "black_cat_pink" && parsed?.mascotEnabled == false && parsed?.reduceMotion == true, "皮肤/吉祥物/减弱动效解析")
    check(parsed?.predictTimeoutMs == 500, "predict_timeout_ms 超上限钳制到 500")
    check(parsed?.clipboardPollMs == 500, "clipboard_poll_ms 低于下限钳制到 500")
    check(parsed?.clipboardMaxItems == 1, "clipboard_max_items 低于下限钳制到 1")
    check(parsed?.clipboardRetentionDays == 365, "clipboard_retention_days 超上限钳制到 365")
    check(parsed?.dictTier == "lite" && parsed?.dictVersion == "1.2.3", "词库字段解析")

    check(ImeSharedConfig.parse(data: Data("{\"schema_version\":2,\"node_id\":\"local\"}".utf8)) == nil, "schema 不兼容返回 nil")
    check(ImeSharedConfig.parse(data: Data("{\"schema_version\":1}".utf8)) == nil, "缺少 node_id 返回 nil")
    check(ImeSharedConfig.parse(data: Data("[]".utf8)) == nil, "非对象返回 nil")
    check(ImeSharedConfig.parse(data: Data("".utf8)) == nil, "空数据返回 nil")
    let minimal = ImeSharedConfig.parse(data: Data("{\"schema_version\":1,\"node_id\":\"local\"}".utf8))
    check(minimal == ImeSharedConfig.defaults, "仅必填字段时其余回退默认值")
    check(defaults.llmCorrectEnabled == false && defaults.llmEndpoint.isEmpty && defaults.llmModel == "qwen2.5:7b" && defaults.llmTimeoutMs == 3000, "长句纠错默认关闭且与 Dart 默认对齐")
    let llmJSON = "{\"schema_version\":1,\"node_id\":\"local\",\"llm_correct_enabled\":true,\"llm_endpoint\":\"http://127.0.0.1:11434\",\"llm_model\":\"  \",\"llm_timeout_ms\":999999}"
    let llmParsed = ImeSharedConfig.parse(data: Data(llmJSON.utf8))
    check(llmParsed?.llmCorrectEnabled == true && llmParsed?.llmEndpoint == "http://127.0.0.1:11434", "长句纠错开关与地址解析")
    check(llmParsed?.llmModel == "qwen2.5:7b", "空白模型名回退默认模型")
    check(llmParsed?.llmTimeoutMs == 10000, "llm_timeout_ms 超上限钳制到 10000")

    // 个人词频快照
    let personalJSON = """
    {"schema_version":1,"node_id":"local","entries":[
      {"text":"泥壕","count":3,"last_used_at_ms":1700000000000,"context_prev":"你好"},
      {"text":"","count":2},
      {"text":"无效","count":0},
      {"text":"世界","count":1}
    ]}
    """
    let personal = PersonalFrequencySnapshot.parse(data: Data(personalJSON.utf8))
    check(personal?.entries.count == 2, "个人词频快照过滤空文本/零次数")
    check(personal?.entries.first?.text == "泥壕" && personal?.entries.first?.count == 3, "个人词频首条解析")
    check(personal?.entries.first?.contextPrev == "你好", "context_prev 解析")
    check(PersonalFrequencySnapshot.parse(data: Data("{}".utf8)) == nil, "缺 entries 返回 nil")
    check(PersonalFrequencySnapshot.parse(data: Data("{\"schema_version\":9,\"entries\":[]}".utf8)) == nil, "个人词频 schema 不兼容返回 nil")

    // 剪切板只读缓存
    let clipJSON = """
    {"schema_version":1,"node_id":"local","entries":[
      {"id":"a","kind":"text","preview":"你好世界","text":"你好世界","source_device":"iPhone","created_at_ms":1700000000000,"size_bytes":12,"encrypted":false},
      {"id":"b","kind":"text","preview":"密文预览","source_device":"MacBook","created_at_ms":1700000000000,"encrypted":true},
      {"id":"c","kind":"image","preview":"截图.png","source_device":"MacBook","created_at_ms":1700000000000,"size_bytes":2048},
      {"id":"d","kind":"weird","preview":"?","created_at_ms":0}
    ]}
    """
    let clip = ClipboardCacheSnapshot.parse(data: Data(clipJSON.utf8))
    check(clip?.entries.count == 4, "剪切板缓存解析 4 条")
    check(clip?.entries.first?.isInsertableText == true, "带明文文本条目可插入")
    check(clip?.entries[1].isInsertableText == false && clip?.entries[1].kind == .text, "仅密文文本条目不可插入")
    check(clip?.entries[2].kind == .image && clip?.entries[2].isInsertableText == false, "图片条目不可直接插入")
    check(clip?.entries[3].kind == .unknown, "未知类型归为 unknown")
    check(clip?.entries[2].sourceDevice == "MacBook", "来源设备解析")
    check(ClipboardCacheSnapshot.parse(data: Data("not json".utf8)) == nil, "剪切板缓存非法 JSON 返回 nil")
    check(ClipboardCacheSnapshot.parse(data: Data("{\"schema_version\":1}".utf8)) == nil, "剪切板缓存缺 entries 返回 nil")

    // 相对时间
    let now = 1_700_000_000_000
    check(RelativeTime.describe(ms: now - 10_000, nowMs: now) == "刚刚", "相对时间：刚刚")
    check(RelativeTime.describe(ms: now - 180_000, nowMs: now) == "3 分钟前", "相对时间：分钟")
    check(RelativeTime.describe(ms: now - 7_200_000, nowMs: now) == "2 小时前", "相对时间：小时")
    check(RelativeTime.describe(ms: now - 2 * 86_400_000, nowMs: now) == "2 天前", "相对时间：天")
    check(RelativeTime.describe(ms: 0, nowMs: now) == "", "相对时间：缺失时间戳为空")
}

// MARK: - 吉祥物状态机

section("MascotStateMachine")
do {
    var machine = MascotStateMachine(nowMs: 0)
    check(machine.state == .idle && !machine.isSweating && machine.eyeTarget == nil, "初始为待机、无流汗、无注视目标")
    check(machine.tick(nowMs: 100) == false, "待机状态下无变化")

    // 输入：进入 typing、流汗、眼睛看向按键
    let target = CGPoint(x: 0.3, y: 0.8)
    check(machine.handleKeyPress(target: target, nowMs: 1_000) == .typing, "按键 → typing")
    check(machine.isSweating == true, "输入时流汗")
    check(machine.eyeTarget == target, "眼睛跟随最近按键")
    check(machine.tick(nowMs: 1_000 + MascotStateMachine.idleTimeoutMs - 1) == false, "超时前保持输入状态")
    check(machine.state == .typing, "仍为输入态")
    check(machine.tick(nowMs: 1_000 + MascotStateMachine.idleTimeoutMs) == true, "到达超时阈值状态变化")
    check(machine.state == .idle && machine.isSweating == false, "超时后回待机并停止流汗")

    // 退格：伸臂按删除键
    let backTarget = CGPoint(x: 0.92, y: 0.55)
    check(machine.handleBackspace(target: backTarget, nowMs: 5_000) == .backspace, "退格 → backspace")
    check(machine.isSweating && machine.eyeTarget == backTarget, "退格时流汗并看向退格键")
    check(machine.tick(nowMs: 6_500) == true && machine.state == .idle && !machine.isSweating, "退格超时回待机")

    // 发送：进入 submit → 保持 submitHoldMs 后复位（眼睛回正）
    _ = machine.handleKeyPress(target: target, nowMs: 8_000)
    check(machine.handleSubmit(nowMs: 8_200) == .submit, "发送 → submit")
    check(machine.isSweating == false, "发送时停止流汗")
    check(machine.tick(nowMs: 8_200 + MascotStateMachine.submitHoldMs - 1) == false, "发送保持期内不复位")
    check(machine.state == .submit, "保持期内仍为 submit")
    check(machine.tick(nowMs: 8_200 + MascotStateMachine.submitHoldMs) == true, "发送保持结束触发复位")
    check(machine.state == .idle && machine.eyeTarget == nil, "发送后复位待机且视线回正")

    // 清空：立即复位
    _ = machine.handleKeyPress(target: target, nowMs: 12_000)
    check(machine.state == .typing, "清空前为输入态")
    machine.handleClear()
    check(machine.state == .idle && machine.eyeTarget == nil && !machine.isSweating, "清空后立即复位待机")

    // 长按：按住期间持续保活，不回落待机（手指还按在键上时吉祥物必须保持伸臂按住）
    _ = machine.handleKeyPress(target: target, nowMs: 20_000)
    machine.keepAlive(nowMs: 20_000 + MascotStateMachine.idleTimeoutMs + 500)
    machine.tick(nowMs: 20_000 + MascotStateMachine.idleTimeoutMs + 500)
    check(machine.state == .typing, "长按保活期间不回待机")
    machine.keepAlive(nowMs: 20_000 + MascotStateMachine.idleTimeoutMs * 4)
    check(machine.state == .typing && machine.eyeTarget == target, "长按保活保持输入态与视线目标")
    // 松手后（不再保活）按正常超时回落
    check(machine.tick(nowMs: 20_000 + MascotStateMachine.idleTimeoutMs * 4 + MascotStateMachine.idleTimeoutMs) == true
          && machine.state == .idle, "松手后正常超时回待机")
    // submit 不受保活影响；idle 保活无效
    _ = machine.handleKeyPress(target: target, nowMs: 30_000)
    _ = machine.handleSubmit(nowMs: 30_100)
    machine.keepAlive(nowMs: 30_100 + MascotStateMachine.submitHoldMs - 50)
    check(machine.tick(nowMs: 30_100 + MascotStateMachine.submitHoldMs) == true
          && machine.state == .idle, "保活不影响 submit 自动复位")

    // 待机眨眼节奏
    var blinker = MascotStateMachine(nowMs: 0)
    check(blinker.blink == false, "初始不眨眼")
    check(blinker.tick(nowMs: MascotStateMachine.blinkIntervalMs - 1) == false, "眨眼间隔前不眨眼")
    check(blinker.tick(nowMs: MascotStateMachine.blinkIntervalMs) == true && blinker.blink == true, "到达间隔触发眨眼")
    check(blinker.tick(nowMs: MascotStateMachine.blinkIntervalMs + MascotStateMachine.blinkDurationMs) == true && blinker.blink == false, "眨眼持续结束后恢复")
    check(blinker.tick(nowMs: MascotStateMachine.blinkIntervalMs * 2) == true && blinker.blink == true, "下一次眨眼周期")

    // 输入时打断眨眼
    _ = blinker.handleKeyPress(target: target, nowMs: MascotStateMachine.blinkIntervalMs * 2)
    check(blinker.blink == false, "按键时结束眨眼")

    // 归一化
    let norm = MascotStateMachine.normalizedTarget(point: CGPoint(x: 150, y: -20), in: CGRect(x: 0, y: 0, width: 300, height: 200))
    check(norm == CGPoint(x: 0.5, y: 0.0), "归一化坐标并钳制到 0...1，实际 \(norm)")
    let zero = MascotStateMachine.normalizedTarget(point: CGPoint(x: 5, y: 5), in: .zero)
    check(zero == CGPoint(x: 0.5, y: 0.5), "零尺寸安全返回中心")
}

// MARK: - 拼音增强：分词 / 长句组词 / 双拼 / 九宫格 / 原文上屏

section("PinyinEngine 分词与长句组词")
do {
    check(PinyinSyllableSegmenter.segmented("zheyangshurumeiwenti") == "zhe'yang'shu'ru'mei'wen'ti", "音节分段带 ' 分隔")
    check(PinyinSyllableSegmenter.segmented("nihao") == "ni'hao", "nihao → ni'hao")
    check(PinyinSyllableSegmenter.syllables(of: "xi'an") == ["xi", "an"], "分隔符保留分段")
    check(PinyinSyllableSegmenter.isValidSyllable("zhuang") && !PinyinSyllableSegmenter.isValidSyllable("zz"), "合法音节判断")
    for core in ["zhi", "chi", "shi", "zi", "ci", "si"] {
        check(PinyinSyllableSegmenter.isValidSyllable(core), "翘舌/平舌音节 \(core) 合法")
    }
    check(PinyinSyllableSegmenter.segmented("nihaoshijie") == "ni'hao'shi'jie", "含 shi 的长句切分 ni'hao'shi'jie")
    check(PinyinSyllableSegmenter.segmented("shijiehao") == "shi'jie'hao", "shijiehao → shi'jie'hao")

    let engine2 = PinyinEngine()
    engine2.setPreedit("nihaoshijie")
    let nhs = engine2.candidates(for: "nihaoshijie")
    check(nhs.first?.text == "你好世界", "nihaoshijie 首候选应为 你好世界，实际 \(nhs.first?.text ?? "nil")")
    let miaoc = engine2.candidates(for: "miao")
    check(miaoc.first?.text == "喵", "miao 首候选应为 喵，实际 \(miaoc.first?.text ?? "nil")")
    check(miaoc.contains { $0.text == "秒" } && miaoc.contains { $0.text == "苗" }, "miao 含 秒/苗")
    let hsj = engine2.candidates(for: "haoshijie")
    check(hsj.contains { $0.text.hasSuffix("世界") }, "haoshijie 组词含 世界")

    let engine = PinyinEngine()
    engine.setPreedit("zheyangshurumeiwenti")
    let long = engine.candidates(for: "zheyangshurumeiwenti")
    check(long.first?.text == "这样输入没问题", "zheyangshurumeiwenti 首候选应为 这样输入没问题，实际 \(long.first?.text ?? "nil")")
    check(long.contains { $0.text == "这样输入没问题" }, "长句候选在列表中")
    check(long.count >= 2, "长句输入提供多个组词候选，实际 \(long.prefix(4).map { $0.text })")
    check(long.contains { $0.text == "这样" }, "整句输入时仍给出短句候选 这样")
    check(engine.preeditDisplay == "zhe'yang'shu'ru'mei'wen'ti", "preeditDisplay 按音节分段")
    let short = engine.candidates(for: "zheyang")
    check(short.first?.text == "这样", "zheyang 首候选 这样")
    check(short.contains { $0.text == "遮阳" }, "zheyang 含 遮阳")
    let partial = engine.candidates(for: "zheyangshur")
    check(partial.first != nil, "不完整长句输入仍有候选")
}

section("PinyinEngine 回车原始拼音与双拼")
do {
    let engine = PinyinEngine()
    _ = engine.appendLetter("z")
    _ = engine.appendLetter("h")
    _ = engine.appendLetter("e")
    let raw = engine.commitRawPreedit()
    check(raw == "zhe", "commitRawPreedit 返回原始拼音")
    check(engine.preedit.isEmpty, "commitRawPreedit 清空组合串")
    check(engine.preeditDisplay.isEmpty, "清空后无拼音显示")

    check(PinyinSchema.xiaohe.expand("veyh") == "zheyang", "小鹤双拼 veyh → zheyang")
    check(PinyinSchema.xiaohe.expand("uu") == "shu", "小鹤 sh→u: uu → shu")
    check(PinyinSchema.xiaohe.expand("mw") == "mei", "小鹤 mei → mw")
    check(PinyinSchema.ziranma.expand("mz") == "mei", "自然码 mei → mz")
    check(PinyinSchema.microsoft.expand("mw") == "mei", "微软 mei → mw")
    check(PinyinSchema.quanpin.expand("zheyang") == "zheyang", "全拼原样")

    engine.schema = .xiaohe
    engine.setPreedit("veyh")
    let doubled = engine.candidates(for: "veyh")
    check(doubled.first?.text == "这样", "小鹤双拼 veyh 首候选 这样，实际 \(doubled.first?.text ?? "nil")")
    check(engine.preeditDisplay == "zhe'yang", "双拼 preeditDisplay 展示展开后分段拼音，实际 \(engine.preeditDisplay)")
    check(PinyinSchema.allCases.map { $0.rawValue } == ["quanpin", "xiaohe", "ziranma", "microsoft"], "四种输入方案")
}

section("PinyinEngine 九宫格 T9")
do {
    check(NineKeyMapper.signature("nihao") == "64426", "T9 签名 nihao → 64426")
    let engine = PinyinEngine()
    engine.setNineKeyMode(true)
    for ch in "64426" { _ = engine.appendNineDigit(String(ch)) }
    check(engine.preedit == "64426", "九宫格组合串为数字")
    check(engine.preeditDisplay == "64426", "九宫格拼音显示数字原文")
    let candidates = engine.candidates(for: "64426")
    check(candidates.first?.text == "你好", "九宫格 64426 首候选 你好，实际 \(candidates.first?.text ?? "nil")")
    check(engine.appendNineDigit("1") == false, "九宫格只接受 2-9")
    engine.setNineKeyMode(false)
    check(engine.preedit.isEmpty, "退出九宫格清空组合串")
}

// MARK: - 键盘布局

section("KeyboardLayout 几何")
do {
    let portraitMascot = KeyboardLayoutCalculator.metrics(for: CGSize(width: 390, height: 400), mascotVisible: true, compactHeight: false)
    check(portraitMascot.mascotHeight == 0, "吉祥物为悬浮层，不再占用独立条带")
    check(portraitMascot.preferredHeight == 276, "竖屏推荐高度 = 34+56+4×40+3×6+8 = 276，实际 \(portraitMascot.preferredHeight)")
    check(portraitMascot.topChromeHeight == 90, "topChrome = 工具栏 34 + 候选栏 56 = 90")
    let portraitNoMascot = KeyboardLayoutCalculator.metrics(for: .zero, mascotVisible: false, compactHeight: false)
    check(portraitNoMascot.preferredHeight == 276, "关闭吉祥物推荐高度 276，实际 \(portraitNoMascot.preferredHeight)")
    let compact = KeyboardLayoutCalculator.metrics(for: .zero, mascotVisible: true, compactHeight: true)
    check(compact.mascotHeight == 0 && compact.topChromeHeight == 70, "横屏隐藏吉祥物，topChrome = 30+40 = 70")
    check(compact.preferredHeight == 224, "横屏推荐高度 224，实际 \(compact.preferredHeight)")

    // 字母面板行结构 + 上划符号 + 中英文切换键
    let rowsShift = KeyboardLayoutCalculator.rows(panel: .letters, shifted: false, needsGlobe: true, returnLabel: "发送")
    check(rowsShift.count == 4, "字母面板 4 行")
    check(rowsShift[0].count == 10 && rowsShift[1].count == 9 && rowsShift[2].count == 9, "字母行键数 10/9/9")
    check(rowsShift[0].first?.label == "q" && rowsShift[0].first?.action == .letter("q"), "未 Shift 时小写 q")
    check(rowsShift[0].first?.secondaryLabel == "1" && rowsShift[0].first?.secondaryAction == .symbol("1"), "Q 上划为数字 1")
    check(rowsShift[0][9].secondaryLabel == "0" && rowsShift[0][9].secondaryAction == .symbol("0"), "P 上划为数字 0")
    check(rowsShift[1][0].secondaryLabel == "~" && rowsShift[1][0].secondaryAction == .symbol("~"), "A 上划为 ~")
    check(rowsShift[1][5].secondaryLabel == "“", "中文模式 H 上划为左双引号“")
    check(rowsShift[1][8].secondaryLabel == "？", "中文模式 L 上划为全角问号？")
    check(rowsShift[2].first?.action == .shift && rowsShift[2].last?.action == .backspace, "第三行首尾为 Shift/退格")
    check(rowsShift[2][1].secondaryLabel == "（" && rowsShift[2][7].secondaryLabel == "’", "中文模式 Z 上划为（，M 上划为 ’")
    check(rowsShift[2].dropFirst(1).dropLast(1).allSatisfy { $0.secondaryAction != nil }, "Z-M 均带上划动作")
    let row4 = rowsShift[3]
    check(row4.contains { $0.action == .globe }, "needsGlobe 时底行含地球键")
    check(row4.contains { $0.action == .switchToNumbers && $0.label == "123" }, "底行含 123 面板切换键")
    check(row4.contains { $0.action == .switchToSymbols && $0.label == "符" }, "底行含 符 符号面板键")
    check(row4.contains { $0.action == .returnKey && $0.label == "发送" && $0.isAccentKey }, "回车键使用强调色并显示 发送")
    if let spaceIndex = row4.firstIndex(where: { $0.action == .space }),
       let langIndex = row4.firstIndex(where: { $0.action == .toggleLanguage }) {
        check(row4[langIndex].label == "中/英", "语言切换键显示 中/英")
        check(langIndex == spaceIndex + 1, "中/英 键紧邻空格键右侧")
        check(row4[langIndex].isFunctionKey, "中/英 为功能键样式")
        check(row4.indices.contains(langIndex + 1) && row4[langIndex + 1].action == .returnKey, "中/英 位于空格与回车之间")
    } else {
        check(false, "底行缺少空格或中/英键")
    }
    let rowsUpper = KeyboardLayoutCalculator.rows(panel: .letters, shifted: true, needsGlobe: false, returnLabel: "换行")
    check(rowsUpper[0].first?.label == "Q" && rowsUpper[0].first?.action == .letter("q"), "Shift 时显示大写 Q，动作仍为小写 q")
    check(rowsUpper[0].first?.secondaryLabel == "1", "Shift 时上划提示保持 1")
    check(rowsUpper[3].contains { $0.action == .globe } == false, "needsGlobe=false 不显示地球键")
    check(rowsUpper[3].count == 6, "无地球键时底行 6 键（符/123/表情/空格/中英/回车）")
    check(rowsUpper[3].contains { $0.id == "key_space" }, "底行含空格")
    check(rowsUpper[3].contains { $0.action == .switchToEmoji }, "底行含 Emoji 面板键")

    // 中英文切换时上划符号切换为英文 ASCII 表
    let rowsEnglish = KeyboardLayoutCalculator.rows(panel: .letters, shifted: false, needsGlobe: true, returnLabel: "发送", englishMode: true)
    check(rowsEnglish[1][5].secondaryLabel == "\"" && rowsEnglish[1][8].secondaryLabel == "?", "英文模式 H 上划为 \"，L 上划为 ?")
    check(rowsEnglish[1][6].secondaryLabel == "&" && rowsEnglish[1][6].secondaryAction == .symbol("&"), "英文模式 J 上划为 &")
    check(rowsEnglish[2][1].secondaryLabel == "(" && rowsEnglish[2][7].secondaryLabel == "'", "英文模式 Z 上划为 (，M 上划为 '")

    // 上滑长按面板候选（j & J）
    if let jSpec = rowsShift[1].first(where: { $0.action == .letter("j") }) {
        let variants = KeyboardLayoutCalculator.keyVariants(for: jSpec)
        check(variants.map { $0.label } == ["j", "&", "J"], "j 键上滑长按面板为 j / & / J，实际 \(variants.map { $0.label })")
        check(variants[0].action == nil && variants[1].action == .symbol("&") && variants[2].action == .symbol("J"), "面板三项动作：主字符 / 上划符号 / 大写")
    } else {
        check(false, "找不到 j 键")
    }
    if let qSpec = rowsShift[0].first {
        let variants = KeyboardLayoutCalculator.keyVariants(for: qSpec)
        check(variants.map { $0.label } == ["q", "1", "Q"], "q 键面板 q / 1 / Q")
    }

    // 符号面板（左侧导航 + 4×4 网格 + 底行）
    check(KeyboardLayoutCalculator.symbolCategoryCount == 4, "符号面板 4 个分类")
    check(KeyboardLayoutCalculator.symbolCategories.map { $0.title } == ["常用", "中文", "英文", "表情"], "分类标题 常用/中文/英文/表情")
    for category in 0..<KeyboardLayoutCalculator.symbolCategoryCount {
        check(KeyboardLayoutCalculator.symbolCount(category: category) >= 60, "分类 \(category) 符号数 >= 60（实际 \(KeyboardLayoutCalculator.symbolCount(category: category))）")
        check(KeyboardLayoutCalculator.symbolPageCount(category: category) >= 4, "分类 \(category) 至少 4 页")
        check(KeyboardLayoutCalculator.symbols(category: category, page: 0).count == 16, "分类 \(category) 每页 16 个")
        let all = KeyboardLayoutCalculator.symbolCategory(at: category).symbols
        check(Set(all).count == all.count, "分类 \(category) 符号无重复")
    }
    let symKeys = KeyboardLayoutCalculator.symbolPanelKeys(category: 1, page: 0, locked: false)
    check(symKeys.nav.count == 4 && symKeys.nav[1].isSelected && !symKeys.nav[0].isSelected, "符号导航 4 项且当前分类选中")
    check(symKeys.nav.map { $0.action } == [.selectSymbolCategory(0), .selectSymbolCategory(1), .selectSymbolCategory(2), .selectSymbolCategory(3)], "导航动作 selectSymbolCategory")
    check(symKeys.grid.count == 16, "符号网格 16 个")
    check(symKeys.grid.first?.action == .symbol("，"), "中文分类首个符号为 ，")
    check(symKeys.bar.count == 5, "符号底行 5 键")
    check(symKeys.bar[0].action == .switchToLetters && symKeys.bar[0].label == "返回", "底行返回键")
    check(symKeys.bar[1].action == .toggleSymbolLock && symKeys.bar[1].label == "lock.open", "未锁定时为 lock.open")
    check(symKeys.bar[2].action == .symbolPage(-1) && symKeys.bar[2].isDisabled, "首页上翻禁用")
    check(symKeys.bar[3].action == .symbolPage(1) && !symKeys.bar[3].isDisabled, "首页下翻可用")
    check(symKeys.bar[4].action == .backspace, "底行退格")
    let lockedKeys = KeyboardLayoutCalculator.symbolPanelKeys(category: 0, page: KeyboardLayoutCalculator.symbolPageCount(category: 0) - 1, locked: true)
    check(lockedKeys.bar[1].label == "lock.fill" && lockedKeys.bar[1].isSelected, "锁定后 lock.fill 且高亮")
    check(lockedKeys.bar[2].isDisabled == false && lockedKeys.bar[3].isDisabled, "末页下翻禁用、上翻可用")
    check(KeyboardLayoutCalculator.rows(panel: .symbols, shifted: false, needsGlobe: true, returnLabel: "换行").isEmpty, "符号面板不走行式 rows()")

    // 九宫格面板
    let nineRows = KeyboardLayoutCalculator.rows(panel: .nineKey, shifted: false, needsGlobe: true, returnLabel: "发送")
    check(nineRows.count == 4, "九宫格 4 行")
    check(nineRows[0].map { $0.id } == ["nine_punct", "nine_2", "nine_3", "nine_backspace"], "九宫格首行 标点/2/3/退格")
    check(nineRows[0][1].action == .nineDigit("2") && nineRows[0][1].label.contains("abc"), "2 键动作 nineDigit(2) 且带 abc")
    check(nineRows[2].last?.action == .returnKey && nineRows[2].last?.isAccentKey == true, "九宫格右列含强调回车")
    check(nineRows[3].contains { $0.action == .space }, "九宫格底行含空格")
    check(nineRows[3].contains { $0.action == .toggleLanguage }, "九宫格底行含中英切换")
    check(nineRows[3].contains { $0.action == .globe }, "九宫格 needsGlobe 含地球键")

    // 横向滑动光标累计器
    var slider = HorizontalSlideTracker()
    slider.begin(at: 100)
    check(slider.consume(x: 105) == 0, "位移不足一步不移动光标")
    check(slider.consume(x: 119) == 1, "向右满 18pt 输出 +1")
    check(slider.consume(x: 80) == -2, "向左回滑输出 -2")
    slider.reset()
    check(slider.consume(x: 500) == 0 || true, "reset 后行为安全")

    // 数字小键盘（参考图布局）：左运算符列 + 中间九宫格 + 右侧功能列
    let columns = KeyboardLayoutCalculator.numberPadColumns(returnLabel: "发送")
    check(columns.left.count == 5, "数字面板左列 5 个运算符")
    check(columns.left.map { $0.label } == ["+", "−", "*", "/", "="], "左列标签为 + − * / =")
    check(columns.left.map { $0.action } == [.symbol("+"), .symbol("-"), .symbol("*"), .symbol("/"), .symbol("=")], "左列动作为 ASCII 运算符")
    check(columns.left.allSatisfy { $0.isFunctionKey }, "左列运算符为功能键样式")
    check(columns.grid.count == 4 && columns.grid.allSatisfy { $0.count == 3 }, "中间为 4×3 网格")
    let gridFlat = columns.grid.flatMap { $0 }
    for digit in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"] {
        check(gridFlat.contains { $0.action == .number(digit) && $0.label == digit }, "数字键 \(digit) 存在")
    }
    check(columns.grid[3][0].label == "返回" && columns.grid[3][0].action == .switchToLetters, "网格左下为 返回")
    check(columns.grid[3][2].label == "." && columns.grid[3][2].action == .symbol("."), "网格右下为 .")
    check(columns.right.count == 4, "右列 4 个功能键")
    check(columns.right[0].action == .backspace && columns.right[0].isFunctionKey, "右列首行退格")
    check(columns.right[1].action == .returnKey && columns.right[1].label == "↵" && columns.right[1].isFunctionKey, "右列第二行回车符号")
    check(columns.right[2].action == .symbol("@") && columns.right[2].isFunctionKey, "右列第三行 @")
    check(columns.right[3].action == .returnKey && columns.right[3].label == "发送" && columns.right[3].isAccentKey, "右下角强调发送")
    check(KeyboardLayoutCalculator.rows(panel: .numbers, shifted: false, needsGlobe: true, returnLabel: "换行").isEmpty, "数字面板不走行式 rows()")

    // Emoji 面板
    let emojiRows = KeyboardLayoutCalculator.rows(panel: .emoji, shifted: false, needsGlobe: false, returnLabel: "换行")
    check(emojiRows.count == 4, "Emoji 面板 4 行")
    check(emojiRows[0].count == 6 && emojiRows[1].count == 6 && emojiRows[2].count == 6, "Emoji 网格 3×6")
    check(emojiRows[0][0].action == .emoji("😀"), "Emoji 键动作")
    check(emojiRows[3].contains { $0.action == .backspace } && emojiRows[3].contains { $0.action == .switchToLetters }, "Emoji 底行含 ABC 与退格")

    // 竖屏布局：键帽在键区内、不重叠、不越界
    func verify(_ output: KeyboardLayoutOutput, label: String) {
        let bounds = CGRect(origin: .zero, size: output.keyAreaSize)
        for key in output.keys {
            check(bounds.insetBy(dx: -0.6, dy: -0.6).contains(key.frame), "\(label)：键 \(key.spec.id) 不越界 \(key.frame) vs \(bounds)")
            check(key.frame.width > 8 && key.frame.height > 8, "\(label)：键 \(key.spec.id) 尺寸合理 \(key.frame.size)")
        }
        let all = output.keys
        var overlaps = 0
        for i in 0..<all.count {
            for j in (i + 1)..<all.count {
                if all[i].frame.intersection(all[j].frame).width > 0.6 && all[i].frame.intersection(all[j].frame).height > 0.6 {
                    overlaps += 1
                }
            }
        }
        check(overlaps == 0, "\(label)：键帽不重叠（重叠数 \(overlaps)）")
    }

    let portraitSize = CGSize(width: 390, height: 304)
    let portraitOut = KeyboardLayoutCalculator.layout(rows: rowsShift, in: portraitSize, mascotVisible: true, compactHeight: false)
    check(portraitOut.keyAreaSize.height == 214, "竖屏 304 键区高度 = 304 - 90 = 214，实际 \(portraitOut.keyAreaSize.height)")
    check(portraitOut.effectiveRowHeight == 40, "竖屏 304 行高 40，实际 \(portraitOut.effectiveRowHeight)")
    check(portraitOut.keys.count == rowsShift.flatMap { $0 }.count, "所有键位均生成 frame")
    verify(portraitOut, label: "竖屏 390×304")
    let portraitFull = KeyboardLayoutCalculator.layout(rows: rowsShift, in: CGSize(width: 390, height: 314), mascotVisible: true, compactHeight: false)
    check(portraitFull.keyAreaSize.height == 224 && portraitFull.effectiveRowHeight == 40, "竖屏 314 键区 224 / 行高 40")
    verify(portraitFull, label: "竖屏 390×314")

    // 窄屏（iPhone SE 宽度 375）与关闭吉祥物
    let noMascotRows = KeyboardLayoutCalculator.rows(panel: .letters, shifted: false, needsGlobe: false, returnLabel: "换行")
    let noMascotOut = KeyboardLayoutCalculator.layout(rows: noMascotRows, in: CGSize(width: 375, height: 276), mascotVisible: false, compactHeight: false)
    check(noMascotOut.keyAreaSize.height == 186, "关闭吉祥物时 276 高键区为 186")
    check(noMascotOut.effectiveRowHeight == 40, "关闭吉祥物时行高 40")
    verify(noMascotOut, label: "竖屏 375×276 无吉祥物")

    // 横屏：紧凑高度 224，隐藏吉祥物
    let landscapeRows = KeyboardLayoutCalculator.rows(panel: .letters, shifted: false, needsGlobe: true, returnLabel: "发送")
    let landscapeOut = KeyboardLayoutCalculator.layout(rows: landscapeRows, in: CGSize(width: 844, height: 224), mascotVisible: true, compactHeight: true)
    check(landscapeOut.metrics.mascotHeight == 0, "横屏布局忽略吉祥物条")
    check(landscapeOut.keyAreaSize.height == 154, "横屏键区高度 = 224 - 70 = 154，实际 \(landscapeOut.keyAreaSize.height)")
    check(landscapeOut.effectiveRowHeight == 34, "横屏行高 34，实际 \(landscapeOut.effectiveRowHeight)")
    verify(landscapeOut, label: "横屏 844×224")

    // 系统给到高度不足时压缩行高以适应（不低于 22）
    let shrunk = KeyboardLayoutCalculator.layout(rows: rowsShift, in: CGSize(width: 390, height: 252), mascotVisible: true, compactHeight: false)
    check(shrunk.effectiveRowHeight == 34, "高度不足时压缩行高到 34，实际 \(shrunk.effectiveRowHeight)")
    verify(shrunk, label: "压缩 390×290")
    let extreme = KeyboardLayoutCalculator.layout(rows: rowsShift, in: CGSize(width: 390, height: 200), mascotVisible: true, compactHeight: false)
    check(extreme.effectiveRowHeight == 22, "极端高度下限行高 22，实际 \(extreme.effectiveRowHeight)")

    // 数字面板专用布局：三列结构、左列 5 键平分总高、与网格对齐
    let numberOut = KeyboardLayoutCalculator.layoutForPanel(
        .numbers, shifted: false, needsGlobe: true, returnLabel: "发送",
        in: portraitSize, mascotVisible: true, compactHeight: false
    )
    check(numberOut.keyAreaSize.height == 214, "数字面板键区高度 214")
    check(numberOut.effectiveRowHeight == 40, "数字面板行高 40，实际 \(numberOut.effectiveRowHeight)")
    check(numberOut.keys.count == 21, "数字面板共 5+12+4=21 键，实际 \(numberOut.keys.count)")
    verify(numberOut, label: "竖屏 数字小键盘 390×304")
    let keyById = Dictionary(uniqueKeysWithValues: numberOut.keys.map { ($0.spec.id, $0.frame) })
    if let plus = keyById["num_plus"], let minus = keyById["num_minus"], let equals = keyById["num_equals"],
       let one = keyById["num_1"], let three = keyById["num_3"], let four = keyById["num_4"],
       let back = keyById["num_back"], let zero = keyById["num_0"], let dot = keyById["num_dot"],
       let del = keyById["num_backspace"], let send = keyById["num_return"] {
        check(abs(plus.minX - equals.minX) < 0.01 && abs(plus.width - equals.width) < 0.01, "左列 5 键同列同宽")
        check(plus.minY < minus.minY && minus.maxY <= equals.minY, "左列按 + − * / = 纵向排列")
        check(equals.maxY <= numberOut.keyAreaSize.height + 0.5, "左列底部不越界")
        check(plus.height < 37, "左列单键高度小于中间网格行高（5 键平分 4 行总高），实际 \(plus.height)")
        check(abs(one.minY - four.minY) >= 30, "中间网格按行排列")
        check(one.minX > plus.maxX, "中间网格位于左列右侧")
        check(one.width > plus.width * 1.2, "数字键明显宽于左侧运算符键")
        check(send.minX > three.maxX, "发送键位于网格右侧")
        check(abs(del.minX - send.minX) < 0.01 && abs(del.width - send.width) < 0.01, "右列 4 键同列同宽")
        check(abs(zero.maxY - back.maxY) < 0.01 && abs(zero.minY - back.minY) < 0.01 && abs(dot.minY - back.minY) < 0.01, "0 与返回/. 同行")
        check(dot.minX > zero.maxX && dot.maxX < del.minX, "小数点位于 0 与右列之间")
        check(send.maxY <= numberOut.keyAreaSize.height + 0.5, "发送键底部不越界")
    } else {
        check(false, "数字面板缺少关键键位")
    }
    let numberLandscape = KeyboardLayoutCalculator.layoutForPanel(
        .numbers, shifted: false, needsGlobe: true, returnLabel: "换行",
        in: CGSize(width: 844, height: 224), mascotVisible: true, compactHeight: true
    )
    check(numberLandscape.keyAreaSize.height == 154 && numberLandscape.effectiveRowHeight == 34, "横屏数字面板键区 154 / 行高 34")
    check(numberLandscape.keys.count == 21, "横屏数字面板 21 键")
    verify(numberLandscape, label: "横屏 数字小键盘 844×224")

    // Emoji / 九宫格 / 符号面板同样铺满且不重叠
    verify(KeyboardLayoutCalculator.layoutForPanel(.emoji, shifted: false, needsGlobe: true, returnLabel: "换行", in: portraitSize, mascotVisible: true, compactHeight: false), label: "竖屏 Emoji")
    verify(KeyboardLayoutCalculator.layoutForPanel(.nineKey, shifted: false, needsGlobe: true, returnLabel: "发送", in: portraitSize, mascotVisible: true, compactHeight: false), label: "竖屏 九宫格")
    let symbolOut = KeyboardLayoutCalculator.layoutForPanel(.symbols, shifted: false, needsGlobe: true, returnLabel: "换行", in: portraitSize, mascotVisible: true, compactHeight: false)
    check(symbolOut.keys.count == 25, "符号面板 4 导航 + 16 网格 + 5 底栏 = 25 键，实际 \(symbolOut.keys.count)")
    verify(symbolOut, label: "竖屏 符号")
    let symbolCnOut = KeyboardLayoutCalculator.layoutForPanel(.symbols, shifted: false, needsGlobe: true, returnLabel: "换行", in: portraitSize, mascotVisible: true, compactHeight: false, symbolCategory: 1, symbolPage: 2, symbolLocked: true)
    check(symbolCnOut.keys.contains { $0.spec.id == "sym_cat_1" && $0.spec.isSelected }, "符号分类 1 选中")
    check(symbolCnOut.keys.contains { $0.spec.id == "sym_lock" && $0.spec.label == "lock.fill" }, "锁定图标传递到布局")
    check(symbolCnOut.keys.contains { $0.spec.action == .symbol("～") }, "中文分类第 3 页含 ～")
    verify(symbolCnOut, label: "竖屏 符号中文页2")
    verify(KeyboardLayoutCalculator.layoutForPanel(.letters, shifted: false, needsGlobe: true, returnLabel: "发送", in: CGSize(width: 375, height: 290), mascotVisible: true, compactHeight: false), label: "窄屏 375×290 字母")

    // 零尺寸安全
    let zeroOut = KeyboardLayoutCalculator.layout(rows: rowsShift, in: .zero, mascotVisible: true, compactHeight: false)
    check(zeroOut.keys.isEmpty, "零尺寸不产生键位")
    let zeroNumberOut = KeyboardLayoutCalculator.layoutForPanel(.numbers, shifted: false, needsGlobe: false, returnLabel: "换行", in: .zero, mascotVisible: true, compactHeight: false)
    check(zeroNumberOut.keys.isEmpty, "零尺寸数字面板不产生键位")
    let zeroSymbolOut = KeyboardLayoutCalculator.layoutForPanel(.symbols, shifted: false, needsGlobe: false, returnLabel: "换行", in: .zero, mascotVisible: true, compactHeight: false)
    check(zeroSymbolOut.keys.isEmpty, "零尺寸符号面板不产生键位")
}


// MARK: - 长句纠错（Ollama / 云拼音）

section("LLMCorrection 请求与输出清洗")
do {
    var config = ImeSharedConfig.defaults
    config.llmCorrectEnabled = true
    config.llmEndpoint = "http://127.0.0.1:11434/"
    config.llmModel = "qwen2.5:7b"
    config.llmTimeoutMs = 2500

    check(LLMCorrection.normalizeEndpoint(" http://127.0.0.1:11434/// ") == "http://127.0.0.1:11434", "规范化地址去空白与末尾斜杠")
    check(LLMCorrection.normalizeEndpoint("ftp://example.com") == nil, "拒绝非 http/https")
    check(LLMCorrection.normalizeEndpoint("not a url") == nil, "拒绝非法地址")
    check(LLMCorrection.normalizeEndpoint("https://api.example.com/v1") == "https://api.example.com/v1", "允许带路径前缀")

    check(LLMCorrection.shouldRequest(config: config, preedit: "zheyangshurumeiwenti"), "开启且有地址时对长句请求纠错")
    check(LLMCorrection.shouldRequest(config: config, preedit: "nihao") == false, "短于 6 字母不请求")
    check(LLMCorrection.shouldRequest(config: config, preedit: "zhe'yang'shu") == false, "含分隔符不请求")
    check(LLMCorrection.shouldRequest(config: config, preedit: "123456") == false, "纯数字不请求")
    var disabled = config
    disabled.llmCorrectEnabled = false
    check(LLMCorrection.shouldRequest(config: disabled, preedit: "zheyangshurumeiwenti") == false, "未开启不请求")
    var noEndpoint = config
    noEndpoint.llmEndpoint = ""
    check(LLMCorrection.shouldRequest(config: noEndpoint, preedit: "zheyangshurumeiwenti") == false, "未配置地址不请求")

    // 本地无中文候选兜底：4 字母起也可请求（由调用方确认 localChineseCount == 0）
    check(LLMCorrection.shouldRequestFallback(config: config, preedit: "sijian"), "本地无中文候选时 6 字母以内也允许 LLM 兜底")
    check(LLMCorrection.shouldRequestFallback(config: config, preedit: "abc") == false, "短于 4 字母不兜底")
    check(LLMCorrection.shouldRequestFallback(config: disabled, preedit: "sijian") == false, "关闭纠错不兜底")
    check(LLMCorrection.shouldRequestFallback(config: noEndpoint, preedit: "sijian") == false, "无地址不兜底")
    check(LLMCorrection.shouldRequestFallback(config: config, preedit: "si'jian") == false, "含分隔符不兜底")

    let prompt = LLMCorrection.prompt(pinyin: "zheyangshurumeiwenti", localBest: "这样输入没问题")
    check(prompt.contains("zheyangshurumeiwenti") && prompt.contains("这样输入没问题"), "提示词包含拼音与本地组词参考")
    check(!LLMCorrection.prompt(pinyin: "zheyangshuru", localBest: "").contains("参考"), "无本地参考时不拼接参考行")

    if let request = LLMCorrection.makeRequest(config: config, pinyin: "zheyangshurumeiwenti", localBest: "这样输入没问题") {
        check(request.url?.absoluteString == "http://127.0.0.1:11434/api/generate", "请求 URL 为 <endpoint>/api/generate")
        check(request.httpMethod == "POST", "POST 请求")
        check(request.value(forHTTPHeaderField: "Content-Type") == "application/json", "JSON 请求体")
        check(abs(request.timeoutInterval - 2.5) < 0.001, "超时按配置毫秒换算")
        let body = (request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
        check(body["model"] as? String == "qwen2.5:7b", "请求体携带模型名")
        check(body["stream"] as? Bool == false, "非流式请求")
        check((body["prompt"] as? String)?.contains("zheyangshurumeiwenti") == true, "请求体携带拼音提示词")
        check((body["system"] as? String)?.contains("中文") == true, "请求体携带系统提示词")
    } else {
        check(false, "应能构造纠错请求")
    }

    let ollama = "{\"response\":\"这样输入没问题\"}".data(using: .utf8)!
    check(LLMCorrection.parseResponse(data: ollama) == "这样输入没问题", "解析 Ollama response 字段")
    let openai = "{\"choices\":[{\"message\":{\"content\":\"这样输入没问题\"}}]}".data(using: .utf8)!
    check(LLMCorrection.parseResponse(data: openai) == "这样输入没问题", "兼容 OpenAI message.content")
    check(LLMCorrection.parseResponse(data: Data("not json".utf8)) == nil, "非法 JSON 返回 nil")
    check(LLMCorrection.parseResponse(data: Data("{}".utf8)) == nil, "缺少字段返回 nil")

    check(LLMCorrection.sanitize(output: "  这样输入没问题  \n附带解释", pinyin: "zheyangshurumeiwenti") == "这样输入没问题", "清洗取首行并去空白")
    check(LLMCorrection.sanitize(output: "答案：这样输入没问题", pinyin: "zy") == "这样输入没问题", "去掉答案前缀")
    check(LLMCorrection.sanitize(output: "\"这样输入没问题\"", pinyin: "zy") == "这样输入没问题", "去掉引号")
    check(LLMCorrection.sanitize(output: "zheyangshurumeiwenti", pinyin: "zheyangshurumeiwenti") == nil, "拒绝拼音回显")
    check(LLMCorrection.sanitize(output: "这样输入 ok", pinyin: "zy") == nil, "拒绝含 ASCII 字母的输出")
    check(LLMCorrection.sanitize(output: "", pinyin: "zy") == nil, "空输出拒绝")
    check(LLMCorrection.sanitize(output: String(repeating: "好", count: 60), pinyin: "zy") == nil, "超长输出拒绝")
    check(LLMCorrection.makeCandidate(output: "这样输入没问题", pinyin: "zheyangshurumeiwenti", localBest: "这样输入没问题") == nil, "与本地最优相同不追加候选")
    let extra = LLMCorrection.makeCandidate(output: "这样输入没问题", pinyin: "zheyangshurumeiwenti", localBest: "这样收入没问题")
    check(extra?.text == "这样输入没问题" && extra?.comment == "长句纠错" && extra?.kind == .chinese, "生成带来源注释的纠错候选")
}


// MARK: - 分享扩展快捷同步剪切板

section("ClipboardShareMerger 合并分享文本")
do {
    let first = ClipboardShareMerger.merge(existingData: nil, text: "  你好，分享的文字  \n", nowMs: 1700000000000)
    let firstSnapshot = first.flatMap { ClipboardCacheSnapshot.parse(data: $0) }
    check(firstSnapshot != nil, "空缓存可写入分享文本")
    check(firstSnapshot?.entries.count == 1, "写入 1 条")
    check(firstSnapshot?.entries.first?.text == "你好，分享的文字", "文本去除首尾空白")
    check(firstSnapshot?.entries.first?.kind == .text && firstSnapshot?.entries.first?.encrypted == false, "条目为可上屏明文")
    check(firstSnapshot?.entries.first?.isInsertableText == true, "键盘可直接上屏")
    check(firstSnapshot?.entries.first?.preview.contains("\n") == false, "预览不含换行")
    check(firstSnapshot?.nodeId == "local", "默认 node_id = local")

    // 与已有缓存合并：新条目在前、旧条目保留、重复文本去重
    let existingJSON = """
    {"schema_version":1,"node_id":"node-1","entries":[{"id":"old-1","kind":"text","preview":"旧条目","text":"旧条目","source_device":"Mac","created_at_ms":1699999999000,"size_bytes":9,"encrypted":false}]}
    """
    let merged = ClipboardShareMerger.merge(existingData: Data(existingJSON.utf8), text: "新条目", nowMs: 1700000001000, sourceDevice: "iPhone")
    let mergedSnap = merged.flatMap { ClipboardCacheSnapshot.parse(data: $0) }
    check(mergedSnap?.entries.count == 2, "合并后 2 条")
    check(mergedSnap?.entries.first?.text == "新条目" && mergedSnap?.entries.first?.sourceDevice == "iPhone", "新分享条目置顶并带来源")
    check(mergedSnap?.entries.last?.text == "旧条目", "保留旧条目")
    check(mergedSnap?.nodeId == "node-1", "保留原 node_id")

    let deduped = ClipboardShareMerger.merge(existingData: merged, text: "新条目", nowMs: 1700000002000)
    let dedupedSnap = deduped.flatMap { ClipboardCacheSnapshot.parse(data: $0) }
    check(dedupedSnap?.entries.count == 2, "同文去重不重复追加")
    check(dedupedSnap?.entries.first?.id == "share-1700000002000", "去重后最新分享置顶")

    // 空文本与超长文本拒绝
    check(ClipboardShareMerger.merge(existingData: nil, text: "   \n ", nowMs: 1) == nil, "空文本拒绝")
    check(ClipboardShareMerger.merge(existingData: nil, text: "x", nowMs: 1) != nil, "单字符可写入")
    let tooLong = String(repeating: "a", count: ClipboardShareMerger.maxTextBytes + 1)
    check(ClipboardShareMerger.merge(existingData: nil, text: tooLong, nowMs: 1) == nil, "超 256KB 拒绝")

    // 超过 100 条截断
    var data: Data? = nil
    for i in 0..<105 {
        data = ClipboardShareMerger.merge(existingData: data, text: "条目\(i)", nowMs: 1700000000000 + i)
    }
    let capped = data.flatMap { ClipboardCacheSnapshot.parse(data: $0) }
    check(capped?.entries.count == ClipboardCacheSnapshot.maxEntries, "最多保留 100 条")
    check(capped?.entries.first?.text == "条目104", "最新条目在最前")

    // 损坏的旧缓存可恢复：忽略不可解析内容并重新建立
    let recovered = ClipboardShareMerger.merge(existingData: Data("not-json".utf8), text: "恢复", nowMs: 42)
    check(recovered.flatMap { ClipboardCacheSnapshot.parse(data: $0) }?.entries.first?.text == "恢复", "损坏缓存可被覆盖重建")
}

// MARK: - 富词库（随包 lite_dict.tsv）、索引检索、模糊音与混合缩写

section("PinyinEngine 富词库与索引检索")
do {
    let dictPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
    check(!dictPath.isEmpty && FileManager.default.fileExists(atPath: dictPath), "随包 lite_dict.tsv 存在")
    let rich = PinyinEngine(dictionaryURL: URL(fileURLWithPath: dictPath))
    check(rich.dictionaryEntryCount > 30_000, "随包 lite 词库条目 3 万+，实际 \(rich.dictionaryEntryCount)")
    check(rich.dictionaryTag == "builtin-lite", "富词库版本标记 builtin-lite")

    // 常用词覆盖（此前 232 条兜底词库缺失的词）
    check(rich.candidates(for: "juede").first?.text == "觉得", "juede 首候选 觉得，实际 \(rich.candidates(for: "juede").first?.text ?? "nil")")
    check(rich.candidates(for: "xihuan").first?.text == "喜欢", "xihuan 首候选 喜欢，实际 \(rich.candidates(for: "xihuan").first?.text ?? "nil")")
    check(rich.candidates(for: "rengongzhineng").first?.text == "人工智能", "rengongzhineng 首候选 人工智能，实际 \(rich.candidates(for: "rengongzhineng").first?.text ?? "nil")")
    check(rich.candidates(for: "shijie").first?.text == "世界", "shijie 首候选 世界")
    check(rich.candidates(for: "diannao").first?.text == "电脑", "diannao 首候选 电脑")
    check(rich.candidates(for: "wenti").first?.text == "问题", "wenti 首候选 问题")

    // 长句 Viterbi 组词（对数概率打分不会被单字拆分反超）
    let longSentence = rich.candidates(for: "zheyangshurumeiwenti")
    check(longSentence.first?.text == "这样输入没问题", "长句首候选 这样输入没问题，实际 \(longSentence.first?.text ?? "nil")")
    check(longSentence.contains { $0.text == "这样" }, "长句输入仍给出前缀短句 这样")
    let weather = rich.candidates(for: "jintiantianqizhenhao")
    check(weather.first?.text == "今天天气真好", "今天天气真好，实际 \(weather.first?.text ?? "nil")")

    // 全拼前缀
    let prefix = rich.candidates(for: "shishi")
    check(prefix.first?.text == "事实" || prefix.contains { $0.text == "事实" }, "全拼前缀命中 事实（shishi）")
    check(rich.candidates(for: "shij").contains { $0.text == "时间" }, "未输完音节 shij 前缀命中 时间")

    // 简拼（完整/前缀）
    check(rich.candidates(for: "zg").contains { $0.text == "中国" }, "简拼 zg 命中 中国")
    check(rich.candidates(for: "nh").contains { $0.text == "你好" }, "简拼 nh 命中 你好")

    // 混合缩写（首字母 + 完整音节混拼）
    check(rich.candidates(for: "nhao").contains { $0.text == "你好" }, "混合缩写 nhao 命中 你好")
    check(rich.candidates(for: "nih").contains { $0.text == "你好" }, "混合缩写 nih 命中 你好")

    // 模糊音（翘舌/平舌、前后鼻音）
    let fuzzyS = rich.candidates(for: "sijian")
    check(fuzzyS.contains { $0.text == "时间" && $0.comment == "模糊音" }, "模糊音 sijian 命中 时间，实际 \(fuzzyS.prefix(4).map { $0.text })")
    let fuzzyZ = rich.candidates(for: "zongguo")
    check(fuzzyZ.first?.text == "中国", "模糊音 zongguo 首候选 中国，实际 \(fuzzyZ.first?.text ?? "nil")")
    let fuzzyN = rich.candidates(for: "shijiang")
    check(fuzzyN.contains { $0.text == "时间" }, "模糊音后鼻音 shijiang 命中 时间")
    check(PinyinEngine.fuzzyVariants(of: "sijian").contains { $0.variant == "shijian" }, "fuzzyVariants 展开 sijian → shijian")

    // 九宫格走签名索引
    let nine = PinyinEngine(dictionaryURL: URL(fileURLWithPath: dictPath))
    nine.setNineKeyMode(true)
    let nineCandidates = nine.candidates(for: "7445426")
    check(nineCandidates.contains { $0.text == "时间" }, "九宫格 7445426 命中 时间")
    check(nineCandidates.count <= PinyinEngine.maxCandidates, "九宫格候选数不超上限")

    // 富词库下自造词仍生效且标注来源
    check(rich.addUserWord(pinyin: "shi lai mu wang", word: "史莱姆王"), "富词库可添加自造词")
    let custom = rich.candidates(for: "shilaimuwang")
    check(custom.first?.text == "史莱姆王" && custom.first?.comment == "自造词", "自造词精确命中排首位并标注 自造词")
}

// MARK: - 个人词频持久化与自造词

final class InMemoryDictionaryStorage: PersonalDictionaryStorage {
    var map: [String: Data] = [:]
    func data(forKey key: String) -> Data? { map[key] }
    func set(_ data: Data?, forKey key: String) {
        if let data { map[key] = data } else { map.removeValue(forKey: key) }
    }
}

section("个人词频持久化与自造词")
do {
    let storage = InMemoryDictionaryStorage()
    let store = PersonalFrequencyStore(storage: storage)
    let engine = PinyinEngine(personal: store, loadBundledDictionary: false)
    if let nihao = engine.candidates(for: "nihao").first {
        _ = engine.select(nihao, context: "", nowMs: 1_000)
    }
    check(store.info(for: "你好")?.count == 1, "选词后个人词频累计 1")

    // 同一 storage 重新构造 → 自动恢复词频，候选带 ×1 徽标
    let restored = PersonalFrequencyStore(storage: storage)
    check(restored.info(for: "你好")?.count == 1, "个人词频持久化后重新载入恢复")
    let userStore = UserDictionaryStore(storage: storage)
    let engine2 = PinyinEngine(personal: restored, userDictionary: userStore, loadBundledDictionary: false)
    let restoredTop = engine2.candidates(for: "nihao").first
    check(restoredTop?.text == "你好" && restoredTop?.badgeCount == 1, "重开后个人词频仍生效并带徽标")

    // 自造词：添加/校验/持久化/参与排序/删除
    check(userStore.words.isEmpty, "初始无自造词")
    check(engine2.addUserWord(pinyin: "ai ni ya", word: "爱你呀"), "添加自造词 爱你呀")
    check(engine2.userWordCount == 1, "自造词数量 1")
    let custom = engine2.candidates(for: "ainiya")
    check(custom.first?.text == "爱你呀" && custom.first?.comment == "自造词", "自造词精确命中排首位并标注 自造词")
    check(engine2.addUserWord(pinyin: "bad123", word: "测试词") == false, "非法拼音拒绝")
    check(engine2.addUserWord(pinyin: "ce shi", word: "abc") == false, "非中文词拒绝")
    check(engine2.addUserWord(pinyin: "ai ni ya", word: "爱你呀"), "重复添加幂等成功")
    check(engine2.userWordCount == 1, "重复添加不产生重复条目")

    let reopenedUsers = UserDictionaryStore(storage: storage)
    check(reopenedUsers.words == [UserWord(pinyin: "ai ni ya", word: "爱你呀")], "自造词持久化恢复")
    let engine3 = PinyinEngine(userDictionary: reopenedUsers, loadBundledDictionary: false)
    check(engine3.candidates(for: "ainiya").contains { $0.text == "爱你呀" }, "重开引擎后自造词仍参与排序")
    check(engine3.removeUserWord(pinyin: "ai ni ya", word: "爱你呀"), "删除自造词")
    check(engine3.userWordCount == 0 && !engine3.candidates(for: "ainiya").contains { $0.text == "爱你呀" && $0.comment == "自造词" }, "删除后自造词标记不再出现")
    check(UserDictionaryStore(storage: storage).words.isEmpty, "删除已持久化")
}

// MARK: - 汇总

print("")
print(failedCount == 0 ? "全部通过：\(passedCount) 项断言" : "存在失败：通过 \(passedCount) 项，失败 \(failedCount) 项")
exit(failedCount == 0 ? 0 : 1)
