// SlimeWorks Windows 更新接力器。
//
// 该程序由 Flutter 在退出前复制到 %TEMP%\SlimeWorksUpdate 并启动。它负责：
// 等待主进程退出、清理安装目录占用、调用已校验的 Inno 安装器、核对构建号与
// Flutter 快照、重新拉起应用，并把每个阶段写入 update-session/result.json。
//
// 刻意不使用 PowerShell：脚本宿主在部分安全软件/无控制台环境下可能尚未执行
// 就退出，主程序退出后没有任何可回读的失败原因。本程序是原生 GUI 子系统，
// 不弹控制台；即使更新失败也会尝试拉起旧版本并显示错误框。

#include <windows.h>

#include <bcrypt.h>
#include <shellapi.h>
#include <tlhelp32.h>
#include <winver.h>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#pragma comment(lib, "bcrypt.lib")
#pragma comment(lib, "version.lib")
#pragma comment(lib, "user32.lib")

namespace {

constexpr DWORD kWaitMainTimeoutMs = 60000;
constexpr DWORD kReplaceProbeTimeoutMs = 10000;

struct Options {
  std::wstring setup;
  std::wstring exe;
  std::wstring work_dir;
  std::wstring expected_number;
  std::wstring sha256;
  DWORD main_pid = 0;
  int expected_code = 0;
#ifdef SW_UPDATE_RELAY_TEST
  bool skip_restart = false;
#endif
};

std::wstring g_work_dir;
#ifdef SW_UPDATE_RELAY_TEST
bool g_test_restrict_to_install_dir = false;
#endif

std::wstring ToLower(std::wstring value) {
  for (wchar_t& ch : value) {
    if (ch >= L'A' && ch <= L'Z') ch = static_cast<wchar_t>(ch - L'A' + L'a');
  }
  return value;
}

bool StartsWithIgnoreCase(const std::wstring& value, const std::wstring& prefix) {
  if (value.size() < prefix.size()) return false;
  return CompareStringOrdinal(value.c_str(), static_cast<int>(prefix.size()),
                              prefix.c_str(), static_cast<int>(prefix.size()),
                              TRUE) == CSTR_EQUAL;
}

std::wstring DirName(const std::wstring& path) {
  const size_t pos = path.find_last_of(L"\\/");
  if (pos == std::wstring::npos) return L".";
  if (pos == 0) return path.substr(0, 1);
  return path.substr(0, pos);
}

std::wstring BaseName(const std::wstring& path) {
  const size_t pos = path.find_last_of(L"\\/");
  return pos == std::wstring::npos ? path : path.substr(pos + 1);
}

std::wstring JoinPath(const std::wstring& dir, const std::wstring& name) {
  if (dir.empty()) return name;
  if (dir.back() == L'\\' || dir.back() == L'/') return dir + name;
  return dir + L"\\" + name;
}

std::wstring Utf16FromUtf8(const std::string& value) {
  if (value.empty()) return std::wstring();
  const int length = MultiByteToWideChar(CP_UTF8, 0, value.data(),
                                         static_cast<int>(value.size()), nullptr, 0);
  if (length <= 0) return std::wstring();
  std::wstring result(static_cast<size_t>(length), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
                      result.data(), length);
  return result;
}

std::string Utf8(const std::wstring& value) {
  if (value.empty()) return std::string();
  const int length = WideCharToMultiByte(CP_UTF8, 0, value.data(),
                                         static_cast<int>(value.size()), nullptr,
                                         0, nullptr, nullptr);
  if (length <= 0) return std::string();
  std::string result(static_cast<size_t>(length), '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
                      result.data(), length, nullptr, nullptr);
  return result;
}

std::wstring FormatError(DWORD error) {
  LPWSTR buffer = nullptr;
  const DWORD flags = FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
                      FORMAT_MESSAGE_IGNORE_INSERTS;
  const DWORD length = FormatMessageW(
      flags, nullptr, error, MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
      reinterpret_cast<LPWSTR>(&buffer), 0, nullptr);
  std::wstring message;
  if (length > 0 && buffer != nullptr) {
    message.assign(buffer, length);
    while (!message.empty() &&
           (message.back() == L'\r' || message.back() == L'\n' ||
            message.back() == L' ')) {
      message.pop_back();
    }
  } else {
    message = L"Win32 error " + std::to_wstring(error);
  }
  if (buffer != nullptr) LocalFree(buffer);
  return message;
}

std::wstring Timestamp() {
  SYSTEMTIME now{};
  GetLocalTime(&now);
  wchar_t buffer[64]{};
  swprintf_s(buffer, L"%04d-%02d-%02d %02d:%02d:%02d", now.wYear, now.wMonth,
             now.wDay, now.wHour, now.wMinute, now.wSecond);
  return buffer;
}

std::wstring IsoTimestamp() {
  SYSTEMTIME now{};
  GetLocalTime(&now);
  wchar_t buffer[80]{};
  swprintf_s(buffer, L"%04d-%02d-%02dT%02d:%02d:%02d", now.wYear, now.wMonth,
             now.wDay, now.wHour, now.wMinute, now.wSecond);
  return buffer;
}

void WriteBytes(const std::wstring& path, const std::string& bytes, bool append) {
  const DWORD access = append ? FILE_APPEND_DATA : GENERIC_WRITE;
  const DWORD disposition = append ? OPEN_ALWAYS : CREATE_ALWAYS;
  HANDLE file = CreateFileW(path.c_str(), access, FILE_SHARE_READ, nullptr,
                            disposition, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  if (append) SetFilePointer(file, 0, nullptr, FILE_END);
  DWORD written = 0;
  WriteFile(file, bytes.data(), static_cast<DWORD>(bytes.size()), &written, nullptr);
  CloseHandle(file);
}

std::wstring JsonEscape(const std::wstring& value) {
  std::wstring result;
  result.reserve(value.size() + 8);
  for (wchar_t ch : value) {
    switch (ch) {
      case L'"': result += L"\\\""; break;
      case L'\\': result += L"\\\\"; break;
      case L'\b': result += L"\\b"; break;
      case L'\f': result += L"\\f"; break;
      case L'\n': result += L"\\n"; break;
      case L'\r': result += L"\\r"; break;
      case L'\t': result += L"\\t"; break;
      default:
        if (ch < 0x20) {
          wchar_t buffer[8]{};
          swprintf_s(buffer, L"\\u%04x", static_cast<unsigned>(ch));
          result += buffer;
        } else {
          result += ch;
        }
    }
  }
  return result;
}

void Log(const std::wstring& stage, const std::wstring& message) {
  if (g_work_dir.empty()) return;
  const std::wstring line = L"[" + Timestamp() + L"] [" + stage + L"] " + message +
                            L"\r\n";
  WriteBytes(JoinPath(g_work_dir, L"install.log"), Utf8(line), true);
}

void WriteSession(const std::wstring& stage, const std::wstring& error = L"") {
  if (g_work_dir.empty()) return;
  std::wstring json = L"{\"stage\":\"" + JsonEscape(stage) + L"\"";
  if (!error.empty()) json += L",\"error\":\"" + JsonEscape(error) + L"\"";
  json += L",\"pid\":" + std::to_wstring(GetCurrentProcessId());
  json += L",\"updatedAt\":\"" + IsoTimestamp() + L"\"}";
  WriteBytes(JoinPath(g_work_dir, L"relay-session.json"), Utf8(json), false);
}

void WriteHeartbeat(const Options& options) {
  std::wstring json = L"{\"relayPid\":" + std::to_wstring(GetCurrentProcessId());
  json += L",\"startedAt\":\"" + IsoTimestamp() + L"\"";
  json += L",\"setupPath\":\"" + JsonEscape(options.setup) + L"\"";
  json += L",\"exe\":\"" + JsonEscape(options.exe) + L"\"}";
  WriteBytes(JoinPath(g_work_dir, L"relay-started.json"), Utf8(json), false);
}

int ParseBuildFromVersionString(const std::wstring& value) {
  // Flutter/CI 的版本字符串可能是 1.0.0+412；兼容传统四段 1.0.0.412。
  const size_t plus = value.find_last_of(L'+');
  if (plus != std::wstring::npos && plus + 1 < value.size()) {
    const std::wstring tail = value.substr(plus + 1);
    int number = 0;
    bool digits = false;
    for (const wchar_t ch : tail) {
      if (ch >= L'0' && ch <= L'9') {
        digits = true;
        number = number * 10 + (ch - L'0');
      } else {
        break;
      }
    }
    if (digits && number > 0) return number;
  }
  const size_t dot = value.find_last_of(L'.');
  if (dot != std::wstring::npos && dot + 1 < value.size()) {
    const std::wstring tail = value.substr(dot + 1);
    const int number = _wtoi(tail.c_str());
    if (number > 0) return number;
  }
  return -1;
}

int GetExeBuild(const std::wstring& exe) {
  const DWORD size = GetFileVersionInfoSizeW(exe.c_str(), nullptr);
  if (size == 0) return -1;
  std::vector<std::uint8_t> buffer(size);
  if (!GetFileVersionInfoW(exe.c_str(), 0, size, buffer.data())) return -1;

  struct Translation {
    WORD language;
    WORD code_page;
  };
  Translation* translations = nullptr;
  UINT translation_count = 0;
  if (VerQueryValueW(buffer.data(), L"\\VarFileInfo\\Translation",
                     reinterpret_cast<void**>(&translations), &translation_count) &&
      translations != nullptr && translation_count >= sizeof(Translation)) {
    const size_t count = translation_count / sizeof(Translation);
    for (size_t i = 0; i < count; ++i) {
      wchar_t path[128]{};
      swprintf_s(path,
                 L"\\StringFileInfo\\%04x%04x\\ProductVersion",
                 translations[i].language, translations[i].code_page);
      wchar_t* value = nullptr;
      UINT length = 0;
      if (VerQueryValueW(buffer.data(), path, reinterpret_cast<void**>(&value),
                         &length) &&
          value != nullptr && length > 0) {
        const int build = ParseBuildFromVersionString(std::wstring(value, length));
        if (build > 0) return build;
      }
    }
  }

  VS_FIXEDFILEINFO* info = nullptr;
  UINT length = 0;
  if (!VerQueryValueW(buffer.data(), L"\\", reinterpret_cast<void**>(&info),
                      &length) ||
      info == nullptr || length < sizeof(VS_FIXEDFILEINFO)) {
    return -1;
  }
  const int build = static_cast<int>(LOWORD(info->dwFileVersionLS));
  return build > 0 ? build : -1;
}

void WriteResult(bool success, const std::wstring& reason,
                 const std::wstring& stage, const Options& options) {
  const int installed_build = GetExeBuild(options.exe);
  std::wstring json = L"{\"success\":" + std::wstring(success ? L"true" : L"false");
  json += L",\"reason\":\"" + JsonEscape(reason) + L"\"";
  json += L",\"stage\":\"" + JsonEscape(stage) + L"\"";
  json += L",\"relayPid\":" + std::to_wstring(GetCurrentProcessId());
  json += L",\"expectedBuild\":" + std::to_wstring(options.expected_code);
  json += L",\"installedBuild\":" + std::to_wstring(installed_build);
  json += L",\"time\":\"" + IsoTimestamp() + L"\"}";
  WriteBytes(JoinPath(g_work_dir, L"result.json"), Utf8(json), false);
}

bool ProcessExists(DWORD pid) {
  if (pid == 0) return false;
  HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, pid);
  if (process == nullptr) {
    return GetLastError() == ERROR_ACCESS_DENIED;
  }
  const DWORD wait = WaitForSingleObject(process, 0);
  CloseHandle(process);
  return wait == WAIT_TIMEOUT;
}

void WaitForMainProcess(DWORD pid) {
  if (pid == 0) return;
  Log(L"wait-main", L"等待主进程 " + std::to_wstring(pid) + L" 退出");
  HANDLE process = OpenProcess(SYNCHRONIZE | PROCESS_TERMINATE, FALSE, pid);
  if (process == nullptr) return;
  if (WaitForSingleObject(process, kWaitMainTimeoutMs) == WAIT_TIMEOUT) {
    Log(L"wait-main", L"主进程超时，强制结束");
    TerminateProcess(process, 1);
    WaitForSingleObject(process, 5000);
  }
  CloseHandle(process);
}

std::wstring ProcessPath(HANDLE process) {
  std::wstring buffer(32768, L'\0');
  DWORD length = static_cast<DWORD>(buffer.size());
  if (!QueryFullProcessImageNameW(process, 0, buffer.data(), &length)) {
    return L"";
  }
  buffer.resize(length);
  return buffer;
}

bool IsTargetProcess(const std::wstring& path, const std::wstring& install_dir) {
  if (path.empty()) return false;
  const std::wstring prefix = install_dir.back() == L'\\'
                                  ? install_dir
                                  : install_dir + L"\\";
#ifdef SW_UPDATE_RELAY_TEST
  // 沙盒测试不能按进程名结束用户正在运行的正式版。
  if (g_test_restrict_to_install_dir) return StartsWithIgnoreCase(path, prefix);
#endif
  if (ToLower(BaseName(path)) == L"slime_works.exe") return true;
  return StartsWithIgnoreCase(path, prefix);
}

void StopAppProcesses(const std::wstring& install_dir) {
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  const DWORD self = GetCurrentProcessId();
  if (Process32FirstW(snapshot, &entry)) {
    do {
      if (entry.th32ProcessID == self || entry.th32ProcessID == 0) continue;
      HANDLE process = OpenProcess(PROCESS_TERMINATE | PROCESS_QUERY_LIMITED_INFORMATION,
                                   FALSE, entry.th32ProcessID);
      if (process == nullptr) continue;
      const std::wstring path = ProcessPath(process);
      if (IsTargetProcess(path, install_dir)) {
        Log(L"close-processes", L"结束进程 " + std::to_wstring(entry.th32ProcessID) +
                                    L": " + path);
        TerminateProcess(process, 1);
      }
      CloseHandle(process);
    } while (Process32NextW(snapshot, &entry));
  }
  CloseHandle(snapshot);
}

bool HasAppProcesses(const std::wstring& install_dir) {
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return false;
  bool found = false;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  const DWORD self = GetCurrentProcessId();
  if (Process32FirstW(snapshot, &entry)) {
    do {
      if (entry.th32ProcessID == self || entry.th32ProcessID == 0) continue;
      HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE,
                                   entry.th32ProcessID);
      if (process == nullptr) continue;
      const std::wstring path = ProcessPath(process);
      if (IsTargetProcess(path, install_dir)) found = true;
      CloseHandle(process);
      if (found) break;
    } while (Process32NextW(snapshot, &entry));
  }
  CloseHandle(snapshot);
  return found;
}

