//! 节点侧小说只读接口的阻塞实现与纯函数助手。
//!
//! 放在独立模块里，便于：
//! - handlers.rs 的 async 分发只保留 `spawn_blocking` 壳，避免阻塞 tokio worker；
//! - 用纯内存数据回归测试分页参数、章节数缓存与搜索 JSON 组装。

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::SystemTime;

use novel_reader::api::NovelSearchResult;
use serde_json::{json, Map, Value};

use super::handlers::{
    build_novel_list_json, get_app_data_path, novel_folder_json, novels_with_cover, require_id,
    save_chapter_count_map,
};
use novel_reader::api as novel_api;

/// 单页列表上限：避免客户端传入超大 limit 重新把节点拖回“一次返回 10 万条”。
pub const MAX_NOVEL_PAGE_LIMIT: usize = 2000;

/// 最近阅读单次返回上限（首页只展示前几条，默认 50）。
pub const MAX_RECENT_NOVEL_LIMIT: usize = 200;

/// 解析 list_recent_novels 的 limit：默认 50，夹到 1..=MAX_RECENT_NOVEL_LIMIT。
pub fn parse_recent_novel_limit(params: &Value) -> usize {
    params
        .get("limit")
        .and_then(Value::as_u64)
        .map(|value| (value as usize).clamp(1, MAX_RECENT_NOVEL_LIMIT))
        .unwrap_or(50)
}

