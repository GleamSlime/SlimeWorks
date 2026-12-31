import AppKit

/// 主题 JSON 中的单套色板（light / dark 各一份），字段与 `native/shared/themes/*.json` 一一对应。
struct ThemePalette: Codable {
    let background: String
    let keyBackground: String
    let functionKeyBackground: String
    let keyPressed: String
    let keyText: String
    let textSecondary: String
    let candidateBackground: String
    let candidateSelectedBackground: String
    let candidateSelectedText: String
    let accent: String
    let border: String
    let shadow: String
    let cornerRadiusKey: Double
    let cornerRadiusCandidate: Double
    /// 可选字号 token（当前共享主题 JSON 未提供时使用默认值，皮肤包可按需下发）。
    let fontSizeCandidate: Double?
    let fontSizePreedit: Double?

    enum CodingKeys: String, CodingKey {
        case fontSizeCandidate = "font_size_candidate"
        case fontSizePreedit = "font_size_preedit"
        case background
        case keyBackground = "key_background"
        case functionKeyBackground = "function_key_background"
        case keyPressed = "key_pressed"
        case keyText = "key_text"
        case textSecondary = "text_secondary"
        case candidateBackground = "candidate_background"
        case candidateSelectedBackground = "candidate_selected_background"
        case candidateSelectedText = "candidate_selected_text"
        case accent
        case border
        case shadow
        case cornerRadiusKey = "corner_radius_key"
        case cornerRadiusCandidate = "corner_radius_candidate"
    }
}

/// 主题 JSON 顶层结构（`schema_version` / `id` / `name` / `light` / `dark`）。
struct ThemeDefinition: Codable {
    let schemaVersion: Int
    let id: String
    let name: String
    let light: ThemePalette
    let dark: ThemePalette

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case id
        case name
        case light
        case dark
    }
}

/// 解析后的主题（AppKit 颜色 + 圆角等 token）。候选窗绘制只读取这里，不再出现任何颜色常量。
struct ResolvedTheme {
    let id: String
    let name: String
    let isDark: Bool
    let background: NSColor
    let keyBackground: NSColor
    let functionKeyBackground: NSColor
    let keyPressed: NSColor
    let keyText: NSColor
    let textSecondary: NSColor
    let candidateBackground: NSColor
    let candidateSelectedBackground: NSColor
    let candidateSelectedText: NSColor
    let accent: NSColor
    let border: NSColor
    let shadow: NSColor
    let cornerRadiusKey: CGFloat
    let cornerRadiusCandidate: CGFloat
    let candidateFontSize: CGFloat
    let preeditFontSize: CGFloat

    /// 字号缺省值仅在主题 JSON 未声明可选字号 token 时生效。
    static let defaultCandidateFontSize: CGFloat = 15
    static let defaultPreeditFontSize: CGFloat = 13

    /// 由主题 JSON 与外观解析；颜色解析失败时回退系统语义色（不在此重复定义色值）。
    init(definition: ThemeDefinition, isDark: Bool) {
        let p = isDark ? definition.dark : definition.light
        self.id = definition.id
        self.name = definition.name
        self.isDark = isDark
        self.background = NSColor(hexString: p.background) ?? .windowBackgroundColor
        self.keyBackground = NSColor(hexString: p.keyBackground) ?? .controlBackgroundColor
        self.functionKeyBackground = NSColor(hexString: p.functionKeyBackground) ?? .underPageBackgroundColor
        self.keyPressed = NSColor(hexString: p.keyPressed) ?? .selectedContentBackgroundColor
        self.keyText = NSColor(hexString: p.keyText) ?? .labelColor
        self.textSecondary = NSColor(hexString: p.textSecondary) ?? .secondaryLabelColor
        self.candidateBackground = NSColor(hexString: p.candidateBackground) ?? .controlBackgroundColor
        self.candidateSelectedBackground = NSColor(hexString: p.candidateSelectedBackground) ?? .controlAccentColor
        self.candidateSelectedText = NSColor(hexString: p.candidateSelectedText) ?? .alternateSelectedControlTextColor
        self.accent = NSColor(hexString: p.accent) ?? .controlAccentColor
        self.border = NSColor(hexString: p.border) ?? .separatorColor
        self.shadow = NSColor(hexString: p.shadow) ?? NSColor.black.withAlphaComponent(0.25)
        self.cornerRadiusKey = CGFloat(max(0, p.cornerRadiusKey))
        self.cornerRadiusCandidate = CGFloat(max(0, p.cornerRadiusCandidate))
        self.candidateFontSize = CGFloat(p.fontSizeCandidate ?? Double(Self.defaultCandidateFontSize))
        self.preeditFontSize = CGFloat(p.fontSizePreedit ?? Double(Self.defaultPreeditFontSize))
    }

