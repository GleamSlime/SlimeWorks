// TSF 文本服务注册 / 注销（由 DllRegisterServer / DllUnregisterServer 调用，regsvr32 触发）
#pragma once

#include <windows.h>

namespace slimeworks {

/// 注册 COM 类键 + CTF 文本服务 CLSID + zh-CN 全拼语言配置（ITfInputProcessorProfileMgr::RegisterProfile）。
HRESULT RegisterTextService();

/// 反向注销：语言配置、TIP 类别、COM 类键。
HRESULT UnregisterTextService();

}  // namespace slimeworks
