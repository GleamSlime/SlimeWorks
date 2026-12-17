use std::collections::{HashMap, HashSet, VecDeque};
use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock};

use crate::folder_cover::collect_subtree_folder_ids;
use crate::types::{NovelContent, NovelMetadata};

use super::api_search::strip_all_html_tags;
use super::get_novel_content;

/// 搜索用纯文本章节：已去掉 HTML 标签，供重复搜索/关键词打标签复用。
#[derive(Clone)]
pub(super) struct SearchChapterText {
    pub(super) index: usize,
    pub(super) title: String,
    pub(super) text: String,
}

pub(super) const SEARCH_CACHE_BUDGET_BYTES: usize = 32 * 1024 * 1024;
pub(super) const SEARCH_CACHE_MAX_BOOKS: usize = 8;

/// 按路径 + mtime + 大小缓存的章节纯文本 LRU。
///
/// EPUB 每次搜索都要重新解压整本 zip，TXT 则要整书克隆；缓存后同一本书的
/// 重复搜索只需做一次内存扫描。容量与图片缓存同口径，按全局字节预算淘汰。
#[derive(Default)]
pub(super) struct SearchTextCache {
    books: HashMap<String, Arc<Vec<SearchChapterText>>>,
    order: VecDeque<String>,
    total_bytes: usize,
}

pub(super) fn search_text_cache() -> &'static Mutex<SearchTextCache> {
    static CACHE: OnceLock<Mutex<SearchTextCache>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(SearchTextCache::default()))
}

pub(super) fn search_chapters_bytes(chapters: &[SearchChapterText]) -> usize {
    chapters
        .iter()
        .map(|chapter| chapter.text.len() + chapter.title.len() + 64)
        .sum()
}

pub(super) fn search_text_cache_get(key: &str) -> Option<Arc<Vec<SearchChapterText>>> {
    let mut cache = search_text_cache().lock().ok()?;
    let chapters = cache.books.get(key)?.clone();
    if let Some(pos) = cache.order.iter().position(|item| item == key) {
        cache.order.remove(pos);
    }
    cache.order.push_front(key.to_string());
    Some(chapters)
}

pub(super) fn search_text_cache_put(key: String, chapters: Arc<Vec<SearchChapterText>>) {
    let size = search_chapters_bytes(&chapters);
    if size > SEARCH_CACHE_BUDGET_BYTES {
        return;
    }
    let Ok(mut cache) = search_text_cache().lock() else {
        return;
    };
    if let Some(old) = cache.books.insert(key.clone(), chapters) {
        cache.total_bytes = cache.total_bytes.saturating_sub(search_chapters_bytes(&old));
        if let Some(pos) = cache.order.iter().position(|item| item == &key) {
            cache.order.remove(pos);
        }
    }
    cache.total_bytes = cache.total_bytes.saturating_add(size);
    cache.order.push_front(key);
    while cache.total_bytes > SEARCH_CACHE_BUDGET_BYTES
        || cache.books.len() > SEARCH_CACHE_MAX_BOOKS
    {
        let Some(oldest) = cache.order.pop_back() else {
            break;
        };
        if let Some(removed) = cache.books.remove(&oldest) {
            cache.total_bytes = cache
                .total_bytes
                .saturating_sub(search_chapters_bytes(&removed));
        }
    }
}

pub(super) fn search_cache_key(path: &Path) -> Result<String, String> {
    let metadata = std::fs::metadata(path)
        .map_err(|e| format!("Failed to read file metadata: {}", e))?;
    let mtime = metadata
        .modified()
        .ok()
        .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|duration| duration.as_millis())
        .unwrap_or(0);
    Ok(format!(
        "{}#{}#{}",
        path.to_string_lossy(),
        mtime,
        metadata.len()
    ))
}

pub(super) fn build_search_chapters(
    file_path: &str,
    content: &NovelContent,
) -> Result<Vec<SearchChapterText>, String> {
    let path = Path::new(file_path);
    let is_epub = path
        .extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| ext.eq_ignore_ascii_case("epub"))
        .unwrap_or(false);
    if !is_epub {
        return Ok(content
            .chapters
            .iter()
            .filter_map(|chapter| {
                chapter.content.as_ref().map(|text| SearchChapterText {
                    index: chapter.index,
                    title: chapter.title.clone(),
                    text: strip_all_html_tags(text),
                })
            })
            .collect());
    }

    let mut visible_by_spine: HashMap<usize, usize> = HashMap::new();
    for (visible, chapter) in content.chapters.iter().enumerate() {
        if let Some(spine_index) = crate::parser::EpubParser::source_spine_index(&chapter.id) {
            visible_by_spine.insert(spine_index, visible);
        }
    }
    let mut slots: Vec<Option<SearchChapterText>> =
        (0..content.chapters.len()).map(|_| None).collect();
    crate::parser::EpubParser::for_each_chapter_raw(path, |spine_index, html| {
        let Some(&visible) = visible_by_spine.get(&spine_index) else {
            return;
        };
        let chapter = &content.chapters[visible];
        slots[visible] = Some(SearchChapterText {
            index: chapter.index,
            title: chapter.title.clone(),
            text: strip_all_html_tags(&html),
        });
    })
    .map_err(|e| format!("读取 EPUB 章节失败: {}", e))?;
    Ok(slots.into_iter().flatten().collect())
}

pub(super) fn get_search_chapters(
    file_path: &str,
    content: Option<&NovelContent>,
) -> Result<Arc<Vec<SearchChapterText>>, String> {
    let key = search_cache_key(Path::new(file_path))?;
    if let Some(cached) = search_text_cache_get(&key) {
        return Ok(cached);
    }
    let owned_content;
    let content_ref = match content {
        Some(content) => content,
        None => {
            owned_content = get_novel_content(file_path.to_string())?;
            &owned_content
        }
    };
    let chapters = Arc::new(build_search_chapters(file_path, content_ref)?);
    search_text_cache_put(key, chapters.clone());
    Ok(chapters)
}

pub(super) fn folder_scope_ids(
    folder_id: &Option<String>,
) -> Result<Option<HashSet<String>>, String> {
    let Some(folder_id) = folder_id
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty())
    else {
        return Ok(None);
    };
    let folders = crate::api::get_all_folders()?;
    Ok(Some(
        collect_subtree_folder_ids(folder_id, &folders)
            .into_iter()
            .collect(),
    ))
}

pub(super) fn filter_novels_by_folder(
    novels: Vec<NovelMetadata>,
    scope: &Option<HashSet<String>>,
) -> Vec<NovelMetadata> {
    let Some(scope) = scope else {
        return novels;
    };
    novels
        .into_iter()
        .filter(|novel| {
            novel
                .folder_id
                .as_deref()
                .map(|folder_id| scope.contains(folder_id))
                .unwrap_or(false)
        })
        .collect()
}
