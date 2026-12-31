// SlimeWorks 剪切板桥：监听线程 + C ABI 导出（sw_clipboard_*）
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <atomic>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <new>

#include "../include/SlimeWorksClipboard.h"
#include "ClipboardInternal.h"

namespace {

constexpr wchar_t kListenerClassName[] = L"SlimeWorksClipboardListenerWnd";
constexpr wchar_t kListenerWindowTitle[] = L"SlimeWorksClipboardListener";

struct ListenerState {
    sw_clipboard_callback callback = nullptr;
    void* userData = nullptr;
    std::atomic<HWND> hwnd{nullptr};
    DWORD threadId = 0;
    HANDLE thread = nullptr;
    HANDLE readyEvent = nullptr;
    bool registerOk = false;
    uint64_t lastSequence = 0;  // 仅监听线程访问
};

HINSTANCE g_clipInstance = nullptr;
std::mutex g_apiMutex;             // 仅保护 start/stop 的全局监听状态
ListenerState* g_listener = nullptr;

std::atomic<uint64_t> g_selfWriteSequence{0};
std::atomic<uint64_t> g_selfWriteHash{0};

}  // namespace

// ---------------------------------------------------------------------------
// 内部状态：自身写入记录与哈希（声明在 ClipboardInternal.h）
// ---------------------------------------------------------------------------

namespace slimeworks::clipboard {

uint64_t HashPayload(int32_t kind, const uint8_t* data, size_t len) {
    uint64_t hash = 1469598103934665603ull;  // FNV-1a 64 位偏移基准
    auto mix = [&hash](const uint8_t* bytes, size_t count) {
        for (size_t i = 0; i < count; ++i) {
            hash ^= static_cast<uint64_t>(bytes[i]);
            hash *= 1099511628211ull;  // FNV 质数
        }
    };
    mix(reinterpret_cast<const uint8_t*>(&kind), sizeof(kind));
    if (data != nullptr && len > 0) {
        mix(data, len);
    }
    return hash;
}

void RememberSelfWrite(uint64_t sequence, uint64_t hash) {
    g_selfWriteSequence.store(sequence, std::memory_order_release);
    g_selfWriteHash.store(hash, std::memory_order_release);
}

bool IsSelfWriteEcho(uint64_t sequence, uint64_t hash) {
    const uint64_t recordedSequence = g_selfWriteSequence.load(std::memory_order_acquire);
    const uint64_t recordedHash = g_selfWriteHash.load(std::memory_order_acquire);
    return recordedSequence != 0 && sequence <= recordedSequence && hash == recordedHash;
}

}  // namespace slimeworks::clipboard

// ---------------------------------------------------------------------------
// 监听线程
// ---------------------------------------------------------------------------

namespace {

using slimeworks::clipboard::HashPayload;
using slimeworks::clipboard::OpenClipboardWithRetry;
using slimeworks::clipboard::ReadClipboardLocked;
using slimeworks::clipboard::ReadOutcome;

/// 监听线程收到 WM_CLIPBOARDUPDATE：读取并回调（敏感 / 超限 / 自身写入一律不回调）。
void HandleClipboardUpdate(ListenerState* state) {
    if (state == nullptr) {
        return;
    }
    const uint64_t sequence = static_cast<uint64_t>(GetClipboardSequenceNumber());
    if (sequence == 0 || sequence == state->lastSequence) {
        return;
    }
    state->lastSequence = sequence;

    // 快速路径：序列号与本进程最近一次写入一致，直接跳过（不必打开剪切板）。
    if (sequence == g_selfWriteSequence.load(std::memory_order_acquire)) {
        return;
    }
    if (!OpenClipboardWithRetry(state->hwnd.load())) {
        return;
    }
    ReadOutcome outcome = ReadClipboardLocked();
    CloseClipboard();

    if (outcome.status != SW_CLIP_OK) {
        // 敏感内容（SW_CLIP_ERR_SENSITIVE）、超限（TOO_LARGE）、空内容（EMPTY）都不回调。
        return;
    }
    if (outcome.selfWrite) {
        return;  // 本进程写入标记（例如同时有其它监听者再次打开剪切板的情况）
    }
    const uint64_t hash = HashPayload(outcome.buffer.kind, outcome.buffer.bytes.data(), outcome.buffer.bytes.size());
    if (slimeworks::clipboard::IsSelfWriteEcho(sequence, hash)) {
        return;  // 标记缺失时的兜底：序列号 + 内容哈希判定为自身写入回环
    }
    if (state->callback == nullptr) {
        return;
    }
    sw_clipboard_item item = {};
    item.kind = outcome.buffer.kind;
    item.data = outcome.buffer.bytes.empty() ? nullptr : outcome.buffer.bytes.data();
    item.len = outcome.buffer.bytes.size();
    std::memcpy(item.mime, outcome.buffer.mime, sizeof(item.mime));
    item.mime[sizeof(item.mime) - 1] = '\0';
    item.sequence = outcome.buffer.sequence != 0 ? outcome.buffer.sequence : sequence;
    state->callback(&item, state->userData);
}

LRESULT CALLBACK ListenerWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    if (msg == WM_NCCREATE) {
        const CREATESTRUCTW* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
        if (cs != nullptr) {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
        }
        return TRUE;
    }
    ListenerState* state = reinterpret_cast<ListenerState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    switch (msg) {
        case WM_CLIPBOARDUPDATE:
            HandleClipboardUpdate(state);
            return 0;
        case WM_CLOSE:
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            RemoveClipboardFormatListener(hwnd);
            if (state != nullptr) {
                state->hwnd.store(nullptr);
            }
            PostQuitMessage(0);
            return 0;
        default:
            return DefWindowProcW(hwnd, msg, wParam, lParam);
    }
}