void WaitAppProcessesStopped(const std::wstring& install_dir) {
  for (int i = 0; i < 50; ++i) {
    if (!HasAppProcesses(install_dir)) return;
    Sleep(200);
  }
  Log(L"close-processes", L"等待残留进程退出超时");
}

void ClearReadOnlyAttributes(const std::wstring& install_dir) {
  WIN32_FIND_DATAW data{};
  const std::wstring pattern = JoinPath(install_dir, L"*");
  HANDLE find = FindFirstFileW(pattern.c_str(), &data);
  if (find != INVALID_HANDLE_VALUE) {
    do {
      if ((data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) continue;
      if ((data.dwFileAttributes & FILE_ATTRIBUTE_READONLY) == 0) continue;
      const std::wstring path = JoinPath(install_dir, data.cFileName);
      SetFileAttributesW(path.c_str(), data.dwFileAttributes & ~FILE_ATTRIBUTE_READONLY);
      Log(L"prepare", L"清除只读属性: " + path);
    } while (FindNextFileW(find, &data));
    FindClose(find);
  }
  const std::wstring snapshot = JoinPath(install_dir, L"data\\app.so");
  const DWORD attributes = GetFileAttributesW(snapshot.c_str());
  if (attributes != INVALID_FILE_ATTRIBUTES &&
      (attributes & FILE_ATTRIBUTE_READONLY) != 0) {
    SetFileAttributesW(snapshot.c_str(), attributes & ~FILE_ATTRIBUTE_READONLY);
  }
}

bool TestDirWritable(const std::wstring& install_dir) {
  const std::wstring probe =
      JoinPath(install_dir, L".sw_update_" + std::to_wstring(GetCurrentProcessId()) + L".tmp");
  HANDLE file = CreateFileW(probe.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                             FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  CloseHandle(file);
  DeleteFileW(probe.c_str());
  return true;
}

bool TestExeReplaceable(const std::wstring& exe) {
  HANDLE file = CreateFileW(exe.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  CloseHandle(file);
  return true;
}

bool VerifySha256(const std::wstring& path, const std::wstring& expected) {
  if (expected.size() != 64) return false;
  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;

  BCRYPT_ALG_HANDLE algorithm = nullptr;
  BCRYPT_HASH_HANDLE hash = nullptr;
  bool ok = false;
  if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) == 0 &&
      BCryptCreateHash(algorithm, &hash, nullptr, 0, nullptr, 0, 0) == 0) {
    std::vector<std::uint8_t> buffer(1024 * 1024);
    DWORD read = 0;
    bool read_ok = true;
    for (;;) {
      if (!ReadFile(file, buffer.data(), static_cast<DWORD>(buffer.size()), &read,
                    nullptr)) {
        read_ok = false;
        break;
      }
      if (read == 0) break;
      if (BCryptHashData(hash, buffer.data(), read, 0) != 0) {
        read_ok = false;
        break;
      }
    }
    std::vector<std::uint8_t> digest(32);
    if (read_ok &&
        BCryptFinishHash(hash, digest.data(), static_cast<ULONG>(digest.size()), 0) == 0) {
      static const wchar_t kHex[] = L"0123456789abcdef";
      std::wstring actual;
      actual.reserve(64);
      for (const std::uint8_t byte : digest) {
        actual += kHex[byte >> 4];
        actual += kHex[byte & 0x0f];
      }
      ok = actual == ToLower(expected);
    }
  }
  if (hash != nullptr) BCryptDestroyHash(hash);
  if (algorithm != nullptr) BCryptCloseAlgorithmProvider(algorithm, 0);
  CloseHandle(file);
  return ok;
}

struct SnapshotState {
  bool exists = false;
  std::uint64_t size = 0;
  std::wstring sha256;
  bool contains_build_number = false;
};

std::wstring HashHex(const std::vector<std::uint8_t>& digest) {
  static const wchar_t kHex[] = L"0123456789abcdef";
  std::wstring actual;
  actual.reserve(digest.size() * 2);
  for (const std::uint8_t byte : digest) {
    actual += kHex[byte >> 4];
    actual += kHex[byte & 0x0f];
  }
  return actual;
}

SnapshotState GetSnapshotState(const std::wstring& install_dir,
                               const std::string& expected_build_number) {
  SnapshotState state;
  const std::wstring path = JoinPath(install_dir, L"data\\app.so");
  WIN32_FILE_ATTRIBUTE_DATA attributes{};
  if (!GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &attributes)) {
    return state;
  }
  state.exists = true;
  state.size = (static_cast<std::uint64_t>(attributes.nFileSizeHigh) << 32) |
               attributes.nFileSizeLow;

  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return state;
  BCRYPT_ALG_HANDLE algorithm = nullptr;
  BCRYPT_HASH_HANDLE hash = nullptr;
  if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, 0) == 0 &&
      BCryptCreateHash(algorithm, &hash, nullptr, 0, nullptr, 0, 0) == 0) {
    std::vector<std::uint8_t> buffer(1024 * 1024);
    std::vector<std::uint8_t> needle(expected_build_number.begin(),
                                     expected_build_number.end());
    std::vector<std::uint8_t> carry;
    DWORD read = 0;
    bool ok = true;
    while (ReadFile(file, buffer.data(), static_cast<DWORD>(buffer.size()), &read,
                     nullptr) &&
           read > 0) {
      if (!needle.empty() && !state.contains_build_number) {
        if (!carry.empty()) {
          std::vector<std::uint8_t> joined;
          joined.reserve(carry.size() + read);
          joined.insert(joined.end(), carry.begin(), carry.end());
          joined.insert(joined.end(), buffer.begin(), buffer.begin() + read);
          if (std::search(joined.begin(), joined.end(), needle.begin(), needle.end()) !=
              joined.end()) {
            state.contains_build_number = true;
          }
        }
        if (!state.contains_build_number &&
            std::search(buffer.begin(), buffer.begin() + read, needle.begin(),
                        needle.end()) != buffer.begin() + read) {
          state.contains_build_number = true;
        }
        if (!state.contains_build_number && needle.size() > 1) {
          const size_t keep = std::min(needle.size() - 1, static_cast<size_t>(read));
          carry.assign(buffer.begin() + read - keep, buffer.begin() + read);
        }
      }
      if (BCryptHashData(hash, buffer.data(), read, 0) != 0) {
        ok = false;
        break;
      }
    }
    std::vector<std::uint8_t> digest(32);
    if (ok && BCryptFinishHash(hash, digest.data(), static_cast<ULONG>(digest.size()), 0) == 0) {
      state.sha256 = HashHex(digest);
    }
  }
  if (hash != nullptr) BCryptDestroyHash(hash);
  if (algorithm != nullptr) BCryptCloseAlgorithmProvider(algorithm, 0);
  CloseHandle(file);
  return state;
}

