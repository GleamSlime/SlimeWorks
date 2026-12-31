//! 跨平台中文输入法共享领域模块（纯 Rust，不依赖 Flutter / librime）。
//!
//! 分层：
//! - `types`：候选、选词事件、词库清单等公共数据结构；
//! - `ranking`：多态统一联想的单点排序公式与候选去重合并；
//! - `storage`：节点/客户端共用的 SQLite 个人词频模型（时间衰减、事件去重、游标变更）；
//! - `manifest`：词库清单读取、SHA-256 校验与安全路径解析；
//! - `api`：节点 `ime_*` action 的 JSON 分发入口。
//!
//! 约束：本 crate 不依赖 `db_module`，也不链接 `librime`，`slime_node` 与客户端可共用。

pub mod api;
pub mod manifest;
pub mod ranking;
pub mod storage;
pub mod types;
