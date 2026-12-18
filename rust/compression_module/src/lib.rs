//! 自适应压缩核心模块（Rust）。
//!
//! 分层：
//! - `scanner`：目录递归、扩展名初筛、ffprobe 确认、指纹与去重入队；
//! - `rules`：预设 + 尺寸/码率选项 → 白名单 FFmpeg 参数与容器决策；
//! - `process`：子进程、进度解析、进程树取消；
//! - `pipeline`：单文件执行（转码→校验→同目录命名→源文件策略）与崩溃恢复续跑；
//! - `store`：SQLite（目录/任务/成品索引/幂等请求）；
//! - `scheduler`：全局并发、排队、取消、扫描线程与累计实际耗时；
//! - `api`：FFI 与 Node action 共用的 JSON 入口。
//!
//! 本 crate 不依赖 Flutter：无头节点用自己的数据目录初始化即可完整工作。

pub mod api;
pub mod capabilities_cache;
pub mod fault;
pub mod fingerprint;
pub mod paths;
pub mod pipeline;
pub mod probe;
pub mod process;
pub mod recovery;
pub mod rules;
pub mod scanner;
pub mod scheduler;
pub mod store;
pub mod trash;
pub mod types;

use std::sync::atomic::AtomicBool;

/// 应用/节点正在正常退出：此时被终止的任务落 `interrupted`，重启后自动继续；
/// 用户主动取消仍然是终态 `cancelled`。
pub static SHUTTING_DOWN: AtomicBool = AtomicBool::new(false);
