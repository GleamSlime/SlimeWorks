// TSF 文本服务注册 / 注销实现
//
// 注册内容（全部使用本 DLL 所在位数对应的注册表视图：x64 写 64 位视图，
// x86 通过 32 位 regsvr32 写入 WOW6432Node 与 32 位 CTF）：
//   1) HKLM\SOFTWARE\Classes\CLSID\{clsid}（默认值=显示名）
//      └ InprocServer32（默认值=DLL 完整路径，ThreadingModel=Apartment）
//   2) CTF：ITfInputProcessorProfiles::Register(clsid)
//           ITfInputProcessorProfileMgr::RegisterProfile(clsid, zh-CN, profileGuid, "SlimeWorks 拼音", …)
//           （失败时回退 ITfInputProcessorProfiles::AddLanguageProfile）
//   3) 类别：GUID_TFCAT_TIP_KEYBOARD、GUID_TFCAT_DISPLAYATTRIBUTEPROVIDER
// 需要管理员权限（HKLM 与 CTF 均为机器级）；失败时返回错误码，由 regsvr32 / 脚本回显。
#include "ServerRegistration.h"

#include <objbase.h>

#include <cwchar>
#include <string>

#include "ComPtr.h"
#include "Log.h"
#include "PlatformUtil.h"
#include "SlimeGuids.h"

