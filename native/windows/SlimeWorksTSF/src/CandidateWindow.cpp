// SlimeWorks 候选窗实现（Win32 分层窗口 + GDI+ 自绘）
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "CandidateWindow.h"

#include <objidl.h>
#include <windowsx.h>
#include <gdiplus.h>

#include <algorithm>
#include <cmath>
#include <utility>

#include "Log.h"

namespace slimeworks {
namespace {

constexpr wchar_t kWindowClassName[] = L"SlimeWorksCandidateWindowClass";
constexpr UINT_PTR kToastTimerId = 1;
constexpr UINT kToastDurationMs = 900;
constexpr int kMinDpi = 72;
constexpr int kMaxDpi = 480;

using GetDpiForWindowFn = UINT(WINAPI*)(HWND);

UINT QueryWindowDpi(HWND hwnd) {
    static const GetDpiForWindowFn fn = []() -> GetDpiForWindowFn {
        HMODULE user32 = GetModuleHandleW(L"user32.dll");
        if (user32 == nullptr) {
            return nullptr;
        }
        return reinterpret_cast<GetDpiForWindowFn>(GetProcAddress(user32, "GetDpiForWindow"));
    }();
    if (fn != nullptr && hwnd != nullptr) {
        const UINT dpi = fn(hwnd);
        if (dpi >= static_cast<UINT>(kMinDpi) && dpi <= static_cast<UINT>(kMaxDpi)) {
            return dpi;
        }
    }
    return 96;
}

Gdiplus::Color MakeColor(COLORREF color, BYTE alpha = 255) {
    return Gdiplus::Color(alpha, GetRValue(color), GetGValue(color), GetBValue(color));
}

/// UI 字体族：优先微软雅黑 UI，其次微软雅黑 / Segoe UI，最后系统无衬线字体。
/// 返回的指针为进程级单例，刻意不释放（避免在 GDI+ 关闭后触发析构）。
const Gdiplus::FontFamily* UiFontFamily() {
    static const Gdiplus::FontFamily* const family = []() -> const Gdiplus::FontFamily* {
        const wchar_t* const names[] = {L"Microsoft YaHei UI", L"Microsoft YaHei", L"Segoe UI"};
        for (const wchar_t* name : names) {
            Gdiplus::FontFamily* candidate = new Gdiplus::FontFamily(name);
            if (candidate->GetLastStatus() == Gdiplus::Ok && candidate->IsAvailable()) {
                return candidate;
            }
            delete candidate;
        }
        return Gdiplus::FontFamily::GenericSansSerif()->Clone();
    }();
    return family;
}

void AddRoundRect(Gdiplus::GraphicsPath& path, float x, float y, float width, float height, float radius) {
    if (width <= 0.0f || height <= 0.0f) {
        return;
    }
    float d = radius * 2.0f;
    if (d > width) {
        d = width;
    }
    if (d > height) {
        d = height;
    }
    if (d < 1.0f) {
        path.AddRectangle(Gdiplus::RectF(x, y, width, height));
        return;
    }
    path.AddArc(x, y, d, d, 180.0f, 90.0f);
    path.AddArc(x + width - d, y, d, d, 270.0f, 90.0f);
    path.AddArc(x + width - d, y + height - d, d, d, 0.0f, 90.0f);
    path.AddArc(x, y + height - d, d, d, 90.0f, 90.0f);
    path.CloseFigure();
}

void DrawTextBlock(Gdiplus::Graphics& g, const std::wstring& text, const Gdiplus::Font& font, const Gdiplus::Color& color,
                   const Gdiplus::RectF& rect, Gdiplus::StringAlignment align) {
    if (text.empty() || rect.Width <= 0.0f || rect.Height <= 0.0f) {
        return;
    }
    Gdiplus::SolidBrush brush(color);
    Gdiplus::StringFormat fmt;
    fmt.SetAlignment(align);
    fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
    fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    fmt.SetHotkeyPrefix(Gdiplus::HotkeyPrefixNone);
    g.DrawString(text.c_str(), static_cast<INT>(text.size()), &font, rect, &fmt, &brush);
}

bool SameModel(const CandidateWindowModel& a, const CandidateWindowModel& b) {
    if (a.preedit != b.preedit || a.modeLabel != b.modeLabel || a.hint != b.hint || a.page != b.page ||
        a.pageCount != b.pageCount || a.total != b.total || a.items.size() != b.items.size()) {
        return false;
    }
    for (size_t i = 0; i < a.items.size(); ++i) {
        if (a.items[i].text != b.items[i].text || a.items[i].comment != b.items[i].comment) {
            return false;
        }
    }
    return true;
}

std::wstring PageLabel(int page, int pageCount) {
    return std::to_wstring(page) + L"/" + std::to_wstring(pageCount);
}

}  // namespace

CandidateWindow::CandidateWindow() {
    m_palette = BuiltinTheme(kDefaultSkinId).light;
}

CandidateWindow::~CandidateWindow() {
    Destroy();
}

bool CandidateWindow::Create(HINSTANCE instance) {
    if (m_hwnd != nullptr) {
        return true;
    }
    m_instance = instance;
    if (!m_gdiplusReady) {
        Gdiplus::GdiplusStartupInput input;
        if (Gdiplus::GdiplusStartup(&m_gdiplusToken, &input, nullptr) == Gdiplus::Ok) {
            m_gdiplusReady = true;
        }
    }
    if (!m_gdiplusReady) {
        return false;
    }
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = &CandidateWindow::StaticWndProc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kWindowClassName;
    if (RegisterClassExW(&wc) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        SW_LOG_ERROR(L"候选窗窗口类注册失败 err=%lu", static_cast<unsigned long>(GetLastError()));
        return false;
    }
    const DWORD exStyle = WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED;
    m_hwnd = CreateWindowExW(exStyle, kWindowClassName, L"SlimeWorks 候选窗", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr,
                             instance, this);
    if (m_hwnd == nullptr) {
        SW_LOG_ERROR(L"候选窗创建失败 err=%lu", static_cast<unsigned long>(GetLastError()));
        return false;
    }
    m_dpi = QueryWindowDpi(m_hwnd);
    return true;
}

void CandidateWindow::Destroy() {
    if (m_hwnd != nullptr) {
        KillTimer(m_hwnd, kToastTimerId);
        DestroyWindow(m_hwnd);
        m_hwnd = nullptr;
    }
    m_visible = false;
    m_toastActive = false;
    m_trackingMouse = false;
    if (m_gdiplusReady) {
        Gdiplus::GdiplusShutdown(m_gdiplusToken);
        m_gdiplusToken = 0;
        m_gdiplusReady = false;
    }
}

void CandidateWindow::SetTheme(const Theme& theme, bool dark) {
    m_palette = ActivePalette(theme, dark);
    if (m_visible) {
        PresentCached();
    }
}

void CandidateWindow::SetHandlers(SelectHandler onSelect, PageHandler onPage) {
    m_onSelect = std::move(onSelect);
    m_onPage = std::move(onPage);
}

void CandidateWindow::ShowOrUpdate(const CandidateWindowModel& model, const RECT& caretRect, bool caretValid) {
    if (m_hwnd == nullptr || !m_gdiplusReady) {
        return;
    }
    if (m_toastActive) {
        KillTimer(m_hwnd, kToastTimerId);
        m_toastActive = false;
    }
    if (!SameModel(model, m_model)) {
        m_hoverItem = -1;
        m_hoverPager = 0;
    }
    m_model = model;
    m_caretRect = caretRect;
    m_caretValid = caretValid;
    if (!RenderAndPresent(m_model, m_caretRect, m_caretValid)) {
        Hide();
    }
}

void CandidateWindow::Hide() {
    if (m_hwnd != nullptr) {
        KillTimer(m_hwnd, kToastTimerId);
        if (IsWindowVisible(m_hwnd)) {
            ShowWindow(m_hwnd, SW_HIDE);
        }
    }
    m_visible = false;
    m_toastActive = false;
    m_hoverItem = -1;
    m_hoverPager = 0;
    m_model = CandidateWindowModel();
}

void CandidateWindow::ShowToast(const std::wstring& title, const std::wstring& subtitle, const RECT& caretRect,
                                bool caretValid) {
    if (m_hwnd == nullptr || !m_gdiplusReady) {
        return;
    }
    KillTimer(m_hwnd, kToastTimerId);
    CandidateWindowModel toast;
    toast.preedit = title;
    toast.hint = subtitle;
    toast.page = 1;
    toast.pageCount = 1;
    m_model = toast;
    m_caretRect = caretRect;
    m_caretValid = caretValid;
    m_hoverItem = -1;
    m_hoverPager = 0;
    if (RenderAndPresent(m_model, m_caretRect, m_caretValid)) {
        m_toastActive = true;
        SetTimer(m_hwnd, kToastTimerId, kToastDurationMs, nullptr);
    }
}

void CandidateWindow::PresentCached() {
    if (m_hwnd == nullptr || !m_gdiplusReady) {
        return;
    }
    if (!RenderAndPresent(m_model, m_caretRect, m_caretValid)) {
        Hide();
    }
}

void CandidateWindow::UpdateHoverFromPoint(POINT clientPoint) {
    if (m_toastActive || m_hwnd == nullptr) {
        return;
    }
    const int newItem = HitTestItem(clientPoint);
    const int newPager = (newItem < 0) ? HitTestPager(clientPoint) : 0;
    if (newItem == m_hoverItem && newPager == m_hoverPager) {
        return;
    }
    m_hoverItem = newItem;
    m_hoverPager = newPager;
    PresentCached();
}

int CandidateWindow::HitTestItem(POINT clientPoint) const {
    for (const ItemLayout& item : m_layout.items) {
        if (PtInRect(&item.rect, clientPoint)) {
            return item.itemIndex;
        }
    }
    return -1;
}

int CandidateWindow::HitTestPager(POINT clientPoint) const {
    if (!m_layout.hasPager) {
        return 0;
    }
    if (m_model.page > 1 && PtInRect(&m_layout.pagerPrevRect, clientPoint)) {
        return -1;
    }
    if (m_model.page < m_model.pageCount && PtInRect(&m_layout.pagerNextRect, clientPoint)) {
        return 1;
    }
    return 0;
}

RECT CandidateWindow::ComputeWindowRect(int width, int height, int margin, const RECT& caretRect,
                                        bool caretValid) const {
    const bool haveCaret = caretValid && caretRect.right >= caretRect.left && caretRect.bottom >= caretRect.top;
    RECT anchor = caretRect;
    POINT cursor = {0, 0};
    if (!haveCaret) {
        GetCursorPos(&cursor);
        anchor = {cursor.x, cursor.y, cursor.x + 1, cursor.y + 1};
    }
    if (anchor.right <= anchor.left) {
        anchor.right = anchor.left + 1;
    }
    if (anchor.bottom <= anchor.top) {
        anchor.bottom = anchor.top + 1;
    }
    RECT work = {0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    const HMONITOR monitor = MonitorFromRect(&anchor, MONITOR_DEFAULTTONEAREST);
    if (monitor != nullptr && GetMonitorInfoW(monitor, &mi)) {
        work = mi.rcWork;
    }
    const int cardW = width - margin * 2;
    const int cardH = height - margin * 2;
    const int edge = 4;  // 与工作区边缘的最小间距
    // 先按“相对卡片的锚点”定位卡片，再换算回含阴影边距的窗口左上角。
    int cardX = haveCaret ? static_cast<int>(anchor.left) : cursor.x + 8;
    int cardY = haveCaret ? static_cast<int>(anchor.bottom) + 2 : cursor.y + 18;
    if (cardX + cardW > work.right - edge) {
        cardX = static_cast<int>(work.right) - edge - cardW;
    }
    if (cardX < work.left + edge) {
        cardX = static_cast<int>(work.left) + edge;
    }
    if (cardY + cardH > work.bottom - edge) {
        // 下方放不下：翻到光标上方。
        cardY = (haveCaret ? static_cast<int>(anchor.top) : cursor.y) - edge - cardH;
        if (cardY < work.top + edge) {
            cardY = static_cast<int>(work.top) + edge;
        }
    }
    RECT out = {cardX - margin, cardY - margin, cardX - margin + width, cardY - margin + height};
    return out;
}

bool CandidateWindow::RenderAndPresent(const CandidateWindowModel& model, const RECT& caretRect, bool caretValid) {
    if (m_hwnd == nullptr || !m_gdiplusReady) {
        return false;
    }
    const float s = std::max(0.75f, static_cast<float>(m_dpi) / 96.0f);
    const ThemePalette& pal = m_palette;

    // —— 1) 允许的最大宽度：按光标附近显示器工作区计算，避免溢出屏幕 ——
    RECT ref = {0, 0, 1, 1};
    if (caretValid) {
        ref = caretRect;
        if (ref.right <= ref.left) {
            ref.right = ref.left + 1;
        }
        if (ref.bottom <= ref.top) {
            ref.bottom = ref.top + 1;
        }
    } else {
        POINT cur = {0, 0};
        GetCursorPos(&cur);
        ref = {cur.x, cur.y, cur.x + 1, cur.y + 1};
    }
    int maxWidth = static_cast<int>(680.0f * s);
    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    const HMONITOR monitor = MonitorFromRect(&ref, MONITOR_DEFAULTTONEAREST);
    if (monitor != nullptr && GetMonitorInfoW(monitor, &mi)) {
        const int workW = mi.rcWork.right - mi.rcWork.left;
        maxWidth = std::max(static_cast<int>(220.0f * s), std::min(maxWidth, workW - 24));
    }

    // —— 2) 字体与文本度量 ——
    const Gdiplus::FontFamily* family = UiFontFamily();
    const Gdiplus::Font headerFont(family, 13.0f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    const Gdiplus::Font itemFont(family, 14.0f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    const Gdiplus::Font selectedFont(family, 14.5f * s, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    const Gdiplus::Font smallFont(family, 10.5f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    const Gdiplus::Font hintFont(family, 12.0f * s, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    if (headerFont.GetLastStatus() != Gdiplus::Ok || itemFont.GetLastStatus() != Gdiplus::Ok ||
        selectedFont.GetLastStatus() != Gdiplus::Ok || smallFont.GetLastStatus() != Gdiplus::Ok) {
        return false;
    }

    Gdiplus::Bitmap probeBitmap(1, 1, PixelFormat32bppPARGB);
    Gdiplus::Graphics probe(&probeBitmap);
    probe.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    Gdiplus::StringFormat measureFmt;
    measureFmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap | Gdiplus::StringFormatFlagsMeasureTrailingSpaces);
    measureFmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    auto measure = [&probe, &measureFmt](const std::wstring& text, const Gdiplus::Font& font) -> float {
        if (text.empty()) {
            return 0.0f;
        }
        Gdiplus::RectF bounds(0.0f, 0.0f, 0.0f, 0.0f);
        probe.MeasureString(text.c_str(), static_cast<INT>(text.size()), &font, Gdiplus::PointF(0.0f, 0.0f), &measureFmt,
                            &bounds);
        return bounds.Width;
    };

    // —— 3) 布局（先以内容坐标计算，最后统一加上阴影边距） ——
    const int margin = static_cast<int>(std::ceil(4.0f * s));
    const float padX = 12.0f * s;
    const float padY = 8.0f * s;
    const float headerH = 22.0f * s;
    const float rowGap = 6.0f * s;
    const float rowH = 30.0f * s;
    const float itemPadX = 9.0f * s;
    const float itemGap = 4.0f * s;
    const float indexGap = 5.0f * s;
    const float commentGap = 5.0f * s;

    const float headerTextW = measure(model.preedit, headerFont);
    const float modeTextW = measure(model.modeLabel, smallFont);
    const float modePillW = modeTextW > 0.0f ? modeTextW + 12.0f * s : 0.0f;
    const float headerW = headerTextW + (modePillW > 0.0f ? 8.0f * s + modePillW : 0.0f);

    struct Cell {
        float width = 0.0f;
        float indexW = 0.0f;
        float commentW = 0.0f;
    };
    std::vector<Cell> cells;
    cells.reserve(model.items.size());
    float cellsTotalW = 0.0f;
    for (size_t i = 0; i < model.items.size(); ++i) {
        const CandidateView& view = model.items[i];
        const std::wstring number = std::to_wstring(i + 1);
        Cell cell;
        cell.indexW = measure(number, smallFont);
        const float textW = measure(view.text, i == 0 ? selectedFont : itemFont);
        cell.commentW = view.comment.empty() ? 0.0f : measure(view.comment, smallFont);
        cell.width = itemPadX + cell.indexW + indexGap + textW +
                     (cell.commentW > 0.0f ? commentGap + cell.commentW : 0.0f) + itemPadX;
        cells.push_back(cell);
        cellsTotalW += cell.width + (i > 0 ? itemGap : 0.0f);
    }
    const bool wantPager = model.pageCount > 1 && !model.items.empty();
    const float prevW = std::max(15.0f * s, measure(L"‹", smallFont) + 9.0f * s);
    const float nextW = std::max(15.0f * s, measure(L"›", smallFont) + 9.0f * s);
    const std::wstring pagerLabel = PageLabel(model.page, model.pageCount);
    const float pagerTextW = measure(pagerLabel, smallFont) + 8.0f * s;
    const float pagerW = prevW + pagerTextW + nextW;
    const float hintW = model.items.empty() ? measure(model.hint, hintFont) : 0.0f;

    const float rowContentW = !model.items.empty() ? cellsTotalW + (wantPager ? 10.0f * s + pagerW : 0.0f) : hintW;
    float contentW = std::max(headerW, rowContentW);
    const float minContentW = 150.0f * s;
    const float maxContentW = static_cast<float>(maxWidth) - 2.0f * padX - 2.0f * static_cast<float>(margin);
    if (contentW < minContentW) {
        contentW = minContentW;
    }
    if (contentW > maxContentW) {
        contentW = maxContentW;
    }
    if (contentW <= 0.0f) {
        return false;
    }
    const bool hasRow = !model.items.empty() || !model.hint.empty();
    const float contentH = padY + headerH + (hasRow ? rowGap + rowH : 0.0f) + padY;
    const int width = static_cast<int>(std::ceil(contentW + 2.0f * padX)) + margin * 2;
    const int height = static_cast<int>(std::ceil(contentH)) + margin * 2;

    Layout layout;
    layout.width = width;
    layout.height = height;
    layout.margin = margin;
    layout.hasRow = hasRow;
    const long ox = margin + static_cast<long>(std::lround(padX));
    const long oy = margin + static_cast<long>(std::lround(padY));
    const long contentRight = margin + static_cast<long>(std::lround(padX + contentW));
    const long headerTop = oy;
    const long headerBottom = oy + static_cast<long>(std::lround(headerH));

    long headerRight = contentRight;
    if (modePillW > 0.0f) {
        const long pillW = static_cast<long>(std::lround(modePillW));
        const long pillH = static_cast<long>(std::lround(17.0f * s));
        layout.modeRect = {contentRight - pillW, headerTop + (headerBottom - headerTop - pillH) / 2, contentRight,
                           headerTop + (headerBottom - headerTop - pillH) / 2 + pillH};
        headerRight = layout.modeRect.left - static_cast<long>(std::lround(6.0f * s));
    }
    layout.headerRect = {ox, headerTop, std::max(ox, headerRight), headerBottom};

    if (hasRow) {
        const long rowTop = headerBottom + static_cast<long>(std::lround(rowGap));
        const long rowBottom = rowTop + static_cast<long>(std::lround(rowH));
        if (model.items.empty()) {
            layout.hintRect = {ox, rowTop, contentRight, rowBottom};
        } else {
            // 有分页时在行尾预留翻页区；若剩余宽度连首候选都放不下则不显示翻页区。
            const long pagerReserve = static_cast<long>(std::lround(pagerW + 10.0f * s));
            const long firstCellW = static_cast<long>(std::lround(cells[0].width));
            const bool hasPager = wantPager && (contentRight - ox) >= firstCellW + pagerReserve + 8;
            layout.hasPager = hasPager;
            long candidateRight = contentRight;
            if (hasPager) {
                candidateRight = contentRight - pagerReserve;
                long px = contentRight;
                const long wNext = static_cast<long>(std::lround(nextW));
                const long wText = static_cast<long>(std::lround(pagerTextW));
                const long wPrev = static_cast<long>(std::lround(prevW));
                layout.pagerNextRect = {px - wNext, rowTop, px, rowBottom};
                px -= wNext;
                layout.pagerTextRect = {px - wText, rowTop, px, rowBottom};
                px -= wText + static_cast<long>(std::lround(4.0f * s));
                layout.pagerPrevRect = {px - wPrev, rowTop, px, rowBottom};
            }
            long x = ox;
            for (size_t i = 0; i < model.items.size(); ++i) {
                if (x >= candidateRight) {
                    break;
                }
                long cellW = static_cast<long>(std::lround(cells[i].width));
                if (x + cellW > candidateRight) {
                    cellW = candidateRight - x;
                }
                if (cellW < static_cast<long>(std::lround(18.0f * s))) {
                    break;
                }
                ItemLayout item;
                item.rect = {x, rowTop, x + cellW, rowBottom};
                item.itemIndex = static_cast<int>(i);
                layout.items.push_back(item);
                x += cellW + static_cast<long>(std::lround(itemGap));
            }
        }
    }
    m_layout = layout;

    // —— 4) DIB 位图 + GDI+ 绘制（32bpp 预乘 alpha，直接作为 UpdateLayeredWindow 的源） ——
    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = width;
    bmi.bmiHeader.biHeight = -height;  // top-down
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;
    HDC screenDc = GetDC(nullptr);
    void* bits = nullptr;
    HBITMAP dib = CreateDIBSection(screenDc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    ReleaseDC(nullptr, screenDc);
    if (dib == nullptr || bits == nullptr) {
        if (dib != nullptr) {
            DeleteObject(dib);
        }
        return false;
    }
    HDC memDc = CreateCompatibleDC(nullptr);
    HGDIOBJ oldBitmap = (memDc != nullptr) ? SelectObject(memDc, dib) : nullptr;
    if (memDc == nullptr) {
        DeleteObject(dib);
        return false;
    }

    {
        Gdiplus::Bitmap surface(width, height, width * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(bits));
        Gdiplus::Graphics g(&surface);
        if (g.GetLastStatus() != Gdiplus::Ok) {
            SelectObject(memDc, oldBitmap);
            DeleteDC(memDc);
            DeleteObject(dib);
            return false;
        }
        g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
        g.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHalf);
        g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
        g.Clear(Gdiplus::Color(0, 0, 0, 0));

        const float ms = static_cast<float>(margin);
        const float cardX = ms;
        const float cardY = ms;
        const float cardW = static_cast<float>(width) - 2.0f * ms;
        const float cardH = static_cast<float>(height) - 2.0f * ms;
        const float radius = std::min(static_cast<float>(pal.cornerRadiusCandidate) * s, std::min(cardW, cardH) * 0.5f);

        // 柔和阴影：两层不同偏移/透明度的圆角矩形。
        {
            Gdiplus::GraphicsPath farPath;
            AddRoundRect(farPath, cardX + 0.5f * s, cardY + 2.5f * s, cardW - 1.0f * s, cardH - 0.5f * s, radius);
            Gdiplus::SolidBrush farBrush(MakeColor(pal.shadow, static_cast<BYTE>(std::max(8, pal.shadowAlpha / 3))));
            g.FillPath(&farBrush, &farPath);
            Gdiplus::GraphicsPath nearPath;
            AddRoundRect(nearPath, cardX + 0.25f * s, cardY + 1.25f * s, cardW - 0.5f * s, cardH - 0.5f * s, radius);
            Gdiplus::SolidBrush nearBrush(MakeColor(pal.shadow, static_cast<BYTE>(std::max(10, pal.shadowAlpha / 2))));
            g.FillPath(&nearBrush, &nearPath);
        }

        // 卡片底与描边。
        Gdiplus::GraphicsPath cardPath;
        AddRoundRect(cardPath, cardX, cardY, cardW, cardH, radius);
        Gdiplus::SolidBrush cardBrush(MakeColor(pal.candidateBackground));
        g.FillPath(&cardBrush, &cardPath);
        Gdiplus::Pen borderPen(MakeColor(pal.border), std::max(1.0f, s * 0.9f));
        g.DrawPath(&borderPen, &cardPath);

        auto rectF = [](const RECT& r) {
            return Gdiplus::RectF(static_cast<float>(r.left), static_cast<float>(r.top),
                                  static_cast<float>(r.right - r.left), static_cast<float>(r.bottom - r.top));
        };

        // 预编辑拼音串。
        DrawTextBlock(g, model.preedit, headerFont, MakeColor(pal.accent), rectF(layout.headerRect),
                      Gdiplus::StringAlignmentNear);

        // 中/英模式胶囊。
        if (!model.modeLabel.empty() && layout.modeRect.right > layout.modeRect.left) {
            const float pillW = static_cast<float>(layout.modeRect.right - layout.modeRect.left);
            const float pillH = static_cast<float>(layout.modeRect.bottom - layout.modeRect.top);
            Gdiplus::GraphicsPath pill;
            AddRoundRect(pill, static_cast<float>(layout.modeRect.left), static_cast<float>(layout.modeRect.top), pillW,
                         pillH, pillH * 0.5f);
            const bool chinese = model.modeLabel == L"中";
            Gdiplus::SolidBrush pillBrush(
                MakeColor(chinese ? pal.candidateSelectedBackground : pal.functionKeyBackground));
            g.FillPath(&pillBrush, &pill);
            DrawTextBlock(g, model.modeLabel, smallFont,
                          MakeColor(chinese ? pal.candidateSelectedText : pal.textSecondary), rectF(layout.modeRect),
                          Gdiplus::StringAlignmentCenter);
        }

        // 当前页候选（首候选强调色高亮；鼠标悬停用按压色）。
        for (const ItemLayout& item : layout.items) {
            if (item.itemIndex < 0 || static_cast<size_t>(item.itemIndex) >= model.items.size()) {
                continue;
            }
            const CandidateView& view = model.items[static_cast<size_t>(item.itemIndex)];
            const bool selected = item.itemIndex == 0;
            const bool hovered = item.itemIndex == m_hoverItem;
            const Gdiplus::RectF cell = rectF(item.rect);
            if (selected || hovered) {
                Gdiplus::GraphicsPath cellPath;
                const float cellRadius =
                    std::min(static_cast<float>(pal.cornerRadiusKey) * s * 0.85f, cell.Height * 0.5f);
                AddRoundRect(cellPath, cell.X, cell.Y, cell.Width, cell.Height, cellRadius);
                Gdiplus::SolidBrush cellBrush(MakeColor(selected ? pal.candidateSelectedBackground : pal.keyPressed));
                g.FillPath(&cellBrush, &cellPath);
            }
            const Gdiplus::Color mainColor = MakeColor(selected ? pal.candidateSelectedText : pal.keyText);
            const Gdiplus::Color subColor =
                selected ? MakeColor(pal.candidateSelectedText, 210) : MakeColor(pal.textSecondary);
            const Gdiplus::Font& textFont = selected ? selectedFont : itemFont;

            float x = cell.X + itemPadX;
            const std::wstring number = std::to_wstring(item.itemIndex + 1);
            const float indexW = measure(number, smallFont);
            DrawTextBlock(g, number, smallFont, subColor, Gdiplus::RectF(x, cell.Y, indexW + 1.0f, cell.Height),
                          Gdiplus::StringAlignmentNear);
            x += indexW + indexGap;

            const float commentW = view.comment.empty() ? 0.0f : measure(view.comment, smallFont);
            float textW = cell.X + cell.Width - itemPadX - x - (commentW > 0.0f ? commentGap + commentW : 0.0f);
            if (textW < 6.0f * s) {
                textW = std::max(0.0f, cell.X + cell.Width - itemPadX - x);
            }
            DrawTextBlock(g, view.text, textFont, mainColor, Gdiplus::RectF(x, cell.Y, textW, cell.Height),
                          Gdiplus::StringAlignmentNear);
            if (commentW > 0.0f) {
                DrawTextBlock(g, view.comment, smallFont, subColor,
                              Gdiplus::RectF(x + textW + commentGap, cell.Y, commentW + 2.0f * s, cell.Height),
                              Gdiplus::StringAlignmentNear);
            }
        }

        // 无候选提示。
        if (model.items.empty() && !model.hint.empty()) {
            DrawTextBlock(g, model.hint, hintFont, MakeColor(pal.textSecondary), rectF(layout.hintRect),
                          Gdiplus::StringAlignmentNear);
        }

        // 翻页控件。
        if (layout.hasPager) {
            const bool canPrev = model.page > 1;
            const bool canNext = model.page < model.pageCount;
            DrawTextBlock(g, L"‹", smallFont, MakeColor(pal.textSecondary, canPrev ? 255 : 70),
                          rectF(layout.pagerPrevRect), Gdiplus::StringAlignmentCenter);
            DrawTextBlock(g, L"›", smallFont, MakeColor(pal.textSecondary, canNext ? 255 : 70),
                          rectF(layout.pagerNextRect), Gdiplus::StringAlignmentCenter);
            DrawTextBlock(g, pagerLabel, smallFont, MakeColor(pal.textSecondary), rectF(layout.pagerTextRect),
                          Gdiplus::StringAlignmentCenter);
        }

        g.Flush(Gdiplus::FlushIntentionSync);
    }

    // —— 5) 提交到分层窗口 ——
    const RECT windowRect = ComputeWindowRect(width, height, margin, caretRect, caretValid);
    POINT dst = {windowRect.left, windowRect.top};
    POINT src = {0, 0};
    SIZE size = {width, height};
    BLENDFUNCTION blend = {};
    blend.BlendOp = AC_SRC_OVER;
    blend.BlendFlags = 0;
    blend.SourceConstantAlpha = 255;
    blend.AlphaFormat = AC_SRC_ALPHA;
    const BOOL updated = UpdateLayeredWindow(m_hwnd, nullptr, &dst, &size, memDc, &src, 0, &blend, ULW_ALPHA);

    SelectObject(memDc, oldBitmap);
    DeleteDC(memDc);
    DeleteObject(dib);

    if (!updated) {
        return false;
    }
    if (!IsWindowVisible(m_hwnd)) {
        ShowWindow(m_hwnd, SW_SHOWNOACTIVATE);
    }
    m_visible = true;
    return true;
}

LRESULT CALLBACK CandidateWindow::StaticWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const CREATESTRUCTW* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        if (cs != nullptr) {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        }
        return TRUE;
    }
    CandidateWindow* self = reinterpret_cast<CandidateWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self != nullptr && self->m_hwnd == hwnd) {
        return self->WndProc(msg, wParam, lParam);
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT CandidateWindow::WndProc(UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;
        case WM_PAINT: {
            // 分层窗口内容全部经由 UpdateLayeredWindow 提交，这里只需验证区域避免重绘循环。
            PAINTSTRUCT ps;
            BeginPaint(m_hwnd, &ps);
            EndPaint(m_hwnd, &ps);
            return 0;
        }
        case WM_ERASEBKGND:
            return 1;
        case WM_DPICHANGED: {
            const UINT newDpi = HIWORD(wParam);
            if (newDpi >= static_cast<UINT>(kMinDpi) && newDpi <= static_cast<UINT>(kMaxDpi)) {
                m_dpi = newDpi;
            }
            if (m_visible) {
                PresentCached();
            }
            return 0;
        }
        case WM_TIMER:
            if (wParam == kToastTimerId) {
                KillTimer(m_hwnd, kToastTimerId);
                m_toastActive = false;
                Hide();
            }
            return 0;
        case WM_MOUSEMOVE: {
            if (!m_trackingMouse) {
                TRACKMOUSEEVENT tme = {};
                tme.cbSize = sizeof(tme);
                tme.dwFlags = TME_LEAVE;
                tme.hwndTrack = m_hwnd;
                if (TrackMouseEvent(&tme)) {
                    m_trackingMouse = true;
                }
            }
            POINT pt = {GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
            UpdateHoverFromPoint(pt);
            return 0;
        }
        case WM_MOUSELEAVE:
            m_trackingMouse = false;
            if (m_hoverItem != -1 || m_hoverPager != 0) {
                m_hoverItem = -1;
                m_hoverPager = 0;
                if (!m_toastActive) {
                    PresentCached();
                }
            }
            return 0;
        case WM_LBUTTONDOWN: {
            POINT pt = {GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
            if (!m_toastActive) {
                const int item = HitTestItem(pt);
                if (item >= 0) {
                    SelectHandler handler = m_onSelect;  // 拷贝后再调用，防止回调内改写 std::function
                    if (handler) {
                        handler(item);
                    }
                } else {
                    const int pager = HitTestPager(pt);
                    if (pager != 0) {
                        PageHandler handler = m_onPage;
                        if (handler) {
                            handler(pager);
                        }
                    }
                }
            }
            return 0;
        }
        case WM_MOUSEWHEEL: {
            if (!m_toastActive && m_onPage && m_model.pageCount > 1) {
                const short delta = GET_WHEEL_DELTA_WPARAM(wParam);
                if (delta != 0) {
                    PageHandler handler = m_onPage;
                    if (handler) {
                        handler(delta < 0 ? 1 : -1);
                    }
                }
            }
            return 0;
        }
        case WM_NCDESTROY:
            SetWindowLongPtrW(m_hwnd, GWLP_USERDATA, 0);
            return DefWindowProcW(m_hwnd, msg, wParam, lParam);
        default:
            return DefWindowProcW(m_hwnd, msg, wParam, lParam);
    }
}

}  // namespace slimeworks
