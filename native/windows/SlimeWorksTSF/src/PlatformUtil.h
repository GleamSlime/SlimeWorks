// 原生壳通用平台工具（路径、UTF-8/UTF-16 转换、只读文本文件）
#pragma once

#include <windows.h>

#include <cstddef>
#include <string>

namespace slimeworks {

/// 当前 DLL 的完整路径（通过自身代码地址反查模块句柄，不依赖全局变量）。
std::wstring GetModuleFilePath();
/// 当前 DLL 所在目录（不含末尾反斜杠）。
std::wstring GetModuleDirectory();

/// %APPDATA%（漫游应用数据，主应用写入 ime_config.json 的位置）。
std::wstring GetRoamingAppDataDir();
/// %LOCALAPPDATA%（本地应用数据，日志等不放漫游目录）。
std::wstring GetLocalAppDataDir();

std::wstring JoinPath(const std::wstring& dir, const std::wstring& name);

/// 递归创建目录树；已存在视为成功。
bool EnsureDirectoryTree(const std::wstring& dir);

/// 读取 UTF-8 文本文件（去掉可选的 UTF-8 BOM）；超过 maxBytes 或读取失败返回 false。
bool ReadTextFileUtf8(const std::wstring& path, size_t maxBytes, std::string* out);

/// 宽松转换（不抛异常）；非法 UTF-8 返回空串。
std::wstring Utf8ToWide(const std::string& text);
std::string WideToUtf8(const std::wstring& text);

}  // namespace slimeworks
