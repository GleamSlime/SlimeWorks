use std::collections::{HashMap, HashSet, VecDeque};
use std::fs::File;
use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

use serde::{Deserialize, Serialize};

use crate::book_disk_cache;
use crate::folder_cover::collect_subtree_folder_ids;
use crate::types::{NovelContent, NovelMetadata};

use super::api_search::strip_all_html_tags;
use super::get_novel_content_impl;

/// 同一本书并发搜索（整库搜索 + 逐本展开 + 阅读页内搜索）时按 key 分片串行化，
/// 避免多个请求同时重复解压/解析同一本书并争用同一个临时文件。
const SEARCH_KEY_LOCK_SHARDS: usize = 32;
static SEARCH_KEY_LOCKS: OnceLock<Vec<Mutex<()>>> = OnceLock::new();
static SEARCH_TMP_SEQ: AtomicU64 = AtomicU64::new(0);

/// 取 key 对应的分片锁，把同一本书的并发解析串行化。
fn search_key_lock(key: &str) -> &'static Mutex<()> {
    let locks = SEARCH_KEY_LOCKS
        .get_or_init(|| (0..SEARCH_KEY_LOCK_SHARDS).map(|_| Mutex::new(())).collect());
    let hash = key.bytes().fold(0usize, |acc, b| {
        acc.wrapping_mul(31).wrapping_add(b as usize)
    });
    &locks[hash % SEARCH_KEY_LOCK_SHARDS]
}

