// DLL 模块级共享状态（模块句柄与 COM 对象/服务器锁计数）
#pragma once

#include <windows.h>

// DLL 模块句柄（DllMain 在 DLL_PROCESS_ATTACH 时赋值）。
extern HINSTANCE g_hInst;

// COM 对象与 IClassFactory::LockServer 的存活计数；DllCanUnloadNow 据此判断。
LONG ModuleAddRef();
LONG ModuleRelease();
LONG ModuleLockServer(BOOL lock);
