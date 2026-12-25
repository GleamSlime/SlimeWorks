use flutter_rust_bridge::frb;
use serde::{Deserialize, Serialize};
use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock};

use crate::types::NovelMetadata;

use super::api_search_cache::*;
use super::get_library;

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

fn is_search_cancelled() -> bool {
    get_search_cancelled()
        .lock()
        .map(|flag| *flag)
        .unwrap_or(false)
}

/// 简单地去除所有HTML标签（用于搜索与标签匹配）
///
/// 同步移除 `<script>`/`<style>` 块和注释：只看标签本身会把样式表/脚本内容
/// 当成正文，导致标签规则误命中。单次交替正则与旧实现同等量级。
pub(crate) fn strip_all_html_tags(html: &str) -> String {
    use regex::Regex;
    use std::sync::OnceLock;

    // 纯文本 TXT 占绝大多数：没有标签/实体时直接返回，避免每本书 1 次正则 + 6 次 replace 分配。
    if !html.contains('<') && !html.contains('&') {
        return html.to_string();
    }

    static TAG_REGEX: OnceLock<Regex> = OnceLock::new();
    let tag_regex = TAG_REGEX.get_or_init(|| {
        Regex::new(
            r"(?is)<script\b[^>]*>.*?</script>|<style\b[^>]*>.*?</style>|<!--.*?-->|<[^>]+>",
        )
        .unwrap()
    });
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
    let chapters = get_search_chapters(&file_path, None, true)?;
    let mut matches = Vec::new();
    for chapter in chapters.iter() {
        if is_search_cancelled() {
            break;
        }
        // chapter.index 已是可见列表下标，搜索结果可直接用于跳章。
        search_in_text(&chapter.text, &keyword, chapter.index, &chapter.title, &mut matches);
    }

    Ok(matches)
}

/// 关键词是否不含任何大小写映射字符（如纯 CJK/数字/符号）。
///
/// 这类关键词大小写不敏感匹配等价于原文精确匹配，可直接借用原文，
/// 省掉每章整段 `to_lowercase()` 的分配与拷贝。
pub(super) fn is_caseless_keyword(keyword_lower: &str) -> bool {
    !keyword_lower.chars().any(|c| {
        !c.to_lowercase().eq(std::iter::once(c))
            || !c.to_uppercase().eq(std::iter::once(c))
    })
}

/// 关键词无大小写映射时直接借用原文，否则返回小写副本，避免逐章重复分配。
pub(super) fn lowercase_cow(text: &str, caseless_keyword: bool) -> std::borrow::Cow<'_, str> {
    if caseless_keyword {
        std::borrow::Cow::Borrowed(text)
    } else {
        std::borrow::Cow::Owned(text.to_lowercase())
    }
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
    let text_lower = lowercase_cow(clean_text, is_caseless_keyword(&keyword_lower));
    if text_lower.len() < keyword_lower.len() {
        return;
    }

    // 片段要按原文字符切；整章只在首次命中时才展开，未命中章节省掉 4 倍内存分配
    let mut text_chars: Option<Vec<char>> = None;
    let kw_chars = keyword_lower.chars().count();
    let mut search_from = 0usize;
    // search_from 对应的原文字符偏移；小写化极少改变字符数，CJK 完全一致
    let mut char_offset = 0usize;

    let mut scanned = 0usize;
    while search_from < text_lower.len() {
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

        search_from = match_start + keyword_lower.len();
        char_offset += text_lower[match_start..search_from].chars().count();
    }
}

