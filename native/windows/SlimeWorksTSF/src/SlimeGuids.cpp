// 通过 INITGUID 在单个编译单元中实例化 SlimeGuids.h 里的全部 GUID。
//
// 注意：必须在首次包含 guiddef.h（会随 windows.h 等间接包含）之前定义 INITGUID，
// 这样 DEFINE_GUID 才会展开为带 __declspec(selectany) 的定义，而不是仅声明。
// 该编译单元中 SDK 头文件里的其它 DEFINE_GUID 也会一并成为 selectany 定义，
// 与 uuid.lib 中同名符号重复时由链接器按 COMDAT 取一份，不会产生 LNK2005。
#define INITGUID
#include <initguid.h>

#include <windows.h>
#include <objbase.h>

#include "SlimeGuids.h"
