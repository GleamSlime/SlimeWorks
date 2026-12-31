// 通用 TSF 编辑会话实现
#include "EditSession.h"

#include "SlimeGuids.h"

namespace slimeworks {

CEditSession::CEditSession(EditCallback callback, IUnknown* owner)
    : m_callback(std::move(callback)), m_owner(owner) {
    if (m_owner != nullptr) {
        m_owner->AddRef();
    }
}

STDMETHODIMP_(ULONG) CEditSession::AddRef() {
    return static_cast<ULONG>(InterlockedIncrement(&m_cRef));
}

STDMETHODIMP_(ULONG) CEditSession::Release() {
    const LONG remaining = InterlockedDecrement(&m_cRef);
    if (remaining == 0) {
        delete this;
    }
    return static_cast<ULONG>(remaining);
}

STDMETHODIMP CEditSession::QueryInterface(REFIID riid, void** ppvObj) {
    if (ppvObj == nullptr) {
        return E_INVALIDARG;
    }
    *ppvObj = nullptr;
    if (IsEqualIID(riid, kIID_IUnknown) || IsEqualIID(riid, kIID_ITfEditSession)) {
        *ppvObj = static_cast<ITfEditSession*>(this);
        AddRef();
        return S_OK;
    }
    return E_NOINTERFACE;
}

STDMETHODIMP CEditSession::DoEditSession(TfEditCookie ec) {
    if (!m_callback) {
        return E_FAIL;
    }
    HRESULT hr = E_FAIL;
    try {
        hr = m_callback(ec);
    } catch (...) {
        // 编辑回调内不允许异常穿过 COM 边界。
        hr = E_FAIL;
    }
    return hr;
}

}  // namespace slimeworks
