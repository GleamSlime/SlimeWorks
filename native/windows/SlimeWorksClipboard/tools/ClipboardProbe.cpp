// SlimeWorks 剪切板手动验收辅助工具（控制台）
//
// 用法：
//   ClipboardProbe.exe read                读取当前剪切板并打印元数据（不打印内容）
//   ClipboardProbe.exe read --show         额外打印文本内容（仅本机调试用，勿用于日志）
//   ClipboardProbe.exe write-text <文本>   写入文本并打印写入后的序列号
//   ClipboardProbe.exe write-image <路径>  写入 PNG 图片文件（按 PNG 注册格式）
//   ClipboardProbe.exe listen [秒数]       启动监听并打印每次变化元数据（不打印内容），默认 20 秒
//
// 验证要点：密码管理器复制的密码不会触发 listen 回调；本工具 write-* 写入后 listen 不应打印自身写入；
// 超过 256KB 的文本 / 10MB 的图片显示 too large。
#include <windows.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "SlimeWorksClipboard.h"

namespace {

std::string WideToUtf8(const wchar_t* text) {
  if (text == nullptr) {
    return std::string();
  }
  const int len = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (len <= 1) {
    return std::string();
  }
  std::string out(static_cast<size_t>(len - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, out.data(), len - 1, nullptr, nullptr);
  return out;
}

const char* StatusName(int32_t status) {
  switch (status) {
    case SW_CLIP_OK: return "OK";
    case SW_CLIP_EMPTY: return "EMPTY";
    case SW_CLIP_ERR_INVALID: return "INVALID";
    case SW_CLIP_ERR_BUSY: return "BUSY";
    case SW_CLIP_ERR_SENSITIVE: return "SENSITIVE(已排除)";
    case SW_CLIP_ERR_TOO_LARGE: return "TOO_LARGE(超限)";
    case SW_CLIP_ERR_NOMEM: return "NOMEM";
    case SW_CLIP_ERR_STATE: return "STATE";
    case SW_CLIP_ERR_UNSUPPORTED: return "UNSUPPORTED";
    default: return "UNKNOWN";
  }
}

const char* KindName(int32_t kind) {
  switch (kind) {
    case SW_CLIP_KIND_TEXT: return "text";
    case SW_CLIP_KIND_PNG: return "png";
    case SW_CLIP_KIND_DIB: return "dib";
    default: return "none";
  }
}

bool ReadFileBytes(const wchar_t* path, std::vector<uint8_t>* out) {
  HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return false;
  }
  LARGE_INTEGER size = {};
  if (!GetFileSizeEx(file, &size) || size.QuadPart <= 0 || size.QuadPart > static_cast<LONGLONG>(64 * 1024 * 1024)) {
    CloseHandle(file);
    return false;
  }
  out->resize(static_cast<size_t>(size.QuadPart));
  DWORD total = 0;
  while (total < out->size()) {
    DWORD chunk = 0;
    if (!ReadFile(file, out->data() + total, static_cast<DWORD>(out->size() - total), &chunk, nullptr) || chunk == 0) {
      CloseHandle(file);
      return false;
    }
    total += chunk;
  }
  CloseHandle(file);
  return true;
}

int CommandRead(bool showContent) {
  sw_clipboard_item item = {};
  const int32_t status = sw_clipboard_read(&item);
  std::printf("read -> %s (%d)\n", StatusName(status), status);
  if (status == SW_CLIP_OK) {
    std::printf("  kind=%s len=%zu mime=%s sequence=%llu\n", KindName(item.kind), item.len, item.mime,
                static_cast<unsigned long long>(item.sequence));
    if (showContent && item.kind == SW_CLIP_KIND_TEXT) {
      std::printf("  text(前 200 字节)=%.*s\n", static_cast<int>(item.len < 200 ? item.len : 200),
                  reinterpret_cast<const char*>(item.data));
    }
    sw_clipboard_free_item(&item);
  }
  return status == SW_CLIP_OK || status == SW_CLIP_EMPTY || status == SW_CLIP_ERR_SENSITIVE || status == SW_CLIP_ERR_TOO_LARGE ? 0 : 1;
}

int CommandWriteText(const wchar_t* text) {
  const std::string utf8 = WideToUtf8(text);
  if (utf8.empty()) {
    std::printf("文本为空\n");
    return 1;
  }
  const int32_t status = sw_clipboard_write(SW_CLIP_KIND_TEXT, reinterpret_cast<const uint8_t*>(utf8.data()), utf8.size(),
                                            "text/plain; charset=utf-8");
  std::printf("write-text -> %s (%d) sequence=%llu\n", StatusName(status), status,
              static_cast<unsigned long long>(sw_clipboard_sequence()));
  return status == SW_CLIP_OK ? 0 : 1;
}

int CommandWriteImage(const wchar_t* path) {
  std::vector<uint8_t> bytes;
  if (!ReadFileBytes(path, &bytes)) {
    std::printf("无法读取文件\n");
    return 1;
  }
  static const uint8_t kPng[8] = {0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A};
  const bool isPng = bytes.size() >= 8 && std::memcmp(bytes.data(), kPng, 8) == 0;
  const int32_t kind = isPng ? SW_CLIP_KIND_PNG : SW_CLIP_KIND_DIB;
  const int32_t status = sw_clipboard_write(kind, bytes.data(), bytes.size(), isPng ? "image/png" : "image/bmp");
  std::printf("write-image -> %s (%d) kind=%s sequence=%llu\n", StatusName(status), status, KindName(kind),
              static_cast<unsigned long long>(sw_clipboard_sequence()));
  return status == SW_CLIP_OK ? 0 : 1;
}

void __cdecl OnClipboardItem(const sw_clipboard_item* item, void* /*userData*/) {
  if (item == nullptr) {
    return;
  }
  std::printf("[变化] kind=%s len=%zu mime=%s sequence=%llu\n", KindName(item->kind), item->len, item->mime,
              static_cast<unsigned long long>(item->sequence));
  std::fflush(stdout);
}

int CommandListen(int seconds) {
  const int32_t status = sw_clipboard_start(&OnClipboardItem, nullptr);
  std::printf("sw_clipboard_start -> %s (%d)\n", StatusName(status), status);
  if (status != SW_CLIP_OK) {
    return 1;
  }
  std::printf("正在监听 %d 秒；请在此期间复制文本/图片（密码管理器内容不应出现回调）...\n", seconds);
  std::fflush(stdout);
  for (int i = 0; i < seconds * 10; ++i) {
    Sleep(100);
  }
  sw_clipboard_stop();
  std::printf("已停止监听。\n");
  return 0;
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  SetConsoleOutputCP(CP_UTF8);
  if (argc < 2) {
    std::printf("用法: ClipboardProbe.exe read [--show] | write-text <文本> | write-image <路径> | listen [秒数]\n");
    return 2;
  }
  const std::wstring command = argv[1];
  if (command == L"read") {
    const bool show = argc >= 3 && std::wstring(argv[2]) == L"--show";
    return CommandRead(show);
  }
  if (command == L"write-text") {
    if (argc < 3) {
      std::printf("缺少文本参数\n");
      return 2;
    }
    return CommandWriteText(argv[2]);
  }
  if (command == L"write-image") {
    if (argc < 3) {
      std::printf("缺少图片路径参数\n");
      return 2;
    }
    return CommandWriteImage(argv[2]);
  }
  if (command == L"listen") {
    int seconds = 20;
    if (argc >= 3) {
      seconds = _wtoi(argv[2]);
    }
    if (seconds < 1) seconds = 1;
    if (seconds > 600) seconds = 600;
    return CommandListen(seconds);
  }
  std::printf("未知命令\n");
  return 2;
}