DWORD WINAPI ListenerThreadProc(LPVOID param) {
    ListenerState* state = static_cast<ListenerState*>(param);
    if (state == nullptr) {
        return 1;
    }
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = &ListenerWndProc;
    wc.hInstance = g_clipInstance;
    wc.lpszClassName = kListenerClassName;
    if (RegisterClassExW(&wc) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        state->registerOk = false;
        SetEvent(state->readyEvent);
        return 1;
    }
    // 隐藏的顶层窗口（无 WS_VISIBLE）：既可接收 WM_CLIPBOARDUPDATE，也不出现在任务栏/Alt+Tab。
    HWND hwnd = CreateWindowExW(0, kListenerClassName, kListenerWindowTitle, WS_OVERLAPPED, 0, 0, 0, 0, nullptr,
                                nullptr, g_clipInstance, state);
    if (hwnd == nullptr) {
        state->registerOk = false;
        SetEvent(state->readyEvent);
        return 2;
    }
    state->hwnd.store(hwnd);
    state->registerOk = AddClipboardFormatListener(hwnd) != FALSE;
    if (state->registerOk) {
        // 只把启动时的序列号作为基线，不把已有剪切板内容当作新变化。
        state->lastSequence = static_cast<uint64_t>(GetClipboardSequenceNumber());
    }
    SetEvent(state->readyEvent);
    if (!state->registerOk) {
        DestroyWindow(hwnd);
        return 3;
    }

    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return 0;
}

/// 停止并回收监听状态（不持有 g_apiMutex，由调用方保证串行）。
void TeardownListener(ListenerState* state) {
    if (state == nullptr) {
        return;
    }
    HWND hwnd = state->hwnd.load();
    if (hwnd != nullptr) {
        PostMessageW(hwnd, WM_CLOSE, 0, 0);
    } else if (state->threadId != 0 && state->thread != nullptr) {
        PostThreadMessageW(state->threadId, WM_QUIT, 0, 0);
    }
    if (state->thread != nullptr) {
        const DWORD wait = WaitForSingleObject(state->thread, 5000);
        if (wait != WAIT_OBJECT_0 && state->threadId != 0) {
            // 兜底：窗口已不存在但消息循环未退出时，投递 WM_QUIT 再等一次。
            PostThreadMessageW(state->threadId, WM_QUIT, 0, 0);
            WaitForSingleObject(state->thread, 2000);
        }
        CloseHandle(state->thread);
        state->thread = nullptr;
    }
    if (state->readyEvent != nullptr) {
        CloseHandle(state->readyEvent);
        state->readyEvent = nullptr;
    }
    delete state;
}

}  // namespace

// ---------------------------------------------------------------------------
// DllMain
// ---------------------------------------------------------------------------

extern "C" BOOL APIENTRY DllMain(HMODULE module, DWORD reason, LPVOID /*reserved*/) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_clipInstance = module;
        DisableThreadLibraryCalls(module);
    } else if (reason == DLL_PROCESS_DETACH) {
        // 兜底：调用方若忘记 stop，在卸载前尽力停止监听线程，避免线程执行已卸载的代码。
        // 规范用法仍是在 FreeLibrary / 进程退出前显式调用 sw_clipboard_stop。
        if (g_listener != nullptr) {
            sw_clipboard_stop();
        }
    }
    return TRUE;
}

// ---------------------------------------------------------------------------
// 导出 C ABI
// ---------------------------------------------------------------------------

