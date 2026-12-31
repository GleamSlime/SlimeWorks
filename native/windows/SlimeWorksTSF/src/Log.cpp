// SlimeWorks TSF 轻量日志实现
#include "Log.h"

#include <cstdarg>
#include <cstdio>
#include <string>

#include "PlatformUtil.h"
#include "SlimeGuids.h"

namespace slimeworks {
namespace {

constexpr unsigned long long kMaxLogBytes = 512ull * 1024ull;

SRWLOCK g_logLock = SRWLOCK_INIT;
bool g_logPathResolved = false;
std::wstring g_logPath;

void ResolveLogPath() {
    if (g_logPathResolved) {
        return;
    }
    g_logPathResolved = true;
    const std::wstring localAppData = GetLocalAppDataDir();
    if (localAppData.empty()) {
        return;
    }
    const std::wstring dir = JoinPath(JoinPath(localAppData, kAppDataRelativeDir), L"logs");
    if (!EnsureDirectoryTree(dir)) {
        return;
    }
    g_logPath = JoinPath(dir, L"tsf.log");
}

void AppendToFile(const std::string& utf8Line) {
    if (g_logPath.empty()) {
        return;
    }
    // 简单的按大小轮转。
    WIN32_FILE_ATTRIBUTE_DATA attr = {};
    if (GetFileAttributesExW(g_logPath.c_str(), GetFileExInfoStandard, &attr)) {
        const unsigned long long size =
            (static_cast<unsigned long long>(attr.nFileSizeHigh) << 32) | attr.nFileSizeLow;
        if (size > kMaxLogBytes) {
            const std::wstring oldPath = g_logPath + L".old";
            DeleteFileW(oldPath.c_str());
            MoveFileExW(g_logPath.c_str(), oldPath.c_str(), MOVEFILE_REPLACE_EXISTING);
        }
    }
    HANDLE file = CreateFileW(g_logPath.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                              nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        return;
    }
    DWORD written = 0;
    WriteFile(file, utf8Line.data(), static_cast<DWORD>(utf8Line.size()), &written, nullptr);
    CloseHandle(file);
}

}  // namespace

std::wstring GetLogFilePath() {
    AcquireSRWLockExclusive(&g_logLock);
    ResolveLogPath();
    const std::wstring path = g_logPath;
    ReleaseSRWLockExclusive(&g_logLock);
    return path;
}

void LogLine(const wchar_t* level, const wchar_t* format, ...) {
    if (format == nullptr) {
        return;
    }
    SYSTEMTIME now = {};
    GetLocalTime(&now);
    wchar_t message[512] = {};
    va_list args;
    va_start(args, format);
    _vsnwprintf_s(message, _countof(message), _TRUNCATE, format, args);
    va_end(args);
    message[_countof(message) - 1] = L'\0';

    wchar_t line[768] = {};
    _snwprintf_s(line, _countof(line), _TRUNCATE, L"[%04u-%02u-%02u %02u:%02u:%02u.%03u][pid=%lu][%s] %s\r\n",
                 now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond, now.wMilliseconds,
                 static_cast<unsigned long>(GetCurrentProcessId()), level != nullptr ? level : L"INFO", message);
    line[_countof(line) - 1] = L'\0';
    OutputDebugStringW(line);

    const std::string utf8 = WideToUtf8(line);
    AcquireSRWLockExclusive(&g_logLock);
    ResolveLogPath();
    AppendToFile(utf8);
    ReleaseSRWLockExclusive(&g_logLock);
}

}  // namespace slimeworks