bool SnapshotAccepted(const SnapshotState& before, const SnapshotState& after) {
  if (!after.exists || after.size == 0 || after.sha256.empty()) return false;
  // 正常 Dart 代码更新会改变快照；若只改原生代码导致快照完全一致，则必须能
  // 在新快照中找到本次 CI 构建号，避免安装器什么都没做也被判成功。
  if (before.exists && !before.sha256.empty() && before.sha256 == after.sha256) {
    return after.contains_build_number;
  }
  return true;
}

bool RunInstaller(const Options& options, const std::wstring& install_dir,
                  bool elevated, const std::wstring& setup_log, DWORD* exit_code,
                  std::wstring* error) {
  const std::wstring parameters =
      L"/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- "
      L"/CLOSEAPPLICATIONS /FORCECLOSEAPPLICATIONS /NORESTARTAPPLICATIONS "
      L"/LOG=\"" + setup_log + L"\" /DIR=\"" + install_dir + L"\"";
  SHELLEXECUTEINFOW info{};
  info.cbSize = sizeof(info);
  info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC;
  info.lpVerb = elevated ? L"runas" : L"open";
  info.lpFile = options.setup.c_str();
  info.lpParameters = parameters.c_str();
  info.lpDirectory = install_dir.c_str();
  info.nShow = SW_HIDE;
  if (!ShellExecuteExW(&info)) {
    *error = FormatError(GetLastError());
    if (GetLastError() == ERROR_CANCELLED) *error = L"用户取消了管理员授权";
    if (info.hProcess != nullptr) CloseHandle(info.hProcess);
    return false;
  }
  if (info.hProcess == nullptr) {
    *error = L"安装器进程句柄为空";
    return false;
  }
  WaitForSingleObject(info.hProcess, INFINITE);
  GetExitCodeProcess(info.hProcess, exit_code);
  CloseHandle(info.hProcess);
  return true;
}