/// list_recent_novels 的阻塞实现：只取最近阅读的少量书，不读章节数、不内嵌封面。
pub fn list_recent_novels_blocking(params: &Value) -> Result<Value, String> {
    let limit = parse_recent_novel_limit(params);
    let novels = novel_api::get_recent_novels(limit)
        .map_err(|e| format!("获取最近阅读失败: {}", e))?;
    let folders = novel_api::get_all_folders()
        .map_err(|e| format!("获取小说文件夹失败: {}", e))?;
    let folder_map: HashMap<_, _> = folders
        .into_iter()
        .map(|f| (f.id.clone(), f.name))
        .collect();
    let chapter_counts: HashMap<String, i32> = HashMap::new();
    let mut payload_params = params.clone();
    if let Value::Object(ref mut map) = payload_params {
        map.insert("with_cover".to_string(), Value::Bool(false));
    }
    let result = build_novel_list_json(novels, &folder_map, &chapter_counts, &payload_params);
    Ok(json!(result))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NovelPage {
    /// None 表示旧客户端语义：不传 limit 时返回全量。
    pub limit: Option<usize>,
    pub offset: usize,
}

/// 解析 list_novels 的分页参数。
///
/// 兼容性：缺省/非法 limit 保持旧行为（全量）；显式 limit 夹到 1..=MAX（0 表示空页）；
/// offset 默认 0。响应仍是原数组，旧客户端无需改动。
pub fn parse_novel_page(params: &Value) -> NovelPage {
    let limit = params
        .get("limit")
        .and_then(Value::as_u64)
        .map(|value| (value as usize).min(MAX_NOVEL_PAGE_LIMIT));
    let offset = params
        .get("offset")
        .and_then(Value::as_u64)
        .map(|value| usize::try_from(value).unwrap_or(usize::MAX))
        .unwrap_or(0);
    NovelPage { limit, offset }
}

/// list_novels 的阻塞实现（由 handler 放进 spawn_blocking）。
///
/// 传 `folder_id` 时只返回该文件夹直属书籍（空串表示根目录直属书籍），
/// 避免客户端首屏把整个书库全部书籍元数据一次拉走；缺省保持旧客户端全量语义。
pub fn list_novels_blocking(params: Value) -> Result<Value, String> {
    let page = parse_novel_page(&params);
    let folder_filter = params
        .get("folder_id")
        .and_then(Value::as_str)
        .map(|value| value.trim().to_string());
    let novels = match (folder_filter.as_deref(), page.limit) {
        (Some(folder), Some(limit)) => {
            novel_api::get_novels_page_filtered(page.offset, limit, Some(folder))
                .map_err(|e| format!("获取小说列表失败: {}", e))?
        }
        (Some(folder), None) => {
            novel_api::get_novels_page_filtered(0, usize::MAX, Some(folder))
                .map_err(|e| format!("获取小说列表失败: {}", e))?
        }
        (None, Some(limit)) => novel_api::get_novels_page(page.offset, limit)
            .map_err(|e| format!("获取小说列表失败: {}", e))?,
        (None, None) => novel_api::get_all_novels()
            .map_err(|e| format!("获取小说列表失败: {}", e))?,
    };
    let folders =
        novel_api::get_all_folders().map_err(|e| format!("获取小说文件夹失败: {}", e))?;
    let folder_map: HashMap<_, _> = folders
        .into_iter()
        .map(|f| (f.id.clone(), f.name))
        .collect();
    let chapter_counts = load_chapter_count_map_shared();
    let result = build_novel_list_json(novels, &folder_map, &chapter_counts, &params);
    Ok(json!(result))
}

/// list_novel_folders 的阻塞实现：附带各文件夹子树书籍数，供客户端懒加载时仍能显示数量。
pub fn list_novel_folders_blocking() -> Result<Value, String> {
    let folders =
        novel_api::get_all_folders().map_err(|e| format!("获取小说文件夹失败: {}", e))?;
    let novels =
        novel_api::get_all_novels().map_err(|e| format!("获取小说列表失败: {}", e))?;
    let parent_by_id: HashMap<String, Option<String>> = folders
        .iter()
        .map(|f| (f.id.clone(), f.parent_id.clone()))
        .collect();
    let mut totals: HashMap<String, usize> = HashMap::new();
    for novel in &novels {
        let Some(folder_id) = novel.folder_id.as_deref().filter(|id| !id.is_empty()) else {
            continue;
        };
        let mut current = Some(folder_id.to_string());
        let mut guard = 0usize;
        while let Some(id) = current {
            if guard > 1024 {
                break;
            }
            guard += 1;
            *totals.entry(id.clone()).or_insert(0) += 1;
            current = parent_by_id.get(&id).cloned().flatten();
        }
    }
    let rows = folders
        .into_iter()
        .map(|folder| {
            let count = totals.get(&folder.id).copied().unwrap_or(0);
            let mut value = novel_folder_json(folder);
            if let Value::Object(ref mut map) = value {
                map.insert("novel_count".to_string(), json!(count));
            }
            value
        })
        .collect::<Vec<_>>();
    Ok(json!(rows))
}

/// 全量章节数已覆盖时的快速路径缓存。
///
/// 以「书库版本号 + chapter_counts.json 元数据签名」失效；命中时说明上一轮已确认
/// 所有书 id 都在计数表中，可 O(1) 返回，避免并发补齐请求反复扫描 10 万条书库。
#[derive(Clone)]
struct ChapterCountsCoverage {
    library_revision: u64,
    path: PathBuf,
    len: u64,
    modified: Option<SystemTime>,
}

static CHAPTER_COUNTS_COVERAGE: OnceLock<Mutex<Option<ChapterCountsCoverage>>> = OnceLock::new();

fn chapter_counts_coverage() -> &'static Mutex<Option<ChapterCountsCoverage>> {
    CHAPTER_COUNTS_COVERAGE.get_or_init(|| Mutex::new(None))
}

fn chapter_counts_file_signature(path: &Path) -> (u64, Option<SystemTime>) {
    let metadata = fs::metadata(path).ok();
    let len = metadata.as_ref().map(|m| m.len()).unwrap_or(0);
    let modified = metadata.as_ref().and_then(|m| m.modified().ok());
    (len, modified)
}

/// 判断全量覆盖缓存是否仍与当前书库版本、计数文件签名一致。
fn coverage_cache_matches(
    cached: &Option<ChapterCountsCoverage>,
    library_revision: u64,
    path: &Path,
    len: u64,
    modified: Option<SystemTime>,
) -> bool {
    matches!(
        cached,
        Some(entry)
            if entry.library_revision == library_revision
                && entry.path == path
                && entry.len == len
                && entry.modified == modified
    )
}

