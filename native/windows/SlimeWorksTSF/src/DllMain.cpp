// SlimeWorks TSF 文本服务 DLL 入口与 COM 类工厂
//
// 导出函数（见 SlimeWorksTSF64.def / SlimeWorksTSF32.def）：
//   DllCanUnloadNow、DllGetClassObject、DllRegisterServer、DllUnregisterServer
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <objbase.h>

#include <new>

#include "DllModule.h"
#include "Log.h"
#include "ServerRegistration.h"
#include "SlimeGuids.h"
#include "TextService.h"

HINSTANCE g_hInst = nullptr;

namespace {

// 存活的 CTextService 对象数与 IClassFactory::LockServer 计数：均为 0 时 DLL 可卸载。
LONG g_cObjectCount = 0;
LONG g_cLockCount = 0;

class CClassFactory final : public IClassFactory {
public:
    CClassFactory() = default;

    // IUnknown
    STDMETHODIMP QueryInterface(REFIID riid, void** ppvObj) override {
        if (ppvObj == nullptr) {
            return E_INVALIDARG;
        }
        *ppvObj = nullptr;
        if (IsEqualIID(riid, kIID_IUnknown) || IsEqualIID(riid, kIID_IClassFactory)) {
            *ppvObj = static_cast<IClassFactory*>(this);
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

    // IClassFactory
    STDMETHODIMP CreateInstance(IUnknown* pUnkOuter, REFIID riid, void** ppvObj) override {
        if (ppvObj == nullptr) {
            return E_INVALIDARG;
        }
        *ppvObj = nullptr;
        if (pUnkOuter != nullptr) {
            return CLASS_E_NOAGGREGATION;
        }
        CTextService* service = new (std::nothrow) CTextService();
        if (service == nullptr) {
            return E_OUTOFMEMORY;
        }
        const HRESULT hr = service->QueryInterface(riid, ppvObj);
        service->Release();
        return hr;
    }
    STDMETHODIMP LockServer(BOOL fLock) override {
        ModuleLockServer(fLock);
        return S_OK;
    }

private:
    ~CClassFactory() = default;
    LONG m_cRef = 1;
};

}  // namespace

LONG ModuleAddRef() {
    return InterlockedIncrement(&g_cObjectCount);
}

LONG ModuleRelease() {
    return InterlockedDecrement(&g_cObjectCount);
}

LONG ModuleLockServer(BOOL lock) {
    if (lock) {
        return InterlockedIncrement(&g_cLockCount);
    }
    return InterlockedDecrement(&g_cLockCount);
}

extern "C" BOOL APIENTRY DllMain(HMODULE hModule, DWORD reason, LPVOID /*reserved*/) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_hInst = hModule;
        DisableThreadLibraryCalls(hModule);
    }
    return TRUE;
}

// 返回 S_OK 表示可以卸载；S_FALSE 表示仍有对象或服务器锁。
STDAPI DllCanUnloadNow() {
    return (g_cObjectCount == 0 && g_cLockCount == 0) ? S_OK : S_FALSE;
}

STDAPI DllGetClassObject(REFCLSID rclsid, REFIID riid, LPVOID* ppv) {
    if (ppv == nullptr) {
        return E_INVALIDARG;
    }
    *ppv = nullptr;
    if (!IsEqualCLSID(rclsid, kCLSID_SlimeWorksTextService)) {
        return CLASS_E_CLASSNOTAVAILABLE;
    }
    CClassFactory* factory = new (std::nothrow) CClassFactory();
    if (factory == nullptr) {
        return E_OUTOFMEMORY;
    }
    const HRESULT hr = factory->QueryInterface(riid, ppv);
    factory->Release();
    return hr;
}

STDAPI DllRegisterServer() {
    return slimeworks::RegisterTextService();
}

STDAPI DllUnregisterServer() {
    return slimeworks::UnregisterTextService();
}
