// 系统剪切板格式读取 / 写入 / 敏感内容排除
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include "ClipboardInternal.h"

#include <cstdio>
#include <cstring>

namespace slimeworks::clipboard {
namespace {

// 本进程写入时附加的私有标记格式：值 = SelfWriteToken（magic + pid + counter）。
// 只用于让监听线程识别“这是自己刚写进去的内容”，不属于敏感标记，也不会被其它软件识别。
constexpr wchar_t kSelfWriteFormatName[] = L"SlimeWorks.Clipboard.SelfWrite";
constexpr uint32_t kSelfWriteMagic = 0x4C574D53u;  // 'S''W''M''L' 小端

struct SelfWriteToken {
    uint32_t magic;
    uint32_t pid;
    uint32_t counter;
    uint32_t reserved;
};

// 敏感 / 排除标记（密码管理器与系统剪切板历史/云同步约定）：
//   ExcludeClipboardContentFromMonitorProcessing  存在即排除（Windows 10+ 剪切板历史/云同步）
//   Clipboard Viewer Ignore                       存在即排除（KeePass 等经典密码管理器）
//   CanIncludeInClipboardHistory                  DWORD，0 = 不进入剪切板历史
//   CanUploadToCloudClipboard                     DWORD，0 = 不上传云剪切板
UINT FormatId(const wchar_t* name) {
    return RegisterClipboardFormatW(name);
}

bool IsFormatPresent(UINT formatId) {
    return formatId != 0 && IsClipboardFormatAvailable(formatId) != FALSE;
}

void CopyMime(char (&dst)[40], const char* text) {
    std::snprintf(dst, sizeof(dst), "%s", text != nullptr ? text : "");
    dst[sizeof(dst) - 1] = '\0';
}

HGLOBAL MakeGlobalCopy(const void* data, SIZE_T bytes) {
    if (data == nullptr || bytes == 0) {
        return nullptr;
    }
    HGLOBAL handle = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, bytes);
    if (handle == nullptr) {
        return nullptr;
    }
    void* dst = GlobalLock(handle);
    if (dst == nullptr) {
        GlobalFree(handle);
        return nullptr;
    }
    std::memcpy(dst, data, bytes);
    GlobalUnlock(handle);
    return handle;
}

bool IsSelfWriteMarkerValid() {
    const UINT formatId = FormatId(kSelfWriteFormatName);
    if (!IsFormatPresent(formatId)) {
        return false;
    }
    HANDLE handle = GetClipboardData(formatId);
    if (handle == nullptr || GlobalSize(handle) < sizeof(SelfWriteToken)) {
        return false;
    }
    const void* data = GlobalLock(handle);
    if (data == nullptr) {
        return false;
    }
    SelfWriteToken token = {};
    std::memcpy(&token, data, sizeof(token));
    GlobalUnlock(handle);
    return token.magic == kSelfWriteMagic && token.pid == GetCurrentProcessId();
}

/// DWORD 型排除标记：格式存在且值为 0（或无法读取，保守排除）时返回 true。
bool DwordMarkerExcludes(UINT formatId) {
    if (!IsFormatPresent(formatId)) {
        return false;
    }
    HANDLE handle = GetClipboardData(formatId);
    if (handle == nullptr) {
        return true;
    }
    if (GlobalSize(handle) < sizeof(DWORD)) {
        return true;
    }
    const void* data = GlobalLock(handle);
    if (data == nullptr) {
        return true;
    }
    DWORD value = 0;
    std::memcpy(&value, data, sizeof(value));
    GlobalUnlock(handle);
    return value == 0;
}

bool IsClipboardMarkedSensitive() {
    static const UINT kExcludeMonitor = FormatId(L"ExcludeClipboardContentFromMonitorProcessing");
    static const UINT kViewerIgnore = FormatId(L"Clipboard Viewer Ignore");
    static const UINT kCanIncludeHistory = FormatId(L"CanIncludeInClipboardHistory");
    static const UINT kCanUploadCloud = FormatId(L"CanUploadToCloudClipboard");
    if (IsFormatPresent(kExcludeMonitor) || IsFormatPresent(kViewerIgnore)) {
        return true;
    }
    return DwordMarkerExcludes(kCanIncludeHistory) || DwordMarkerExcludes(kCanUploadCloud);
}

int32_t ReadTextEntry(ClipBuffer* out) {
    if (IsClipboardFormatAvailable(CF_UNICODETEXT) == FALSE) {
        return SW_CLIP_EMPTY;
    }
    HANDLE handle = GetClipboardData(CF_UNICODETEXT);
    if (handle == nullptr) {
        return SW_CLIP_EMPTY;
    }
    const wchar_t* text = static_cast<const wchar_t*>(GlobalLock(handle));
    if (text == nullptr) {
        return SW_CLIP_EMPTY;
    }
    const size_t maxChars = static_cast<size_t>(GlobalSize(handle)) / sizeof(wchar_t);
    size_t chars = 0;
    while (chars < maxChars && text[chars] != L'\0') {
        ++chars;
    }
    int32_t status = SW_CLIP_EMPTY;
    if (chars > 0 && chars <= 0x7FFFFFFFu) {
        const int sourceChars = static_cast<int>(chars);
        const int needed = WideCharToMultiByte(CP_UTF8, 0, text, sourceChars, nullptr, 0, nullptr, nullptr);
        if (needed > 0) {
            if (static_cast<size_t>(needed) > SW_CLIPBOARD_MAX_TEXT_BYTES) {
                status = SW_CLIP_ERR_TOO_LARGE;
            } else {
                out->bytes.resize(static_cast<size_t>(needed));
                const int written = WideCharToMultiByte(CP_UTF8, 0, text, sourceChars,
                                                        reinterpret_cast<char*>(out->bytes.data()), needed, nullptr,
                                                        nullptr);
                if (written == needed) {
                    out->kind = SW_CLIP_KIND_TEXT;
                    CopyMime(out->mime, "text/plain; charset=utf-8");
                    status = SW_CLIP_OK;
                } else {
                    out->bytes.clear();
                }
            }
        }
    }
    GlobalUnlock(handle);
    return status;
}

int32_t ReadBinaryEntry(UINT formatId, int32_t kind, const char* mime, const uint8_t* signature,
                        size_t signatureLen, ClipBuffer* out) {
    if (!IsFormatPresent(formatId)) {
        return SW_CLIP_EMPTY;
    }
    HANDLE handle = GetClipboardData(formatId);
    if (handle == nullptr) {
        return SW_CLIP_EMPTY;
    }
    const SIZE_T size = GlobalSize(handle);
    if (size == 0) {
        return SW_CLIP_EMPTY;
    }
    if (static_cast<size_t>(size) > SW_CLIPBOARD_MAX_IMAGE_BYTES) {
        return SW_CLIP_ERR_TOO_LARGE;
    }
    const uint8_t* data = static_cast<const uint8_t*>(GlobalLock(handle));
    if (data == nullptr) {
        return SW_CLIP_EMPTY;
    }
    int32_t status = SW_CLIP_EMPTY;
    const bool signatureOk =
        signature == nullptr || (static_cast<size_t>(size) >= signatureLen && std::memcmp(data, signature, signatureLen) == 0);
    if (signatureOk) {
        out->bytes.assign(data, data + static_cast<size_t>(size));
        out->kind = kind;
        CopyMime(out->mime, mime);
        status = SW_CLIP_OK;
    }
    GlobalUnlock(handle);
    return status;
}

}  // namespace

