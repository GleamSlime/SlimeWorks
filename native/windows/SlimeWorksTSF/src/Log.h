// SlimeWorks TSF 轻量日志
//
// 隐私约定（PRD §4 安全与隐私）：日志绝不包含用户输入的拼音/候选/上屏文本、
// 剪切板内容或密钥；只允许记录生命周期、候选数量、长度、错误码与耗时。
// 日志写入 %LOCALAPPDATA%\SlimeWorks\ime\logs\tsf.log（超过 512KB 轮转为 tsf.old.log）。
#pragma once

#include <windows.h>

namespace slimeworks {

/// 写一行日志（level 例如 L"INFO" / L"WARN" / L"ERROR"）。线程安全，失败静默。
void LogLine(const wchar_t* level, const wchar_t* format, ...);

/// 日志文件完整路径；不可用时返回空串。
std::wstring GetLogFilePath();

}  // namespace slimeworks

#define SW_LOG_INFO(...) ::slimeworks::LogLine(L"INFO", __VA_ARGS__)
#define SW_LOG_WARN(...) ::slimeworks::LogLine(L"WARN", __VA_ARGS__)
#define SW_LOG_ERROR(...) ::slimeworks::LogLine(L"ERROR", __VA_ARGS__)