extern "C" int32_t sw_clipboard_start(sw_clipboard_callback callback, void* user_data) {
    if (callback == nullptr) {
        return SW_CLIP_ERR_INVALID;
    }
    std::lock_guard<std::mutex> lock(g_apiMutex);
    if (g_listener != nullptr) {
        return SW_CLIP_ERR_STATE;  // 已启动：保持幂等语义，不重复创建监听
    }
    ListenerState* state = new (std::nothrow) ListenerState();
    if (state == nullptr) {
        return SW_CLIP_ERR_NOMEM;
    }
    state->callback = callback;
    state->userData = user_data;
    state->readyEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (state->readyEvent == nullptr) {
        delete state;
        return SW_CLIP_ERR_NOMEM;
    }
    state->thread = CreateThread(nullptr, 0, &ListenerThreadProc, state, 0, &state->threadId);
    if (state->thread == nullptr) {
        CloseHandle(state->readyEvent);
        delete state;
        return SW_CLIP_ERR_NOMEM;
    }
    const DWORD wait = WaitForSingleObject(state->readyEvent, 8000);
    if (wait != WAIT_OBJECT_0 || !state->registerOk) {
        // 监听窗口创建或 AddClipboardFormatListener 失败
        if (wait != WAIT_OBJECT_0 && state->threadId != 0) {
            PostThreadMessageW(state->threadId, WM_QUIT, 0, 0);
            WaitForSingleObject(state->thread, 2000);
        } else {
            WaitForSingleObject(state->thread, 2000);
        }
        CloseHandle(state->thread);
        CloseHandle(state->readyEvent);
        delete state;
        return SW_CLIP_ERR_STATE;
    }
    g_listener = state;
    return SW_CLIP_OK;
}

extern "C" void sw_clipboard_stop(void) {
    ListenerState* state = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_apiMutex);
        state = g_listener;
        g_listener = nullptr;
    }
    TeardownListener(state);
}

extern "C" int32_t sw_clipboard_read(sw_clipboard_item* out_item) {
    if (out_item == nullptr) {
        return SW_CLIP_ERR_INVALID;
    }
    std::memset(out_item, 0, sizeof(*out_item));
    if (!OpenClipboardWithRetry(nullptr)) {
        return SW_CLIP_ERR_BUSY;
    }
    const ReadOutcome outcome = ReadClipboardLocked();
    CloseClipboard();
    if (outcome.status != SW_CLIP_OK) {
        return outcome.status;
    }
    const size_t len = outcome.buffer.bytes.size();
    uint8_t* copy = nullptr;
    if (len > 0) {
        copy = static_cast<uint8_t*>(std::malloc(len));
        if (copy == nullptr) {
            return SW_CLIP_ERR_NOMEM;
        }
        std::memcpy(copy, outcome.buffer.bytes.data(), len);
    }
    out_item->kind = outcome.buffer.kind;
    out_item->data = copy;
    out_item->len = len;
    std::memcpy(out_item->mime, outcome.buffer.mime, sizeof(out_item->mime));
    out_item->mime[sizeof(out_item->mime) - 1] = '\0';
    out_item->sequence = outcome.buffer.sequence;
    return SW_CLIP_OK;
}

extern "C" void sw_clipboard_free_item(sw_clipboard_item* item) {
    if (item == nullptr) {
        return;
    }
    std::free(const_cast<uint8_t*>(item->data));
    std::memset(item, 0, sizeof(*item));
}

extern "C" int32_t sw_clipboard_write(int32_t kind, const uint8_t* data, size_t len, const char* mime) {
    if (data == nullptr || len == 0) {
        return SW_CLIP_ERR_INVALID;
    }
    int32_t effectiveKind = kind;
    // Dart 侧把历史中的 DIB 图片原样回写时，mime 为 image/bmp：按 DIB 写入系统剪切板。
    if (kind == SW_CLIP_KIND_PNG && mime != nullptr && std::strcmp(mime, "image/bmp") == 0) {
        effectiveKind = SW_CLIP_KIND_DIB;
    }
    uint64_t sequence = 0;
    const int32_t status = slimeworks::clipboard::WriteClipboard(effectiveKind, data, len, &sequence);
    if (status == SW_CLIP_OK) {
        const uint64_t hash = HashPayload(effectiveKind, data, len);
        slimeworks::clipboard::RememberSelfWrite(sequence, hash);
    }
    return status;
}

extern "C" uint64_t sw_clipboard_sequence(void) {
    return static_cast<uint64_t>(GetClipboardSequenceNumber());
}

extern "C" int32_t sw_clipboard_is_running(void) {
    std::lock_guard<std::mutex> lock(g_apiMutex);
    return g_listener != nullptr ? 1 : 0;
}

extern "C" uint32_t sw_clipboard_version(void) {
    return SW_CLIPBOARD_VERSION;
}