/// 搜索用纯文本章节：已去掉 HTML 标签，供重复搜索/关键词打标签复用。
#[derive(Clone, Serialize, Deserialize)]
pub(crate) struct SearchChapterText {
    pub(crate) index: usize,
    pub(crate) title: String,
    pub(crate) text: String,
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
    // 单本书磁盘缓存已完成解压时直接从磁盘章节 HTML 提取文本，避免再次解压 zip
    if let Some(cache_dir) = book_disk_cache::ready_cache_dir(path) {
        if let Some(spine_paths) = book_disk_cache::read_spine_paths(&cache_dir) {
            let mut complete = true;
            for (spine_index, visible) in &visible_by_spine {
                let Some(resource_path) = spine_paths.get(spine_index) else {
                    complete = false;
                    break;
                };
                let Some(bytes) = book_disk_cache::read_cached_entry(&cache_dir, resource_path)
                else {
                    complete = false;
                    break;
                };
                let chapter = &content.chapters[*visible];
                let html = crate::parser::EpubParser::decode_chapter_bytes_owned(bytes);
                slots[*visible] = Some(SearchChapterText {
                    index: chapter.index,
                    title: chapter.title.clone(),
                    text: strip_all_html_tags(&html),
                });
            }
            if complete {
                return Ok(slots.into_iter().flatten().collect());
            }
            slots.iter_mut().for_each(|slot| *slot = None);
        }
    }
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

fn search_disk_file(file_path: &str) -> Option<PathBuf> {
    let dir = book_disk_cache::cache_dir_for_path(Path::new(file_path))?;
    Some(dir.join(book_disk_cache::SEARCH_TEXT_FILE))
}

fn load_search_chapters_from_disk(file_path: &str) -> Option<Vec<SearchChapterText>> {
    let path = search_disk_file(file_path)?;
    // 整文件读取后 from_str 比 serde_json::from_reader 快约 3 倍，保持磁盘命中路径延迟。
    let text = std::fs::read_to_string(path).ok()?;
    serde_json::from_str(&text).ok()
}

/// 将去标签章节文本原子写入磁盘缓存；临时文件名带序号避免并发覆盖。
fn save_search_chapters_to_disk(file_path: &str, chapters: &[SearchChapterText]) {
    let Some(path) = search_disk_file(file_path) else {
        return;
    };
    // 并发搜索同一本书时不能用固定临时文件名，否则会互相覆盖/rename 失败
    let tmp = path.with_file_name(format!(
        ".search_text.{}.{}.tmp",
        std::process::id(),
        SEARCH_TMP_SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    let write_result = File::create(&tmp).and_then(|file| {
        let mut writer = BufWriter::new(file);
        // 逐章序列化到可复用缓冲：避免整书 8MB 临时 String，也避开 to_writer 逐字符写文件的开销。
        let mut scratch: Vec<u8> = Vec::with_capacity(16 * 1024);
        writer.write_all(b"[")?;
        for (index, chapter) in chapters.iter().enumerate() {
            if index > 0 {
                writer.write_all(b",")?;
            }
            scratch.clear();
            serde_json::to_writer(&mut scratch, chapter).map_err(std::io::Error::other)?;
            writer.write_all(&scratch)?;
        }
        writer.write_all(b"]")?;
        writer.flush()
    });
    if write_result.is_ok() {
        if std::fs::rename(&tmp, &path).is_err() {
            let _ = std::fs::remove_file(&tmp);
        }
    } else {
        let _ = std::fs::remove_file(&tmp);
    }
}

/// 阅读单本书时后台把去标签正文写入磁盘缓存，后续书内搜索直接读磁盘。
pub(crate) fn prewarm_search_cache_async(file_path: String) {
    let Ok(key) = search_cache_key(Path::new(&file_path)) else {
        return;
    };
    let Some(dir) = book_disk_cache::cache_dir_for_path(Path::new(&file_path)) else {
        return;
    };
    if dir.join(book_disk_cache::SEARCH_TEXT_FILE).is_file() {
        return;
    }
    static IN_FLIGHT: OnceLock<Mutex<HashSet<String>>> = OnceLock::new();
    let in_flight = IN_FLIGHT.get_or_init(|| Mutex::new(HashSet::new()));
    {
        let mut guard = in_flight.lock().unwrap_or_else(|e| e.into_inner());
        if !guard.insert(key.clone()) {
            return;
        }
    }
    let thread_key = key.clone();
    let spawned = std::thread::Builder::new()
        .name("novel-search-prewarm".to_string())
        .spawn(move || {
            // 先等待/复用 EPUB 解压缓存，避免与解压线程并发重复解压 zip。
            let path = Path::new(&file_path);
            let is_epub = path
                .extension()
                .and_then(|ext| ext.to_str())
                .map(|ext| ext.eq_ignore_ascii_case("epub"))
                .unwrap_or(false);
            if is_epub {
                // 解压失败仍允许后续旧路径兜底搜索，只是不落搜索磁盘缓存。
                let _ = book_disk_cache::build_epub_cache(path);
            }
            if let Ok(content) = get_novel_content_impl(file_path.clone(), false, false) {
                if is_epub {
                    book_disk_cache::write_content_meta(path, &content);
                }
                if let Ok(chapters) = build_search_chapters(&file_path, &content) {
                    save_search_chapters_to_disk(&file_path, &chapters);
                }
            }
            let mut guard = in_flight.lock().unwrap_or_else(|e| e.into_inner());
            guard.remove(&thread_key);
        });
    if spawned.is_err() {
        let mut guard = in_flight.lock().unwrap_or_else(|e| e.into_inner());
        guard.remove(&key);
    }
}

/// 获取去标签章节文本：依次查内存 LRU、磁盘缓存，未命中时解析并按需落盘。
///
/// 同一本书的未命中解析通过分片锁串行化；`persist_disk` 为 true 时写入
/// `search_text.json`。
pub(crate) fn get_search_chapters(
    file_path: &str,
    content: Option<&NovelContent>,
    persist_disk: bool,
) -> Result<Arc<Vec<SearchChapterText>>, String> {
    let key = search_cache_key(Path::new(file_path))?;
    if let Some(cached) = search_text_cache_get(&key) {
        return Ok(cached);
    }
    if let Some(chapters) = load_search_chapters_from_disk(file_path) {
        let arc = Arc::new(chapters);
        search_text_cache_put(key, arc.clone());
        return Ok(arc);
    }
    // 同一本书并发搜索时只允许一个请求真正解析/解压，其余等待后复用缓存结果
    let _guard = search_key_lock(&key)
        .lock()
        .map_err(|e| e.to_string())?;
    if let Some(cached) = search_text_cache_get(&key) {
        return Ok(cached);
    }
    if let Some(chapters) = load_search_chapters_from_disk(file_path) {
        let arc = Arc::new(chapters);
        search_text_cache_put(key, arc.clone());
        return Ok(arc);
    }
    // TXT 冷搜索直接从解码后的正文切片生成去标签文本，省掉整书章节 String 的一次拷贝。
    let is_txt = Path::new(file_path)
        .extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| ext.eq_ignore_ascii_case("txt"))
        .unwrap_or(false);
    if content.is_none() && is_txt {
        let mut plain_chapters: Vec<SearchChapterText> = Vec::new();
        crate::parser::TxtParser::for_each_chapter_text(file_path, |title, text| {
            let index = plain_chapters.len();
            plain_chapters.push(SearchChapterText {
                index,
                title,
                text: strip_all_html_tags(text),
            });
        })
        .map_err(|e| format!("读取 TXT 章节失败: {}", e))?;
        let chapters = Arc::new(plain_chapters);
        search_text_cache_put(key, chapters.clone());
        if persist_disk {
            save_search_chapters_to_disk(file_path, &chapters);
        }
        return Ok(chapters);
    }

    let owned_content;
    let content_ref = match content {
        Some(content) => content,
        None => {
            owned_content = get_novel_content_impl(file_path.to_string(), false, false)?;
            &owned_content
        }
    };
    let chapters = Arc::new(build_search_chapters(file_path, content_ref)?);
    search_text_cache_put(key, chapters.clone());
    if persist_disk {
        save_search_chapters_to_disk(file_path, &chapters);
    }
    Ok(chapters)
}

pub(crate) fn folder_scope_ids(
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
