// SlimeWorks TSF 文本服务核心对象实现
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "TextService.h"

#include <oleauto.h>

#include <algorithm>
#include <new>
#include <utility>

#include "DisplayAttribute.h"
#include "DllModule.h"
#include "Log.h"
#include "PlatformUtil.h"
#include "SlimeGuids.h"

namespace slimeworks {
namespace {

constexpr wchar_t kHintNoCandidates[] = L"按空格输入原字母";
constexpr wchar_t kModeLabelChinese[] = L"中";
constexpr wchar_t kModeLabelEnglish[] = L"英";
constexpr wchar_t kToastSubtitle[] = L"Shift 切换中英文";
// InputScope 枚举值 IS_PASSWORD = 31（与 Windows SDK inputscope.h / msctf.h 一致）。
// 这里用本地常量 + 整数比较，避免不同 SDK 版本把该枚举放在不同头文件导致的编译差异。
constexpr int kInputScopeIsPassword = 31;

inline bool IsKeyDown(int vk) {
    return (::GetKeyState(vk) & 0x8000) != 0;
}

inline bool IsShiftKey(WPARAM vk) {
    return vk == VK_SHIFT || vk == VK_LSHIFT || vk == VK_RSHIFT;
}

inline bool IsLetterKey(WPARAM vk) {
    return vk >= 'A' && vk <= 'Z';
}

}  // namespace

CTextService::CTextService() {
    ModuleAddRef();
    m_theme = BuiltinTheme(kDefaultSkinId);
}

CTextService::~CTextService() {
    Deactivate();
    ReleaseResources();
    ModuleRelease();
}

// ---------------------------------------------------------------------------
// IUnknown
// ---------------------------------------------------------------------------

STDMETHODIMP_(ULONG) CTextService::AddRef() {
    return static_cast<ULONG>(InterlockedIncrement(&m_cRef));
}

STDMETHODIMP_(ULONG) CTextService::Release() {
    const LONG remaining = InterlockedDecrement(&m_cRef);
    if (remaining == 0) {
        delete this;
    }
    return static_cast<ULONG>(remaining);
}

STDMETHODIMP CTextService::QueryInterface(REFIID riid, void** ppvObj) {
    if (ppvObj == nullptr) {
        return E_INVALIDARG;
    }
    *ppvObj = nullptr;
    if (IsEqualIID(riid, kIID_IUnknown) || IsEqualIID(riid, kIID_ITfTextInputProcessor) ||
        IsEqualIID(riid, kIID_ITfTextInputProcessorEx)) {
        *ppvObj = static_cast<ITfTextInputProcessorEx*>(this);
    } else if (IsEqualIID(riid, kIID_ITfThreadMgrEventSink)) {
        *ppvObj = static_cast<ITfThreadMgrEventSink*>(this);
    } else if (IsEqualIID(riid, kIID_ITfKeyEventSink)) {
        *ppvObj = static_cast<ITfKeyEventSink*>(this);
    } else if (IsEqualIID(riid, kIID_ITfCompositionSink)) {
        *ppvObj = static_cast<ITfCompositionSink*>(this);
    } else if (IsEqualIID(riid, kIID_ITfTextEditSink)) {
        *ppvObj = static_cast<ITfTextEditSink*>(this);
    } else if (IsEqualIID(riid, kIID_ITfDisplayAttributeProvider)) {
        *ppvObj = static_cast<ITfDisplayAttributeProvider*>(this);
    } else {
        return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
}

// ---------------------------------------------------------------------------
// 资源与生命周期
// ---------------------------------------------------------------------------

void CTextService::InitResources() {
    if (!m_engine) {
        m_engine = std::make_unique<ime::PinyinEngine>();
    }
    if (!m_candWindow) {
        auto window = std::make_unique<CandidateWindow>();
        if (window->Create(g_hInst)) {
            window->SetHandlers(
                [this](int indexInPage) { SelectCandidateInPage(indexInPage); },
                [this](int delta) { HandlePage(delta); });
            m_candWindow = std::move(window);
        } else {
            SW_LOG_WARN(L"候选窗初始化失败，降级为无候选窗模式");
            m_candWindow.reset();
        }
    }
    EnsureThemeFresh(true);
}

void CTextService::ReleaseResources() {
    if (m_candWindow) {
        m_candWindow->Destroy();
        m_candWindow.reset();
    }
    m_engine.reset();
}

void CTextService::EnsureThemeFresh(bool force) {
    auto computeStamp = [this](FILETIME* out) -> bool {
        bool have = false;
        FILETIME newest = {};
        std::wstring paths[2];
        const std::wstring roaming = GetRoamingAppDataDir();
        if (!roaming.empty()) {
            paths[0] = JoinPath(JoinPath(roaming, kAppDataRelativeDir), kImeConfigFileName);
        }
        paths[1] = FindThemeFile(m_activeSkinId);
        for (const std::wstring& path : paths) {
            if (path.empty()) {
                continue;
            }
            WIN32_FILE_ATTRIBUTE_DATA attr = {};
            if (GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &attr)) {
                if (!have || CompareFileTime(&attr.ftLastWriteTime, &newest) > 0) {
                    newest = attr.ftLastWriteTime;
                    have = true;
                }
            }
        }
        if (have && out != nullptr) {
            *out = newest;
        }
        return have;
    };

    if (!force && m_themeLoaded) {
        FILETIME stamp = {};
        const bool have = computeStamp(&stamp);
        if (have == m_checkedStampValid && (!have || CompareFileTime(&stamp, &m_checkedStamp) == 0)) {
            return;  // 配置与主题文件均未变化
        }
    }
    const ThemeSettings settings = LoadThemeSettings();
    m_theme = LoadTheme(settings.skinId);
    m_dark = settings.dark;
    m_activeSkinId = settings.skinId;
    m_themeLoaded = true;
    m_checkedStampValid = computeStamp(&m_checkedStamp);
    if (m_candWindow) {
        m_candWindow->SetTheme(m_theme, m_dark);
    }
    if (force) {
        SW_LOG_INFO(L"主题已加载 id=%s dark=%d", m_activeSkinId.c_str(), m_dark ? 1 : 0);
    }
}

// ---------------------------------------------------------------------------
// ITfTextInputProcessor / ITfTextInputProcessorEx
// ---------------------------------------------------------------------------

STDMETHODIMP CTextService::Activate(ITfThreadMgr* ptim, TfClientId tid) {
    return ActivateEx(ptim, tid, 0);
}

STDMETHODIMP CTextService::ActivateEx(ITfThreadMgr* ptim, TfClientId tid, DWORD /*dwFlags*/) {
    if (ptim == nullptr) {
        return E_INVALIDARG;
    }
    if (m_bActivated) {
        return S_OK;
    }
    InitResources();
    m_clientId = tid;
    m_threadMgr = ptim;
    m_threadMgr->AddRef();

    HRESULT hr = m_threadMgr->QueryInterface(kIID_ITfKeystrokeMgr, reinterpret_cast<void**>(&m_keystrokeMgr));
    if (SUCCEEDED(hr) && m_keystrokeMgr != nullptr) {
        hr = m_keystrokeMgr->AdviseKeyEventSink(m_clientId, static_cast<ITfKeyEventSink*>(this), TRUE);
        if (SUCCEEDED(hr)) {
            m_keystrokeAdvised = true;
        }
    }
    if (SUCCEEDED(hr)) {
        ComPtr<ITfSource> source;
        hr = m_threadMgr->QueryInterface(kIID_ITfSource, source.PutVoid());
        if (SUCCEEDED(hr) && source) {
            hr = source->AdviseSink(kIID_ITfThreadMgrEventSink, static_cast<ITfThreadMgrEventSink*>(this),
                                    &m_dwThreadMgrEventSinkCookie);
            if (FAILED(hr)) {
                m_dwThreadMgrEventSinkCookie = kInvalidCookie;
            }
        }
    }
    if (FAILED(hr)) {
        SW_LOG_ERROR(L"文本服务激活失败 hr=0x%08X", static_cast<unsigned>(hr));
        Deactivate();
        return hr;
    }
    m_bActivated = true;
    SW_LOG_INFO(L"文本服务已激活 clientId=%u", static_cast<unsigned>(tid));

    // 激活时若线程已有焦点文档（切换输入法场景），立即绑定其顶层上下文。
    ComPtr<ITfDocumentMgr> focus;
    if (SUCCEEDED(m_threadMgr->GetFocus(focus.Put())) && focus) {
        ComPtr<ITfContext> top;
        if (SUCCEEDED(focus->GetTop(top.Put())) && top) {
            AttachToContext(top.Get());
        }
    }
    return S_OK;
}

STDMETHODIMP CTextService::Deactivate() {
    if (!m_bActivated && m_threadMgr == nullptr && m_keystrokeMgr == nullptr) {
        return S_OK;
    }
    // 1) 先结清未完成的组合并解绑上下文（都在上下文仍有效时完成）。
    DetachContext();
    // 2) 撤销键盘事件接收器。
    if (m_keystrokeMgr != nullptr) {
        if (m_keystrokeAdvised) {
            m_keystrokeMgr->UnadviseKeyEventSink(m_clientId);
            m_keystrokeAdvised = false;
        }
        m_keystrokeMgr->Release();
        m_keystrokeMgr = nullptr;
    }
    // 3) 撤销线程管理器事件接收器。
    if (m_threadMgr != nullptr) {
        if (m_dwThreadMgrEventSinkCookie != kInvalidCookie) {
            ComPtr<ITfSource> source;
            if (SUCCEEDED(m_threadMgr->QueryInterface(kIID_ITfSource, source.PutVoid())) && source) {
                source->UnadviseSink(m_dwThreadMgrEventSinkCookie);
            }
            m_dwThreadMgrEventSinkCookie = kInvalidCookie;
        }
        m_threadMgr->Release();
        m_threadMgr = nullptr;
    }
    m_clientId = 0;
    const bool wasActivated = m_bActivated;
    m_bActivated = false;
    m_bShiftDown = false;
    m_bShiftAlone = false;
    m_bShiftToggleArmed = false;
    m_bPendingShiftToggle = false;
    if (m_engine) {
        m_engine->Reset();
    }
    m_candidates.clear();
    m_page = 0;
    HideCandidateWindow();
    if (wasActivated) {
        SW_LOG_INFO(L"文本服务已停用");
    }
    return S_OK;
}

// ---------------------------------------------------------------------------
// ITfThreadMgrEventSink
// ---------------------------------------------------------------------------

STDMETHODIMP CTextService::OnInitDocumentMgr(ITfDocumentMgr* /*pdim*/) {
    return S_OK;
}

STDMETHODIMP CTextService::OnUninitDocumentMgr(ITfDocumentMgr* pdim) {
    if (pdim == nullptr || m_context == nullptr) {
        return S_OK;
    }
    ComPtr<ITfDocumentMgr> owner;
    if (SUCCEEDED(m_context->GetDocumentMgr(owner.Put())) && owner && owner.Get() == pdim) {
        DetachContext();
    }
    return S_OK;
}

STDMETHODIMP CTextService::OnSetFocus(ITfDocumentMgr* pdimFocus, ITfDocumentMgr* /*pdimPrevFocus*/) {
    if (pdimFocus != nullptr) {
        ComPtr<ITfContext> top;
        if (SUCCEEDED(pdimFocus->GetTop(top.Put())) && top) {
            AttachToContext(top.Get());
            return S_OK;
        }
    }
    DetachContext();
    return S_OK;
}

STDMETHODIMP CTextService::OnPushContext(ITfContext* /*pic*/) {
    return S_OK;
}

STDMETHODIMP CTextService::OnPopContext(ITfContext* /*pic*/) {
    return S_OK;
}

// ---------------------------------------------------------------------------
// 上下文绑定
// ---------------------------------------------------------------------------

ITfContext* CTextService::BindContext(ITfContext* pic) {
    if (pic == nullptr) {
        return nullptr;
    }
    if (pic != m_context) {
        AttachToContext(pic);
    }
    return m_context;
}

void CTextService::AttachToContext(ITfContext* pic) {
    if (pic == m_context) {
        return;
    }
    DetachContext();  // 旧上下文上若仍有组合，会先提交
    if (pic == nullptr) {
        return;
    }
    m_context = pic;
    m_context->AddRef();
    m_dwTextEditSinkCookie = kInvalidCookie;
    ComPtr<ITfSource> source;
    if (SUCCEEDED(m_context->QueryInterface(kIID_ITfSource, source.PutVoid())) && source) {
        if (FAILED(source->AdviseSink(kIID_ITfTextEditSink, static_cast<ITfTextEditSink*>(this),
                                      &m_dwTextEditSinkCookie))) {
            m_dwTextEditSinkCookie = kInvalidCookie;
        }
    }
    // 隐私优先：确认非敏感字段之前先按“密码字段”处理（不拦截任何按键、不进入组合）。
    // 紧随其后的只读编辑会话会刷新真实状态；若读会话失败，应用自身编辑触发的
    // OnEndEdit 也会再次刷新（自愈）。
    m_bPasswordField = true;
    RefreshPasswordState();
}

void CTextService::DetachContext() {
    if (m_context == nullptr) {
        return;
    }
    if (m_composition != nullptr) {
        CommitPendingOnFocusLoss();
    }
    if (m_dwTextEditSinkCookie != kInvalidCookie) {
        ComPtr<ITfSource> source;
        if (SUCCEEDED(m_context->QueryInterface(kIID_ITfSource, source.PutVoid())) && source) {
            source->UnadviseSink(m_dwTextEditSinkCookie);
        }
        m_dwTextEditSinkCookie = kInvalidCookie;
    }
    m_context->Release();
    m_context = nullptr;
    m_bPasswordField = false;
    ResetInputState();
}

HRESULT CTextService::RunEditSession(ITfContext* pic, EditCallback callback, bool preferAsync, DWORD access) {
    if (pic == nullptr || !m_bActivated || m_clientId == 0) {
        return E_FAIL;
    }
    CEditSession* rawSession =
        new (std::nothrow) CEditSession(std::move(callback), static_cast<ITfTextInputProcessorEx*>(this));
    if (rawSession == nullptr) {
        return E_OUTOFMEMORY;
    }
    // 接管构造函数返回的初始引用；RequestEditSession 成功时会自行 AddRef。
    ComPtr<ITfEditSession> session(static_cast<ITfEditSession*>(rawSession), /*addRef=*/false);
    HRESULT hrSession = E_FAIL;
    if (!preferAsync) {
        const HRESULT hr =
            pic->RequestEditSession(m_clientId, session.Get(), static_cast<DWORD>(TF_ES_SYNC | access), &hrSession);
        if (SUCCEEDED(hr)) {
            if (SUCCEEDED(hrSession)) {
                return hrSession;
            }
            // 只有“未能进入编辑会话”（被其它同步会话占用/加锁）才退化重试，防止回调被重复执行。
            if (hrSession != TF_E_SYNCHRONOUS && hrSession != TF_E_LOCKED) {
                return hrSession;
            }
        } else if (hr != TF_E_SYNCHRONOUS && hr != TF_E_LOCKED) {
            return hr;
        }
    }
    // 异步兜底：不等待结果；回调内部在失败时自行清理状态（不阻塞按键处理）。
    const HRESULT hr =
        pic->RequestEditSession(m_clientId, session.Get(), static_cast<DWORD>(TF_ES_ASYNCDONTCARE | access),
                                &hrSession);
    return FAILED(hr) ? hr : S_OK;
}

void CTextService::RefreshPasswordState() {
    if (m_context == nullptr) {
        m_bPasswordField = false;
        return;
    }
    ITfContext* pic = m_context;
    RunEditSession(
        pic,
        [this, pic](TfEditCookie ec) -> HRESULT {
            const bool password = QueryPasswordField(ec);
            if (pic == m_context) {
                m_bPasswordField = password;
                if (password && m_composition != nullptr) {
                    // 进入安全字段：立即取消组合并隐藏候选窗（不保留、不上报任何输入）。
                    SW_LOG_INFO(L"检测到安全输入字段，取消当前组合");
                    CancelComposition();
                }
            }
            return S_OK;
        },
        /*preferAsync=*/false, TF_ES_READ);
}

bool CTextService::QueryPasswordField(TfEditCookie ec) const {
    if (m_context == nullptr) {
        return false;
    }
    bool isPassword = false;
    ComPtr<ITfProperty> property;
    if (FAILED(m_context->GetProperty(kGUID_PROP_INPUTSCOPE, property.PutVoid())) || !property) {
        return false;
    }
    VARIANT value;
    VariantInit(&value);
    if (SUCCEEDED(property->GetValue(ec, nullptr, &value))) {
        if (value.vt == VT_UNKNOWN && value.punkVal != nullptr) {
            ComPtr<ITfInputScope> scope;
            if (SUCCEEDED(value.punkVal->QueryInterface(kIID_ITfInputScope, scope.PutVoid())) && scope) {
                InputScope* scopes = nullptr;
                UINT count = 0;
                if (SUCCEEDED(scope->GetInputScopes(&scopes, &count)) && scopes != nullptr) {
                    for (UINT i = 0; i < count; ++i) {
                        if (static_cast<int>(scopes[i]) == kInputScopeIsPassword) {
                            isPassword = true;
                            break;
                        }
                    }
                    CoTaskMemFree(scopes);
                }
            }
        }
        VariantClear(&value);
    }
    return isPassword;
}

// ---------------------------------------------------------------------------
// ITfKeyEventSink
// ---------------------------------------------------------------------------

STDMETHODIMP CTextService::OnSetFocus(BOOL fForeground) {
    if (!fForeground) {
        // 线程失焦：结清组合并隐藏候选窗。
        if (m_composition != nullptr) {
            CommitPendingOnFocusLoss();
        }
        HideCandidateWindow();
    }
    return S_OK;
}

bool CTextService::IsPunctKey(WPARAM vk, std::wstring* out) const {
    const bool shift = IsKeyDown(VK_SHIFT);
    switch (vk) {
        case VK_OEM_COMMA:  // ,
            if (!shift) { *out = L"，"; return true; }
            return false;
        case VK_OEM_PERIOD:  // .
            if (!shift) { *out = L"。"; return true; }
            return false;
        case VK_OEM_1:  // ;
            *out = shift ? L"：" : L"；";
            return true;
        case VK_OEM_2:  // /
            *out = shift ? L"？" : L"、";
            return true;
        case VK_OEM_7:  // '
            *out = shift ? L"“" : L"’";
            return true;
        case VK_OEM_4:  // [
            if (!shift) { *out = L"【"; return true; }
            return false;
        case VK_OEM_6:  // ]
            if (!shift) { *out = L"】"; return true; }
            return false;
        case VK_OEM_5:  // '\'
            if (!shift) { *out = L"、"; return true; }
            return false;
        case '1':
            if (shift) { *out = L"！"; return true; }
            return false;
        case '4':
            if (shift) { *out = L"￥"; return true; }
            return false;
        default:
            return false;
    }
}

CTextService::KeyAction CTextService::DecideKey(WPARAM vk) const {
    if (IsShiftKey(vk)) {
        return KeyAction::Pass;  // Shift 在 OnTestKeyDown/OnTestKeyUp 中单独处理
    }
    // 快捷键（Ctrl/Alt/Win 组合）一律直通应用。
    if (IsKeyDown(VK_CONTROL) || IsKeyDown(VK_MENU) || IsKeyDown(VK_LWIN) || IsKeyDown(VK_RWIN)) {
        return KeyAction::Pass;
    }
    // 英文直通模式：不拦截任何按键（Shift 单独抬起仍可切回中文）。
    if (!m_bChineseMode) {
        return KeyAction::Pass;
    }
    // 安全字段：绝不拦截。
    if (m_bPasswordField) {
        return KeyAction::Pass;
    }
    const bool composing = m_bComposing || m_composition != nullptr;
    if (!composing) {
        if (IsLetterKey(vk)) {
            if (IsKeyDown(VK_SHIFT)) {
                return KeyAction::Pass;  // Shift+字母 = 大写英文直通
            }
            return KeyAction::StartOrAppend;
        }
        std::wstring punct;
        if (IsPunctKey(vk, &punct)) {
            return KeyAction::Punct;
        }
        return KeyAction::Pass;
    }
    // 组合中
    if (IsLetterKey(vk)) {
        return KeyAction::StartOrAppend;
    }
    if (vk >= '0' && vk <= '9') {
        return KeyAction::SelectCandidate;
    }
    switch (vk) {
        case VK_SPACE:
        case VK_RETURN:
            return KeyAction::Commit;
        case VK_BACK:
            return KeyAction::Backspace;
        case VK_ESCAPE:
            return KeyAction::Escape;
        case VK_OEM_COMMA:
        case VK_OEM_MINUS:
        case VK_LEFT:
            return KeyAction::PagePrev;
        case VK_OEM_PERIOD:
        case VK_OEM_PLUS:
        case VK_RIGHT:
            return KeyAction::PageNext;
        case VK_UP:
        case VK_DOWN:
            return KeyAction::Consume;
        default:
            return KeyAction::Pass;
    }
}

STDMETHODIMP CTextService::OnTestKeyDown(ITfContext* pic, WPARAM wParam, LPARAM /*lParam*/, BOOL* pfEaten) {
    if (pfEaten == nullptr) {
        return E_INVALIDARG;
    }
    *pfEaten = FALSE;
    if (pic == nullptr) {
        return S_OK;
    }
    if (IsShiftKey(wParam)) {
        // Shift 按下不拦截（应用仍需感知 Shift 状态做选择/拖拽等）；
        // 只跟踪“是否单独按下”，抬起时再决定是否切换中英。
        if (!m_bShiftDown) {
            m_bShiftDown = true;
            m_bShiftAlone = true;
        }
        m_bShiftToggleArmed = true;
        m_bPendingShiftToggle = false;
        return S_OK;
    }
    if (m_bShiftDown) {
        m_bShiftAlone = false;  // 按住 Shift 期间按了其它键：本次 Shift 不算单击
    }
    const KeyAction action = DecideKey(wParam);
    *pfEaten = (action != KeyAction::Pass) ? TRUE : FALSE;
    return S_OK;
}

STDMETHODIMP CTextService::OnTestKeyUp(ITfContext* pic, WPARAM wParam, LPARAM /*lParam*/, BOOL* pfEaten) {
    if (pfEaten == nullptr) {
        return E_INVALIDARG;
    }
    *pfEaten = FALSE;
    if (pic == nullptr) {
        return S_OK;
    }
    if (IsShiftKey(wParam)) {
        const bool toggle = m_bShiftDown && m_bShiftAlone && m_bShiftToggleArmed && !m_bPasswordField &&
                            !IsKeyDown(VK_CONTROL) && !IsKeyDown(VK_MENU) && !IsKeyDown(VK_LWIN) && !IsKeyDown(VK_RWIN);
        m_bShiftDown = false;
        m_bShiftAlone = false;
        m_bShiftToggleArmed = false;
        if (toggle) {
            m_bPendingShiftToggle = true;
            *pfEaten = TRUE;  // 吃掉 KeyUp，在 OnKeyUp 里执行中英切换
        }
    }
    return S_OK;
}

STDMETHODIMP CTextService::OnKeyDown(ITfContext* pic, WPARAM wParam, LPARAM /*lParam*/, BOOL* pfEaten) {
    if (pfEaten == nullptr) {
        return E_INVALIDARG;
    }
    *pfEaten = FALSE;
    if (pic == nullptr || IsShiftKey(wParam)) {
        return S_OK;
    }
    const KeyAction action = DecideKey(wParam);
    if (action == KeyAction::Pass) {
        return S_OK;
    }
    ITfContext* context = BindContext(pic);
    if (context == nullptr) {
        return S_OK;
    }
    *pfEaten = TRUE;
    switch (action) {
        case KeyAction::StartOrAppend:
            if (wParam >= 'A' && wParam <= 'Z') {
                HandleLetter(static_cast<wchar_t>(wParam));
            }
            break;
        case KeyAction::SelectCandidate:
            if (wParam >= '1' && wParam <= '9') {
                SelectCandidateInPage(static_cast<int>(wParam - '1'));
            }
            break;
        case KeyAction::Commit:
            HandleCommitKey();
            break;
        case KeyAction::Backspace:
            HandleBackspace();
            break;
        case KeyAction::Escape:
            if (m_bComposing || m_composition != nullptr) {
                CancelComposition();
            }
            break;
        case KeyAction::PagePrev:
            HandlePage(-1);
            break;
        case KeyAction::PageNext:
            HandlePage(1);
            break;
        case KeyAction::Punct: {
            std::wstring text;
            if (IsPunctKey(wParam, &text)) {
                HandlePunct(text);
            }
            break;
        }
        case KeyAction::Consume:
        case KeyAction::Pass:
        default:
            break;
    }
    return S_OK;
}

STDMETHODIMP CTextService::OnKeyUp(ITfContext* pic, WPARAM wParam, LPARAM /*lParam*/, BOOL* pfEaten) {
    if (pfEaten == nullptr) {
        return E_INVALIDARG;
    }
    *pfEaten = FALSE;
    if (pic == nullptr) {
        return S_OK;
    }
    if (IsShiftKey(wParam) && m_bPendingShiftToggle) {
        m_bPendingShiftToggle = false;
        ToggleChineseMode();
        *pfEaten = TRUE;
    }
    return S_OK;
}

STDMETHODIMP CTextService::OnPreservedKey(ITfContext* /*pic*/, REFGUID /*rguid*/, BOOL* pfEaten) {
    if (pfEaten != nullptr) {
        *pfEaten = FALSE;
    }
    return S_OK;
}

void CTextService::ToggleChineseMode() {
    if (m_bPasswordField) {
        return;
    }
    if (m_bComposing || m_composition != nullptr) {
        HandleCommitKey();  // 切换前先上屏当前组合，避免拼音丢失
    }
    m_bChineseMode = !m_bChineseMode;
    SW_LOG_INFO(L"中英切换: chinese=%d", m_bChineseMode ? 1 : 0);
    if (m_candWindow && m_context != nullptr) {
        // 瞬时提示跟随鼠标位置，避免使用过期光标矩形。
        m_candWindow->ShowToast(m_bChineseMode ? kModeLabelChinese : kModeLabelEnglish, kToastSubtitle, RECT{}, false);
    }
}

// ---------------------------------------------------------------------------
// ITfCompositionSink / ITfTextEditSink
// ---------------------------------------------------------------------------

STDMETHODIMP CTextService::OnCompositionTerminated(TfEditCookie /*ecWrite*/, ITfComposition* pComposition) {
    if (pComposition == nullptr) {
        return S_OK;
    }
    if (pComposition == m_composition) {
        // 组合被应用或系统终止：只清理自身状态，绝不在此再调用 EndComposition。
        m_composition->Release();
        m_composition = nullptr;
        ResetInputState();
        SW_LOG_INFO(L"组合被外部终止，已清理状态");
    }
    return S_OK;
}

STDMETHODIMP CTextService::OnEndEdit(ITfContext* pic, TfEditCookie ecReadOnly, ITfEditRecord* /*pEditRecord*/) {
    if (pic == nullptr || pic != m_context) {
        return S_OK;
    }
    // 上下文每次编辑结束后刷新安全字段状态：从普通输入框切入密码框时不需要按键即可生效。
    const bool password = QueryPasswordField(ecReadOnly);
    if (password != m_bPasswordField) {
        m_bPasswordField = password;
        SW_LOG_INFO(L"安全字段状态变化: password=%d", password ? 1 : 0);
        if (password && m_composition != nullptr) {
            CancelComposition();
        }
    }
    return S_OK;
}

// ---------------------------------------------------------------------------
// ITfDisplayAttributeProvider
// ---------------------------------------------------------------------------

STDMETHODIMP CTextService::EnumDisplayAttributeInfo(IEnumTfDisplayAttributeInfo** ppEnum) {
    if (ppEnum == nullptr) {
        return E_INVALIDARG;
    }
    *ppEnum = CreateSlimeWorksDisplayAttributeEnumerator();
    return *ppEnum != nullptr ? S_OK : E_OUTOFMEMORY;
}

STDMETHODIMP CTextService::GetDisplayAttributeInfo(REFGUID guid, ITfDisplayAttributeInfo** ppInfo) {
    if (ppInfo == nullptr) {
        return E_INVALIDARG;
    }
    *ppInfo = nullptr;
    if (!IsEqualGUID(guid, kGUID_SlimeWorksDisplayAttributePreedit)) {
        return E_INVALIDARG;
    }
    *ppInfo = CreateSlimeWorksDisplayAttributeInfo();
    return *ppInfo != nullptr ? S_OK : E_OUTOFMEMORY;
}

// ---------------------------------------------------------------------------
// 组合流程
// ---------------------------------------------------------------------------

void CTextService::ResetInputState() {
    if (m_engine) {
        m_engine->Reset();
    }
    m_bComposing = false;
    m_candidates.clear();
    m_page = 0;
    HideCandidateWindow();
}

void CTextService::ReloadCandidates() {
    m_candidates.clear();
    if (m_engine) {
        m_candidates = m_engine->Candidates();
    }
    const int pageCount = PageCount();
    if (m_page >= pageCount) {
        m_page = pageCount - 1;
    }
    if (m_page < 0) {
        m_page = 0;
    }
}

int CTextService::PageCount() const {
    const int total = static_cast<int>(m_candidates.size());
    const int pageSize = PageSize();
    return total <= 0 ? 1 : (total + pageSize - 1) / pageSize;
}

void CTextService::HideCandidateWindow() {
    if (m_candWindow) {
        m_candWindow->Hide();
    }
}

void CTextService::RefreshCandidateWindow() {
    if (!m_candWindow || !m_engine) {
        return;
    }
    const std::wstring preedit = m_engine->Preedit();
    if (preedit.empty() || (!m_bComposing && m_composition == nullptr)) {
        m_candWindow->Hide();
        return;
    }
    CandidateWindowModel model;
    model.preedit = preedit;
    model.modeLabel = m_bChineseMode ? kModeLabelChinese : kModeLabelEnglish;
    model.page = m_page + 1;
    model.pageCount = PageCount();
    model.total = m_candidates.size();
    const int start = m_page * PageSize();
    for (int i = 0; i < PageSize(); ++i) {
        const size_t index = static_cast<size_t>(start + i);
        if (index >= m_candidates.size()) {
            break;
        }
        CandidateView view;
        view.text = m_candidates[index].text;
        view.comment = m_candidates[index].comment;
        model.items.push_back(std::move(view));
    }
    if (model.items.empty()) {
        model.hint = kHintNoCandidates;
    }
    m_candWindow->ShowOrUpdate(model, m_caretRect, m_caretRectValid);
}

void CTextService::UpdateCaretRect(ITfContext* pic, TfEditCookie ec, ITfRange* range) {
    m_caretRectValid = false;
    if (pic == nullptr || range == nullptr) {
        return;
    }
    ComPtr<ITfContextView> view;
    if (FAILED(pic->GetActiveView(view.Put())) || !view) {
        return;
    }
    ComPtr<ITfRange> rangeEnd;
    if (FAILED(range->Clone(rangeEnd.Put())) || !rangeEnd) {
        return;
    }
    if (FAILED(rangeEnd->Collapse(ec, TF_ANCHOR_END))) {
        return;
    }
    RECT rect = {};
    BOOL clipped = FALSE;
    if (SUCCEEDED(view->GetTextExt(ec, rangeEnd.Get(), &rect, &clipped))) {
        // 过滤明显异常的矩形，避免候选窗被定位到屏幕外。
        if (rect.right > rect.left && rect.bottom > rect.top && (rect.right - rect.left) < 4000 &&
            (rect.bottom - rect.top) < 800) {
            m_caretRect = rect;
            m_caretRectValid = true;
        }
    }
}

void CTextService::ApplyDisplayAttribute(TfEditCookie ec, ITfRange* range) {
    if (m_context == nullptr || range == nullptr) {
        return;
    }
    // 懒解析显示属性原子；类别系统不可用时直接放弃（仅影响组合文本下划线样式）。
    if (!m_displayAttrResolved) {
        m_displayAttrResolved = true;
        ComPtr<ITfCategoryMgr> categoryMgr;
        if (SUCCEEDED(CoCreateInstance(kCLSID_TF_CategoryMgr, nullptr, CLSCTX_INPROC_SERVER, kIID_ITfCategoryMgr,
                                       categoryMgr.PutVoid())) &&
            categoryMgr) {
            TfGuidAtom atom = 0;
            if (SUCCEEDED(categoryMgr->RegisterGUID(kGUID_SlimeWorksDisplayAttributePreedit, &atom))) {
                m_displayAttrAtom = atom;
            }
        }
    }
    if (m_displayAttrAtom == 0) {
        return;
    }
    ComPtr<ITfProperty> property;
    if (FAILED(m_context->GetProperty(kGUID_PROP_ATTRIBUTE, property.PutVoid())) || !property) {
        return;
    }
    VARIANT value;
    VariantInit(&value);
    value.vt = VT_I4;
    value.lVal = static_cast<LONG>(m_displayAttrAtom);
    property->SetValue(ec, range, &value);
}

HRESULT CTextService::InsertTextAtCaret(ITfContext* pic, TfEditCookie ec, const std::wstring& text) {
    if (pic == nullptr || text.empty()) {
        return S_OK;
    }
    ComPtr<ITfInsertAtSelection> insert;
    HRESULT hr = pic->QueryInterface(kIID_ITfInsertAtSelection, insert.PutVoid());
    if (SUCCEEDED(hr) && insert) {
        hr = insert->InsertTextAtSelection(ec, TF_IAS_NOQUERY, text.c_str(), static_cast<LONG>(text.size()), nullptr);
        if (SUCCEEDED(hr)) {
            return S_OK;
        }
    }
    // 回退：改写当前选区（空选区等价于在光标处插入），随后把光标放到插入文本末尾。
    TF_SELECTION selection = {};
    ULONG fetched = 0;
    hr = pic->GetSelection(ec, TF_DEFAULT_SELECTION, 1, &selection, &fetched);
    if (FAILED(hr) || fetched == 0 || selection.range == nullptr) {
        return FAILED(hr) ? hr : E_FAIL;
    }
    ComPtr<ITfRange> range(selection.range, /*addRef=*/false);  // 接管 GetSelection 返回的引用
    hr = range->SetText(ec, 0, text.c_str(), static_cast<LONG>(text.size()));
    if (SUCCEEDED(hr) && SUCCEEDED(range->Collapse(ec, TF_ANCHOR_END))) {
        TF_SELECTION collapsed = {};
        collapsed.range = range.Get();
        collapsed.style.ase = TF_AE_END;
        collapsed.style.fInterimChar = FALSE;
        pic->SetSelection(ec, 1, &collapsed);
    }
    return hr;
}

void CTextService::HandleLetter(wchar_t ch) {
    if (m_context == nullptr || !m_engine || m_bPasswordField) {
        return;
    }
    ITfContext* pic = m_context;
    if (!m_bComposing) {
        EnsureThemeFresh(false);  // 开始新组合前检查主题/配置变化
        m_engine->Reset();
        if (!m_engine->AppendLetter(ch)) {
            return;
        }
        m_page = 0;
        ReloadCandidates();
        SyncCompositionToContext(pic, /*startIfNeeded=*/true);
    } else {
        if (m_engine->AppendLetter(ch)) {
            m_page = 0;
            ReloadCandidates();
            SyncCompositionToContext(pic, /*startIfNeeded=*/false);
        }
    }
}

void CTextService::SyncCompositionToContext(ITfContext* pic, bool startIfNeeded) {
    if (pic == nullptr || !m_engine) {
        return;
    }
    ComPtr<ITfContext> context(pic, /*addRef=*/true);
    const std::wstring preedit = m_engine->Preedit();
    if (preedit.empty()) {
        return;
    }
    RunEditSession(
        pic,
        [this, context, preedit, startIfNeeded](TfEditCookie ec) -> HRESULT {
            if (m_bPasswordField) {
                // 安全兜底：处于敏感字段时不保留组合，把已键入的字母原样直出，不吞键。
                ResetInputState();
                InsertTextAtCaret(context.Get(), ec, preedit);
                return S_OK;
            }
            bool createdHere = false;
            HRESULT hr = S_OK;
            if (m_composition == nullptr) {
                if (!startIfNeeded) {
                    ResetInputState();
                    return E_UNEXPECTED;
                }
                ComPtr<ITfInsertAtSelection> insert;
                hr = context->QueryInterface(kIID_ITfInsertAtSelection, insert.PutVoid());
                if (SUCCEEDED(hr) && insert) {
                    ComPtr<ITfRange> rangeAtCaret;
                    hr = insert->InsertTextAtSelection(ec, TF_IAS_QUERYONLY, nullptr, 0, rangeAtCaret.Put());
                    if (SUCCEEDED(hr) && rangeAtCaret) {
                        ComPtr<ITfContextComposition> contextComposition;
                        hr = context->QueryInterface(kIID_ITfContextComposition, contextComposition.PutVoid());
                        if (SUCCEEDED(hr) && contextComposition) {
                            ComPtr<ITfComposition> composition;
                            hr = contextComposition->StartComposition(ec, rangeAtCaret.Get(),
                                                                      static_cast<ITfCompositionSink*>(this),
                                                                      composition.Put());
                            if (SUCCEEDED(hr) && composition) {
                                m_composition = composition.Detach();  // 持有引用
                                createdHere = true;
                            }
                        }
                    }
                }
                if (FAILED(hr) || m_composition == nullptr) {
                    ResetInputState();
                    return FAILED(hr) ? hr : E_FAIL;
                }
            }
            ComPtr<ITfRange> range;
            hr = m_composition->GetRange(range.Put());
            if (SUCCEEDED(hr) && range) {
                hr = range->SetText(ec, 0, preedit.c_str(), static_cast<LONG>(preedit.size()));
            }
            if (FAILED(hr) || !range) {
                if (createdHere && m_composition != nullptr) {
                    ComPtr<ITfComposition> created(m_composition, /*addRef=*/true);  // 防止结束组合回调中释放
                    m_composition->Release();
                    m_composition = nullptr;
                    created->EndComposition(ec);
                }
                ResetInputState();
                return FAILED(hr) ? hr : E_FAIL;
            }
            m_bComposing = true;
            ApplyDisplayAttribute(ec, range.Get());
            // 光标移动到组合末尾：克隆组合范围 → 折叠到末尾 → 设置选区。
            ComPtr<ITfRange> rangeEnd;
            if (SUCCEEDED(range->Clone(rangeEnd.Put())) && rangeEnd &&
                SUCCEEDED(rangeEnd->Collapse(ec, TF_ANCHOR_END))) {
                TF_SELECTION selection = {};
                selection.range = rangeEnd.Get();
                selection.style.ase = TF_AE_END;
                selection.style.fInterimChar = FALSE;
                context->SetSelection(ec, 1, &selection);
            }
            UpdateCaretRect(context.Get(), ec, range.Get());
            RefreshCandidateWindow();
            return S_OK;
        });
}

void CTextService::HandleBackspace() {
    if (!m_bComposing || !m_engine || m_context == nullptr) {
        return;
    }
    if (!m_engine->Backspace()) {
        // 拼音串已清空 → 取消组合
        CancelComposition();
        return;
    }
    m_page = 0;
    ReloadCandidates();
    SyncCompositionToContext(m_context, /*startIfNeeded=*/false);
}

void CTextService::HandleCommitKey() {
    if (!m_bComposing && m_composition == nullptr) {
        return;
    }
    if (!m_candidates.empty()) {
        SelectCandidate(static_cast<size_t>(m_page) * static_cast<size_t>(PageSize()));
        return;
    }
    CommitRawPreedit();
}

void CTextService::CommitRawPreedit() {
    const std::wstring raw = m_engine ? m_engine->Preedit() : std::wstring();
    CommitCompositionText(raw);
}

void CTextService::HandlePage(int delta) {
    if (!m_bComposing) {
        return;
    }
    const int pageCount = PageCount();
    const int next = m_page + delta;
    if (next < 0 || next >= pageCount) {
        return;  // 到达首尾不循环
    }
    m_page = next;
    RefreshCandidateWindow();
}

void CTextService::HandlePunct(const std::wstring& text) {
    if (m_context == nullptr || text.empty()) {
        return;
    }
    ComPtr<ITfContext> context(m_context, /*addRef=*/true);
    RunEditSession(m_context, [this, context, text](TfEditCookie ec) -> HRESULT {
        return InsertTextAtCaret(context.Get(), ec, text);
    });
}

void CTextService::SelectCandidateInPage(int indexInPage) {
    if (!m_bComposing || indexInPage < 0 || indexInPage >= PageSize()) {
        return;
    }
    const size_t index = static_cast<size_t>(m_page) * static_cast<size_t>(PageSize()) +
                         static_cast<size_t>(indexInPage);
    SelectCandidate(index);
}

void CTextService::SelectCandidate(size_t globalIndex) {
    if (globalIndex >= m_candidates.size()) {
        return;
    }
    const std::wstring text = m_candidates[globalIndex].text;
    if (m_engine) {
        m_engine->RecordSelection(text);  // P0 仅内存词频；跨端同步由节点 ime_report_selection 完成
    }
    CommitCompositionText(text);
}

void CTextService::CommitCompositionText(const std::wstring& text) {
    ITfContext* pic = m_context;
    // 接管成员引用：之后即使 OnCompositionTerminated 回调触发也不会悬空。
    ComPtr<ITfComposition> composition(m_composition, /*addRef=*/false);
    m_composition = nullptr;
    if (m_engine) {
        m_engine->Reset();
    }
    m_bComposing = false;
    m_candidates.clear();
    m_page = 0;
    HideCandidateWindow();
    if (pic == nullptr) {
        // 无上下文时不再操作文档（组合由系统在失焦时终止）；composition 的引用由 ComPtr 释放。
        return;
    }
    ComPtr<ITfContext> context(pic, /*addRef=*/true);
    RunEditSession(pic, [this, context, composition, text](TfEditCookie ec) -> HRESULT {
        if (composition) {
            ComPtr<ITfRange> range;
            if (SUCCEEDED(composition->GetRange(range.Put())) && range) {
                range->SetText(ec, 0, text.c_str(), static_cast<LONG>(text.size()));
            }
            // 提交：先用最终文本替换组合范围，再结束组合；若 SetText("") 已隐式终止组合，
            // EndComposition 的失败可忽略。
            composition->EndComposition(ec);
            return S_OK;
        }
        return InsertTextAtCaret(context.Get(), ec, text);
    });
}

void CTextService::CommitPendingOnFocusLoss() {
    if (m_composition == nullptr) {
        ResetInputState();
        return;
    }
    std::wstring text;
    if (!m_candidates.empty()) {
        const size_t first = static_cast<size_t>(m_page) * static_cast<size_t>(PageSize());
        text = first < m_candidates.size() ? m_candidates[first].text : m_candidates[0].text;
        if (m_engine) {
            m_engine->RecordSelection(text);
        }
    } else if (m_engine) {
        text = m_engine->Preedit();
    }
    CommitCompositionText(text);
}

void CTextService::CancelComposition() {
    ITfContext* pic = m_context;
    ComPtr<ITfComposition> composition(m_composition, /*addRef=*/false);
    m_composition = nullptr;
    if (m_engine) {
        m_engine->Reset();
    }
    m_bComposing = false;
    m_candidates.clear();
    m_page = 0;
    HideCandidateWindow();
    if (pic == nullptr || !composition) {
        return;
    }
    ComPtr<ITfContext> context(pic, /*addRef=*/true);
    RunEditSession(pic, [composition](TfEditCookie ec) -> HRESULT {
        ComPtr<ITfRange> range;
        if (SUCCEEDED(composition->GetRange(range.Put())) && range) {
            range->SetText(ec, 0, L"", 0);  // 清空组合文本；可能触发 OnCompositionTerminated
        }
        composition->EndComposition(ec);  // 已隐式终止时忽略失败
        return S_OK;
    });
}

}  // namespace slimeworks