    /// 主题资源不可用时的系统语义色兜底（随系统外观自动适配）。
    static func systemFallback(isDark: Bool) -> ResolvedTheme {
        // 使用独立的空主题定义绕过 JSON；所有字段直接取系统语义色。
        ResolvedTheme(id: "system_fallback", name: "系统兜底", isDark: isDark,
                      background: .windowBackgroundColor,
                      keyBackground: .controlBackgroundColor,
                      functionKeyBackground: .underPageBackgroundColor,
                      keyPressed: .selectedContentBackgroundColor,
                      keyText: .labelColor,
                      textSecondary: .secondaryLabelColor,
                      candidateBackground: .controlBackgroundColor,
                      candidateSelectedBackground: .controlAccentColor,
                      candidateSelectedText: .alternateSelectedControlTextColor,
                      accent: .controlAccentColor,
                      border: .separatorColor,
                      shadow: NSColor.black.withAlphaComponent(0.25),
                      cornerRadiusKey: 9, cornerRadiusCandidate: 14,
                      candidateFontSize: defaultCandidateFontSize,
                      preeditFontSize: defaultPreeditFontSize)
    }

    private init(id: String, name: String, isDark: Bool,
                 background: NSColor, keyBackground: NSColor, functionKeyBackground: NSColor,
                 keyPressed: NSColor, keyText: NSColor, textSecondary: NSColor,
                 candidateBackground: NSColor, candidateSelectedBackground: NSColor,
                 candidateSelectedText: NSColor, accent: NSColor, border: NSColor, shadow: NSColor,
                 cornerRadiusKey: CGFloat, cornerRadiusCandidate: CGFloat,
                 candidateFontSize: CGFloat, preeditFontSize: CGFloat) {
        self.id = id
        self.name = name
        self.isDark = isDark
        self.background = background
        self.keyBackground = keyBackground
        self.functionKeyBackground = functionKeyBackground
        self.keyPressed = keyPressed
        self.keyText = keyText
        self.textSecondary = textSecondary
        self.candidateBackground = candidateBackground
        self.candidateSelectedBackground = candidateSelectedBackground
        self.candidateSelectedText = candidateSelectedText
        self.accent = accent
        self.border = border
        self.shadow = shadow
        self.cornerRadiusKey = cornerRadiusKey
        self.cornerRadiusCandidate = cornerRadiusCandidate
        self.candidateFontSize = candidateFontSize
        self.preeditFontSize = preeditFontSize
    }
}

extension NSColor {
    /// 解析 `#RGB` / `#RRGGBB` / `#RRGGBBAA`（与主题 JSON 的写法一致，alpha 位于末尾）。
    convenience init?(hexString raw: String) {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard let value = UInt64(hex, radix: 16) else { return nil }
        let r, g, b, a: CGFloat
        switch hex.count {
        case 6:
            r = CGFloat((value & 0xFF0000) >> 16) / 255
            g = CGFloat((value & 0x00FF00) >> 8) / 255
            b = CGFloat(value & 0x0000FF) / 255
            a = 1
        case 8:
            r = CGFloat((value & 0xFF000000) >> 24) / 255
            g = CGFloat((value & 0x00FF0000) >> 16) / 255
            b = CGFloat((value & 0x0000FF00) >> 8) / 255
            a = CGFloat(value & 0x000000FF) / 255
        case 3:
            r = CGFloat((value & 0xF00) >> 8) / 15
            g = CGFloat((value & 0x0F0) >> 4) / 15
            b = CGFloat(value & 0x00F) / 15
            a = 1
        default:
            return nil
        }
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }
}
