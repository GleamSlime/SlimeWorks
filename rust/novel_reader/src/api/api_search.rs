use flutter_rust_bridge::frb;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet, VecDeque};
use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock};

use crate::folder_cover::collect_subtree_folder_ids;
use crate::types::{NovelContent, NovelMetadata};

use super::{get_library, get_novel_content};

/// 搜索匹配结果
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SearchMatch {
    pub chapter_index: usize,
    pub chapter_title: String,
    pub position: usize,
    pub snippet: String,
}

/// 搜索结果：包含书籍元数据和匹配计数
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NovelSearchResult {
    pub novel: NovelMetadata,
    pub match_count: usize,
}

/// 搜索批次结果
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SearchBatchResult {
    pub results: Vec<NovelSearchResult>,
    pub completed: usize,
    pub total: usize,
    pub is_finished: bool,
}

/// 搜索用纯文本章节：已去掉 HTML 标签，供重复搜索/关键词打标签复用。
#[derive(Clone)]
struct SearchChapterText {
    index: usize,
    title: String,
    text: String,
}

const SEARCH_CACHE_BUDGET_BYTES: usize = 32 * 1024 * 1024;
const SEARCH_CACHE_MAX_BOOKS: usize = 8;

/// 按路径 + mtime + 大小缓存的章节纯文本 LRU。
///
/// EPUB 每次搜索都要重新解压整本 zip，TXT 则要整书克隆；缓存后同一本书的
/// 重复搜索只需做一次内存扫描。容量与图片缓存同口径，按全局字节预算淘汰。
#[derive(Default)]
struct SearchTextCache {
    books: HashMap<String, Arc<Vec<SearchChapterText>>>,
    order: VecDeque<String>,
    total_bytes: usize,
}

fn search_text_cache() -> &'static Mutex<SearchTextCache> {
    static CACHE: OnceLock<Mutex<SearchTextCache>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(SearchTextCache::default()))
}

fn search_chapters_bytes(chapters: &[SearchChapterText]) -> usize {
    chapters
        .iter()
        .map(|chapter| chapter.text.len() + chapter.title.len() + 64)
        .sum()
}

fn search_text_cache_get(key: &str) -> Option<Arc<Vec<SearchChapterText>>> {
    let mut cache = search_text_cache().lock().ok()?;
    let chapters = cache.books.get(key)?.clone();
    if let Some(pos) = cache.order.iter().position(|item| item == key) {
        cache.order.remove(pos);
    }
    cache.order.push_front(key.to_string());
    Some(chapters)
}

