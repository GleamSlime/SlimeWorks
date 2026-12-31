// 主题与皮肤配置实现
#include "Theme.h"

#include <cctype>
#include <cstdlib>
#include <vector>

#include "MiniJson.h"
#include "PlatformUtil.h"
#include "SlimeGuids.h"

namespace slimeworks {
namespace {

constexpr size_t kMaxThemeFileBytes = 256 * 1024;
constexpr size_t kMaxConfigFileBytes = 64 * 1024;

int HexVal(char c) {
    if (c >= '0' && c <= '9') {
        return c - '0';
    }
    if (c >= 'a' && c <= 'f') {
        return c - 'a' + 10;
    }
    if (c >= 'A' && c <= 'F') {
        return c - 'A' + 10;
    }
    return -1;
}

void ApplyPalette(const json::Value& obj, ThemePalette* palette) {
    if (palette == nullptr) {
        return;
    }
    auto applyColor = [&obj](const char* key, COLORREF* rgb, BYTE* alpha) {
        const json::Value* value = obj.Find(key);
        std::string text;
        if (value == nullptr || !value->AsString(&text)) {
            return;
        }
        COLORREF parsed = 0;
        BYTE parsedAlpha = 0xFF;
        if (!ParseHexColor(text, &parsed, &parsedAlpha)) {
            return;
        }
        if (rgb != nullptr) {
            *rgb = parsed;
        }
        if (alpha != nullptr) {
            *alpha = parsedAlpha;
        }
    };
    applyColor("background", &palette->background, nullptr);
    applyColor("key_background", &palette->keyBackground, nullptr);
    applyColor("function_key_background", &palette->functionKeyBackground, nullptr);
    applyColor("key_pressed", &palette->keyPressed, nullptr);
    applyColor("key_text", &palette->keyText, nullptr);
    applyColor("text_secondary", &palette->textSecondary, nullptr);
    applyColor("candidate_background", &palette->candidateBackground, nullptr);
    applyColor("candidate_selected_background", &palette->candidateSelectedBackground, nullptr);
    applyColor("candidate_selected_text", &palette->candidateSelectedText, nullptr);
    applyColor("accent", &palette->accent, nullptr);
    applyColor("border", &palette->border, nullptr);
    applyColor("shadow", &palette->shadow, &palette->shadowAlpha);

    auto applyRadius = [&obj](const char* key, int* out) {
        const json::Value* value = obj.Find(key);
        double number = 0.0;
        if (value == nullptr || !value->AsNumber(&number)) {
            return;
        }
        const int radius = static_cast<int>(number + 0.5);
        if (radius >= 0 && radius <= 64) {
            *out = radius;
        }
    };
    applyRadius("corner_radius_key", &palette->cornerRadiusKey);
    applyRadius("corner_radius_candidate", &palette->cornerRadiusCandidate);
}

ThemePalette MakeSlimeWorksLight() {
    ThemePalette p;
    p.background = RGB(0xF5, 0xF6, 0xF3);
    p.keyBackground = RGB(0xFF, 0xFF, 0xFF);
    p.functionKeyBackground = RGB(0xE8, 0xEA, 0xE6);
    p.keyPressed = RGB(0xD9, 0xE8, 0xDC);
    p.keyText = RGB(0x1F, 0x2A, 0x24);
    p.textSecondary = RGB(0x65, 0x70, 0x6A);
    p.candidateBackground = RGB(0xFF, 0xFF, 0xFF);
    p.candidateSelectedBackground = RGB(0x2F, 0x8F, 0x5B);
    p.candidateSelectedText = RGB(0xFF, 0xFF, 0xFF);
    p.accent = RGB(0x2F, 0x8F, 0x5B);
    p.border = RGB(0xDD, 0xE2, 0xDC);
    p.shadow = RGB(0x1F, 0x2A, 0x24);
    p.shadowAlpha = 0x1F;
    p.cornerRadiusKey = 9;
    p.cornerRadiusCandidate = 14;
    return p;
}

ThemePalette MakeSlimeWorksDark() {
    ThemePalette p;
    p.background = RGB(0x17, 0x1A, 0x18);
    p.keyBackground = RGB(0x24, 0x29, 0x25);
    p.functionKeyBackground = RGB(0x30, 0x35, 0x2F);
    p.keyPressed = RGB(0x2F, 0x8F, 0x5B);
    p.keyText = RGB(0xF2, 0xF5, 0xF2);
    p.textSecondary = RGB(0xA4, 0xAE, 0xA7);
    p.candidateBackground = RGB(0x24, 0x29, 0x25);
    p.candidateSelectedBackground = RGB(0x3F, 0xAE, 0x73);
    p.candidateSelectedText = RGB(0x0E, 0x17, 0x11);
    p.accent = RGB(0x3F, 0xAE, 0x73);
    p.border = RGB(0x3A, 0x41, 0x3B);
    p.shadow = RGB(0x00, 0x00, 0x00);
    p.shadowAlpha = 0x59;
    p.cornerRadiusKey = 9;
    p.cornerRadiusCandidate = 14;
    return p;
}

ThemePalette MakeBlackCatPinkLight() {
    ThemePalette p;
    p.background = RGB(0xF2, 0xF2, 0xF4);
    p.keyBackground = RGB(0xFF, 0xFF, 0xFF);
    p.functionKeyBackground = RGB(0xE5, 0xE5, 0xEA);
    p.keyPressed = RGB(0xFF, 0xD1, 0xDF);
    p.keyText = RGB(0x1C, 0x1C, 0x1E);
    p.textSecondary = RGB(0x8E, 0x8E, 0x93);
    p.candidateBackground = RGB(0xFF, 0xFF, 0xFF);
    p.candidateSelectedBackground = RGB(0xFF, 0x4F, 0x81);
    p.candidateSelectedText = RGB(0xFF, 0xFF, 0xFF);
    p.accent = RGB(0xFF, 0x4F, 0x81);
    p.border = RGB(0xD9, 0xD9, 0xDE);
    p.shadow = RGB(0x1C, 0x1C, 0x1E);
    p.shadowAlpha = 0x24;
    p.cornerRadiusKey = 9;
    p.cornerRadiusCandidate = 14;
    return p;
}

ThemePalette MakeBlackCatPinkDark() {
    ThemePalette p;
    p.background = RGB(0x1C, 0x1C, 0x1E);
    p.keyBackground = RGB(0x2C, 0x2C, 0x2E);
    p.functionKeyBackground = RGB(0x3A, 0x3A, 0x3C);
    p.keyPressed = RGB(0x8E, 0x2F, 0x4F);
    p.keyText = RGB(0xFF, 0xFF, 0xFF);
    p.textSecondary = RGB(0xAE, 0xAE, 0xB2);
    p.candidateBackground = RGB(0x2C, 0x2C, 0x2E);
    p.candidateSelectedBackground = RGB(0xFF, 0x4F, 0x81);
    p.candidateSelectedText = RGB(0xFF, 0xFF, 0xFF);
    p.accent = RGB(0xFF, 0x4F, 0x81);
    p.border = RGB(0x48, 0x48, 0x4A);
    p.shadow = RGB(0x00, 0x00, 0x00);
    p.shadowAlpha = 0x59;
    p.cornerRadiusKey = 9;
    p.cornerRadiusCandidate = 14;
    return p;
}

}  // namespace

bool ParseHexColor(const std::string& text, COLORREF* rgb, BYTE* alpha) {
    if (text.size() != 7 && text.size() != 9) {
        return false;
    }
    if (text[0] != '#') {
        return false;
    }
    int digits[8] = {};
    for (size_t i = 1; i < text.size(); ++i) {
        const int v = HexVal(text[i]);
        if (v < 0) {
            return false;
        }
        digits[i - 1] = v;
    }
    const COLORREF color = RGB((digits[0] << 4) | digits[1], (digits[2] << 4) | digits[3], (digits[4] << 4) | digits[5]);
    const BYTE a = text.size() == 9 ? static_cast<BYTE>((digits[6] << 4) | digits[7]) : 0xFF;
    if (rgb != nullptr) {
        *rgb = color;
    }
    if (alpha != nullptr) {
        *alpha = a;
    }
    return true;
}

std::wstring SanitizeSkinId(const std::wstring& raw) {
    if (raw.empty() || raw.size() > 40) {
        return kDefaultSkinId;
    }
    for (const wchar_t ch : raw) {
        const bool allowed = (ch >= L'a' && ch <= L'z') || (ch >= L'0' && ch <= L'9') || ch == L'_';
        if (!allowed) {
            return kDefaultSkinId;
        }
    }
    return raw;
}

Theme BuiltinTheme(const std::wstring& skinId) {
    Theme theme;
    if (SanitizeSkinId(skinId) == L"black_cat_pink") {
        theme.id = L"black_cat_pink";
        theme.name = L"黑猫粉灰";
        theme.light = MakeBlackCatPinkLight();
        theme.dark = MakeBlackCatPinkDark();
    } else {
        theme.id = L"slime_works";
        theme.name = L"SlimeWorks 协调";
        theme.light = MakeSlimeWorksLight();
        theme.dark = MakeSlimeWorksDark();
    }
    return theme;
}

bool ParseThemeJson(const std::string& jsonText, const std::wstring& fallbackId, Theme* out) {
    json::Value root;
    if (!json::Parse(jsonText, &root, nullptr) || !root.IsObject()) {
        return false;
    }
    const json::Value* light = root.Find("light");
    if (light == nullptr || !light->IsObject()) {
        return false;
    }
    Theme theme = BuiltinTheme(fallbackId);
    std::string text;
    if (const json::Value* id = root.Find("id"); id != nullptr && id->AsString(&text) && !text.empty()) {
        const std::wstring wide = Utf8ToWide(text);
        if (!wide.empty()) {
            theme.id = SanitizeSkinId(wide);
        }
    }
    if (const json::Value* name = root.Find("name"); name != nullptr && name->AsString(&text)) {
        const std::wstring wide = Utf8ToWide(text);
        if (!wide.empty()) {
            theme.name = wide;
        }
    }
    ApplyPalette(*light, &theme.light);
    if (const json::Value* dark = root.Find("dark"); dark != nullptr && dark->IsObject()) {
        ApplyPalette(*dark, &theme.dark);
    }
    if (out != nullptr) {
        *out = theme;
    }
    return true;
}

std::wstring FindThemeFile(const std::wstring& skinId) {
    const std::wstring id = SanitizeSkinId(skinId);
    const std::wstring fileName = id + L".json";
    std::vector<std::wstring> candidates;
    const std::wstring roaming = GetRoamingAppDataDir();
    if (!roaming.empty()) {
        // 1) 用户可写主题目录：%APPDATA%\SlimeWorks\ime\themes\<id>.json
        candidates.push_back(JoinPath(JoinPath(JoinPath(roaming, kAppDataRelativeDir), L"themes"), fileName));
    }
    const std::wstring moduleDir = GetModuleDirectory();
    if (!moduleDir.empty()) {
        // 2) 部署目录：<DLL 目录>\themes\<id>.json
        candidates.push_back(JoinPath(JoinPath(moduleDir, L"themes"), fileName));
        // 3) 仓库开发目录：从 DLL 目录向上逐级查找 shared\themes 与 native\shared\themes，
        //    兼容 out\x64 与 build\x64 等不同构建输出深度。
        std::wstring up = moduleDir;
        for (int i = 0; i < 6; ++i) {
            up = JoinPath(up, L"..");
            candidates.push_back(up + L"\\shared\\themes\\" + fileName);
            candidates.push_back(up + L"\\native\\shared\\themes\\" + fileName);
        }
    }
    for (const std::wstring& path : candidates) {
        const DWORD attr = GetFileAttributesW(path.c_str());
        if (attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_DIRECTORY) == 0) {
            return path;
        }
    }
    return std::wstring();
}

