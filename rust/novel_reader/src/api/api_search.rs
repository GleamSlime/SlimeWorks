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
        // 整库搜索也必须落盘去标签文本缓存，否则下次搜索/展开概览仍要逐本重新解析
        for path in [&many, &one] {
            let cache_dir = crate::book_disk_cache::cache_dir_for_path(path)
                .expect("应创建单本书缓存目录");
            assert!(
                cache_dir.join(crate::book_disk_cache::SEARCH_TEXT_FILE).is_file(),
                "整库搜索后应生成 search_text.json: {}",
                cache_dir.display()
            );
        }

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
    fn search_novels_by_title_fuzzy_ranks_and_respects_folder_scope() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_title");
        // 标题由文件名推导：覆盖精确/前缀/包含/按序子序列与归一化忽略标点
        let exact = write_novel_txt(&dir, "斗罗大陆", "一", "二");
        let prefix = write_novel_txt(&dir, "斗罗大陆外传", "一", "二");
        let contains = write_novel_txt(&dir, "续·斗罗大陆", "一", "二");
        let fuzzy = write_novel_txt(&dir, "我在综漫世界混迹乐园1-837", "一", "二");
        let other = write_novel_txt(&dir, "无关之书", "一", "二");
        let n_exact = add_single_novel(&exact);
        let n_prefix = add_single_novel(&prefix);
        let n_contains = add_single_novel(&contains);
        let n_fuzzy = add_single_novel(&fuzzy);
        add_single_novel(&other);

        let hits = search_novels_by_title("斗罗大陆".to_string(), None).unwrap();
        let ids: Vec<&str> = hits.iter().map(|n| n.id.as_str()).collect();
        assert_eq!(ids[0], n_exact.id, "完全相等应排最前");
        assert_eq!(ids[1], n_prefix.id, "前缀匹配次之");
        assert_eq!(ids[2], n_contains.id, "连续包含排第三");
        assert_eq!(hits.len(), 3, "无关书名不应命中");

        let fuzzy_hits =
            search_novels_by_title("综漫乐园".to_string(), None).unwrap();
        assert_eq!(fuzzy_hits.len(), 1, "按序子序列应命中长书名");
        assert_eq!(fuzzy_hits[0].id, n_fuzzy.id);

        let normalized =
            search_novels_by_title(" 续·斗罗大陆 ".to_string(), None).unwrap();
        assert_eq!(normalized.len(), 1, "空白/标点应被归一化忽略");
        assert_eq!(normalized[0].id, n_contains.id);

        // 单字不走宽松子序列：'斗罗' 的任一字只在对应书名里连续出现
        assert!(search_novels_by_title("乐".to_string(), None)
            .unwrap()
            .iter()
            .any(|n| n.id == n_fuzzy.id));

        // 文件夹范围：仅命中夹内子树；不存在的文件夹返回空
        let folder = crate::api::create_folder("专题".to_string()).unwrap();
        assert!(crate::api::move_novel_to_folder(
            n_fuzzy.id.clone(),
            Some(folder.id.clone())
        )
        .unwrap());
        let scoped = search_novels_by_title(
            "综漫乐园".to_string(),
            Some(folder.id.clone()),
        )
        .unwrap();
        assert_eq!(scoped.len(), 1);
        assert_eq!(scoped[0].id, n_fuzzy.id);
        assert!(search_novels_by_title(
            "斗罗大陆".to_string(),
            Some(folder.id.clone())
        )
        .unwrap()
        .is_empty(), "夹内搜索不应返回夹外书籍");
        assert!(search_novels_by_title(
            "斗罗大陆".to_string(),
            Some("folder_missing".to_string())
        )
        .unwrap()
        .is_empty());
        assert!(search_novels_by_title("   ".to_string(), None)
            .unwrap()
            .is_empty());
    }

    #[test]
    fn search_in_novel_returns_all_matches_without_total_or_chapter_cap() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("search_no_cap");
        // 单章 TXT 超过旧上限 2000 处命中，仍应全部返回
        let body = "剑".repeat(2100);
        let p = write_plain_txt(&dir, "无上限", &body);

        let matches = search_in_novel(p.to_string_lossy().into_owned(), "剑".to_string()).unwrap();
        assert_eq!(matches.len(), 2100, "不应再限制单章 200 或总数 2000 条命中");
        assert_eq!(matches.first().unwrap().position, 0);
        assert_eq!(matches.last().unwrap().position, 2099);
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
