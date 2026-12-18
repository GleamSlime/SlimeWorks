//! EPUB 章节定位：从内容缓存直接解析可见章节对应的 spine 下标，避免整份目录克隆。

use chrono::{DateTime, Utc};
use std::path::Path;

use super::{api_search_cache, get_content_cache, get_novel_content, NovelContent};

/// 解析可见章节下标对应的 EPUB spine 位置；命中内容缓存时只借用缓存项。
pub(super) fn resolve_epub_chapter_spine(
    file_path: &str,
    path: &Path,
    chapter_index: usize,
) -> Result<usize, String> {
    let cached_spine = {
        let modified_time = std::fs::metadata(path)
            .and_then(|metadata| metadata.modified())
            .map(DateTime::<Utc>::from)
            .map_err(|e| format!("Failed to read file metadata: {}", e))?;
        let mut cache = get_content_cache().lock().map_err(|e| e.to_string())?;
        if let Some(entry) = cache.get(file_path) {
            if entry.cached_at >= modified_time {
                Some(resolve_epub_spine_index(&entry.content, chapter_index))
            } else {
                None
            }
        } else {
            None
        }
    };
    match cached_spine {
        Some(result) => {
            // 保持与原 get_novel_content 命中时一致的后台预热行为。
            crate::book_disk_cache::prewarm_epub_cache_async(file_path);
            api_search_cache::prewarm_search_cache_async(file_path.to_string());
            result
        }
        None => {
            let content = get_novel_content(file_path.to_string())?;
            resolve_epub_spine_index(&content, chapter_index)
        }
    }
}

/// 将可见章节下标解析为 EPUB 原始 spine 位置；越界/缺 id 时保持原错误文案。
fn resolve_epub_spine_index(content: &NovelContent, chapter_index: usize) -> Result<usize, String> {
    let chapter = content.chapters.get(chapter_index).ok_or_else(|| {
        format!(
            "Chapter {} not found (visible chapters: {})",
            chapter_index,
            content.chapters.len()
        )
    })?;
    crate::parser::EpubParser::source_spine_index(&chapter.id)
        .ok_or_else(|| format!("Chapter {} is missing EPUB source index", chapter.id))
}