/// compute_chapter_counts 的阻塞实现。
///
/// 全量命中时只做一次 id 扫描并返回 computed=0，不再每批请求都克隆 10 万条元数据、
/// 反复读取 3MB 的 chapter_counts.json；确认全量覆盖后按版本/文件签名缓存结果。
pub fn compute_chapter_counts_blocking(params: &Value) -> Result<Value, String> {
    let limit = params["limit"]
        .as_u64()
        .unwrap_or(10)
        .clamp(1, 200) as usize;
    let counts_path = get_app_data_path("chapter_counts.json");
    let revision = novel_api::library_revision_token();
    let (len, modified) = chapter_counts_file_signature(&counts_path);
    {
        let guard = chapter_counts_coverage()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        if coverage_cache_matches(&guard, revision, &counts_path, len, modified) {
            return Ok(json!({
                "computed": 0,
                "remaining": 0,
                "counts": {},
            }));
        }
    }
    let counts_arc = load_chapter_count_map_shared();
    let (picked, missing_total) =
        novel_api::get_novels_not_matching(|id| counts_arc.contains_key(id), limit)
            .map_err(|e| format!("获取小说列表失败: {}", e))?;
    if picked.is_empty() {
        if missing_total == 0 {
            let mut guard = chapter_counts_coverage()
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            *guard = Some(ChapterCountsCoverage {
                library_revision: revision,
                path: counts_path,
                len,
                modified,
            });
        }
        return Ok(json!({
            "computed": 0,
            "remaining": missing_total,
            "counts": {},
        }));
    }

    let mut counts = (*counts_arc).clone();
    let mut computed = 0usize;
    let mut fresh = Map::new();
    for novel in picked {
        match novel_api::count_novel_chapters(novel.file_path.clone()) {
            Ok(count) => {
                counts.insert(novel.id.clone(), count);
                fresh.insert(novel.id.clone(), json!(count));
                computed += 1;
            }
            Err(error) => {
                crate::api::logger::log_error(&format!(
                    "解析章节数失败 {}: {}",
                    novel.file_path, error
                ));
            }
        }
    }
    if computed > 0 {
        save_chapter_count_map(&counts)?;
    }
    let remaining = missing_total.saturating_sub(computed);
    Ok(json!({
        "computed": computed,
        "remaining": remaining,
        "counts": fresh,
    }))
}

/// search_novels_by_title 的阻塞实现：按书名模糊搜索全书库（或指定文件夹子树）。
pub fn search_novels_by_title_blocking(params: &Value) -> Result<Value, String> {
    let keyword = params["keyword"].as_str().unwrap_or("").to_string();
    let folder_id = params["folder_id"]
        .as_str()
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_string);
    let novels = novel_api::search_novels_by_title(keyword, folder_id)
        .map_err(|e| format!("书名搜索失败: {}", e))?;
    let folders =
        novel_api::get_all_folders().map_err(|e| format!("获取小说文件夹失败: {}", e))?;
    let folder_map: HashMap<_, _> = folders
        .into_iter()
        .map(|f| (f.id.clone(), f.name))
        .collect();
    let chapter_counts = load_chapter_count_map_shared();
    let result = build_novel_list_json(novels, &folder_map, &chapter_counts, params);
    Ok(json!(result))
}

/// search_all_novels 的阻塞实现。
pub fn search_all_novels_blocking(keyword: String, params: &Value) -> Result<Value, String> {
    let with_cover = novels_with_cover(params);
    let folder_id = params["folder_id"]
        .as_str()
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_string);
    let results = novel_api::search_in_all_novels(keyword, folder_id)
        .map_err(|e| format!("搜索小说失败: {}", e))?;
    let folders =
        novel_api::get_all_folders().map_err(|e| format!("获取小说文件夹失败: {}", e))?;
    let folder_map: HashMap<_, _> = folders
        .into_iter()
        .map(|f| (f.id.clone(), f.name))
        .collect();
    let chapter_counts = load_chapter_count_map_shared();
    let result = build_novel_search_json(results, &folder_map, &chapter_counts, with_cover);
    Ok(json!(result))
}