namespace slimeworks {
namespace {

/// 注册/注销期间的 COM 初始化守卫（regsvr32 宿主可能已初始化 COM）。
class ComApartment final {
public:
    ComApartment() {
        const HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        m_shouldUninitialize = SUCCEEDED(hr);
    }
    ~ComApartment() {
        if (m_shouldUninitialize) {
            CoUninitialize();
        }
    }
    ComApartment(const ComApartment&) = delete;
    ComApartment& operator=(const ComApartment&) = delete;

private:
    bool m_shouldUninitialize = false;
};

std::wstring GuidToString(REFGUID guid) {
    wchar_t buffer[64] = {};
    if (StringFromGUID2(guid, buffer, static_cast<int>(sizeof(buffer) / sizeof(buffer[0]))) <= 0) {
        return std::wstring();
    }
    return std::wstring(buffer);
}

/// 写入 REG_SZ 值；valueName 为 nullptr 表示键的默认值。
LONG SetRegistryString(HKEY root, const std::wstring& subKey, const wchar_t* valueName, const std::wstring& data) {
    HKEY key = nullptr;
    LONG rc = RegCreateKeyExW(root, subKey.c_str(), 0, nullptr, 0, KEY_WRITE, nullptr, &key, nullptr);
    if (rc != ERROR_SUCCESS) {
        return rc;
    }
    rc = RegSetValueExW(key, valueName, 0, REG_SZ, reinterpret_cast<const BYTE*>(data.c_str()),
                        static_cast<DWORD>((data.size() + 1) * sizeof(wchar_t)));
    RegCloseKey(key);
    return rc;
}

HRESULT RegisterComServerKeys(const std::wstring& modulePath) {
    const std::wstring clsid = GuidToString(kCLSID_SlimeWorksTextService);
    if (clsid.empty()) {
        return E_FAIL;
    }
    const std::wstring base = L"SOFTWARE\\Classes\\CLSID\\" + clsid;
    LONG rc = SetRegistryString(HKEY_LOCAL_MACHINE, base, nullptr, kSlimeWorksTextServiceName);
    if (rc != ERROR_SUCCESS) {
        return HRESULT_FROM_WIN32(rc);
    }
    rc = SetRegistryString(HKEY_LOCAL_MACHINE, base + L"\\InprocServer32", nullptr, modulePath);
    if (rc != ERROR_SUCCESS) {
        return HRESULT_FROM_WIN32(rc);
    }
    rc = SetRegistryString(HKEY_LOCAL_MACHINE, base + L"\\InprocServer32", L"ThreadingModel", L"Apartment");
    if (rc != ERROR_SUCCESS) {
        return HRESULT_FROM_WIN32(rc);
    }
    return S_OK;
}

/// 注册 TIP 类别；属于增强项，失败只记录警告。
void RegisterCategories() {
    ComPtr<ITfCategoryMgr> categoryMgr;
    const HRESULT hr = CoCreateInstance(kCLSID_TF_CategoryMgr, nullptr, CLSCTX_INPROC_SERVER, kIID_ITfCategoryMgr,
                                        categoryMgr.PutVoid());
    if (FAILED(hr) || !categoryMgr) {
        SW_LOG_WARN(L"创建类别管理器失败 hr=0x%08X（跳过 TIP 类别注册）", static_cast<unsigned>(hr));
        return;
    }
    // 键盘输入处理器类别：rguid 填 TIP 自身的 CLSID。
    HRESULT hrCat = categoryMgr->RegisterCategory(kCLSID_SlimeWorksTextService, kGUID_TFCAT_TIP_KEYBOARD,
                                                  kCLSID_SlimeWorksTextService);
    if (FAILED(hrCat)) {
        SW_LOG_WARN(L"注册 TIP_KEYBOARD 类别失败 hr=0x%08X", static_cast<unsigned>(hrCat));
    }
    // 显示属性提供者类别（组合文本下划线样式，可选增强）。
    hrCat = categoryMgr->RegisterCategory(kCLSID_SlimeWorksTextService, kGUID_TFCAT_DISPLAYATTRIBUTEPROVIDER,
                                          kIID_ITfDisplayAttributeProvider);
    if (FAILED(hrCat)) {
        SW_LOG_WARN(L"注册 DISPLAYATTRIBUTEPROVIDER 类别失败 hr=0x%08X", static_cast<unsigned>(hrCat));
    }
}

void UnregisterCategories() {
    ComPtr<ITfCategoryMgr> categoryMgr;
    if (FAILED(CoCreateInstance(kCLSID_TF_CategoryMgr, nullptr, CLSCTX_INPROC_SERVER, kIID_ITfCategoryMgr,
                                categoryMgr.PutVoid())) ||
        !categoryMgr) {
        return;
    }
    categoryMgr->UnregisterCategory(kCLSID_SlimeWorksTextService, kGUID_TFCAT_TIP_KEYBOARD,
                                    kCLSID_SlimeWorksTextService);
    categoryMgr->UnregisterCategory(kCLSID_SlimeWorksTextService, kGUID_TFCAT_DISPLAYATTRIBUTEPROVIDER,
                                    kIID_ITfDisplayAttributeProvider);
}

}  // namespace

HRESULT RegisterTextService() {
    const std::wstring modulePath = GetModuleFilePath();
    if (modulePath.empty()) {
        SW_LOG_ERROR(L"注册失败：无法获取 DLL 路径");
        return E_FAIL;
    }
    ComApartment com;

    HRESULT hr = RegisterComServerKeys(modulePath);
    if (FAILED(hr)) {
        SW_LOG_ERROR(L"写入 COM 类注册表失败 hr=0x%08X（需要管理员权限？）", static_cast<unsigned>(hr));
        return hr;
    }

    // 1) 向 CTF 注册文本服务 CLSID。
    ComPtr<ITfInputProcessorProfiles> profiles;
    hr = CoCreateInstance(kCLSID_TF_InputProcessorProfiles, nullptr, CLSCTX_INPROC_SERVER, kIID_ITfInputProcessorProfiles,
                          profiles.PutVoid());
    if (FAILED(hr) || !profiles) {
        SW_LOG_ERROR(L"创建 ITfInputProcessorProfiles 失败 hr=0x%08X", static_cast<unsigned>(hr));
        return FAILED(hr) ? hr : E_NOINTERFACE;
    }
    hr = profiles->Register(kCLSID_SlimeWorksTextService);
    if (FAILED(hr)) {
        SW_LOG_ERROR(L"ITfInputProcessorProfiles::Register 失败 hr=0x%08X", static_cast<unsigned>(hr));
        return hr;
    }

    // 2) 注册 zh-CN 全拼语言配置：优先 ITfInputProcessorProfileMgr::RegisterProfile，
    //    失败时回退旧接口 AddLanguageProfile（兼容旧系统 / 旧 CTF 实现）。
    HRESULT hrProfile = E_FAIL;
    ComPtr<ITfInputProcessorProfileMgr> profileMgr;
    hr = CoCreateInstance(kCLSID_TF_InputProcessorProfiles, nullptr, CLSCTX_INPROC_SERVER, kIID_ITfInputProcessorProfileMgr,
                          profileMgr.PutVoid());
    const wchar_t* const kEmptyIcon = L"";
    if (SUCCEEDED(hr) && profileMgr) {
        // RegisterProfile 参数（与 msctf.idl 一致）：
        //   clsid, langid, guidProfile, 描述, 描述长度, 图标路径, 图标路径长度, 图标索引,
        //   替代 HKL, 首选布局, 默认启用, 保留标志
        hrProfile = profileMgr->RegisterProfile(kCLSID_SlimeWorksTextService, kSlimeWorksLangId, kGUID_SlimeWorksProfile,
                                                kSlimeWorksProfileDesc,
                                                static_cast<ULONG>(wcslen(kSlimeWorksProfileDesc)), kEmptyIcon, 0, 0,
                                                nullptr, 0, TRUE, 0);
    }
    if (FAILED(hrProfile)) {
        SW_LOG_WARN(L"RegisterProfile 失败 hr=0x%08X，回退 AddLanguageProfile", static_cast<unsigned>(hrProfile));
        hrProfile = profiles->AddLanguageProfile(kCLSID_SlimeWorksTextService, kSlimeWorksLangId, kGUID_SlimeWorksProfile,
                                                 kSlimeWorksProfileDesc,
                                                 static_cast<ULONG>(wcslen(kSlimeWorksProfileDesc)), nullptr, 0, 0);
    }
    if (FAILED(hrProfile)) {
        SW_LOG_ERROR(L"注册语言配置失败 hr=0x%08X", static_cast<unsigned>(hrProfile));
        return hrProfile;
    }

    // 3) TIP 类别（非致命）。
    RegisterCategories();

    SW_LOG_INFO(L"文本服务注册成功 module=%s", modulePath.c_str());
    return S_OK;
}

HRESULT UnregisterTextService() {
    ComApartment com;

    // 1) 注销语言配置与 CTF 注册（配置不存在时的失败可忽略）。
    ComPtr<ITfInputProcessorProfileMgr> profileMgr;
    if (SUCCEEDED(CoCreateInstance(kCLSID_TF_InputProcessorProfiles, nullptr, CLSCTX_INPROC_SERVER,
                                   kIID_ITfInputProcessorProfileMgr, profileMgr.PutVoid())) &&
        profileMgr) {
        profileMgr->UnregisterProfile(kCLSID_SlimeWorksTextService, kSlimeWorksLangId, kGUID_SlimeWorksProfile, 0);
    }
    ComPtr<ITfInputProcessorProfiles> profiles;
    if (SUCCEEDED(CoCreateInstance(kCLSID_TF_InputProcessorProfiles, nullptr, CLSCTX_INPROC_SERVER,
                                   kIID_ITfInputProcessorProfiles, profiles.PutVoid())) &&
        profiles) {
        profiles->RemoveLanguageProfile(kCLSID_SlimeWorksTextService, kSlimeWorksLangId, kGUID_SlimeWorksProfile);
        profiles->Unregister(kCLSID_SlimeWorksTextService);
    }

    // 2) 注销类别。
    UnregisterCategories();

    // 3) 删除 COM 类注册表项。
    const std::wstring clsid = GuidToString(kCLSID_SlimeWorksTextService);
    HRESULT hr = S_OK;
    if (!clsid.empty()) {
        const std::wstring base = L"SOFTWARE\\Classes\\CLSID\\" + clsid;
        const LONG rc = RegDeleteTreeW(HKEY_LOCAL_MACHINE, base.c_str());
        if (rc != ERROR_SUCCESS && rc != ERROR_FILE_NOT_FOUND && rc != ERROR_PATH_NOT_FOUND) {
            SW_LOG_WARN(L"删除 COM 类注册表项失败 rc=%ld（需要管理员权限？）", rc);
            hr = HRESULT_FROM_WIN32(rc);
        }
    }
    SW_LOG_INFO(L"文本服务注销完成 hr=0x%08X", static_cast<unsigned>(hr));
    return hr;
}

}  // namespace slimeworks
