// 通过 INITGUID 在单个编译单元中实例化 SlimeGuids.h 里的全部 GUID。
//
// 先包含 <windows.h> 再定义 INITGUID，避免 SDK 头里其它 DEFINE_GUID 被一并展开成定义；
// 这样只有 SlimeGuids.h 中的 k* GUID 在本编译单元生成 DECLSPEC_SELECTANY 定义。
#include <windows.h>
#define INITGUID
#include <initguid.h>

#include "SlimeGuids.h"