/// search_all_novels_page 的阻塞实现：返回分页命中、游标、进度、索引状态与降级原因。
pub fn search_all_novels_page_blocking(params: &Value) -> Result<Value, String> {
    let keyword = params["keyword"].as_str().unwrap_or("").to_string();
    let folder_id = params["folder_id"]
        .as_str()
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_string);
    let cursor = params["cursor"]
        .as_str()
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_string);
    let limit = params["limit"]
        .as_u64()
        .map(|value| value as usize)
        .unwrap_or(novel_api::SEARCH_PAGE_DEFAULT_LIMIT);
    let page = novel_api::search_novels_page(keyword, folder_id, cursor, limit)
        .map_err(|e| format!("分页搜索小说失败: {}", e))?;
    let with_cover = novels_with_cover(params);
    let folders =
        novel_api::get_all_folders().map_err(|e| format!("获取小说文件夹失败: {}", e))?;
    let folder_map: HashMap<_, _> = folders
        .into_iter()
        .map(|f| (f.id.clone(), f.name))
        .collect();
    let chapter_counts = load_chapter_count_map_shared();
    // 逐条保留 match_count，其余字段沿用 list_novels 的 JSON 组装口径
    let mut items_json = Vec::with_capacity(page.items.len());
    for item in page.items {
        let match_count = item.match_count;
        let mut row = build_novel_list_json(
            vec![item.novel],
            &folder_map,
            &chapter_counts,
            &json!({ "with_cover": with_cover }),
        );
        if let Some(Value::Object(ref mut map)) = row.first_mut() {
            map.insert("match_count".to_string(), json!(match_count));
        }
        items_json.extend(row);
    }
    Ok(json!({
        "mode": page.mode,
        "items": items_json,
        "has_more": page.has_more,
        "next_cursor": page.next_cursor,
        "total": page.total,
        "progress": page.progress,
        "index": page.index,
        "degraded": page.degraded,
        "degraded_reason": page.degraded_reason,
        "took_ms": page.took_ms,
        "stale": page.stale,
    }))
}

/// get_novel_search_index_status 的阻塞实现。
pub fn get_novel_search_index_status_blocking() -> Result<Value, String> {
    let status = novel_api::get_novel_search_index_status();
    serde_json::to_value(status).map_err(|e| format!("序列化索引状态失败: {}", e))
}

/// ensure_novel_search_index 的阻塞实现（只启动后台构建，立即返回状态）。
pub fn ensure_novel_search_index_blocking(params: &Value) -> Result<Value, String> {
    let force = params["force"].as_bool().unwrap_or(false);
    let status = novel_api::ensure_novel_search_index(force)
        .map_err(|e| format!("启动索引构建失败: {}", e))?;
    serde_json::to_value(status).map_err(|e| format!("序列化索引状态失败: {}", e))
}

/// 组装搜索命中 JSON。字段与旧实现完全一致；with_cover=false 时跳过硬编码封面读盘。
pub fn build_novel_search_json(
    results: Vec<NovelSearchResult>,
    folder_map: &HashMap<String, String>,
    chapter_counts: &HashMap<String, i32>,
    with_cover: bool,
) -> Vec<Value> {
    let novels = results.into_iter().map(|r| r.novel).collect();
    build_novel_list_json(
        novels,
        folder_map,
        chapter_counts,
        &json!({ "with_cover": with_cover }),
    )
}

