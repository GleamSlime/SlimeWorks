import UIKit

/// 键盘内浮层内容构建器：剪切板历史、颜文字、展开候选、Full Access 引导与功能占位说明。
/// 纯函数式构建，便于复用同一 `OverlaySheetView`；不读写共享容器（数据由控制器读取后传入）。
enum KeyboardSheetBuilder {
    static let maxClipboardRows = 30
    static let maxCandidateRows = 60

    static let kaomojiList: [String] = [
        "(｡･ω･｡)", "(๑•̀ㅂ•́)و✧", "٩(ˊᗜˋ*)و", "(´▽｀)", "(≧∇≦)ﾉ",
        "(；´д｀)ゞ", "(╯°□°）╯︵ ┻━┻", "(ノω<。)ノ))☆.。", "(*´∀`)~♥", "ヾ(≧▽≦*)o",
    ]

    /// 剪切板历史浮层：只读 `ime_clipboard_cache.json` 的元数据与可选明文。
    /// - 文本且带明文：可点击上屏；文本但仅密文：提示在主应用解密/复制；
    /// - 图片：提示需在主应用复制（键盘扩展无法读取/解密图片密文）；
    /// - 无缓存/空：提示「请先在 SlimeWorks 主应用同步剪切板」。
    static func clipboard(
        snapshot: ClipboardCacheSnapshot?,
        config: ImeSharedConfig,
        hasFullAccess: Bool,
        nowMs: Int
    ) -> SheetContent {
        var notices: [String] = []
        if !hasFullAccess {
            notices.append("未开启「允许完全访问」：键盘仅可读取本地只读缓存，无法联网同步。")
        }
        if !config.clipboardEnabled {
            notices.append("SlimeWorks 主应用尚未开启剪切板同步，历史可能为空。")
        }
        let entries = Array((snapshot?.entries ?? []).prefix(maxClipboardRows))
        var rows: [SheetRow] = []
        for (index, entry) in entries.enumerated() {
            let time = RelativeTime.describe(ms: entry.createdAtMs, nowMs: nowMs)
            let meta = [entry.sourceDevice, time].filter { !$0.isEmpty }.joined(separator: " · ")
            switch entry.kind {
            case .text:
                if entry.isInsertableText {
                    let preview = entry.preview.isEmpty ? (entry.text ?? "") : entry.preview
                    rows.append(SheetRow(
                        id: "clip:\(index)",
                        title: String(preview.prefix(48)).replacingOccurrences(of: "\n", with: " "),
                        subtitle: ["文本", meta].filter { !$0.isEmpty }.joined(separator: " · "),
                        symbolName: "doc.text",
                        enabled: true
                    ))
                } else {
                    rows.append(SheetRow(
                        id: "clip-unavailable:\(index)",
                        title: String(entry.preview.prefix(48)),
                        subtitle: ["已加密/仅密文，请在 SlimeWorks 主应用中复制", meta].filter { !$0.isEmpty }.joined(separator: " · "),
                        symbolName: "lock.doc",
                        enabled: false
                    ))
                }
            case .image:
                rows.append(SheetRow(
                    id: "clip-image:\(index)",
                    title: entry.preview.isEmpty ? "图片条目" : "图片 · \(String(entry.preview.prefix(28)))",
                    subtitle: ["图片需在 SlimeWorks 主应用中复制", meta].filter { !$0.isEmpty }.joined(separator: " · "),
                    symbolName: "photo",
                    // 允许点击：点击后由控制器给出「需在主应用复制」的提示（不执行插入）。
                    enabled: true
                ))
            case .unknown:
                rows.append(SheetRow(
                    id: "clip-unknown:\(index)",
                    title: String(entry.preview.prefix(48)),
                    subtitle: ["未知条目类型，不可插入", meta].filter { !$0.isEmpty }.joined(separator: " · "),
                    symbolName: "questionmark.square.dashed",
                    enabled: false
                ))
            }
        }
        return SheetContent(
            title: "剪切板历史",
            notice: notices.isEmpty ? nil : notices.joined(separator: "\n"),
            rows: rows,
            emptyText: rows.isEmpty ? "请先在 SlimeWorks 主应用同步剪切板" : nil,
            footer: "文本条目点击后直接上屏；剪切板历史由 SlimeWorks 主应用同步，键盘只读。"
        )
    }

