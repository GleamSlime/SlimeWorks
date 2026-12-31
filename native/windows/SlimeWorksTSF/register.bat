@echo off
rem SlimeWorks TSF 文本服务注册脚本
rem 用法：右键“以管理员身份运行”（写 HKLM 与 CTF 需要机器级管理员权限）
rem 前置：已运行 build_x64.bat 和 build_x86.bat，存在 out\x64\SlimeWorksTSF64.dll 与 out\x86\SlimeWorksTSF32.dll
rem 注意：本脚本未在 Windows 上实际执行验证（编写环境为 macOS）。
setlocal enabledelayedexpansion
chcp 65001 >nul
pushd "%~dp0"

rem —— 管理员权限检查 ——
net session >nul 2>&1
if errorlevel 1 (
    echo [错误] 需要管理员权限：请右键 register.bat 选择“以管理员身份运行”。
    popd & exit /b 1
)

set "IS64=0"
if /i "%PROCESSOR_ARCHITECTURE%"=="AMD64" set "IS64=1"
if /i "%PROCESSOR_ARCHITEW6432%"=="AMD64" set "IS64=1"

set "FAILED=0"

rem —— x64（仅 64 位 Windows）——
if "!IS64!"=="1" (
    set "DLL64=%~dp0out\x64\SlimeWorksTSF64.dll"
    if exist "!DLL64!" (
        echo [信息] 注册 x64: !DLL64!
        "%SystemRoot%\System32\regsvr32.exe" /s "!DLL64!"
        if errorlevel 1 (
            echo [错误] x64 注册失败（regsvr32 返回非零）。请确认已运行 build_x64.bat，并查看 %LOCALAPPDATA%\SlimeWorks\ime\logs\tsf.log。
            set "FAILED=1"
        ) else (
            echo [成功] x64 注册完成。
        )
    ) else (
        echo [错误] 未找到 !DLL64!，请先运行 build_x64.bat。
        set "FAILED=1"
    )
) else (
    echo [提示] 当前系统不是 64 位 Windows，跳过 x64 组件。
)

rem —— x86（64 位系统上必须用 SysWOW64\regsvr32 写入 32 位注册表视图与 32 位 CTF）——
set "REG32=%SystemRoot%\System32\regsvr32.exe"
if exist "%SystemRoot%\SysWOW64\regsvr32.exe" set "REG32=%SystemRoot%\SysWOW64\regsvr32.exe"
set "DLL32=%~dp0out\x86\SlimeWorksTSF32.dll"
if exist "!DLL32!" (
    echo [信息] 注册 x86: !DLL32!
    "!REG32!" /s "!DLL32!"
    if errorlevel 1 (
        echo [错误] x86 注册失败（regsvr32 返回非零）。请确认已运行 build_x86.bat，并查看 %LOCALAPPDATA%\SlimeWorks\ime\logs\tsf.log。
        set "FAILED=1"
    ) else (
        echo [成功] x86 注册完成。
    )
) else (
    echo [提示] 未找到 !DLL32!，跳过 x86 注册（32 位应用将无法使用本输入法）。
)

if "!FAILED!"=="1" (
    echo [结果] 注册未全部成功，请根据上述错误提示排查。
    popd & exit /b 1
)
echo [结果] 注册完成。请在“设置 → 时间和语言 → 语言 → 中文(简体) → 选项 → 添加键盘”中选择“SlimeWorks 拼音”。
echo        若列表中未立即出现，请注销并重新登录 Windows 后重试。
popd
endlocal
exit /b 0