/// ensure_novel_folder_covers 的阻塞实现：一次取文件夹/书籍快照，批量生成封面。
pub fn ensure_folder_covers_blocking(params: &Value) -> Result<Value, String> {
    let folder_ids: Vec<String> = params["folder_ids"]
        .as_array()
        .map(|items| {
            items
                .iter()
                .filter_map(|item| item.as_str().map(str::trim))
                .filter(|id| !id.is_empty())
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default();
    if folder_ids.is_empty() {
        return Err("生成小说文件夹封面失败: folder_ids 不能为空".to_string());
    }
    let folders =
        novel_api::get_all_folders().map_err(|e| format!("生成小说文件夹封面失败: {}", e))?;
    let mut seen = std::collections::HashSet::new();
    for folder_id in &folder_ids {
        if !seen.insert(folder_id.clone()) {
            continue;
        }
        require_id(folder_id, "小说文件夹")?;
        if !folders.iter().any(|folder| folder.id == *folder_id) {
            return Err(format!(
                "生成小说文件夹封面失败: 小说文件夹不存在 {}",
                folder_id
            ));
        }
    }
    let novels =
        novel_api::get_all_novels().map_err(|e| format!("生成小说文件夹封面失败: {}", e))?;
    let pairs = novel_reader::folder_cover::ensure_folder_covers_with_snapshot(
        &folder_ids, &folders, &novels,
    );
    let mut versions = Map::new();
    for (folder_id, version) in pairs {
        versions.insert(
            folder_id,
            version.map(Value::from).unwrap_or(Value::Null),
        );
    }
    Ok(json!({ "cover_versions": versions }))
}

// ── chapter_counts.json 进程内缓存 ──────────────────────────────────────────

#[derive(Clone)]
struct CachedChapterCounts {
    path: PathBuf,
    len: u64,
    modified: Option<SystemTime>,
    map: Arc<HashMap<String, i32>>,
}

static CHAPTER_COUNTS_CACHE: OnceLock<Mutex<Option<CachedChapterCounts>>> = OnceLock::new();

fn chapter_cache() -> &'static Mutex<Option<CachedChapterCounts>> {
    CHAPTER_COUNTS_CACHE.get_or_init(|| Mutex::new(None))
}

/// 读取章节计数缓存（按路径 + 长度 + mtime 校验），返回只读 Arc 避免每次克隆 10 万条。
pub fn load_chapter_count_map_cached(path: &Path) -> Arc<HashMap<String, i32>> {
    let metadata = fs::metadata(path).ok();
    let len = metadata.as_ref().map(|m| m.len()).unwrap_or(0);
    let modified = metadata.as_ref().and_then(|m| m.modified().ok());
    {
        let guard = chapter_cache().lock().unwrap_or_else(|e| e.into_inner());
        if let Some(cached) = guard.as_ref() {
            if cached.path == path && cached.len == len && cached.modified == modified {
                return cached.map.clone();
            }
        }
    }
    let map: HashMap<String, i32> = fs::read_to_string(path)
        .ok()
        .and_then(|content| serde_json::from_str(&content).ok())
        .unwrap_or_default();
    let arc = Arc::new(map);
    {
        let mut guard = chapter_cache().lock().unwrap_or_else(|e| e.into_inner());
        *guard = Some(CachedChapterCounts {
            path: path.to_path_buf(),
            len,
            modified,
            map: arc.clone(),
        });
    }
    arc
}

/// 写入章节数后清空缓存，保证下一次读取立即看到新内容。
pub fn invalidate_chapter_count_cache() {
    let mut guard = chapter_cache().lock().unwrap_or_else(|e| e.into_inner());
    *guard = None;
}

/// 暴露给 handlers 的统一入口（缓存键固定为节点数据目录下的 chapter_counts.json）。
pub fn load_chapter_count_map_shared() -> Arc<HashMap<String, i32>> {
    load_chapter_count_map_cached(&get_app_data_path("chapter_counts.json"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Utc;
    use novel_reader::types::{NovelFormat, NovelMetadata};

    /// 构造节点只读接口测试用书籍元数据。
    fn sample_novel(id: &str) -> NovelMetadata {
        NovelMetadata {
            id: id.to_string(),
            title: format!("书名 {}", id),
            author: Some("作者".to_string()),
            file_path: format!("/tmp/{}.txt", id),
            format: NovelFormat::Txt,
            file_size: 123,
            modified_at: Utc::now(),
            is_favorite: true,
            tags: vec!["科幻".to_string(), "冒险".to_string()],
            added_at: Utc::now(),
            progress: 0.42,
            current_chapter_id: Some("c1".to_string()),
            last_read_at: None,
            cover_path: None,
            folder_id: Some("folder_a".to_string()),
            custom_order: Some(7),
            notes: Some("简介".to_string()),
        }
    }

    #[test]
    fn parse_novel_page_legacy_and_paged() {
        assert_eq!(
            parse_novel_page(&json!({})),
            NovelPage {
                limit: None,
                offset: 0
            }
        );
        assert_eq!(
            parse_novel_page(&json!({"limit": 100, "offset": 50})),
            NovelPage {
                limit: Some(100),
                offset: 50
            }
        );
        assert_eq!(
            parse_novel_page(&json!({"limit": 0})),
            NovelPage {
                limit: Some(0),
                offset: 0
            }
        );
        assert_eq!(
            parse_novel_page(&json!({"limit": 999999, "offset": "bad"})),
            NovelPage {
                limit: Some(MAX_NOVEL_PAGE_LIMIT),
                offset: 0
            }
        );
        assert_eq!(
            parse_novel_page(&json!({"limit": "100"})),
            NovelPage {
                limit: None,
                offset: 0
            }
        );
    }

    #[test]
    fn parse_recent_novel_limit_defaults_and_clamps() {
        assert_eq!(parse_recent_novel_limit(&json!({})), 50);
        assert_eq!(parse_recent_novel_limit(&json!({"limit": 0})), 1);
        assert_eq!(parse_recent_novel_limit(&json!({"limit": 12})), 12);
        assert_eq!(
            parse_recent_novel_limit(&json!({"limit": 999999})),
            MAX_RECENT_NOVEL_LIMIT
        );
        assert_eq!(parse_recent_novel_limit(&json!({"limit": "bad"})), 50);
    }

    #[test]
    fn build_novel_search_json_respects_with_cover_flag() {
        let result = NovelSearchResult {
            novel: sample_novel("a1"),
            match_count: 3,
        };
        let folders: HashMap<String, String> =
            [("folder_a".to_string(), "科幻".to_string())].into_iter().collect();
        let counts: HashMap<String, i32> = [("a1".to_string(), 12)].into_iter().collect();
        let lite = build_novel_search_json(vec![result.clone()], &folders, &counts, false);
        let item = &lite[0];
        assert_eq!(item["id"], "a1");
        assert_eq!(item["folder_name"], "科幻");
        assert_eq!(item["chapter_count"], 12);
        assert_eq!(item["tags"], json!(["科幻", "冒险"]));
        assert_eq!(item["notes"], "简介");
        assert!(item["cover_base64"].is_null());
        assert_eq!(item["format"], "txt");

        let full = build_novel_search_json(vec![result], &folders, &counts, true);
        // 无封面路径时仍为 null，但走 with_cover 分支不报错
        assert!(full[0]["cover_base64"].is_null());
    }

    #[test]
    fn chapter_counts_coverage_cache_matches_revision_and_file_signature() {
        let path = PathBuf::from("/tmp/chapter_counts.json");
        let modified = Some(SystemTime::UNIX_EPOCH);
        let cached = Some(ChapterCountsCoverage {
            library_revision: 7,
            path: path.clone(),
            len: 123,
            modified,
        });
        assert!(coverage_cache_matches(&cached, 7, &path, 123, modified));
        assert!(!coverage_cache_matches(&cached, 8, &path, 123, modified));
        assert!(!coverage_cache_matches(&cached, 7, &path, 124, modified));
        assert!(!coverage_cache_matches(&cached, 7, &path, 123, None));
        assert!(!coverage_cache_matches(&cached, 7, Path::new("/tmp/other"), 123, modified));
        assert!(!coverage_cache_matches(&None, 7, &path, 123, modified));
    }

    #[test]
    fn chapter_count_cache_refreshes_on_change_and_invalidate() {
        let dir = std::env::temp_dir().join(format!(
            "slime-lt-chapter-cache-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos())
                .unwrap_or(0)
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).expect("mkdir");
        let path = dir.join("chapter_counts.json");
        fs::write(&path, r#"{"a":2}"#).expect("write");
        let first = load_chapter_count_map_cached(&path);
        assert_eq!(first.get("a"), Some(&2));
        // 路径与 Arc 复用：未变化时命中同一缓存对象（不重新读盘解析）
        let second = load_chapter_count_map_cached(&path);
        assert!(Arc::ptr_eq(&first, &second));

        fs::write(&path, r#"{"a":2,"b":3}"#).expect("rewrite");
        let third = load_chapter_count_map_cached(&path);
        assert_eq!(third.get("b"), Some(&3));
        assert!(!Arc::ptr_eq(&first, &third));

        invalidate_chapter_count_cache();
        let fourth = load_chapter_count_map_cached(&path);
        assert_eq!(fourth.get("a"), Some(&2));
        let _ = fs::remove_dir_all(&dir);
    }
}
