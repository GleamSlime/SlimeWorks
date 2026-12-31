@echo off
rem SlimeWorks TSF 文本服务（x64）构建脚本
rem 用法：在“x64 Native Tools 命令提示符”或普通 cmd 中运行 build_x64.bat
rem 产物：out\x64\SlimeWorksTSF64.dll（以及 .lib / .exp 导入导出中间文件）
rem 注意：本脚本未在 Windows 上实际执行验证（编写环境为 macOS），首次使用请按 README 核对编译输出。
setlocal enabledelayedexpansion
chcp 65001 >nul
pushd "%~dp0"

set "OUTDIR=out\x64"
set "DLLNAME=SlimeWorksTSF64.dll"
set "DEFFILE=src\SlimeWorksTSF64.def"

call :find_vcvars
if not defined VCVARS (
    echo [错误] 未找到 Visual Studio 的 vcvarsall.bat。
    echo        请安装 Visual Studio 2019/2022 或 Build Tools，并勾选“使用 C++ 的桌面开发”。
    popd & exit /b 1
)
echo [信息] 编译环境: !VCVARS!
call "!VCVARS!" x64
if errorlevel 1 (
    echo [错误] 初始化 x64 编译环境失败。
    popd & exit /b 1
)

if not exist "!OUTDIR!" mkdir "!OUTDIR!"

cl /nologo /std:c++17 /utf-8 /EHsc /MT /O2 /GL /GS /W4 /WX- /DNDEBUG /DUNICODE /D_UNICODE /DWIN32 /D_WINDOWS /D_USRDLL /DNOMINMAX /DWIN32_LEAN_AND_MEAN /D_CRT_SECURE_NO_WARNINGS /Fo!OUTDIR!\ /Fe!OUTDIR!\!DLLNAME! /LD src\DllMain.cpp src\ServerRegistration.cpp src\SlimeGuids.cpp src\TextService.cpp src\EditSession.cpp src\DisplayAttribute.cpp src\CandidateWindow.cpp src\Theme.cpp src\MiniJson.cpp src\PinyinEngine.cpp src\PlatformUtil.cpp src\Log.cpp /link /DEF:!DEFFILE! /SUBSYSTEM:WINDOWS /MACHINE:X64 /LTCG /OPT:REF /OPT:ICF /INCREMENTAL:NO /IMPLIB:!OUTDIR!\SlimeWorksTSF64.lib /PDB:!OUTDIR!\SlimeWorksTSF64.pdb ole32.lib oleaut32.lib advapi32.lib user32.lib gdi32.lib gdiplus.lib
if errorlevel 1 (
    echo [错误] 编译或链接失败，请查看上方编译器输出。
    popd & exit /b 1
)
if not exist "!OUTDIR!\!DLLNAME!" (
    echo [错误] 未找到预期产物 !OUTDIR!\!DLLNAME!
    popd & exit /b 1
)
echo [完成] 已生成 !OUTDIR!\!DLLNAME!
echo        下一步：管理员身份运行 register.bat 完成 x64/x86 注册。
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
