// TSF 显示属性提供者实现
//
// 说明：候选窗自绘已经覆盖了主要视觉反馈，本模块属于“可选增强”：
// 组合文本在应用内的显示样式（虚线点状下划线 + 默认文字色）由 TSF 显示属性管理器
// 按 GUID 查询本对象；即使系统未采用该属性，输入与候选窗也不受影响。
#include "DisplayAttribute.h"

#include <oleauto.h>

#include <new>

#include "SlimeGuids.h"

namespace slimeworks {
namespace {

constexpr wchar_t kDisplayAttributeDesc[] = L"SlimeWorks 组合文本";

}  // namespace

class CDisplayAttributeInfo final : public ITfDisplayAttributeInfo {
public:
    CDisplayAttributeInfo() { Reset(); }

    // IUnknown
    STDMETHODIMP QueryInterface(REFIID riid, void** ppvObj) override {
        if (ppvObj == nullptr) {
            return E_INVALIDARG;
        }
        *ppvObj = nullptr;
        if (IsEqualIID(riid, kIID_IUnknown) || IsEqualIID(riid, kIID_ITfDisplayAttributeInfo)) {
            *ppvObj = static_cast<ITfDisplayAttributeInfo*>(this);
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return static_cast<ULONG>(InterlockedIncrement(&m_cRef)); }
    STDMETHODIMP_(ULONG) Release() override {
        const LONG remaining = InterlockedDecrement(&m_cRef);
        if (remaining == 0) {
            delete this;
        }
        return static_cast<ULONG>(remaining);
    }

    // ITfDisplayAttributeInfo
    STDMETHODIMP GetGUID(GUID* pguid) override {
        if (pguid == nullptr) {
            return E_INVALIDARG;
        }
        *pguid = kGUID_SlimeWorksDisplayAttributePreedit;
        return S_OK;
    }
    STDMETHODIMP GetDescription(BSTR* pbstrDesc) override {
        if (pbstrDesc == nullptr) {
            return E_INVALIDARG;
        }
        *pbstrDesc = SysAllocString(kDisplayAttributeDesc);
        return *pbstrDesc != nullptr ? S_OK : E_OUTOFMEMORY;
    }
    STDMETHODIMP GetAttributeInfo(TF_DISPLAYATTRIBUTE* pda) override {
        if (pda == nullptr) {
            return E_INVALIDARG;
        }
        *pda = m_attribute;
        return S_OK;
    }
    STDMETHODIMP SetAttributeInfo(const TF_DISPLAYATTRIBUTE* pda) override {
        if (pda == nullptr) {
            return E_INVALIDARG;
        }
        m_attribute = *pda;
        return S_OK;
    }
    STDMETHODIMP Reset() override {
        ZeroMemory(&m_attribute, sizeof(m_attribute));
        m_attribute.crText.type = TF_CT_NONE;
        m_attribute.crBk.type = TF_CT_NONE;
        m_attribute.lsStyle = TF_LS_DOT;  // 虚线点状下划线
        m_attribute.fBoldLine = FALSE;
        m_attribute.crLine.type = TF_CT_NONE;
        m_attribute.bAttr = TF_ATTR_INPUT;
        return S_OK;
    }

private:
    ~CDisplayAttributeInfo() = default;
    LONG m_cRef = 1;
    TF_DISPLAYATTRIBUTE m_attribute = {};
};

class CEnumTfDisplayAttributeInfo final : public IEnumTfDisplayAttributeInfo {
public:
    explicit CEnumTfDisplayAttributeInfo(ULONG index) : m_index(index) {}

    STDMETHODIMP QueryInterface(REFIID riid, void** ppvObj) override {
        if (ppvObj == nullptr) {
            return E_INVALIDARG;
        }
        *ppvObj = nullptr;
        if (IsEqualIID(riid, kIID_IUnknown) || IsEqualIID(riid, kIID_IEnumTfDisplayAttributeInfo)) {
            *ppvObj = static_cast<IEnumTfDisplayAttributeInfo*>(this);
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return static_cast<ULONG>(InterlockedIncrement(&m_cRef)); }
    STDMETHODIMP_(ULONG) Release() override {
        const LONG remaining = InterlockedDecrement(&m_cRef);
        if (remaining == 0) {
            delete this;
        }
        return static_cast<ULONG>(remaining);
    }

    STDMETHODIMP Clone(IEnumTfDisplayAttributeInfo** ppEnum) override {
        if (ppEnum == nullptr) {
            return E_INVALIDARG;
        }
        *ppEnum = new (std::nothrow) CEnumTfDisplayAttributeInfo(m_index);
        return *ppEnum != nullptr ? S_OK : E_OUTOFMEMORY;
    }
    STDMETHODIMP Next(ULONG ulCount, ITfDisplayAttributeInfo** rgInfo, ULONG* pcFetched) override {
        if (rgInfo == nullptr) {
            return E_INVALIDARG;
        }
        if (pcFetched != nullptr) {
            *pcFetched = 0;
        }
        if (ulCount == 0) {
            return S_OK;
        }
        ULONG fetched = 0;
        while (fetched < ulCount && m_index == 0) {
            ITfDisplayAttributeInfo* info = CreateSlimeWorksDisplayAttributeInfo();
            if (info == nullptr) {
                break;
            }
            rgInfo[fetched] = info;
            ++fetched;
            m_index = 1;  // 只有一个元素，越过后到达末尾
        }
        if (pcFetched != nullptr) {
            *pcFetched = fetched;
        }
        return fetched == ulCount ? S_OK : S_FALSE;
    }
    STDMETHODIMP Reset() override {
        m_index = 0;
        return S_OK;
    }
    STDMETHODIMP Skip(ULONG ulCount) override {
        m_index += ulCount;
        if (m_index > 1) {
            m_index = 1;
        }
        return S_OK;
    }

private:
    ~CEnumTfDisplayAttributeInfo() = default;
    LONG m_cRef = 1;
    ULONG m_index = 0;  // 0 = 指向唯一元素；>=1 表示已到末尾
};

ITfDisplayAttributeInfo* CreateSlimeWorksDisplayAttributeInfo() {
    return new (std::nothrow) CDisplayAttributeInfo();
}

IEnumTfDisplayAttributeInfo* CreateSlimeWorksDisplayAttributeEnumerator() {
    return new (std::nothrow) CEnumTfDisplayAttributeInfo(0);
}

}  // namespace slimeworks