/// 只统计关键词出现次数（不构造片段），供书库全文搜索使用。
fn count_matches(clean_text: &str, keyword_lower: &str) -> usize {
    if keyword_lower.is_empty() {
        return 0;
    }
    lowercase_cow(clean_text, is_caseless_keyword(keyword_lower))
        .match_indices(keyword_lower)
        .count()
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

/// 全库搜索单本命中统计：优先复用搜索章节的内存/磁盘缓存（未命中会构建并落盘
/// `search_text.json`），避免 10 万本书搜索及后续展开概览时重复解压/解析整本书。
/// 压测侧新增的无标签纯文本直读、去日志与不写内容 LRU 优化也保留在这条路径上。
pub(crate) fn count_matches_for_file(file_path: &str, keyword_lower: &str) -> usize {
    match get_search_chapters(file_path, None, true) {
        Ok(chapters) => count_matches_in_chapters(&chapters, keyword_lower),
        Err(_) => 0,
    }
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

    // 侧车索引就绪且无 dirty 时直接返回命中集合，避免逐本扫描；排序按 bm25
    if let Some(ids) = super::api_search_index::legacy_index_search_ids(&keyword, &folder_id) {
        let mut by_id: std::collections::HashMap<String, NovelMetadata> = novels
            .into_iter()
            .map(|novel| (novel.id.clone(), novel))
            .collect();
        let results: Vec<NovelSearchResult> = ids
            .into_iter()
            .filter_map(|id| {
                by_id.remove(&id).map(|novel| NovelSearchResult {
                    novel,
                    match_count: 1,
                })
            })
            .collect();
        return Ok(vec![SearchBatchResult {
            results,
            completed: total,
            total,
            is_finished: true,
        }]);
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

            let match_count = count_matches_for_file(&novel.file_path, &keyword_lower);
            if match_count > 0 {
                batch_results.push(NovelSearchResult {
                    novel: novel.clone(),
                    match_count,
                });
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

/// 书名搜索归一化：小写并只保留字母/数字（含 CJK），忽略空白与标点。
pub fn normalize_title_for_search(input: &str) -> String {
    input
        .chars()
        .flat_map(char::to_lowercase)
        .filter(|c| c.is_alphanumeric())
        .collect()
}

/// 书名模糊匹配等级：0 完全相等、1 前缀、2 连续包含、3 按序子序列；不匹配返回 None。
pub fn fuzzy_title_rank(title: &str, query: &str) -> Option<u8> {
    let title_norm = normalize_title_for_search(title);
    let query_norm = normalize_title_for_search(query);
    if title_norm.is_empty() || query_norm.is_empty() {
        return None;
    }
    if title_norm == query_norm {
        return Some(0);
    }
    if title_norm.starts_with(&query_norm) {
        return Some(1);
    }
    if title_norm.contains(&query_norm) {
        return Some(2);
    }
    // 单字只接受连续命中，避免过宽召回
    let query_chars: Vec<char> = query_norm.chars().collect();
    if query_chars.len() < 2 {
        return None;
    }
    let mut matched = 0usize;
    for ch in title_norm.chars() {
        if ch == query_chars[matched] {
            matched += 1;
            if matched == query_chars.len() {
                return Some(3);
            }
        }
    }
    None
}

/// 按书名模糊搜索（全书库或指定文件夹子树），按匹配等级与归一化书名排序。
pub fn search_novels_by_title(
    keyword: String,
    folder_id: Option<String>,
) -> Result<Vec<NovelMetadata>, String> {
    let query = keyword.trim();
    if normalize_title_for_search(query).is_empty() {
        return Ok(Vec::new());
    }
    let scope = folder_scope_ids(&folder_id)?;
    let library = get_library().lock().map_err(|e| e.to_string())?;
    let novels = filter_novels_by_folder(library.clone(), &scope);
    drop(library);
    let mut ranked: Vec<(u8, NovelMetadata)> = novels
        .into_iter()
        .filter_map(|novel| fuzzy_title_rank(&novel.title, query).map(|rank| (rank, novel)))
        .collect();
    ranked.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then_with(|| {
                normalize_title_for_search(&a.1.title)
                    .cmp(&normalize_title_for_search(&b.1.title))
            })
            .then_with(|| a.1.id.cmp(&b.1.id))
    });
    Ok(ranked.into_iter().map(|(_, novel)| novel).collect())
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

    // 侧车索引就绪且无 dirty 时直接按 bm25 返回命中（不再逐本解析/扫描）
    if let Some(ids) = super::api_search_index::legacy_index_search_ids(&keyword, &folder_id) {
        let mut by_id: std::collections::HashMap<String, NovelMetadata> = novels
            .into_iter()
            .map(|novel| (novel.id.clone(), novel))
            .collect();
        for id in ids {
            if let Some(novel) = by_id.remove(&id) {
                results.push(NovelSearchResult {
                    novel,
                    match_count: 1,
                });
            }
        }
        return Ok(results);
    }

    // 并发搜索所有书籍
    use rayon::prelude::*;

    let search_results: Vec<_> = novels
        .par_iter()
        .filter_map(|novel| {
            let match_count = count_matches_for_file(&novel.file_path, &keyword_lower);
            if match_count > 0 {
                Some(NovelSearchResult {
                    novel: novel.clone(),
                    match_count,
                })
            } else {
                None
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
#[path = "api_search_tests.rs"]
mod tests;