bool StartApp(const Options& options, const std::wstring& install_dir) {
#ifdef SW_UPDATE_RELAY_TEST
  if (options.skip_restart) {
    Log(L"restart", L"测试模式：跳过重启");
    return true;
  }
#endif
  StopAppProcesses(install_dir);
  WaitAppProcessesStopped(install_dir);
  SHELLEXECUTEINFOW info{};
  info.cbSize = sizeof(info);
  info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC;
  info.lpVerb = L"open";
  info.lpFile = options.exe.c_str();
  info.lpDirectory = install_dir.c_str();
  info.nShow = SW_SHOWNORMAL;
  if (!ShellExecuteExW(&info)) {
    Log(L"restart", L"启动应用失败: " + FormatError(GetLastError()));
    return false;
  }
  bool alive_after_3s = false;
  if (info.hProcess != nullptr) {
    WaitForSingleObject(info.hProcess, 3000);
    DWORD code = 0;
    if (GetExitCodeProcess(info.hProcess, &code)) {
      alive_after_3s = code == STILL_ACTIVE;
    }
    CloseHandle(info.hProcess);
  }
  const std::wstring receipt =
      L"{\"startedAt\":\"" + IsoTimestamp() + L"\",\"aliveAfter3s\":" +
      (alive_after_3s ? L"true" : L"false") + L",\"exe\":\"" +
      JsonEscape(options.exe) + L"\"}";
  WriteBytes(JoinPath(g_work_dir, L"restart.json"), Utf8(receipt), false);
  Log(L"restart", alive_after_3s ? L"应用已启动，3 秒后仍在运行"
                                 : L"应用已拉起，但 3 秒内退出（可能由单实例转发）");
  return true;
}

