import Foundation

/// 一套主题（亮色或暗色）的原始 Token，颜色保持 JSON 中的十六进制字符串，由 UIKit 层转换为 `UIColor`。
/// 字段与 `native/shared/themes/*.json` 的 `light` / `dark` 对象一一对应。
struct ThemePalette: Equatable {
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
}

/// 一份主题定义（`native/shared/themes/<id>.json`）。
struct ThemeDefinition: Equatable {
    let schemaVersion: Int
    let id: String
    let name: String
    let light: ThemePalette
    let dark: ThemePalette
}

/// 主题解析与加载：只读 `native/shared/themes` 构建期拷入 Bundle 的 JSON；缺失或损坏时回退内置默认（slime_works）。
enum ThemeCatalog {
    static let fallbackSkinId = "slime_works"
    /// 支持的主题 id（与 `ImeSkinId` 枚举一致）；加载未知 id 时回退 slime_works。
    static let supportedSkinIds = ["slime_works", "black_cat_pink"]

    /// 内置兜底色板：与 `native/shared/themes/slime_works.json` 一致，仅在主题文件缺失/损坏时使用。
    static let fallback: ThemeDefinition = {
        let light = ThemePalette(
            background: "#F5F6F3", keyBackground: "#FFFFFF", functionKeyBackground: "#E8EAE6",
            keyPressed: "#D9E8DC", keyText: "#1F2A24", textSecondary: "#65706A",
            candidateBackground: "#FFFFFF", candidateSelectedBackground: "#2F8F5B",
            candidateSelectedText: "#FFFFFF", accent: "#2F8F5B", border: "#DDE2DC",
            shadow: "#1F2A241F", cornerRadiusKey: 9, cornerRadiusCandidate: 14
        )
        let dark = ThemePalette(
            background: "#171A18", keyBackground: "#242925", functionKeyBackground: "#30352F",
            keyPressed: "#2F8F5B", keyText: "#F2F5F2", textSecondary: "#A4AEA7",
            candidateBackground: "#242925", candidateSelectedBackground: "#3FAE73",
            candidateSelectedText: "#0E1711", accent: "#3FAE73", border: "#3A413B",
            shadow: "#00000059", cornerRadiusKey: 9, cornerRadiusCandidate: 14
        )
        return ThemeDefinition(schemaVersion: 1, id: fallbackSkinId, name: "SlimeWorks 协调", light: light, dark: dark)
    }()

    /// 解析主题 JSON 数据；缺少必需字段或类型不符返回 nil。
    static func parse(data: Data) -> ThemeDefinition? {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else { return nil }
        return parse(dict: dict)
    }

    static func parse(dict: [String: Any]) -> ThemeDefinition? {
        guard let id = dict["id"] as? String, !id.isEmpty,
              let lightDict = dict["light"] as? [String: Any],
              let darkDict = dict["dark"] as? [String: Any],
              let light = parsePalette(lightDict),
              let dark = parsePalette(darkDict) else { return nil }
        let version = (dict["schema_version"] as? NSNumber)?.intValue ?? 1
        let name = (dict["name"] as? String) ?? id
        return ThemeDefinition(schemaVersion: version, id: id, name: name, light: light, dark: dark)
    }

    private static func parsePalette(_ dict: [String: Any]) -> ThemePalette? {
        let colorKeys = [
            "background", "key_background", "function_key_background", "key_pressed", "key_text",
            "text_secondary", "candidate_background", "candidate_selected_background",
            "candidate_selected_text", "accent", "border", "shadow",
        ]
        var colors: [String: String] = [:]
        for key in colorKeys {
            guard let hex = dict[key] as? String, isValidHexColor(hex) else { return nil }
            colors[key] = hex
        }
        let radiusKey = (dict["corner_radius_key"] as? NSNumber)?.doubleValue ?? 9
        let radiusCandidate = (dict["corner_radius_candidate"] as? NSNumber)?.doubleValue ?? 14
        return ThemePalette(
            background: colors["background"]!,
            keyBackground: colors["key_background"]!,
            functionKeyBackground: colors["function_key_background"]!,
            keyPressed: colors["key_pressed"]!,
            keyText: colors["key_text"]!,
            textSecondary: colors["text_secondary"]!,
            candidateBackground: colors["candidate_background"]!,
            candidateSelectedBackground: colors["candidate_selected_background"]!,
            candidateSelectedText: colors["candidate_selected_text"]!,
            accent: colors["accent"]!,
            border: colors["border"]!,
            shadow: colors["shadow"]!,
            cornerRadiusKey: max(0, radiusKey),
            cornerRadiusCandidate: max(0, radiusCandidate)
        )
    }

    /// 校验 `#RGB` / `#RRGGBB` / `#RRGGBBAA`。
    static func isValidHexColor(_ raw: String) -> Bool {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.hasPrefix("#") else { return false }
        hex.removeFirst()
        guard [3, 6, 8].contains(hex.count) else { return false }
        return hex.allSatisfy { $0.isHexDigit }
    }

    /// 规范化主题 id：未知/空白回退 `slime_works`。
    static func normalizedSkinId(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return supportedSkinIds.contains(trimmed) ? trimmed : fallbackSkinId
    }

    /// 会话内切换下一个主题（仅本次键盘会话生效，不写共享容器）。
    static func nextSkinId(after current: String) -> String {
        let ids = supportedSkinIds
        guard let index = ids.firstIndex(of: normalizedSkinId(current)) else { return fallbackSkinId }
        return ids[(index + 1) % ids.count]
    }

    /// 从若干目录中按顺序查找 `<skinId>.json` 或 `themes/<skinId>.json` 并解析；全部失败时回退内置默认。
    /// 返回 (主题, 来源描述)，来源用于日志/占位提示，不影响渲染。
    static func load(skinId: String, searchDirectories: [URL]) -> (theme: ThemeDefinition, source: String) {
        let id = normalizedSkinId(skinId)
        for dir in searchDirectories {
            let candidates = [
                dir.appendingPathComponent("\(id).json"),
                dir.appendingPathComponent("themes/\(id).json"),
            ]
            for url in candidates {
                // 主题 JSON 体积很小（约 1KB），限制 64KB 防止读取异常大文件。
                guard let data = try? Data(contentsOf: url), data.count > 0, data.count <= 64 * 1024 else { continue }
                if let theme = parse(data: data) { return (theme, url.lastPathComponent) }
            }
        }
        // 请求的主题文件不可用：回退内置兜底色板；保留请求的 id 用于展示（避免 UI 误显示为别的皮肤名）。
        let resolved = ThemeDefinition(
            schemaVersion: fallback.schemaVersion, id: id, name: fallback.name,
            light: fallback.light, dark: fallback.dark
        )
        return (resolved, "fallback")
    }

    /// Bundle 内加载（主题 JSON 由 Xcode Resources 阶段拷入 extension bundle 根目录）。
    static func load(skinId: String, bundle: Bundle) -> ThemeDefinition {
        var dirs: [URL] = []
        if let resource = bundle.resourceURL { dirs.append(resource) }
        dirs.append(bundle.bundleURL)
        return load(skinId: skinId, searchDirectories: dirs).theme
    }
}
