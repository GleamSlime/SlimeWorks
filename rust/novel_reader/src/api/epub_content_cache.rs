//! EPUB 内容缓存的磁盘元数据复用。
//!
//! 把命中完整解压缓存时的「读元数据 + 回填 LRU + 触发预热」收敛到一处，
//! 避免打开/翻页/搜索时重复执行整本解析（含逐章空白页解压）。

use std::path::Path;

use chrono::{DateTime, Utc};
use slime_logger::sw_info;

use crate::book_disk_cache;
use crate::types::NovelContent;

use super::api_search_cache;

/// 完整解压缓存存在时直接复用章节元数据，返回 None 表示需回退正常解析。
pub(super) fn try_load_from_disk(
    file_path: &str,
    path: &Path,
    modified_time: DateTime<Utc>,
    prewarm_disk: bool,
    store_in_cache: bool,
) -> Option<NovelContent> {
    if !path
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case("epub"))
    {
        return None;
    }
    let cached = book_disk_cache::read_content_meta(path)?;
    sw_info!("[Novel] EPUB 章节元数据命中磁盘缓存: {}", file_path);
    if store_in_cache {
        if let Ok(mut cache) = super::get_content_cache().lock() {
            cache.insert(file_path.to_string(), cached.clone(), modified_time);
        }
    }
    if prewarm_disk {
        book_disk_cache::prewarm_epub_cache_async(file_path);
        api_search_cache::prewarm_search_cache_async(file_path.to_string());
    }
    Some(cached)
}
