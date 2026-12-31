import UIKit

// MARK: - 十六进制颜色解析

extension UIColor {
    /// 解析 `#RGB` / `#RRGGBB` / `#RRGGBBAA`；非法字符串返回 nil。
    convenience init?(hex: String) {
        var raw = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.hasPrefix("#") else { return nil }
        raw.removeFirst()
        if raw.count == 3 {
            raw = raw.map { "\($0)\($0)" }.joined()
        }
        guard raw.count == 6 || raw.count == 8, let value = UInt64(raw, radix: 16) else { return nil }
        let hasAlpha = raw.count == 8
        let red = CGFloat((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255.0
        let green = CGFloat((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255.0
        let blue = CGFloat((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255.0
        let alpha = hasAlpha ? CGFloat(value & 0xFF) / 255.0 : 1.0
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

// MARK: - 解析后的 UIKit 色板

/// 已解析为 `UIColor` 的色板（按 trait 选择的 light/dark 版本）。
struct KeyboardPalette {
    let background: UIColor
    let keyBackground: UIColor
    let functionKeyBackground: UIColor
    let keyPressed: UIColor
    let keyText: UIColor
    let textSecondary: UIColor
    let candidateBackground: UIColor
    let candidateSelectedBackground: UIColor
    let candidateSelectedText: UIColor
    let accent: UIColor
    let border: UIColor
    let shadow: UIColor
    let cornerRadiusKey: CGFloat
    let cornerRadiusCandidate: CGFloat

    init(palette: ThemePalette) {
        func color(_ hex: String, fallback: UIColor) -> UIColor { UIColor(hex: hex) ?? fallback }
        background = color(palette.background, fallback: .systemBackground)
        keyBackground = color(palette.keyBackground, fallback: .secondarySystemBackground)
        functionKeyBackground = color(palette.functionKeyBackground, fallback: .tertiarySystemBackground)
        keyPressed = color(palette.keyPressed, fallback: .systemGray4)
        keyText = color(palette.keyText, fallback: .label)
        textSecondary = color(palette.textSecondary, fallback: .secondaryLabel)
        candidateBackground = color(palette.candidateBackground, fallback: .secondarySystemBackground)
        candidateSelectedBackground = color(palette.candidateSelectedBackground, fallback: .systemPink)
        candidateSelectedText = color(palette.candidateSelectedText, fallback: .white)
        accent = color(palette.accent, fallback: .systemPink)
        border = color(palette.border, fallback: .separator)
        shadow = color(palette.shadow, fallback: UIColor.black.withAlphaComponent(0.15))
        cornerRadiusKey = CGFloat(palette.cornerRadiusKey)
        cornerRadiusCandidate = CGFloat(palette.cornerRadiusCandidate)
    }
}

/// 主题仓库：按 `skin_id` 从 Bundle 内的主题 JSON 加载并缓存解析结果；
/// 内存告警时调用 `purge(keeping:)` 释放非当前皮肤定义。
final class ThemeStore {
    private var definitions: [String: ThemeDefinition] = [:]
    private let bundle: Bundle

    init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    func definition(for skinId: String) -> ThemeDefinition {
        let id = ThemeCatalog.normalizedSkinId(skinId)
        if let cached = definitions[id] { return cached }
        let loaded = ThemeCatalog.load(skinId: id, bundle: bundle)
        definitions[id] = loaded
        return loaded
    }

    /// 返回当前 trait 对应的色板（light / dark）。
    func palette(for skinId: String, isDark: Bool) -> KeyboardPalette {
        let def = definition(for: skinId)
        return KeyboardPalette(palette: isDark ? def.dark : def.light)
    }

    func displayName(for skinId: String) -> String {
        definition(for: skinId).name
    }

    /// 释放非当前皮肤缓存（内存告警时调用）。
    func purge(keeping skinId: String) {
        let keep = ThemeCatalog.normalizedSkinId(skinId)
        definitions = definitions.filter { $0.key == keep }
    }

    func purgeAll() {
        definitions.removeAll()
    }
}
