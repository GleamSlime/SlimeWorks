// SlimeWorks TSF 文本服务核心对象
//
// 实现接口：
//   ITfTextInputProcessorEx（含 ITfTextInputProcessor）、ITfThreadMgrEventSink、
//   ITfKeyEventSink、ITfCompositionSink、ITfTextEditSink、ITfDisplayAttributeProvider。
//
// 线程模型：TSF 文本服务的 COM 注册为 Apartment，每个宿主线程各有一个 CTextService
// 实例；所有状态只在创建它的 UI 线程上读写。对文档的每次读写都封装在
// ITfEditSession 中经 ITfContext::RequestEditSession 执行，不跨线程直接碰文本。
//
// 隐私：密码/安全输入字段（InputScope 命中 IS_PASSWORD）不拦截按键、不进入组合、
// 不产生候选；日志不记录任何输入原文。
#pragma once

#include <windows.h>
#include <objbase.h>
#include <msctf.h>

#include <memory>
#include <string>
#include <vector>

#include "CandidateWindow.h"
#include "ComPtr.h"
#include "EditSession.h"
#include "PinyinEngine.h"
#include "Theme.h"

namespace slimeworks {

class CTextService final : public ITfTextInputProcessorEx,
                           public ITfThreadMgrEventSink,
                           public ITfKeyEventSink,
                           public ITfCompositionSink,
                           public ITfTextEditSink,
                           public ITfDisplayAttributeProvider {
public:
    CTextService();
    ~CTextService();

    // IUnknown（所有接口共用一个引用计数）
    STDMETHODIMP QueryInterface(REFIID riid, void** ppvObj) override;
    STDMETHODIMP_(ULONG) AddRef() override;
    STDMETHODIMP_(ULONG) Release() override;

    // ITfTextInputProcessor / ITfTextInputProcessorEx
    STDMETHODIMP Activate(ITfThreadMgr* ptim, TfClientId tid) override;
    STDMETHODIMP Deactivate() override;
    STDMETHODIMP ActivateEx(ITfThreadMgr* ptim, TfClientId tid, DWORD dwFlags) override;

    // ITfThreadMgrEventSink
    STDMETHODIMP OnInitDocumentMgr(ITfDocumentMgr* pdim) override;
    STDMETHODIMP OnUninitDocumentMgr(ITfDocumentMgr* pdim) override;
    STDMETHODIMP OnSetFocus(ITfDocumentMgr* pdimFocus, ITfDocumentMgr* pdimPrevFocus) override;
    STDMETHODIMP OnPushContext(ITfContext* pic) override;
    STDMETHODIMP OnPopContext(ITfContext* pic) override;

    // ITfKeyEventSink（注意：OnSetFocus(BOOL) 与 ITfThreadMgrEventSink::OnSetFocus 同名重载）
    STDMETHODIMP OnSetFocus(BOOL fForeground) override;
    STDMETHODIMP OnTestKeyDown(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) override;
    STDMETHODIMP OnTestKeyUp(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) override;
    STDMETHODIMP OnKeyDown(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) override;
    STDMETHODIMP OnKeyUp(ITfContext* pic, WPARAM wParam, LPARAM lParam, BOOL* pfEaten) override;
    STDMETHODIMP OnPreservedKey(ITfContext* pic, REFGUID rguid, BOOL* pfEaten) override;

    // ITfCompositionSink
    STDMETHODIMP OnCompositionTerminated(TfEditCookie ecWrite, ITfComposition* pComposition) override;

    // ITfTextEditSink
    STDMETHODIMP OnEndEdit(ITfContext* pic, TfEditCookie ecReadOnly, ITfEditRecord* pEditRecord) override;

    // ITfDisplayAttributeProvider
    STDMETHODIMP EnumDisplayAttributeInfo(IEnumTfDisplayAttributeInfo** ppEnum) override;
    STDMETHODIMP GetDisplayAttributeInfo(REFGUID guid, ITfDisplayAttributeInfo** ppInfo) override;

private:
    // 按键处理决策（OnTestKeyDown 与 OnKeyDown 共用，保证“是否拦截”与“实际处理”一致）。
    enum class KeyAction {
        Pass,            // 不拦截，交还应用
        StartOrAppend,   // 字母：开始或继续组合
        SelectCandidate, // 数字 0-9：选择当前页候选
        Commit,          // 空格 / 回车：提交首候选或原拼音
        Backspace,       // 退格
        Escape,          // 取消组合
        PagePrev,        // 上一页：, - ←
        PageNext,        // 下一页：. = →
        Punct,           // 中文标点直出
        Consume,         // 组合中吞掉但无动作（↑ ↓）
    };

    KeyAction DecideKey(WPARAM vk) const;
    bool IsPunctKey(WPARAM vk, std::wstring* out) const;
    void ToggleChineseMode();

    // 资源与上下文
    void InitResources();
    void ReleaseResources();
    void EnsureThemeFresh(bool force);
    void AttachToContext(ITfContext* pic);
    void DetachContext();
    ITfContext* BindContext(ITfContext* pic);
    HRESULT RunEditSession(ITfContext* pic, EditCallback callback, bool preferAsync = false,
                           DWORD access = TF_ES_READWRITE);
    void RefreshPasswordState();
    bool QueryPasswordField(TfEditCookie ec) const;

    // 组合流程
    void HandleLetter(wchar_t ch);
    void SyncCompositionToContext(ITfContext* pic, bool startIfNeeded);
    void HandleBackspace();
    void HandleCommitKey();
    void CommitRawPreedit();
    void HandlePage(int delta);
    void HandlePunct(const std::wstring& text);
    void SelectCandidateInPage(int indexInPage);
    void SelectCandidate(size_t globalIndex);
    void CommitCompositionText(const std::wstring& text);
    void CommitPendingOnFocusLoss();
    void CancelComposition();
    void ResetInputState();

    // 候选与窗口
    void ReloadCandidates();
    void RefreshCandidateWindow();
    void HideCandidateWindow();
    int PageCount() const;
    static int PageSize() { return 5; }

    // 编辑会话内部工具
    HRESULT InsertTextAtCaret(ITfContext* pic, TfEditCookie ec, const std::wstring& text);
    void UpdateCaretRect(ITfContext* pic, TfEditCookie ec, ITfRange* range);
    void ApplyDisplayAttribute(TfEditCookie ec, ITfRange* range);

    static constexpr DWORD kInvalidCookie = 0xFFFFFFFFul;

    // COM 引用计数
    LONG m_cRef = 1;

    // TSF 连接状态
    ITfThreadMgr* m_threadMgr = nullptr;
    ITfKeystrokeMgr* m_keystrokeMgr = nullptr;
    TfClientId m_clientId = 0;
    bool m_bActivated = false;
    bool m_keystrokeAdvised = false;
    DWORD m_dwThreadMgrEventSinkCookie = kInvalidCookie;
    DWORD m_dwTextEditSinkCookie = kInvalidCookie;
    ITfContext* m_context = nullptr;        // 当前焦点上下文（AddRef）
    ITfComposition* m_composition = nullptr;  // 当前组合（AddRef）

    // 输入状态
    bool m_bChineseMode = true;
    bool m_bComposing = false;
    bool m_bPasswordField = false;
    bool m_bShiftDown = false;
    bool m_bShiftAlone = false;
    bool m_bShiftToggleArmed = false;
    bool m_bPendingShiftToggle = false;
    int m_page = 0;
    std::vector<ime::Candidate> m_candidates;

    // 光标位置（屏幕坐标）
    RECT m_caretRect = {};
    bool m_caretRectValid = false;

    // 主题
    Theme m_theme;
    bool m_dark = false;
    bool m_themeLoaded = false;
    std::wstring m_activeSkinId;
    FILETIME m_checkedStamp = {};
    bool m_checkedStampValid = false;

    // 显示属性原子（0 表示不可用）
    TfGuidAtom m_displayAttrAtom = 0;
    bool m_displayAttrResolved = false;

    std::unique_ptr<ime::ICandidateEngine> m_engine;
    std::unique_ptr<CandidateWindow> m_candWindow;
};

}  // namespace slimeworks
