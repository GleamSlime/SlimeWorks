// 原生壳通用平台工具实现
#include "PlatformUtil.h"

#include <utility>
#include <vector>

namespace slimeworks {
namespace {

bool GetEnvVar(const wchar_t* name, std::wstring* out) {
    if (name == nullptr || out == nullptr) {
        return false;
    }
    const DWORD needed = GetEnvironmentVariableW(name, nullptr, 0);
    if (needed == 0) {
        return false;
    }
    std::wstring buffer;
    buffer.resize(needed);
    const DWORD written = GetEnvironmentVariableW(name, &buffer[0], needed);
    if (written == 0 || written >= needed) {
        return false;
    }
    buffer.resize(written);
    *out = buffer;
    return true;
}

}  // namespace

std::wstring GetModuleFilePath() {
    HMODULE module = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&GetModuleFilePath), &module) ||
        module == nullptr) {
        return std::wstring();
    }
    std::wstring buffer;
    buffer.resize(MAX_PATH);
    for (int attempt = 0; attempt < 4; ++attempt) {
        const DWORD written = GetModuleFileNameW(module, &buffer[0], static_cast<DWORD>(buffer.size()));
        if (written == 0) {
            return std::wstring();
        }
        if (written < buffer.size()) {
            buffer.resize(written);
            return buffer;
        }
        // 路径被截断：扩大缓冲重试（长路径可达 32767）。
        buffer.resize(buffer.size() * 2);
    }
    return std::wstring();
}

std::wstring GetModuleDirectory() {
    const std::wstring path = GetModuleFilePath();
    const size_t pos = path.find_last_of(L"\\/");
    if (pos == std::wstring::npos) {
        return std::wstring();
    }
    return path.substr(0, pos);
}

std::wstring GetRoamingAppDataDir() {
    std::wstring dir;
    if (GetEnvVar(L"APPDATA", &dir)) {
        return dir;
    }
    return std::wstring();
}

std::wstring GetLocalAppDataDir() {
    std::wstring dir;
    if (GetEnvVar(L"LOCALAPPDATA", &dir)) {
        return dir;
    }
    return std::wstring();
}

std::wstring JoinPath(const std::wstring& dir, const std::wstring& name) {
    if (dir.empty()) {
        return name;
    }
    if (name.empty()) {
        return dir;
    }
    const wchar_t last = dir[dir.size() - 1];
    if (last == L'\\' || last == L'/') {
        return dir + name;
    }
    return dir + L"\\" + name;
}

bool EnsureDirectoryTree(const std::wstring& dir) {
    if (dir.empty()) {
        return false;
    }
    // 逐级创建，跳过盘符/UNC 前缀。
    size_t start = 0;
    if (dir.size() >= 2 && dir[1] == L':') {
        start = 2;
    } else if (dir.size() >= 2 && dir[0] == L'\\' && dir[1] == L'\\') {
        start = 2;
    }
    for (size_t i = start + 1; i <= dir.size(); ++i) {
        if (i == dir.size() || dir[i] == L'\\' || dir[i] == L'/') {
            const std::wstring part = dir.substr(0, i);
            if (part.empty() || (part.size() == 2 && part[1] == L':')) {
                continue;
            }
            if (!CreateDirectoryW(part.c_str(), nullptr)) {
                const DWORD err = GetLastError();
                if (err != ERROR_ALREADY_EXISTS) {
                    return false;
                }
            }
        }
    }
    return true;
}

bool ReadTextFileUtf8(const std::wstring& path, size_t maxBytes, std::string* out) {
    if (path.empty() || out == nullptr) {
        return false;
    }
    HANDLE file = CreateFileW(path.c_str(), GENERIC_READ,
                              FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        return false;
    }
    LARGE_INTEGER size = {};
    if (!GetFileSizeEx(file, &size) || size.QuadPart < 0 || static_cast<unsigned long long>(size.QuadPart) > maxBytes) {
        CloseHandle(file);
        return false;
    }
    std::string content;
    content.resize(static_cast<size_t>(size.QuadPart));
    DWORD totalRead = 0;
    while (totalRead < content.size()) {
        DWORD chunk = 0;
        const DWORD toRead = static_cast<DWORD>(content.size() - totalRead);
        if (!ReadFile(file, &content[totalRead], toRead, &chunk, nullptr) || chunk == 0) {
            CloseHandle(file);
            return false;
        }
        totalRead += chunk;
    }
    CloseHandle(file);
    // 去掉 UTF-8 BOM。
    if (content.size() >= 3 && static_cast<unsigned char>(content[0]) == 0xEF &&
        static_cast<unsigned char>(content[1]) == 0xBB && static_cast<unsigned char>(content[2]) == 0xBF) {
        content.erase(0, 3);
    }
    *out = std::move(content);
    return true;
}

std::wstring Utf8ToWide(const std::string& text) {
    if (text.empty()) {
        return std::wstring();
    }
    const int len = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), static_cast<int>(text.size()),
                                        nullptr, 0);
    if (len <= 0) {
        return std::wstring();
    }
    std::wstring wide;
    wide.resize(static_cast<size_t>(len));
    const int written = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), static_cast<int>(text.size()),
                                            &wide[0], len);
    if (written <= 0) {
        return std::wstring();
    }
    wide.resize(static_cast<size_t>(written));
    return wide;
}

std::string WideToUtf8(const std::wstring& text) {
    if (text.empty()) {
        return std::string();
    }
    const int len = WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr,
                                       nullptr);
    if (len <= 0) {
        return std::string();
    }
    std::string utf8;
    utf8.resize(static_cast<size_t>(len));
    const int written = WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), &utf8[0], len,
                                            nullptr, nullptr);
    if (written <= 0) {
        return std::string();
    }
    utf8.resize(static_cast<size_t>(written));
    return utf8;
}

}  // namespace slimeworks
