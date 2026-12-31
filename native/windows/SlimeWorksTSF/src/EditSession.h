// 通用 TSF 编辑会话（ITfEditSession）
//
// 所有对文档的读写（启动/更新/提交/取消组合、插入文本、读取安全字段属性）都必须在
// ITfContext::RequestEditSession 的编辑会话里执行，禁止跨线程直接操作文本。
#pragma once

#include <windows.h>
#include <objbase.h>
#include <msctf.h>

#include <functional>

namespace slimeworks {

using EditCallback = std::function<HRESULT(TfEditCookie ec)>;

class CEditSession final : public ITfEditSession {
public:
    /// callback：在编辑会话内执行的实际操作；owner：可为空，非空时在会话存活期间持有其
    /// COM 引用（防止异步会话排队时文本服务对象被提前释放）。
    CEditSession(EditCallback callback, IUnknown* owner);
    ~CEditSession() = default;

    CEditSession(const CEditSession&) = delete;
    CEditSession& operator=(const CEditSession&) = delete;

    // IUnknown
    STDMETHODIMP QueryInterface(REFIID riid, void** ppvObj) override;
    STDMETHODIMP_(ULONG) AddRef() override;
    STDMETHODIMP_(ULONG) Release() override;
    // ITfEditSession
    STDMETHODIMP DoEditSession(TfEditCookie ec) override;

private:
    LONG m_cRef = 1;
    EditCallback m_callback;
    IUnknown* m_owner = nullptr;  // 已 AddRef
};

}  // namespace slimeworks