Theme LoadTheme(const std::wstring& skinId) {
    const std::wstring id = SanitizeSkinId(skinId);
    const std::wstring path = FindThemeFile(id);
    if (!path.empty()) {
        std::string text;
        if (ReadTextFileUtf8(path, kMaxThemeFileBytes, &text)) {
            Theme theme;
            if (ParseThemeJson(text, id, &theme)) {
                return theme;
            }
        }
    }
    return BuiltinTheme(id);
}

bool IsSystemDarkMode() {
    DWORD value = 1;
    DWORD size = sizeof(value);
    const LONG rc = RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                                 L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &value, &size);
    return rc == ERROR_SUCCESS && value == 0;
}

ThemeSettings LoadThemeSettings() {
    ThemeSettings settings;
    settings.skinId = kDefaultSkinId;
    settings.dark = IsSystemDarkMode();
    const std::wstring roaming = GetRoamingAppDataDir();
    if (roaming.empty()) {
        return settings;
    }
    const std::wstring path = JoinPath(JoinPath(roaming, kAppDataRelativeDir), kImeConfigFileName);
    std::string text;
    if (!ReadTextFileUtf8(path, kMaxConfigFileBytes, &text)) {
        return settings;
    }
    json::Value root;
    if (!json::Parse(text, &root, nullptr) || !root.IsObject()) {
        return settings;
    }
    std::string value;
    if (const json::Value* skin = root.Find("skin_id"); skin != nullptr && skin->AsString(&value)) {
        const std::wstring wide = Utf8ToWide(value);
        if (!wide.empty()) {
            settings.skinId = SanitizeSkinId(wide);
        }
    }
    // 可选扩展字段（不在 ImeSharedConfig 契约内，缺省跟随系统）：
    // "theme_mode": "light" | "dark" | "auto"。
    if (const json::Value* mode = root.Find("theme_mode"); mode != nullptr && mode->AsString(&value)) {
        if (value == "dark") {
            settings.dark = true;
        } else if (value == "light") {
            settings.dark = false;
        }
    }
    return settings;
}

const ThemePalette& ActivePalette(const Theme& theme, bool dark) {
    return dark ? theme.dark : theme.light;
}

}  // namespace slimeworks