fn search_text_cache_put(key: String, chapters: Arc<Vec<SearchChapterText>>) {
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

fn search_cache_key(path: &Path) -> Result<String, String> {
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

fn build_search_chapters(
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

fn get_search_chapters(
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

fn folder_scope_ids(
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

fn filter_novels_by_folder(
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

fn count_matches_in_chapters(chapters: &[SearchChapterText], keyword_lower: &str) -> usize {
    chapters
        .iter()
        .map(|chapter| count_matches(&chapter.text, keyword_lower))
        .sum()
}

// 全局搜索取消标志
static SEARCH_CANCELLED: OnceLock<Arc<Mutex<bool>>> = OnceLock::new();

fn get_search_cancelled() -> &'static Arc<Mutex<bool>> {
    SEARCH_CANCELLED.get_or_init(|| Arc::new(Mutex::new(false)))
}

/// 每章最多返回的匹配数：正常阅读里一个关键词在一章命中上百次已是极端，
/// 继续收集只会放大响应体与卡片列表，拖慢整次搜索。
const MAX_MATCHES_PER_CHAPTER: usize = 200;

/// 单次搜索最多返回的匹配总数。
///
/// 只限「每章」挡不住一本几百章的书：全命中最坏会生成几万个片段，
/// 响应体过大导致客户端 12s 超时，节点还会把 CPU 全耗在这次请求上。
const MAX_TOTAL_MATCHES: usize = 2000;

fn is_search_cancelled() -> bool {
    get_search_cancelled()
        .lock()
        .map(|flag| *flag)
        .unwrap_or(false)
}

/// 简单地去除所有HTML标签（用于搜索）
pub(crate) fn strip_all_html_tags(html: &str) -> String {
    use regex::Regex;
    use std::sync::OnceLock;

    static TAG_REGEX: OnceLock<Regex> = OnceLock::new();
    let tag_regex = TAG_REGEX.get_or_init(|| Regex::new(r"<[^>]+>").unwrap());
    let result = tag_regex.replace_all(html, "");

    // 解码常见的 HTML 实体
    let result = result.replace("&nbsp;", " ");
    let result = result.replace("&lt;", "<");
    let result = result.replace("&gt;", ">");
    let result = result.replace("&amp;", "&");
    let result = result.replace("&quot;", "\"");
    let result = result.replace("&#39;", "'");

    result.to_string()
}

/// 搜索书籍内容中的关键词（支持EPUB按需加载）
pub fn search_in_novel(file_path: String, keyword: String) -> Result<Vec<SearchMatch>, String> {
    let path = Path::new(&file_path);
    if path.extension().and_then(|e| e.to_str()).is_none() {
        return Err("Invalid file extension".to_string());
    }

    // 每次新搜索都清掉上一次的取消标志，避免一次取消把所有后续搜索都拦掉。
    if let Ok(mut flag) = get_search_cancelled().lock() {
        *flag = false;
    }

    // 命中纯文本缓存时无需再载入整本内容/解压 EPUB
    let chapters = get_search_chapters(&file_path, None)?;
    let mut matches = Vec::new();
    for chapter in chapters.iter() {
        if is_search_cancelled() || matches.len() >= MAX_TOTAL_MATCHES {
            break;
        }
        // chapter.index 已是可见列表下标，搜索结果可直接用于跳章。
        search_in_text(&chapter.text, &keyword, chapter.index, &chapter.title, &mut matches);
    }

    Ok(matches)
}

/// 在文本中搜索关键词并添加到匹配列表
///
/// 旧实现把正文转成 `Vec<char>` 后按字符滑窗逐个比较，长章节是 O(n·m) 的
/// 逐位比较；这里改成对 `str::find` 的循环匹配，标准库内部走 memchr，
/// 顺序扫描一遍即可。
fn search_in_text(
    clean_text: &str,
    keyword: &str,
    chapter_index: usize,
    chapter_title: &str,
    matches: &mut Vec<SearchMatch>,
) {
    let keyword_lower = keyword.to_lowercase();
    if keyword_lower.is_empty() {
        return;
    }
    let text_lower = clean_text.to_lowercase();
    if text_lower.len() < keyword_lower.len() {
        return;
    }

    // 片段要按原文字符切；整章只在首次命中时才展开，未命中章节省掉 4 倍内存分配
    let mut text_chars: Option<Vec<char>> = None;
    let kw_chars = keyword_lower.chars().count();
    let chapter_start = matches.len();
    let mut search_from = 0usize;
    // search_from 对应的原文字符偏移；小写化极少改变字符数，CJK 完全一致
    let mut char_offset = 0usize;

    let mut scanned = 0usize;
    while search_from < text_lower.len() {
        // 单次搜索要能被「取消」和「总量上限」及时打断：
        // 否则整本书扫完才返回，客户端早就 12s 超时了。
        if matches.len() >= MAX_TOTAL_MATCHES {
            return;
        }
        scanned += 1;
        if scanned % 64 == 0 && is_search_cancelled() {
            return;
        }
        let Some(found) = text_lower[search_from..].find(keyword_lower.as_str()) else {
            break;
        };
        let match_start = search_from + found;
        char_offset += text_lower[search_from..match_start].chars().count();
        let char_start = char_offset;
        let chars = text_chars.get_or_insert_with(|| clean_text.chars().collect());
        let start_char = char_start.saturating_sub(50);
        let end_char = (char_start + kw_chars + 50).min(chars.len());
        let snippet: String = chars[start_char..end_char].iter().collect();

        matches.push(SearchMatch {
            chapter_index,
            chapter_title: chapter_title.to_string(),
            position: char_start, // 以字符为单位的位置
            snippet,
        });
        if matches.len() - chapter_start >= MAX_MATCHES_PER_CHAPTER {
            break;
        }

        search_from = match_start + keyword_lower.len();
        char_offset += text_lower[match_start..search_from].chars().count();
    }
}

/// 只统计关键词出现次数（不构造片段），供书库全文搜索使用。
fn count_matches(clean_text: &str, keyword_lower: &str) -> usize {
    if keyword_lower.is_empty() {
        return 0;
    }
    let text_lower = clean_text.to_lowercase();
    text_lower.match_indices(keyword_lower).count()
}

/// 取消搜索
#[frb(sync)]
pub fn cancel_search() -> Result<(), String> {
    let cancelled = get_search_cancelled();
    if let Ok(mut flag) = cancelled.lock() {
        *flag = true;
    }
    Ok(())
}

/// 在所有书籍中搜索关键词（批量搜索，支持进度反馈和取消）
/// `folder_id` 为空时搜索全书库；指定文件夹时仅搜索该文件夹及其子文件夹。
pub fn search_in_all_novels_batched(
    keyword: String,
    batch_size: usize,
    folder_id: Option<String>,
) -> Result<Vec<SearchBatchResult>, String> {
    if keyword.is_empty() {
        return Ok(Vec::new());
    }

    // 重置取消标志
    {
        let cancelled = get_search_cancelled();
        if let Ok(mut flag) = cancelled.lock() {
            *flag = false;
        }
    }

    let keyword_lower = keyword.to_lowercase();
    if keyword_lower.is_empty() {
        return Ok(Vec::new());
    }

    let scope = folder_scope_ids(&folder_id)?;
    let library = get_library().lock().map_err(|e| e.to_string())?;
    let novels = filter_novels_by_folder(library.clone(), &scope);
    drop(library); // 释放锁

    let total = novels.len();
    let mut all_batches: Vec<SearchBatchResult> = Vec::new();
    if total == 0 {
        return Ok(Vec::new());
    }

    // 分批处理
    for (batch_idx, chunk) in novels.chunks(batch_size).enumerate() {
        // 检查是否取消
        {
            let cancelled = get_search_cancelled();
            if let Ok(flag) = cancelled.lock() {
                if *flag {
                    // 返回当前已有结果，标记为已完成
                    if !all_batches.is_empty() {
                        // 更新最后一个批次为已完成
                        if let Some(last) = all_batches.last_mut() {
                            last.is_finished = true;
                        }
                    }
                    return Ok(all_batches);
                }
            }
        }

        let mut batch_results = Vec::new();

        for novel in chunk {
            // 再次检查取消标志（更频繁）
            {
                let cancelled = get_search_cancelled();
                if let Ok(flag) = cancelled.lock() {
                    if *flag {
                        break;
                    }
                }
            }

            // 命中去标签纯文本缓存则无需再次解压/克隆整本书
            match get_search_chapters(&novel.file_path, None) {
                Ok(chapters) => {
                    let match_count = count_matches_in_chapters(&chapters, &keyword_lower);
                    if match_count > 0 {
                        batch_results.push(NovelSearchResult {
                            novel: novel.clone(),
                            match_count,
                        });
                    }
                }
                Err(_) => continue,
            }
        }

        let completed = (batch_idx + 1) * batch_size.min(total);
        let is_finished = completed >= total;

        // 按匹配数排序当前批次
        batch_results.sort_by(|a, b| b.match_count.cmp(&a.match_count));

        all_batches.push(SearchBatchResult {
            results: batch_results,
            completed: completed.min(total),
            total,
            is_finished,
        });
    }

    Ok(all_batches)
}

/// 在所有书籍中搜索关键词（批量搜索，性能优化）
/// 返回包含关键词的书籍列表及其匹配数；`folder_id` 与批处理版本语义一致。
/// 注意：此函数不支持取消和进度反馈，建议使用 search_in_all_novels_batched
pub fn search_in_all_novels(
    keyword: String,
    folder_id: Option<String>,
) -> Result<Vec<NovelSearchResult>, String> {
    if keyword.is_empty() {
        return Ok(Vec::new());
    }

    let keyword_lower = keyword.to_lowercase();
    if keyword_lower.is_empty() {
        return Ok(Vec::new());
    }

    let scope = folder_scope_ids(&folder_id)?;
    let library = get_library().lock().map_err(|e| e.to_string())?;
    let novels = filter_novels_by_folder(library.clone(), &scope);
    drop(library); // 释放锁以允许并发处理

    let mut results = Vec::new();

    // 并发搜索所有书籍
    use rayon::prelude::*;

    let search_results: Vec<_> = novels
        .par_iter()
        .filter_map(|novel| {
            match get_search_chapters(&novel.file_path, None) {
                Ok(chapters) => {
                    let match_count = count_matches_in_chapters(&chapters, &keyword_lower);
                    if match_count > 0 {
                        Some(NovelSearchResult {
                            novel: novel.clone(),
                            match_count,
                        })
                    } else {
                        None
                    }
                }
                Err(_) => None,
            }
        })
        .collect();

    results.extend(search_results);

    // 按匹配数排序（匹配越多越靠前）
    results.sort_by(|a, b| b.match_count.cmp(&a.match_count));

    Ok(results)
}

// ─────────────────────────────────────────────────────────────────────────────
// 全文搜索层 DB / 文件测试（全部走隔离 HOME，见 crate::api::test_env）
// ─────────────────────────────────────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::super::test_env::*;
    use super::*;
    use crate::api::get_all_novels;

    /// 统计某个章节索引上的命中条数
    fn count_by_chapter(matches: &[SearchMatch], chapter_index: usize) -> usize {
        matches.iter().filter(|m| m.chapter_index == chapter_index).count()
    }

    #[test]
    fn search_in_novel_txt_collects_every_occurrence() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_txt");
        // 第 0 章 2 处「剑」，第 1 章 1 处
        let p = write_novel_txt(&dir, "剑search", "他提起长剑，剑光如霜。", "剑归鞘中。");

        let matches = search_in_novel(p.to_string_lossy().into_owned(), "剑".to_string()).unwrap();
        assert_eq!(matches.len(), 3, "应找出全部 3 处命中");
        assert_eq!(count_by_chapter(&matches, 0), 2);
        assert_eq!(count_by_chapter(&matches, 1), 1);
        assert_eq!(matches[0].chapter_title, "第一章 开端");
        assert_eq!(matches[2].chapter_title, "第二章 结局");
        for m in &matches {
            assert!(m.snippet.contains('剑'), "片段必须包含命中词");
        }
        // 位置以「字符」为单位且在同一章节内递增
        let first = matches[0].position;
        let second = matches[1].position;
        assert!(second > first, "第二个命中位置应更靠后");
        // 中文多字节：位置必须落在「剑」这个字符上，而不是字节偏移
        let cleaned_first_body = "第一章 开端\n他提起长剑，剑光如霜。".to_string();
        let expect = cleaned_first_body.chars().position(|c| c == '剑').unwrap();
        assert_eq!(first, expect, "命中位置应为字符下标");
    }

    #[test]
    fn search_is_case_insensitive_and_strips_html_tags() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_case");
        // 大小写混排 + 关键词被 HTML 标签打断
        let body = "Shadow of the hill.\n<p>星</p>辰大海，<b>星辰</b>之力。";
        let p = dir.join("混合大小写.txt");
        write_text(&p, body);

        let upper = search_in_novel(p.to_string_lossy().into_owned(), "SHADOW".to_string()).unwrap();
        assert_eq!(upper.len(), 1, "大小写不敏感应命中");

        let cn = search_in_novel(p.to_string_lossy().into_owned(), "星辰".to_string()).unwrap();
        assert_eq!(cn.len(), 2, "去掉 HTML 标签后被打断的「星辰」也应命中");
        assert!(cn.iter().all(|m| m.chapter_index == 0), "无章节标记的 txt 应全在第 0 章");

        // 空关键词 → 直接零命中（不报错）
        assert!(search_in_novel(p.to_string_lossy().into_owned(), String::new())
            .unwrap()
            .is_empty());
        // 未命中 → 空列表
        assert!(search_in_novel(p.to_string_lossy().into_owned(), "绝不存在词".to_string())
            .unwrap()
            .is_empty());
    }

    #[test]
    fn search_in_novel_error_branches() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_err");
        // 文件不存在
        assert!(search_in_novel(
            dir.join("查无此书.txt").to_string_lossy().into_owned(),
            "任意".to_string()
        )
        .is_err());
        // 无扩展名
        let noext = dir.join("无扩展名");
        write_text(&noext, "一些文字");
        assert_eq!(
            search_in_novel(noext.to_string_lossy().into_owned(), "词".to_string()).unwrap_err(),
            "Invalid file extension"
        );
        // 不支持的扩展名（内容读取阶段就会失败）
        let chm = dir.join("假书.chm");
        write_text(&chm, "ITSF 伪装文件");
        assert!(search_in_novel(chm.to_string_lossy().into_owned(), "词".to_string()).is_err());
    }

    #[test]
    fn search_in_novel_epub_matches_right_chapter() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_epub");
        let p = write_minimal_epub(&dir, "epub检索", "风起于青萍之末。", "青萍之末风止。");
        // epub 走「按需加载 + 去标签」分支
        let hits = search_in_novel(p.to_string_lossy().into_owned(), "青萍".to_string()).unwrap();
        assert_eq!(hits.len(), 2, "两章各命中一次");
        assert_eq!(hits[0].chapter_index, 0);
        assert_eq!(hits[1].chapter_index, 1);
        assert!(!hits[0].snippet.contains("<p>"), "片段里的 HTML 标签应已被剥掉");
        assert!(hits[0].snippet.contains("青萍"));
    }

    #[test]
    fn search_in_all_novels_ranks_by_hits_and_skips_broken_entries() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_all");
        let many = write_novel_txt(&dir, "多命中", "潮水 潮水 潮水。", "退潮。");
        let one = write_novel_txt(&dir, "单命中", "一次潮水。", "别的字。");
        let broken = write_novel_txt(&dir, "文件丢失", "潮水。", "退潮。");
        let nm = add_single_novel(&many);
        let no = add_single_novel(&one);
        let nb = add_single_novel(&broken);
        std::fs::remove_file(&broken).unwrap();

        let results = search_in_all_novels("潮水".to_string(), None).unwrap();
        assert_eq!(results.len(), 2, "解析失败的条目应被跳过而不是中断搜索");
        assert_eq!(results[0].novel.id, nm.id, "命中数多的必须排在前");
        assert!(results[0].match_count > results[1].match_count);
        assert_eq!(results[1].novel.id, no.id);
        assert_eq!(results[0].novel.file_path, many.to_string_lossy());
        assert!(!results.iter().any(|r| r.novel.id == nb.id));

        // 空关键词 / 全库无命中 → 空结果
        assert!(search_in_all_novels(String::new(), None).unwrap().is_empty());
        assert!(search_in_all_novels("全库都不会有的词".to_string(), None)
            .unwrap()
            .is_empty());
        assert_eq!(get_all_novels().unwrap().len(), 3, "搜索不应改变库内容");
    }

    #[test]
    fn search_in_all_novels_batched_reports_progress() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_batch");
        let a = write_novel_txt(&dir, "批次甲", "灯塔 灯塔。", "无。");
        let b = write_novel_txt(&dir, "批次乙", "一座灯塔。", "无。");
        add_single_novel(&a);
        add_single_novel(&b);

        let batches = search_in_all_novels_batched("灯塔".to_string(), 1, None).unwrap();
        assert_eq!(batches.len(), 2, "两本书按批大小 1 应分两批");
        assert_eq!(batches[0].total, 2);
        assert_eq!(batches[0].completed, 1);
        assert!(!batches[0].is_finished);
        assert_eq!(batches[0].results.len(), 1);
        assert_eq!(batches[0].results[0].match_count, 2);
        assert_eq!(batches[1].completed, 2);
        assert!(batches[1].is_finished);
        assert_eq!(batches[1].results[0].match_count, 1);

        // 批大小大于总数 → 单批完成
        let single = search_in_all_novels_batched("灯塔".to_string(), 50, None).unwrap();
        assert_eq!(single.len(), 1);
        assert!(single[0].is_finished);
        assert_eq!(single[0].completed, 2);

        // 空关键词 → 不产生任何批次
        assert!(search_in_all_novels_batched(String::new(), 1, None)
            .unwrap()
            .is_empty());

        // 未命中的关键词 → 有批次但结果为空
        let none =
            search_in_all_novels_batched("不可能存在的词".to_string(), 50, None).unwrap();
        assert_eq!(none.len(), 1);
        assert!(none[0].results.is_empty());
        assert!(none[0].is_finished);
    }

    #[test]
    fn search_by_folder_only_scans_folder_and_root_searches_all() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_folder");
        let in_folder = write_novel_txt(&dir, "夹内", "灯塔在夹内。", "无。");
        let root = write_novel_txt(&dir, "根目录", "灯塔在根目录。", "无。");
        let n_in = add_single_novel(&in_folder);
        let n_root = add_single_novel(&root);
        let folder = crate::api::create_folder("专题".to_string()).unwrap();
        assert!(crate::api::move_novel_to_folder(n_in.id.clone(), Some(folder.id.clone())).unwrap());

        let root_results = search_in_all_novels("灯塔".to_string(), None).unwrap();
        assert_eq!(root_results.len(), 2, "根目录搜索应覆盖全书库");

        let scoped = search_in_all_novels("灯塔".to_string(), Some(folder.id.clone())).unwrap();
        assert_eq!(scoped.len(), 1, "按文件夹搜索只返回夹内书籍");
        assert_eq!(scoped[0].novel.id, n_in.id);

        let scoped_batches =
            search_in_all_novels_batched("灯塔".to_string(), 1, Some(folder.id.clone())).unwrap();
        assert_eq!(scoped_batches.len(), 1);
        assert_eq!(scoped_batches[0].total, 1);
        assert!(scoped_batches[0].is_finished);
        assert_eq!(scoped_batches[0].results.len(), 1);
        assert_eq!(scoped_batches[0].results[0].novel.id, n_in.id);
        assert_ne!(scoped_batches[0].results[0].novel.id, n_root.id);

        // 不存在的文件夹 → 空结果，不退化成全库搜索
        let missing = search_in_all_novels("灯塔".to_string(), Some("folder_missing".to_string()))
            .unwrap();
        assert!(missing.is_empty());
        assert!(search_in_all_novels_batched("灯塔".to_string(), 1, Some("folder_missing".to_string()))
            .unwrap()
            .is_empty());
    }

    #[test]
    fn cancel_search_sets_flag_and_next_run_resets_it() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_cancel");
        let a = write_novel_txt(&dir, "可取消", "灯塔在夜里。", "无。");
        add_single_novel(&a);

        // 取消 → 置位全局标志
        cancel_search().unwrap();
        assert!(*get_search_cancelled().lock().unwrap(), "cancel_search 应置位取消标志");

        // 批量搜索入口会先复位标志，因此仍能完整跑完
        let batches = search_in_all_novels_batched("灯塔".to_string(), 1, None).unwrap();
        assert_eq!(batches.len(), 1);
        assert!(batches[0].is_finished);
        assert_eq!(batches[0].results.len(), 1);
        assert!(
            !*get_search_cancelled().lock().unwrap(),
            "入口复位后标志应为 false（否则后续搜索会被永久取消）"
        );

        // 置位后立刻再取消一次也应保持幂等成功
        cancel_search().unwrap();
        cancel_search().unwrap();
        assert!(*get_search_cancelled().lock().unwrap());
        // 收尾：清掉标志，避免影响其它用例
        cancel_search_reset_for_tests();
    }

    /// 用例收尾：把取消标志复位，防止污染同进程后续用例
    fn cancel_search_reset_for_tests() {
        let mut flag = get_search_cancelled().lock().unwrap();
        *flag = false;
    }
}
