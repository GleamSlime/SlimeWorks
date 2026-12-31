//! 跨端加密剪切板共享领域模块（纯 Rust，不依赖 Flutter / librime）。
//!
//! 分层：
//! - `types`：条目、配置与大小限制常量；
//! - `crypto`：HKDF-SHA256 派生 + AES-256-GCM 端到端加解密（节点不持密钥，只存密文）；
//! - `storage`：密文 blob 落盘与 SQLite 元数据/去重/墓碑/游标；
//! - `api`：节点 `clipboard_*` action 的 JSON 分发入口。

pub mod api;
pub mod crypto;
pub mod storage;
pub mod types;