bool OpenClipboardWithRetry(HWND owner) {
    for (int attempt = 0; attempt < 8; ++attempt) {
        if (OpenClipboard(owner)) {
            return true;
        }
        ::Sleep(static_cast<DWORD>(4 + attempt * 4));
    }
    return false;
}

ReadOutcome ReadClipboardLocked() {
    ReadOutcome outcome;
    outcome.status = SW_CLIP_EMPTY;
    outcome.buffer.sequence = static_cast<uint64_t>(GetClipboardSequenceNumber());

    // 1) 自身写入标记（只影响监听回调与“自身写入”标志；显式 read 仍返回内容）
    outcome.selfWrite = IsSelfWriteMarkerValid();

    // 2) 敏感内容排除：命中即不读取任何内容
    if (IsClipboardMarkedSensitive()) {
        outcome.sensitive = true;
        outcome.status = SW_CLIP_ERR_SENSITIVE;
        return outcome;
    }

    // 3) 文本优先
    int32_t status = ReadTextEntry(&outcome.buffer);
    if (status == SW_CLIP_OK || status == SW_CLIP_ERR_TOO_LARGE) {
        outcome.status = status;
        return outcome;
    }
    if (status == SW_CLIP_EMPTY) {
        outcome.buffer = ClipBuffer();
        outcome.buffer.sequence = static_cast<uint64_t>(GetClipboardSequenceNumber());
    }

    // 4) PNG 注册格式（Chromium / Electron / Firefox 等复制图片时通常提供）
    const UINT pngFormat = FormatId(L"PNG");
    static const uint8_t kPngSignature[8] = {0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A};
    status = ReadBinaryEntry(pngFormat, SW_CLIP_KIND_PNG, "image/png", kPngSignature, sizeof(kPngSignature),
                             &outcome.buffer);
    if (status == SW_CLIP_OK || status == SW_CLIP_ERR_TOO_LARGE) {
        outcome.status = status;
        return outcome;
    }

    // 5) DIBV5 优先（保留 alpha/色彩空间），其次 DIB
    status = ReadBinaryEntry(CF_DIBV5, SW_CLIP_KIND_DIB, "image/bmp", nullptr, 0, &outcome.buffer);
    if (status == SW_CLIP_OK || status == SW_CLIP_ERR_TOO_LARGE) {
        outcome.status = status;
        return outcome;
    }
    status = ReadBinaryEntry(CF_DIB, SW_CLIP_KIND_DIB, "image/bmp", nullptr, 0, &outcome.buffer);
    if (status == SW_CLIP_OK || status == SW_CLIP_ERR_TOO_LARGE) {
        outcome.status = status;
        return outcome;
    }

    outcome.status = SW_CLIP_EMPTY;
    return outcome;
}

