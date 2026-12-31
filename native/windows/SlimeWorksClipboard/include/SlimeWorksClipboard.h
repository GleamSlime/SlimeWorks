/*
 * SlimeWorks Windows 剪切板监听与读写桥（C ABI）
 *
 * 定位：仅负责“系统剪切板”这一层的监听、读取、写入与敏感内容排除；
 * 剪切板内容的端到端加密、上传节点、历史记录均由主应用（Dart + Rust clipboard_module）
 * 完成，本 DLL 不接触密钥、不联网、不落盘任何剪切板内容。
 *
 * 线程模型：
 *   - sw_clipboard_start 会创建一个专属监听线程（隐藏顶层窗口 +
 *     AddClipboardFormatListener），回调在该线程触发；回调内允许调用
 *     sw_clipboard_read / sw_clipboard_write，但必须快速返回（耗时操作请自行转投其它线程）。
 *   - sw_clipboard_read / sw_clipboard_write 可在任意线程调用（内部自行 OpenClipboard
 *     并做有限重试），不要在自己的回调用里长时间阻塞。
 *   - 使用本 DLL 的进程在卸载/退出前应调用 sw_clipboard_stop。
 *
 * 隐私约定：
 *   - 命中敏感标记（ExcludeClipboardContentFromMonitorProcessing、Clipboard Viewer Ignore、
 *     CanIncludeInClipboardHistory=0、CanUploadToCloudClipboard=0）时，read 返回
 *     SW_CLIP_ERR_SENSITIVE 且不回传任何内容，监听回调也不会触发。
 *   - 自身通过 sw_clipboard_write 写入的内容会带私有标记与序列号记录，监听回调不会回放，
 *     避免“写回系统剪切板 → 又被采集 → 再上传”的循环。
 */
#ifndef SLIMEWORKS_CLIPBOARD_H
#define SLIMEWORKS_CLIPBOARD_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32)
#if defined(SW_CLIPBOARD_STATIC)
#define SW_CLIP_API
#elif defined(SW_CLIPBOARD_EXPORTS)
#define SW_CLIP_API __declspec(dllexport)
#else
#define SW_CLIP_API __declspec(dllimport)
#endif
#else
#define SW_CLIP_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* 版本号：(主版本 << 16) | 次版本 */
#define SW_CLIPBOARD_VERSION 0x00010000u

/* 与 PRD 一致的大小上限：文本 256KB、图片 10MB，按实际交付字节数计算。 */
#define SW_CLIPBOARD_MAX_TEXT_BYTES (256u * 1024u)
#define SW_CLIPBOARD_MAX_IMAGE_BYTES (10u * 1024u * 1024u)

enum sw_clipboard_kind {
  SW_CLIP_KIND_NONE = 0,
  /* data 为 UTF-8 文本（不含结尾 NUL），mime 为 "text/plain; charset=utf-8" */
  SW_CLIP_KIND_TEXT = 1,
  /* data 为完整 PNG 字节，mime 为 "image/png" */
  SW_CLIP_KIND_PNG = 2,
  /* data 为 CF_DIBV5 / CF_DIB 原始字节（不含 14 字节 BMP 文件头），mime 为 "image/bmp" */
  SW_CLIP_KIND_DIB = 3
};

enum sw_clipboard_status {
  SW_CLIP_OK = 0,
  SW_CLIP_EMPTY = 1,
  SW_CLIP_ERR_INVALID = -1,
  SW_CLIP_ERR_BUSY = -2,
  SW_CLIP_ERR_SENSITIVE = -3,
  SW_CLIP_ERR_TOO_LARGE = -4,
  SW_CLIP_ERR_NOMEM = -5,
  SW_CLIP_ERR_STATE = -6,
  SW_CLIP_ERR_UNSUPPORTED = -7
};

/*
 * 一次剪切板读取结果。
 * data 指向的内存由本 DLL 分配，必须调用 sw_clipboard_free_item 释放。
 * sequence 为读取瞬间的系统剪切板序列号（GetClipboardSequenceNumber）。
 */
typedef struct sw_clipboard_item {
  int32_t kind;        /* sw_clipboard_kind */
  const uint8_t* data; /* UTF-8 文本 / PNG / DIB 字节 */
  size_t len;
  char mime[40];       /* 以 NUL 结尾的 ASCII MIME */
  uint64_t sequence;
} sw_clipboard_item;

/*
 * 剪切板变化回调（仅在监听线程触发）。
 * item 及其中 data 只在回调期间有效；需要保留请自行拷贝。
 * 敏感内容、超过大小上限的内容、本 DLL 自身写入的内容不会触发回调。
 */
typedef void (*sw_clipboard_callback)(const sw_clipboard_item* item, void* user_data);

/*
 * 启动监听（幂等：已启动时返回 SW_CLIP_ERR_STATE）。
 * 返回 SW_CLIP_OK 时监听窗口已注册成功；callback 为空返回 SW_CLIP_ERR_INVALID。
 * 启动时只记录当前序列号为基线，不会把启动前已有的剪切板内容当作新变化回调。
 */
SW_CLIP_API int32_t sw_clipboard_start(sw_clipboard_callback callback, void* user_data);

/* 停止监听并等待监听线程退出（未启动时为空操作）。返回后不会再触发回调。 */
SW_CLIP_API void sw_clipboard_stop(void);

/*
 * 同步读取当前系统剪切板（文本优先，其次 PNG，最后 DIB）。
 * 返回：
 *   SW_CLIP_OK            成功，out_item 已填充（需 sw_clipboard_free_item）
 *   SW_CLIP_EMPTY         当前剪切板无文本/图片
 *   SW_CLIP_ERR_SENSITIVE 命中敏感/排除标记（不回传内容）
 *   SW_CLIP_ERR_TOO_LARGE 超出文本 256KB / 图片 10MB 上限
 *   SW_CLIP_ERR_BUSY      无法打开剪切板（被其它进程占用）
 *   SW_CLIP_ERR_INVALID / SW_CLIP_ERR_NOMEM
 */
SW_CLIP_API int32_t sw_clipboard_read(sw_clipboard_item* out_item);

/* 释放 sw_clipboard_read 填写的数据；对已清零的 item 调用是安全的。 */
SW_CLIP_API void sw_clipboard_free_item(sw_clipboard_item* item);

/*
 * 写入系统剪切板，并写入自身写入标记（监听回调不会回放本次写入）。
 *   kind: SW_CLIP_KIND_TEXT / SW_CLIP_KIND_PNG / SW_CLIP_KIND_DIB
 *   mime: 可选提示；当 kind 为 PNG 且 mime 为 "image/bmp" 时按 DIB 写入（便于 Dart 侧直接回写 history 中的图片）
 * 返回 SW_CLIP_OK 或错误码；成功后可调用 sw_clipboard_sequence() 读取新的序列号。
 */
SW_CLIP_API int32_t sw_clipboard_write(int32_t kind, const uint8_t* data, size_t len, const char* mime);

/* 当前系统剪切板序列号（GetClipboardSequenceNumber）；失败返回 0。 */
SW_CLIP_API uint64_t sw_clipboard_sequence(void);

/* 监听是否处于运行状态：1 运行中，0 未运行。 */
SW_CLIP_API int32_t sw_clipboard_is_running(void);

/* 返回 SW_CLIPBOARD_VERSION。 */
SW_CLIP_API uint32_t sw_clipboard_version(void);

#ifdef __cplusplus
}
#endif

#endif /* SLIMEWORKS_CLIPBOARD_H */
