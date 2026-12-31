@echo off
rem SlimeWorks Windows 剪切板桥（x86）构建脚本
rem 产物：out\x86\SlimeWorksClipboard.dll、out\x86\SlimeWorksClipboard.lib、out\x86\ClipboardProbe.exe
rem 说明：32 位 DLL 用于 32 位宿主进程直接加载桥接；若只通过 64 位 Flutter Runner 的 MethodChannel 访问剪切板，
rem       部署 x64 产物即可（Dart/Flutter Windows 桌面端只有 64 位 Runner）。
rem 注意：本脚本未在 Windows 上实际执行验证（编写环境为 macOS）。
setlocal enabledelayedexpansion
chcp 65001 >nul
pushd "%~dp0"

set "OUTDIR=out\x86"

call :find_vcvars
if not defined VCVARS (
    echo [错误] 未找到 Visual Studio 的 vcvarsall.bat。
    echo        请安装 Visual Studio 2019/2022 或 Build Tools，并勾选“使用 C++ 的桌面开发”。
    popd & exit /b 1
)
echo [信息] 编译环境: !VCVARS!
call "!VCVARS!" x86
if errorlevel 1 (
    echo [错误] 初始化 x86 编译环境失败。
    popd & exit /b 1
)
if not exist "!OUTDIR!" mkdir "!OUTDIR!"
if not exist "!OUTDIR!\probe" mkdir "!OUTDIR!\probe"

echo [步骤 1/2] 构建 SlimeWorksClipboard.dll
cl /nologo /std:c++17 /utf-8 /EHsc /MT /O2 /GL /GS /W4 /WX- /DNDEBUG /DSW_CLIPBOARD_EXPORTS /DNOMINMAX /DWIN32_LEAN_AND_MEAN /D_CRT_SECURE_NO_WARNINGS /Iinclude /Fo!OUTDIR!\ /Fe!OUTDIR!\SlimeWorksClipboard.dll /LD src\ClipboardBridge.cpp src\ClipboardFormats.cpp /link /DLL /SUBSYSTEM:WINDOWS /MACHINE:X86 /LTCG /OPT:REF /OPT:ICF /INCREMENTAL:NO /IMPLIB:!OUTDIR!\SlimeWorksClipboard.lib /PDB:!OUTDIR!\SlimeWorksClipboard.pdb user32.lib advapi32.lib
if errorlevel 1 (
    echo [错误] SlimeWorksClipboard.dll 编译或链接失败。
    popd & exit /b 1
)

echo [步骤 2/2] 构建手动验收工具 ClipboardProbe.exe
cl /nologo /std:c++17 /utf-8 /EHsc /MT /O2 /GS /W4 /WX- /DNDEBUG /DUNICODE /D_UNICODE /DNOMINMAX /DWIN32_LEAN_AND_MEAN /D_CRT_SECURE_NO_WARNINGS /Iinclude /Fo!OUTDIR!\probe\ /Fe!OUTDIR!\ClipboardProbe.exe tools\ClipboardProbe.cpp /link /SUBSYSTEM:CONSOLE /MACHINE:X86 !OUTDIR!\SlimeWorksClipboard.lib user32.lib
if errorlevel 1 (
    echo [错误] ClipboardProbe.exe 编译或链接失败（DLL 已生成）。
    popd & exit /b 1
)

if not exist "!OUTDIR!\SlimeWorksClipboard.dll" (
    echo [错误] 未找到预期产物 !OUTDIR!\SlimeWorksClipboard.dll
    popd & exit /b 1
)
echo [完成] 已生成 !OUTDIR!\SlimeWorksClipboard.dll 与 !OUTDIR!\ClipboardProbe.exe
popd
endlocal
exit /b 0

:find_vcvars
set "VCVARS="
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if exist "!VSWHERE!" (
    for /f "usebackq delims=" %%i in (`"!VSWHERE!" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2^>nul`) do set "VSINSTALL=%%i"
    if defined VSINSTALL if exist "!VSINSTALL!\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=!VSINSTALL!\VC\Auxiliary\Build\vcvarsall.bat"
)
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvarsall.bat"
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvarsall.bat"
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvarsall.bat"
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvarsall.bat"
if not defined VCVARS if exist "%ProgramFiles(x86)%\Microsoft Visual Studio\2019\Community\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=%ProgramFiles(x86)%\Microsoft Visual Studio\2019\Community\VC\Auxiliary\Build\vcvarsall.bat"
if not defined VCVARS if exist "%ProgramFiles(x86)%\Microsoft Visual Studio\2019\Professional\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=%ProgramFiles(x86)%\Microsoft Visual Studio\2019\Professional\VC\Auxiliary\Build\vcvarsall.bat"
if not defined VCVARS if exist "%ProgramFiles(x86)%\Microsoft Visual Studio\2019\BuildTools\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=%ProgramFiles(x86)%\Microsoft Visual Studio\2019\BuildTools\VC\Auxiliary\Build\vcvarsall.bat"
exit /b 0