int32_t WriteClipboard(int32_t kind, const uint8_t* data, size_t len, uint64_t* outSequence) {
    if (outSequence != nullptr) {
        *outSequence = 0;
    }
    if (data == nullptr || len == 0) {
        return SW_CLIP_ERR_INVALID;
    }
    if (kind != SW_CLIP_KIND_TEXT && kind != SW_CLIP_KIND_PNG && kind != SW_CLIP_KIND_DIB) {
        return SW_CLIP_ERR_INVALID;
    }
    if (kind == SW_CLIP_KIND_TEXT && len > SW_CLIPBOARD_MAX_TEXT_BYTES) {
        return SW_CLIP_ERR_TOO_LARGE;
    }
    if (kind != SW_CLIP_KIND_TEXT && len > SW_CLIPBOARD_MAX_IMAGE_BYTES) {
        return SW_CLIP_ERR_TOO_LARGE;
    }
    if (len > 0x7FFFFFFFu) {
        return SW_CLIP_ERR_TOO_LARGE;
    }

    // 先在剪切板之外准备好全部内存（GlobalAlloc），尽量缩短占用剪切板的时间。
    HGLOBAL contentHandle = nullptr;
    UINT targetFormat = 0;
    if (kind == SW_CLIP_KIND_TEXT) {
        // 校验 UTF-8 合法性并转换为 UTF-16（含结尾 NUL）
        const int sourceBytes = static_cast<int>(len);
        const int wideChars = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                                  reinterpret_cast<const char*>(data), sourceBytes, nullptr, 0);
        if (wideChars <= 0) {
            return SW_CLIP_ERR_INVALID;
        }
        std::vector<wchar_t> wide(static_cast<size_t>(wideChars) + 1, L'\0');
        if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, reinterpret_cast<const char*>(data), sourceBytes,
                                wide.data(), wideChars) != wideChars) {
            return SW_CLIP_ERR_INVALID;
        }
        contentHandle = MakeGlobalCopy(wide.data(), wide.size() * sizeof(wchar_t));
        targetFormat = CF_UNICODETEXT;
    } else if (kind == SW_CLIP_KIND_PNG) {
        contentHandle = MakeGlobalCopy(data, len);
        targetFormat = FormatId(L"PNG");
        if (targetFormat == 0) {
            if (contentHandle != nullptr) {
                GlobalFree(contentHandle);
            }
            return SW_CLIP_ERR_UNSUPPORTED;
        }
    } else {
        // DIB：按头部 biSize 选择 CF_DIBV5（BITMAPV5HEADER，124 字节）或 CF_DIB。
        DWORD headerSize = 0;
        if (len >= sizeof(DWORD)) {
            std::memcpy(&headerSize, data, sizeof(headerSize));
        }
        targetFormat = (headerSize >= 124) ? CF_DIBV5 : CF_DIB;
        contentHandle = MakeGlobalCopy(data, len);
    }
    if (contentHandle == nullptr) {
        return SW_CLIP_ERR_NOMEM;
    }

    SelfWriteToken token = {};
    token.magic = kSelfWriteMagic;
    token.pid = GetCurrentProcessId();
    static LONG s_writeCounter = 0;
    token.counter = static_cast<uint32_t>(InterlockedIncrement(&s_writeCounter));
    HGLOBAL markerHandle = MakeGlobalCopy(&token, sizeof(token));
    if (markerHandle == nullptr) {
        GlobalFree(contentHandle);
        return SW_CLIP_ERR_NOMEM;
    }

    if (!OpenClipboardWithRetry(nullptr)) {
        GlobalFree(contentHandle);
        GlobalFree(markerHandle);
        return SW_CLIP_ERR_BUSY;
    }

    int32_t status = SW_CLIP_OK;
    if (!EmptyClipboard()) {
        status = SW_CLIP_ERR_BUSY;
    }
    if (status == SW_CLIP_OK) {
        if (SetClipboardData(targetFormat, contentHandle) == nullptr) {
            status = SW_CLIP_ERR_NOMEM;  // 失败时内存仍归本进程，需自行释放
        } else {
            contentHandle = nullptr;  // 成功后由系统接管
        }
    }
    if (status == SW_CLIP_OK) {
        const UINT markerFormat = FormatId(kSelfWriteFormatName);
        if (markerFormat != 0 && SetClipboardData(markerFormat, markerHandle) != nullptr) {
            markerHandle = nullptr;  // 系统接管；写入失败不致命（监听线程还有序列号/哈希兜底）
        }
    }
    CloseClipboard();

    if (contentHandle != nullptr) {
        GlobalFree(contentHandle);
    }
    if (markerHandle != nullptr) {
        GlobalFree(markerHandle);
    }
    if (status == SW_CLIP_OK && outSequence != nullptr) {
        *outSequence = static_cast<uint64_t>(GetClipboardSequenceNumber());
    }
    return status;
}

}  // namespace slimeworks::clipboard
