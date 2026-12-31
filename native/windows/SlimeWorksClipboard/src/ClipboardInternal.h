// 剪切板桥内部声明（不对外导出）
#pragma once
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>

#include <cstdint>
#include <vector>

#include "../include/SlimeWorksClipboard.h"

namespace slimeworks::clipboard {

struct ClipBuffer {
    int32_t kind = SW_CLIP_KIND_NONE;
    std::vector<uint8_t> bytes;
    char mime[40] = {};
    uint64_t sequence = 0;
};

struct ReadOutcome {
    int32_t status = SW_CLIP_EMPTY;
    bool selfWrite = false;  // 命中本进程写入标记
    bool sensitive = false;  // 命中敏感/排除标记
    ClipBuffer buffer;
};

/// 打开剪切板（有限次退避重试）；成功后调用方必须 CloseClipboard()。
bool OpenClipboardWithRetry(HWND owner);

/// 在“调用方已打开剪切板”的前提下读取内容。
/// 顺序：自身写入标记判定 → 敏感标记排除 → 文本(text UTF-8) → PNG → CF_DIBV5 → CF_DIB。
ReadOutcome ReadClipboardLocked();

/// 写入系统剪切板（内部完成 OpenClipboard / EmptyClipboard / SetClipboardData 与自身写入标记）。
/// 成功返回 SW_CLIP_OK 并通过 outSequence 返回写入后的系统序列号。
int32_t WriteClipboard(int32_t kind, const uint8_t* data, size_t len, uint64_t* outSequence);

/// FNV-1a 64 位哈希（仅用于自身写入回环判定，不落盘、不可逆）。
uint64_t HashPayload(int32_t kind, const uint8_t* data, size_t len);

/// 记录 / 查询最近一次自身写入（序列号 + 内容哈希），用于监听线程排除自身写入。
void RememberSelfWrite(uint64_t sequence, uint64_t hash);
bool IsSelfWriteEcho(uint64_t sequence, uint64_t hash);

}  // namespace slimeworks::clipboard
