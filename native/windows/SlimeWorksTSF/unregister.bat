@echo off
rem SlimeWorks TSF 文本服务卸载脚本
rem 用法：右键“以管理员身份运行”。需保留 out\x64 / out\x86 下的 DLL（regsvr32 需要加载它们执行 DllUnregisterServer）。
rem 注意：本脚本未在 Windows 上实际执行验证（编写环境为 macOS）。
setlocal enabledelayedexpansion
chcp 65001 >nul
pushd "%~dp0"

rem —— 管理员权限检查 ——
net session >nul 2>&1
if errorlevel 1 (
    echo [错误] 需要管理员权限：请右键 unregister.bat 选择“以管理员身份运行”。
    popd & exit /b 1
)

set "IS64=0"
if /i "%PROCESSOR_ARCHITECTURE%"=="AMD64" set "IS64=1"
if /i "%PROCESSOR_ARCHITEW6432%"=="AMD64" set "IS64=1"

set "FAILED=0"

rem —— x64 ——
if "!IS64!"=="1" (
    set "DLL64=%~dp0out\x64\SlimeWorksTSF64.dll"
    if exist "!DLL64!" (
        echo [信息] 注销 x64: !DLL64!
        "%SystemRoot%\System32\regsvr32.exe" /s /u "!DLL64!"
        if errorlevel 1 (
            echo [错误] x64 注销失败（regsvr32 返回非零）。
            set "FAILED=1"
        ) else (
            echo [成功] x64 注销完成。
        )
    ) else (
        echo [错误] 未找到 !DLL64!，无法调用 DllUnregisterServer。请恢复 out\x64 下的 DLL 后重试。
        set "FAILED=1"
    )
)

rem —— x86 ——
set "REG32=%SystemRoot%\System32\regsvr32.exe"
if exist "%SystemRoot%\SysWOW64\regsvr32.exe" set "REG32=%SystemRoot%\SysWOW64\regsvr32.exe"
set "DLL32=%~dp0out\x86\SlimeWorksTSF32.dll"
if exist "!DLL32!" (
    echo [信息] 注销 x86: !DLL32!
    "!REG32!" /s /u "!DLL32!"
    if errorlevel 1 (
        echo [错误] x86 注销失败（regsvr32 返回非零）。
        set "FAILED=1"
    ) else (
        echo [成功] x86 注销完成。
    )
) else (
    echo [提示] 未找到 !DLL32!，跳过 x86 注销。
)

if "!FAILED!"=="1" (
    echo [结果] 注销未全部成功，请根据上述错误提示排查。
    popd & exit /b 1
)
echo [结果] 注销完成。若输入法列表中仍有“SlimeWorks 拼音”，注销并重新登录 Windows 后会消失。
echo        用户配置与日志位于 %%APPDATA%%\SlimeWorks\ime 与 %%LOCALAPPDATA%%\SlimeWorks\ime，本脚本不会删除。
popd
endlocal
exit /b 0