int FinishFailure(const Options& options, const std::wstring& install_dir,
                  const std::wstring& reason) {
  Log(L"failed", reason);
  WriteSession(L"failed", reason);
  WriteResult(false, reason, L"failed", options);
  StartApp(options, install_dir);
#ifdef SW_UPDATE_RELAY_TEST
  if (options.skip_restart) return 1;
#endif
  MessageBoxW(nullptr,
              (L"自动更新未完成：" + reason + L"\r\n\r\n日志目录：" + g_work_dir)
                  .c_str(),
              L"史莱姆工坊更新失败", MB_OK | MB_ICONWARNING);
  return 1;
}

}  // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  int argc = 0;
  LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  Options options;
  for (int i = 1; argv != nullptr && i < argc; ++i) {
    std::wstring key = argv[i];
    auto next = [&](std::wstring* target) {
      if (i + 1 < argc) *target = argv[++i];
    };
    if (key == L"--setup") next(&options.setup);
    else if (key == L"--exe") next(&options.exe);
    else if (key == L"--work-dir") next(&options.work_dir);
    else if (key == L"--expected-number") next(&options.expected_number);
    else if (key == L"--sha256") next(&options.sha256);
    else if (key == L"--pid") {
      if (i + 1 < argc) options.main_pid = static_cast<DWORD>(_wtoi(argv[++i]));
    } else if (key == L"--expected-code") {
      if (i + 1 < argc) options.expected_code = _wtoi(argv[++i]);
#ifdef SW_UPDATE_RELAY_TEST
    } else if (key == L"--skip-restart-for-test") {
      options.skip_restart = true;
      g_test_restrict_to_install_dir = true;
#endif
    }
  }
  if (argv != nullptr) LocalFree(argv);

  if (options.setup.empty() || options.exe.empty()) {
    MessageBoxW(nullptr, L"更新接力参数不完整，请重新下载安装包或手动覆盖安装。",
                L"史莱姆工坊更新失败", MB_OK | MB_ICONWARNING);
    return 2;
  }
  const std::wstring install_dir = DirName(options.exe);
  g_work_dir = options.work_dir.empty() ? DirName(options.setup) : options.work_dir;
  CreateDirectoryW(g_work_dir.c_str(), nullptr);
  DeleteFileW(JoinPath(g_work_dir, L"result.json").c_str());
  DeleteFileW(JoinPath(g_work_dir, L"restart.json").c_str());

  WriteHeartbeat(options);
  WriteSession(L"relay-running");
  Log(L"startup", L"接力器已启动；setup=" + options.setup + L"；exe=" + options.exe);

  if (GetFileAttributesW(options.setup.c_str()) == INVALID_FILE_ATTRIBUTES) {
    return FinishFailure(options, install_dir, L"安装包不存在，请重新下载");
  }
  if (!options.sha256.empty() && !VerifySha256(options.setup, options.sha256)) {
    return FinishFailure(options, install_dir, L"安装包 sha256 校验失败，已停止安装");
  }

  const int old_build = GetExeBuild(options.exe);
  Log(L"prepare", L"旧构建号=" + std::to_wstring(old_build) + L"，目标构建号=" +
                      std::to_wstring(options.expected_code));
  WaitForMainProcess(options.main_pid);
  StopAppProcesses(install_dir);
  Sleep(1000);
  StopAppProcesses(install_dir);
  ClearReadOnlyAttributes(install_dir);
  const std::string expected_number_utf8 = Utf8(options.expected_number);
  const SnapshotState snapshot_before =
      GetSnapshotState(install_dir, expected_number_utf8);
  Log(L"prepare", L"Flutter 快照大小=" + std::to_wstring(snapshot_before.size) +
                      L"，sha256=" + snapshot_before.sha256);

  bool dir_writable = TestDirWritable(install_dir);
  bool exe_replaceable = TestExeReplaceable(options.exe);
  for (int i = 0; i < 10 && !exe_replaceable; ++i) {
    Sleep(1000);
    StopAppProcesses(install_dir);
    exe_replaceable = TestExeReplaceable(options.exe);
    dir_writable = TestDirWritable(install_dir);
  }

  if (!dir_writable || !exe_replaceable) {
    if (options.sha256.empty() || !VerifySha256(options.setup, options.sha256)) {
      return FinishFailure(options, install_dir,
                           L"安装目录不可写或主程序仍被占用，且没有可信安装包摘要用于管理员安装");
    }
    WriteSession(L"elevated-install");
    Log(L"elevated", L"当前权限不足，请求管理员权限");
    const std::wstring setup_log = JoinPath(g_work_dir, L"setup-elevated.log");
    DWORD exit_code = 0;
    std::wstring error;
    if (!RunInstaller(options, install_dir, true, setup_log, &exit_code, &error)) {
      return FinishFailure(options, install_dir,
                           L"无法启动管理员安装器：" + error);
    }
    Log(L"elevated", L"安装器退出码=" + std::to_wstring(exit_code));
    if (exit_code != 0) {
      return FinishFailure(options, install_dir,
                           L"管理员安装返回码 " + std::to_wstring(exit_code));
    }
    const int new_build = GetExeBuild(options.exe);
    const SnapshotState snapshot_after = GetSnapshotState(install_dir, expected_number_utf8);
    const bool snapshot_ok = SnapshotAccepted(snapshot_before, snapshot_after);
    if (new_build < options.expected_code ||
        (options.expected_code <= 0 && old_build >= 0 && new_build <= old_build) ||
        !snapshot_ok) {
      return FinishFailure(options, install_dir,
                           L"安装已结束但版本校验未通过：exe 构建号 " +
                               std::to_wstring(new_build) + L"，Flutter 快照校验=" +
                               (snapshot_ok ? L"通过" : L"失败"));
    }
  } else {
    std::wstring last_reason = L"未知错误";
    for (int attempt = 1; attempt <= 2; ++attempt) {
      WriteSession(L"install-attempt-" + std::to_wstring(attempt));
      if (!TestExeReplaceable(options.exe)) {
        last_reason = L"主程序仍被占用或不可写，请关闭其它实例后重试";
        Log(L"install", last_reason);
        Sleep(2000);
        StopAppProcesses(install_dir);
        continue;
      }
      const std::wstring setup_log =
          JoinPath(g_work_dir, L"setup-" + std::to_wstring(attempt) + L".log");
      DWORD exit_code = 0;
      std::wstring error;
      Log(L"install", L"开始第 " + std::to_wstring(attempt) + L" 次静默安装");
      if (!RunInstaller(options, install_dir, false, setup_log, &exit_code, &error)) {
        last_reason = L"启动安装器失败：" + error;
        Log(L"install", last_reason);
        continue;
      }
      Log(L"install", L"安装器退出码=" + std::to_wstring(exit_code));
      if (exit_code != 0) {
        last_reason = L"安装器返回码 " + std::to_wstring(exit_code) + L"，保持原版本";
        continue;
      }

      const int new_build = GetExeBuild(options.exe);
      const SnapshotState snapshot_after = GetSnapshotState(install_dir, expected_number_utf8);
      const bool snapshot_ok = SnapshotAccepted(snapshot_before, snapshot_after);
      Log(L"verify", L"安装后构建号=" + std::to_wstring(new_build) +
                         L"，Flutter 快照校验=" + (snapshot_ok ? L"通过" : L"失败") +
                         L"，新快照 sha256=" + snapshot_after.sha256);
      const bool build_ok = options.expected_code > 0
                                ? new_build >= options.expected_code
                                : !(old_build >= 0 && new_build <= old_build);
      if (build_ok && snapshot_ok) {
        WriteSession(L"install-verified");
        WriteResult(true, L"", L"done", options);
        Log(L"success", L"安装校验通过，准备重启");
        StartApp(options, install_dir);
        DeleteFileW(options.setup.c_str());
        return 0;
      }
      last_reason = L"安装未生效：exe 构建号 " + std::to_wstring(new_build) +
                     L"，目标 " + std::to_wstring(options.expected_code) +
                     L"，Flutter 快照校验=" + (snapshot_ok ? L"通过" : L"失败");
      StopAppProcesses(install_dir);
      Sleep(1000);
    }
    return FinishFailure(options, install_dir, last_reason);
  }

  // 提权安装成功路径。
  WriteSession(L"install-verified");
  WriteResult(true, L"", L"done", options);
  Log(L"success", L"提权安装校验通过，准备重启");
  StartApp(options, install_dir);
  DeleteFileW(options.setup.c_str());
  return 0;
}
