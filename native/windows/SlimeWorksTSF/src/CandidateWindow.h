// SlimeWorks 候选窗（Win32 分层窗口 + GDI+ 自绘）
//
// 设计要点：
// - 窗口样式 WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED：
//   不抢焦点、不进任务栏/Alt+Tab、始终浮在应用之上；
// - 通过 UpdateLayeredWindow 输出 32 位预乘 alpha 位图，实现圆角与半透明阴影；
// - 位置由 ITfContextView::GetTextExt 给出的光标矩形决定，靠右/靠底自动翻转并
//   夹取到所在显示器工作区；WM_DPICHANGED 时按新 DPI 重新布局渲染；
// - 仅在同一线程（TSF 的 STA 线程）创建与操作；鼠标点击/滚轮通过回调通知 TSF 层。
#pragma once

#include <windows.h>

#include <cstddef>
#include <functional>
#include <string>
#include <vector>

#include "Theme.h"

namespace slimeworks {

/// 单个候选的展示数据（由 TSF 层按当前页填充）。
struct CandidateView {
    std::wstring text;
    std::wstring comment;  // 例如“分词”“简拼”，可为空
};

/// 候选窗展示模型。
struct CandidateWindowModel {
    std::wstring preedit;               // 当前拼音串
    std::wstring modeLabel;             // “中” / “英”
    std::wstring hint;                  // 无候选时的提示
    std::vector<CandidateView> items;   // 当前页候选（最多 5 个）
    int page = 1;                       // 当前页（从 1 开始）
    int pageCount = 1;                  // 总页数
    size_t total = 0;                   // 候选总数
};

class CandidateWindow {
public:
    using SelectHandler = std::function<void(int indexInPage)>;
    using PageHandler = std::function<void(int delta)>;

    CandidateWindow();
    ~CandidateWindow();
    CandidateWindow(const CandidateWindow&) = delete;
    CandidateWindow& operator=(const CandidateWindow&) = delete;

    /// 在当前线程创建窗口（惰性；重复调用无副作用）。失败返回 false，调用方应降级为无候选窗。
    bool Create(HINSTANCE instance);
    /// 销毁窗口并释放 GDI+。
    void Destroy();
    bool IsCreated() const { return m_hwnd != nullptr; }

    void SetTheme(const Theme& theme, bool dark);
    void SetHandlers(SelectHandler onSelect, PageHandler onPage);

    /// 显示或刷新候选窗。caretRect 为屏幕坐标（物理像素）。
    void ShowOrUpdate(const CandidateWindowModel& model, const RECT& caretRect, bool caretValid);
    void Hide();
    /// 瞬时提示（中英切换等），约 900ms 后自动隐藏。
    void ShowToast(const std::wstring& title, const std::wstring& subtitle, const RECT& caretRect, bool caretValid);

    bool IsVisible() const { return m_visible; }
    HWND Handle() const { return m_hwnd; }

private:
    struct ItemLayout {
        RECT rect = {};
        int itemIndex = 0;  // 页内下标（0 起）
    };
    struct Layout {
        int width = 0;
        int height = 0;
        int margin = 0;  // 位图四周为阴影预留的空白
        RECT headerRect = {};
        RECT modeRect = {};
        RECT hintRect = {};
        RECT pagerPrevRect = {};
        RECT pagerNextRect = {};
        RECT pagerTextRect = {};
        bool hasPager = false;
        bool hasRow = false;
        std::vector<ItemLayout> items;
    };

    static LRESULT CALLBACK StaticWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam);
    LRESULT WndProc(UINT msg, WPARAM wParam, LPARAM lParam);

    bool RenderAndPresent(const CandidateWindowModel& model, const RECT& caretRect, bool caretValid);
    RECT ComputeWindowRect(int width, int height, int margin, const RECT& caretRect, bool caretValid) const;
    int HitTestItem(POINT clientPoint) const;
    int HitTestPager(POINT clientPoint) const;
    void UpdateHoverFromPoint(POINT clientPoint);
    void PresentCached();

    HWND m_hwnd = nullptr;
    HINSTANCE m_instance = nullptr;
    UINT m_dpi = 96;
    bool m_visible = false;
    bool m_gdiplusReady = false;
    ULONG_PTR m_gdiplusToken = 0;
    bool m_toastActive = false;
    bool m_trackingMouse = false;

    ThemePalette m_palette;
    SelectHandler m_onSelect;
    PageHandler m_onPage;

    CandidateWindowModel m_model;
    RECT m_caretRect = {};
    bool m_caretValid = false;
    Layout m_layout;
    int m_hoverItem = -1;
    int m_hoverPager = 0;
};

}  // namespace slimeworks
