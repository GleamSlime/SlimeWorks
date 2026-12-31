cmake_minimum_required(VERSION 3.20)
project(SlimeWorksTSF LANGUAGES CXX)

# SlimeWorks TSF 文本服务（可选 CMake 构建；主路径为 build_x64.bat / build_x86.bat）。
# 用法（Windows + MSVC）：
#   cmake -S . -B build\x64 -A x64
#   cmake --build build\x64 --config Release
#   cmake -S . -B build\x86 -A Win32
#   cmake --build build\x86 --config Release
# 产物输出到本目录 out\x64\SlimeWorksTSF64.dll 或 out\x86\SlimeWorksTSF32.dll。
# 注意：本工程未在 Windows 上实际配置/编译验证（编写环境为 macOS）。

if(NOT WIN32)
  message(FATAL_ERROR "SlimeWorksTSF 是 Windows MSVC 工程；macOS/Linux 仅保存源码，请到 Windows 上构建。")
endif()
if(NOT MSVC)
  message(FATAL_ERROR "SlimeWorksTSF 使用 MSVC 专有编译选项（/utf-8 /MT 等），请使用 MSVC 工具链。")
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
# 静态链接 CRT（/MT）：DLL 注入任意宿主进程，不依赖 VC 运行库再分发。
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

set(SW_TSF_SOURCES
  src/DllMain.cpp
  src/ServerRegistration.cpp
  src/SlimeGuids.cpp
  src/TextService.cpp
  src/EditSession.cpp
  src/DisplayAttribute.cpp
  src/CandidateWindow.cpp
  src/Theme.cpp
  src/MiniJson.cpp
  src/PinyinEngine.cpp
  src/PlatformUtil.cpp
  src/Log.cpp
)

if(CMAKE_SIZEOF_VOID_P EQUAL 8)
  set(SW_TSF_NAME "SlimeWorksTSF64")
  set(SW_TSF_DEF "${CMAKE_CURRENT_SOURCE_DIR}/src/SlimeWorksTSF64.def")
  set(SW_TSF_OUT "${CMAKE_CURRENT_SOURCE_DIR}/out/x64")
else()
  set(SW_TSF_NAME "SlimeWorksTSF32")
  set(SW_TSF_DEF "${CMAKE_CURRENT_SOURCE_DIR}/src/SlimeWorksTSF32.def")
  set(SW_TSF_OUT "${CMAKE_CURRENT_SOURCE_DIR}/out/x86")
endif()

add_library(SlimeWorksTSF SHARED ${SW_TSF_SOURCES})
target_include_directories(SlimeWorksTSF PRIVATE src)
target_compile_definitions(SlimeWorksTSF PRIVATE
  UNICODE _UNICODE WIN32 _USRDLL NOMINMAX WIN32_LEAN_AND_MEAN _CRT_SECURE_NO_WARNINGS)
target_compile_options(SlimeWorksTSF PRIVATE /utf-8 /W4 /EHsc /GS /GL)
target_link_options(SlimeWorksTSF PRIVATE
  "/DEF:${SW_TSF_DEF}"
  /LTCG /OPT:REF /OPT:ICF /INCREMENTAL:NO
  "/IMPLIB:${SW_TSF_OUT}/${SW_TSF_NAME}.lib"
  "/PDB:${SW_TSF_OUT}/${SW_TSF_NAME}.pdb")
target_link_libraries(SlimeWorksTSF PRIVATE ole32 oleaut32 advapi32 user32 gdi32 gdiplus)

set_target_properties(SlimeWorksTSF PROPERTIES
  OUTPUT_NAME "${SW_TSF_NAME}"
  PREFIX ""
  RUNTIME_OUTPUT_DIRECTORY "${SW_TSF_OUT}"
  LIBRARY_OUTPUT_DIRECTORY "${SW_TSF_OUT}"
  ARCHIVE_OUTPUT_DIRECTORY "${SW_TSF_OUT}"
  RUNTIME_OUTPUT_DIRECTORY_RELEASE "${SW_TSF_OUT}"
  RUNTIME_OUTPUT_DIRECTORY_DEBUG "${SW_TSF_OUT}"
  RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO "${SW_TSF_OUT}"
  RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL "${SW_TSF_OUT}")
