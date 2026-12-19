//! 书籍详情与阅读时长统计。
//!
//! 阅读时长按 novel_id 存在独立表里，避免改动主 NovelMetadata 结构；
//! 详情里的字数/章节/EPUB 扩展元数据按书籍修改时间与大小缓存，文件变化时自动重建。

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;

use crate::types::{NovelFormat, NovelMetadata};

use super::{api_search_cache, get_library};

const READING_STATS_TABLE: &str = "novel_reading_stats";
const DETAILS_CACHE_TABLE: &str = "novel_details_cache";
const MAX_DETAIL_CHAPTERS: usize = 500;
/// 详情解析器缓存版本：章节标题解析规则升级时递增，令旧缓存自动重建。
const DETAILS_PARSER_VERSION: u32 = 2;

#[derive(Debug, Clone, Serialize, Deserialize)]
struct ChapterSummary {
    index: usize,
    title: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct EpubExtras {
    publisher: Option<String>,
    language: Option<String>,
    published_date: Option<String>,
    identifier: Option<String>,
    description: Option<String>,
    series: Option<String>,
    #[serde(default)]
    subjects: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct CachedDetails {
    #[serde(default)]
    parser_version: u32,
    modified_at: i64,
    file_size: u64,
    word_count: u64,
    chapter_count: usize,
    chapters: Vec<ChapterSummary>,
    epub: Option<EpubExtras>,
}

fn read_reading_seconds(novel_id: &str) -> Result<u64, String> {
    let value = db_module::db_get(READING_STATS_TABLE.to_string(), novel_id.to_string())
        .map_err(|e| format!("读取阅读时长失败: {}", e))?;
    Ok(value
        .and_then(|raw| raw.trim().parse::<u64>().ok())
        .unwrap_or(0))
}

fn find_novel(novel_id: &str) -> Result<NovelMetadata, String> {
    let library = get_library().lock().map_err(|e| e.to_string())?;
    library
        .iter()
        .find(|novel| novel.id == novel_id)
        .cloned()
        .ok_or_else(|| format!("小说不存在: {}", novel_id))
}

fn count_word_chars(text: &str) -> u64 {
    text.chars()
        .filter(|c| !c.is_whitespace() && !c.is_control())
        .count() as u64
}

fn extract_epub_extras(path: &str) -> Option<EpubExtras> {
    let doc = epub::doc::EpubDoc::new(path).ok()?;
    let read = |key: &str| {
        doc.mdata(key)
            .map(|meta| meta.value.trim().to_string())
            .filter(|value| !value.is_empty())
    };
    let description = read("description")
        .map(|raw| super::api_search::strip_all_html_tags(&raw))
        .map(|text| text.trim().to_string())
        .filter(|text| !text.is_empty());
    let subjects = read("subject")
        .map(|raw| {
            raw.split([';', '；', ',', '，', '/'])
                .map(str::trim)
                .filter(|item| !item.is_empty())
                .map(str::to_string)
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let extras = EpubExtras {
        publisher: read("publisher"),
        language: read("language"),
        published_date: read("date"),
        identifier: read("identifier"),
        description,
        series: read("series"),
        subjects,
    };
    let empty = extras.publisher.is_none()
        && extras.language.is_none()
        && extras.published_date.is_none()
        && extras.identifier.is_none()
        && extras.description.is_none()
        && extras.series.is_none()
        && extras.subjects.is_empty();
    if empty { None } else { Some(extras) }
}

fn load_cached_details(novel: &NovelMetadata) -> Option<CachedDetails> {
    let raw = db_module::db_get(DETAILS_CACHE_TABLE.to_string(), novel.id.clone()).ok()??;
    let cached = serde_json::from_str::<CachedDetails>(&raw).ok()?;
    let modified_at = novel.modified_at.timestamp();
    if cached.parser_version == DETAILS_PARSER_VERSION
        && cached.modified_at == modified_at
        && cached.file_size == novel.file_size
    {
        Some(cached)
    } else {
        None
    }
}

fn build_details(novel: &NovelMetadata) -> Result<CachedDetails, String> {
    let content = super::get_novel_content_without_prewarm(novel.file_path.clone())
        .map_err(|e| format!("解析书籍详情失败: {}", e))?;
    let chapter_count = content.chapters.len();
    let chapters = content
        .chapters
        .iter()
        .take(MAX_DETAIL_CHAPTERS)
        .map(|chapter| ChapterSummary {
            index: chapter.index,
            title: chapter.title.clone(),
        })
        .collect::<Vec<_>>();
    let word_count = match api_search_cache::get_search_chapters(
        &novel.file_path,
        Some(&content),
        false,
    ) {
        Ok(search_chapters) => search_chapters
            .iter()
            .map(|chapter| count_word_chars(&chapter.text))
            .sum(),
        Err(error) => {
            println!(
                "[NovelDetails] 统计字数失败({}): {}",
                novel.file_path, error
            );
            0
        }
    };
    let epub = if matches!(novel.format, NovelFormat::Epub) {
        extract_epub_extras(&novel.file_path)
    } else {
        None
    };
    let cached = CachedDetails {
        parser_version: DETAILS_PARSER_VERSION,
        modified_at: novel.modified_at.timestamp(),
        file_size: novel.file_size,
        word_count,
        chapter_count,
        chapters,
        epub,
    };
    if let Ok(raw) = serde_json::to_string(&cached) {
        let _ = db_module::db_set(DETAILS_CACHE_TABLE.to_string(), novel.id.clone(), raw);
    }
    Ok(cached)
}

/// 获取书籍详情（阅读时长、字数、章节列表、EPUB 扩展元数据），返回 JSON 字符串。
pub fn get_novel_details(novel_id: String) -> Result<String, String> {
    let novel = find_novel(&novel_id)?;
    let reading_seconds = read_reading_seconds(&novel_id)?;
    let details = match load_cached_details(&novel) {
        Some(cached) => cached,
        None => build_details(&novel)?,
    };
    let value = json!({
        "novel_id": novel_id,
        "reading_seconds": reading_seconds,
        "word_count": details.word_count,
        "chapter_count": details.chapter_count,
        "chapters": details.chapters,
        "epub": details.epub,
        // 封面版本随详情一起返回，供详情页拼按需封面 URL / 判定缩略图缓存失效
        "cover_version": crate::cover_cache::cover_version(novel.cover_path.as_deref()),
    });
    serde_json::to_string(&value).map_err(|e| format!("序列化书籍详情失败: {}", e))
}

/// 解析本地缓存书籍文件的详情（离线缓存书籍使用，不依赖本地书库记录）。
///
/// 以缓存文件自身的大小与修改时间作为详情缓存签名；文件缺失、为空或无法解析时
/// 返回可直接展示给用户的原因。
pub fn get_cached_novel_details(
    novel_id: String,
    file_path: String,
    format: String,
) -> Result<String, String> {
    let format = match format.trim().to_lowercase().as_str() {
        "txt" => NovelFormat::Txt,
        "epub" => NovelFormat::Epub,
        "docx" => NovelFormat::Docx,
        "pdf" => NovelFormat::Pdf,
        other => return Err(format!("不支持的缓存书籍格式: {}", other)),
    };
    let metadata = std::fs::metadata(&file_path)
        .map_err(|_| "本地缓存文件缺失或无法访问".to_string())?;
    if !metadata.is_file() {
        return Err("本地缓存文件不可用".to_string());
    }
    if metadata.len() == 0 {
        return Err("本地缓存文件为空或已损坏".to_string());
    }
    let modified_at = metadata
        .modified()
        .map(DateTime::<Utc>::from)
        .unwrap_or_else(|_| Utc::now());
    let novel = NovelMetadata {
        id: novel_id.clone(),
        title: String::new(),
        author: None,
        file_path,
        format,
        file_size: metadata.len(),
        modified_at,
        is_favorite: false,
        tags: Vec::new(),
        added_at: modified_at,
        progress: 0.0,
        current_chapter_id: None,
        last_read_at: None,
        cover_path: None,
        folder_id: None,
        custom_order: None,
        notes: None,
    };
    // 远程模式/冷启动可能从未读取本机书库，先绑定小说相关表以读写详情缓存与阅读时长。
    let _ = super::bind_novel_tables();
    // 阅读时长属于附属信息，读取失败时降级为 0，不阻断离线缓存详情解析。
    let reading_seconds = read_reading_seconds(&novel_id).unwrap_or(0);
    let details = match load_cached_details(&novel) {
        Some(cached) => cached,
        None => build_details(&novel)?,
    };
    let value = json!({
        "novel_id": novel_id,
        "reading_seconds": reading_seconds,
        "word_count": details.word_count,
        "chapter_count": details.chapter_count,
        "chapters": details.chapters,
        "epub": details.epub,
    });
    serde_json::to_string(&value).map_err(|e| format!("序列化书籍详情失败: {}", e))
}

/// 累加一本书的阅读时长（秒），返回累计值。
pub fn add_novel_reading_seconds(novel_id: String, seconds: u64) -> Result<u64, String> {
    {
        let library = get_library().lock().map_err(|e| e.to_string())?;
        if !library.iter().any(|novel| novel.id == novel_id) {
            return Err(format!("小说不存在: {}", novel_id));
        }
    }
    // 单次上报上限 24 小时，防止异常计时把统计写爆。
    let delta = seconds.min(86_400);
    let current = read_reading_seconds(&novel_id)?;
    let total = current.saturating_add(delta);
    db_module::db_set(
        READING_STATS_TABLE.to_string(),
        novel_id,
        total.to_string(),
    )
    .map_err(|e| format!("保存阅读时长失败: {}", e))?;
    Ok(total)
}

/// 获取全部书籍阅读时长映射 JSON：{ novelId: seconds }。
pub fn get_novel_reading_stats() -> Result<String, String> {
    let records = db_module::db_list_all(READING_STATS_TABLE.to_string())
        .map_err(|e| format!("读取阅读时长统计失败: {}", e))?;
    let mut stats = BTreeMap::<String, u64>::new();
    for record in records {
        if let Ok(seconds) = record.value.trim().parse::<u64>() {
            if seconds > 0 {
                stats.insert(record.key, seconds);
            }
        }
    }
    serde_json::to_string(&stats).map_err(|e| format!("序列化阅读时长失败: {}", e))
}

/// 删除书籍时清理统计与详情缓存。
pub(super) fn cleanup_novel_details_data(novel_id: &str) {
    let _ = db_module::db_delete(READING_STATS_TABLE.to_string(), novel_id.to_string());
    let _ = db_module::db_delete(DETAILS_CACHE_TABLE.to_string(), novel_id.to_string());
}

/// 清空书库时清理统计与详情缓存。
pub(super) fn clear_all_details_data() -> Result<(), String> {
    db_module::db_clear_table(READING_STATS_TABLE.to_string())
        .map_err(|e| format!("清空阅读时长失败: {}", e))?;
    db_module::db_clear_table(DETAILS_CACHE_TABLE.to_string())
        .map_err(|e| format!("清空详情缓存失败: {}", e))?;
    Ok(())
}

/// 节点 handler 兼容入口：校验参数后返回对象值。
pub fn get_novel_details_value(novel_id: String) -> Result<Value, String> {
    let raw = get_novel_details(novel_id)?;
    serde_json::from_str(&raw).map_err(|e| format!("解析书籍详情失败: {}", e))
}

pub fn get_novel_reading_stats_value() -> Result<Value, String> {
    let raw = get_novel_reading_stats()?;
    serde_json::from_str(&raw).map_err(|e| format!("解析阅读时长失败: {}", e))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::test_env;

    #[test]
    fn novel_details_and_reading_stats_roundtrip() {
        let _serial = test_env::lock_db_test_serial();
        test_env::assert_db_isolated();
        test_env::reset_library_state();
        let dir = test_env::case_dir("details_stats");
        let novel = test_env::add_single_novel(&test_env::write_plain_txt(
            &dir,
            "详情统计书",
            "第一章\n探索星海的旅人 abcd\n第二章\n继续远航",
        ));

        let total = add_novel_reading_seconds(novel.id.clone(), 3660).unwrap();
        assert_eq!(total, 3660);
        let total = add_novel_reading_seconds(novel.id.clone(), 60).unwrap();
        assert_eq!(total, 3720);
        assert!(
            add_novel_reading_seconds("ghost-novel-id".to_string(), 10).is_err(),
            "幽灵书籍不能写入阅读时长"
        );

        let details: Value =
            serde_json::from_str(&get_novel_details(novel.id.clone()).unwrap()).unwrap();
        assert_eq!(details["novel_id"], novel.id);
        assert_eq!(details["reading_seconds"], 3720);
        assert!(details["word_count"].as_u64().unwrap() > 0);
        assert_eq!(details["chapter_count"], 2);
        assert_eq!(details["chapters"].as_array().unwrap().len(), 2);

        let stats: Value =
            serde_json::from_str(&get_novel_reading_stats().unwrap()).unwrap();
        assert_eq!(stats[&novel.id], 3720);

        cleanup_novel_details_data(&novel.id);
        let stats: Value =
            serde_json::from_str(&get_novel_reading_stats().unwrap()).unwrap();
        assert!(stats.get(&novel.id).is_none());
    }

    #[test]
    fn cached_novel_details_parses_file_without_library_entry() {
        let _serial = test_env::lock_db_test_serial();
        test_env::assert_db_isolated();
        test_env::reset_library_state();
        let dir = test_env::case_dir("cached_details");
        let path = test_env::write_plain_txt(
            &dir,
            "缓存详情书",
            "第一章\n探索星海的旅人 abcd\n第二章\n继续远航",
        );
        let raw = get_cached_novel_details(
            "remote:node-a:raw-1".to_string(),
            path.to_string_lossy().into_owned(),
            "txt".to_string(),
        )
        .unwrap();
        let details: Value = serde_json::from_str(&raw).unwrap();
        assert_eq!(details["novel_id"], "remote:node-a:raw-1");
        assert!(details["word_count"].as_u64().unwrap() > 0);
        assert_eq!(details["chapter_count"], 2);
        assert_eq!(details["chapters"].as_array().unwrap().len(), 2);

        let missing = format!("{}/missing.txt", dir.display());
        let err = get_cached_novel_details(
            "remote:node-a:raw-1".to_string(),
            missing,
            "txt".to_string(),
        )
        .unwrap_err();
        assert!(err.contains("缺失"));

        let empty = dir.join("empty.txt");
        std::fs::write(&empty, b"").unwrap();
        let err = get_cached_novel_details(
            "remote:node-a:raw-1".to_string(),
            empty.to_string_lossy().into_owned(),
            "txt".to_string(),
        )
        .unwrap_err();
        assert!(err.contains("为空") || err.contains("损坏"));
    }
}
