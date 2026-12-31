// 主题与皮肤配置（读取 native/shared/themes/*.json，三端共享同一套 Token 命名）
#pragma once

#include <windows.h>

#include <string>

namespace slimeworks {

/// 皮肤色板与圆角 Token；字段名与 native/shared/themes/*.json 一一对应。
struct ThemePalette {
    COLORREF background = RGB(245, 246, 243);
    COLORREF keyBackground = RGB(255, 255, 255);
    COLORREF functionKeyBackground = RGB(232, 234, 230);
    COLORREF keyPressed = RGB(217, 232, 220);
    COLORREF keyText = RGB(31, 42, 36);
    COLORREF textSecondary = RGB(101, 112, 106);
    COLORREF candidateBackground = RGB(255, 255, 255);
    COLORREF candidateSelectedBackground = RGB(47, 143, 91);
    COLORREF candidateSelectedText = RGB(255, 255, 255);
    COLORREF accent = RGB(47, 143, 91);
    COLORREF border = RGB(221, 226, 220);
    COLORREF shadow = RGB(31, 42, 36);
    BYTE shadowAlpha = 0x1F;
    int cornerRadiusKey = 9;
    int cornerRadiusCandidate = 14;
};

struct Theme {
    std::wstring id;
    std::wstring name;
    ThemePalette light;
    ThemePalette dark;
};

/// 主应用共享配置中与原生壳展示相关的部分。
struct ThemeSettings {
    std::wstring skinId;
    bool dark = false;
};

/// 解析 #RRGGBB 或 #RRGGBBAA（8 位时后两位为 Alpha）；失败返回 false。
bool ParseHexColor(const std::string& text, COLORREF* rgb, BYTE* alpha);

/// 内置兜底主题（与仓库 native/shared/themes/*.json 的初始内容一致）。
Theme BuiltinTheme(const std::wstring& skinId);

/// 从 JSON 文本解析主题（以 fallbackId 的内置主题为底，缺失字段沿用内置值）；
/// 缺少 light 对象或解析失败返回 false，不修改 out。
bool ParseThemeJson(const std::string& jsonText, const std::wstring& fallbackId, Theme* out);

/// 按皮肤 ID 搜索用户主题目录、DLL 部署目录与仓库开发目录；找不到或损坏时回退内置主题。
Theme LoadTheme(const std::wstring& skinId);

/// 读取 %APPDATA%\SlimeWorks\ime\ime_config.json 的 skin_id 与可选 theme_mode，
/// 未指定明暗时跟随系统（AppsUseLightTheme）。文件缺失/损坏返回默认值。
ThemeSettings LoadThemeSettings();

/// 取当前生效色板。
const ThemePalette& ActivePalette(const Theme& theme, bool dark);

/// 规范化皮肤 ID：仅允许 [a-z0-9_]，长度 1..40；非法输入回退 slime_works（防路径穿越）。
std::wstring SanitizeSkinId(const std::wstring& raw);

/// 系统当前是否为深色应用模式。
bool IsSystemDarkMode();

/// 查找主题 JSON 的实际路径；未找到返回空串（诊断/测试用）。
std::wstring FindThemeFile(const std::wstring& skinId);

}  // namespace slimeworks
