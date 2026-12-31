#ifndef SW_RIME_SHIM_H
#define SW_RIME_SHIM_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 对 librime C API（rime_api.h）的最小 C 桥接。
/// Swift 不直接触碰 RIME_STRUCT 宏与 RimeApi 函数指针表，统一经由本 shim 调用。

typedef struct SwRimeEngine SwRimeEngine;

/// Rime 按键码（与 X11 keysym 一致，来自 rime_api.h 依赖的键盘常量）。
enum {
    SW_RIME_KEY_BACKSPACE = 0xff08,
    SW_RIME_KEY_RETURN = 0xff0d,
    SW_RIME_KEY_ESCAPE = 0xff1b,
    SW_RIME_KEY_SPACE = 0x20,
    SW_RIME_KEY_DELETE = 0xffff,
    SW_RIME_KEY_LEFT = 0xff51,
    SW_RIME_KEY_RIGHT = 0xff53,
};

/// 上下文回调：在 RimeFreeContext 之前同步调用，字符串指针只在回调期间有效。
typedef void (*SwRimeContextCallback)(
    void* userdata,
    const char* preedit,
    int cursor_pos,
    int page_no,
    int page_size,
    bool is_last_page,
    int highlighted_index,
    const char* const* candidates,
    int candidate_count,
    const char* commit_preview);

/// 上屏回调：字符串指针只在回调期间有效。
typedef void (*SwRimeCommitCallback)(void* userdata, const char* commit_text);

/// 创建并初始化引擎（setup → initialize → 维护部署 → 默认 schema）。
/// 失败返回 NULL，并把可读错误写入 errbuf。
SwRimeEngine* sw_rime_create(const char* shared_dir,
                             const char* user_dir,
                             const char* log_dir,
                             const char* schema_id,
                             char* errbuf,
                             size_t errlen);

/// 销毁引擎（销毁会话并 finalize）。
void sw_rime_destroy(SwRimeEngine* engine);

/// 引擎是否已初始化成功且持有会话。
bool sw_rime_is_ready(const SwRimeEngine* engine);

/// 处理按键；返回 librime 是否接受该按键。
bool sw_rime_process_key(SwRimeEngine* engine, int keycode, int mask);

/// 读取当前上下文；成功返回 true 并触发回调。
bool sw_rime_get_context(SwRimeEngine* engine, SwRimeContextCallback cb, void* userdata);

/// 读取待上屏文本；有上屏返回 true 并触发回调。
bool sw_rime_get_commit(SwRimeEngine* engine, SwRimeCommitCallback cb, void* userdata);

/// 选择当前页第 index 个候选（0 起）。
bool sw_rime_select_candidate_on_current_page(SwRimeEngine* engine, int index);

/// 翻页；backward=true 上一页。
bool sw_rime_change_page(SwRimeEngine* engine, bool backward);

/// 提交当前组合（原始输入或首选）。
bool sw_rime_commit_composition(SwRimeEngine* engine);

/// 清空当前组合。
void sw_rime_clear_composition(SwRimeEngine* engine);

/// 切换 schema。
bool sw_rime_select_schema(SwRimeEngine* engine, const char* schema_id);

/// 当前 schema 是否处于 ascii 模式。
bool sw_rime_get_ascii_mode(SwRimeEngine* engine);

/// 设置 ascii_mode 选项。
void sw_rime_set_ascii_mode(SwRimeEngine* engine, bool ascii);

/// librime 版本号字符串。
const char* sw_rime_version(void);

#ifdef __cplusplus
}
#endif

#endif /* SW_RIME_SHIM_H */