    static func kaomoji() -> SheetContent {
        SheetContent(
            title: "颜文字",
            notice: nil,
            rows: kaomojiList.enumerated().map { index, text in
                SheetRow(id: "kaomoji:\(index)", title: text, subtitle: nil, symbolName: nil, enabled: true)
            },
            emptyText: nil,
            footer: "点击颜文字直接上屏。"
        )
    }

    /// 自造词入口行 id（控制器据此把当前组合串 + 首候选保存为自造词）。
    static let addUserWordRowId = "userword:add"

    /// 展开更多候选：以列表展示全部候选（含注释与来源）；有组合串时顶部附「记为自造词」入口。
    static func candidates(_ candidates: [Candidate], preedit: String = "", topCandidate: Candidate? = nil) -> SheetContent {
        var rows: [SheetRow] = []
        if !preedit.isEmpty, let top = topCandidate, top.kind == .chinese {
            rows.append(SheetRow(
                id: addUserWordRowId,
                title: "＋ 记为自造词：\(top.text)",
                subtitle: "拼音 \(preedit) · 保存后下次输入该拼音即排前",
                symbolName: "plus.circle",
                enabled: true
            ))
        }
        let candidateRows: [SheetRow] = candidates.prefix(maxCandidateRows).enumerated().map { index, candidate in
            var subtitleParts: [String] = []
            if let comment = candidate.comment, !comment.isEmpty { subtitleParts.append(comment) }
            if let badge = candidate.badgeCount { subtitleParts.append("已选 \(badge) 次") }
            subtitleParts.append(sourceLabel(candidate.source))
            return SheetRow(
                id: "cand:\(index)",
                title: candidate.text,
                subtitle: subtitleParts.joined(separator: " · "),
                symbolName: candidate.kind == .emoji ? "face.smiling" : nil,
                enabled: true
            )
        }
        rows.append(contentsOf: candidateRows)
        return SheetContent(
            title: "全部候选（\(candidates.count)）",
            notice: nil,
            rows: rows,
            emptyText: rows.isEmpty ? "暂无候选" : nil,
            footer: "点击候选上屏；顶部「记为自造词」保存当前拼音与候选；数字小键盘面板中的数字会进入组合串。"
        )
    }

    static func sourceLabel(_ source: CandidateSource) -> String {
        switch source {
        case .localDict: return "本地词库"
        case .localPredict: return "本地联想"
        case .userHistory: return "个人词频"
        case .nodePredict: return "节点联想（未接入）"
        }
    }

    /// Full Access 引导（未开启「允许完全访问」时显示）。
    static func fullAccessGuide() -> SheetContent {
        SheetContent(
            title: "开启「允许完全访问」",
            notice: nil,
            rows: [],
            emptyText: "步骤：系统「设置」→「通用」→「键盘」→「键盘」→「SlimeWorks 拼音」→ 打开「允许完全访问」。\n\n未开启时：键盘仍可离线本地输入，但不能联网请求节点联想，也无法在主应用之外复制图片到系统剪切板。",
            footer: "路径可能随 iOS 版本略有差异；开启后需重新切换到 SlimeWorks 拼音键盘。"
        )
    }

    static func message(title: String, message: String, footer: String? = nil) -> SheetContent {
        SheetContent(title: title, notice: nil, rows: [], emptyText: message, footer: footer)
    }

    static func settingsGuide(skinName: String, dictTag: String, hasFullAccess: Bool) -> SheetContent {
        let dictLine: String
        if dictTag == "builtin" {
            dictLine = "内置离线兜底词库（约 200 词）"
        } else if dictTag == "builtin-lite" {
            dictLine = "内置富词库（随包 lite_dict，约 4 万条）"
        } else {
            dictLine = "已加载 lite 词库（\(dictTag)）"
        }
        let accessLine = hasFullAccess ? "已开启「允许完全访问」" : "未开启「允许完全访问」（仅本地输入）"
        return message(
            title: "输入法状态",
            message: "当前主题：\(skinName)\n词库：\(dictLine)\n权限：\(accessLine)\n\n主题、吉祥物、词库同步与节点联想请在 SlimeWorks 主应用「设置 → 其他设置 → 输入法」中配置。",
            footer: "本键盘扩展只读共享配置；主题/吉祥物按钮仅切换本次键盘会话，不写回主应用配置。"
        )
    }
}
