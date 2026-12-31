cmake_minimum_required(VERSION 3.20)
project(SlimeWorksClipboard LANGUAGES CXX)

# SlimeWorks Windows 剪切板桥（可选 CMake 构建；主路径为 build_x64.bat / build_x86.bat）。
# 用法（Windows + MSVC）：
#   cmake -S . -B build\x64 -A x64 && cmake --build build\x64 --config Release
# 产物：本目录 out\x64\SlimeWorksClipboard.dll（导入库 SlimeWorksClipboard.lib）与 out\x64\ClipboardProbe.exe。
# 注意：本工程未在 Windows 上实际配置/编译验证（编写环境为 macOS）。

if(NOT WIN32)
  message(FATAL_ERROR "SlimeWorksClipboard 是 Windows 工程；macOS/Linux 仅保存源码，请到 Windows 上构建。")
endif()
if(NOT MSVC)
  message(FATAL_ERROR "SlimeWorksClipboard 使用 MSVC 专有编译选项（/utf-8 /MT 等），请使用 MSVC 工具链。")
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

if(CMAKE_SIZEOF_VOID_P EQUAL 8)
  set(SW_CLIP_OUT "${CMAKE_CURRENT_SOURCE_DIR}/out/x64")
else()
  set(SW_CLIP_OUT "${CMAKE_CURRENT_SOURCE_DIR}/out/x86")
endif()

add_library(SlimeWorksClipboard SHARED
  src/ClipboardBridge.cpp
  src/ClipboardFormats.cpp
)
target_include_directories(SlimeWorksClipboard PUBLIC include PRIVATE src)
target_compile_definitions(SlimeWorksClipboard PRIVATE SW_CLIPBOARD_EXPORTS NOMINMAX WIN32_LEAN_AND_MEAN _CRT_SECURE_NO_WARNINGS)
target_compile_options(SlimeWorksClipboard PRIVATE /utf-8 /W4 /EHsc /GS /GL)
target_link_options(SlimeWorksClipboard PRIVATE /LTCG /OPT:REF /OPT:ICF /INCREMENTAL:NO)
target_link_libraries(SlimeWorksClipboard PRIVATE user32 advapi32)
set_target_properties(SlimeWorksClipboard PROPERTIES
  OUTPUT_NAME "SlimeWorksClipboard"
  PREFIX ""
  RUNTIME_OUTPUT_DIRECTORY "${SW_CLIP_OUT}"
  ARCHIVE_OUTPUT_DIRECTORY "${SW_CLIP_OUT}"
  RUNTIME_OUTPUT_DIRECTORY_RELEASE "${SW_CLIP_OUT}"
  RUNTIME_OUTPUT_DIRECTORY_DEBUG "${SW_CLIP_OUT}"
  ARCHIVE_OUTPUT_DIRECTORY_RELEASE "${SW_CLIP_OUT}"
  ARCHIVE_OUTPUT_DIRECTORY_DEBUG "${SW_CLIP_OUT}")

add_executable(ClipboardProbe tools/ClipboardProbe.cpp)
target_include_directories(ClipboardProbe PRIVATE include)
target_compile_definitions(ClipboardProbe PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN _CRT_SECURE_NO_WARNINGS)
target_compile_options(ClipboardProbe PRIVATE /utf-8 /W4 /EHsc /GS)
target_link_libraries(ClipboardProbe PRIVATE SlimeWorksClipboard user32)
set_target_properties(ClipboardProbe PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${SW_CLIP_OUT}"
  RUNTIME_OUTPUT_DIRECTORY_RELEASE "${SW_CLIP_OUT}"
  RUNTIME_OUTPUT_DIRECTORY_DEBUG "${SW_CLIP_OUT}")
