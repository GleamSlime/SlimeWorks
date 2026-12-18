/// Novel Reader 模块
///
/// 功能：
/// - 扫描指定目录下的 txt、epub 文件（递归）
/// - 使用 db_module 存储书籍元数据
/// - 解析和渲染 txt、epub 内容
pub mod ai_tasks;
pub mod api;
mod book_disk_cache;
pub mod cover_cache;
pub mod detection;
pub mod folder_cover;
pub mod http_bridge_register;
pub mod parser;
pub mod scanner;
pub mod search_index;
pub mod types;

pub use ai_tasks::*;
pub use api::*;
pub use detection::{NovelDetectionDocument, NovelDetectionSample, NOVEL_GENRES};
pub use types::*;

// 重新导出 SearchMatch 用于 Flutter
pub use api::SearchMatch;
