//! 书库全文搜索分页接口：优先走 FTS5 侧车索引，未就绪/异常时自动降级逐本扫描。
//!
//! 本机 FFI 与远程节点 action 共用这里的分页、状态与降级语义，客户端只负责
//! 传关键词/文件夹/游标/页大小，不再各自实现一套扫描或缓存。

use std::collections::{HashMap, HashSet};
use std::fs;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant, SystemTime};

use serde::{Deserialize, Serialize};

use crate::search_index::{
    self, IndexQueryOutcome, SearchIndexProgress, SearchIndexStatus,
};
use crate::types::NovelMetadata;

use super::api_search::count_matches_for_file;
use super::api_search_cache::{folder_scope_ids, get_search_chapters, SearchChapterText};
use super::get_library;

/// 单页默认/最大书籍条数（与节点分页上限口径一致）。
pub const SEARCH_PAGE_DEFAULT_LIMIT: usize = 50;
pub const SEARCH_PAGE_MAX_LIMIT: usize = 200;
/// 降级扫描模式单次请求最多扫描的书籍数，避免单个 HTTP 请求扫完整个书库。
pub const SCAN_BOOKS_PER_PAGE: usize = 200;
/// dirty 叠加查询上限：超过时直接整库扫描降级，避免每个查询都重扫大量书。
pub const DIRTY_OVERLAY_MAX: usize = 200;

/// 分页命中缓存：同一次搜索连续翻页复用已排序命中，避免每页重跑整库 FTS 查询。
const PAGE_HITS_CACHE_MAX_ENTRIES: usize = 4;
const PAGE_HITS_CACHE_TTL: Duration = Duration::from_secs(120);

#[derive(Clone, PartialEq, Eq)]
struct PageHitsCacheKey {
    generation: u64,
    keyword: String,
    folder_id: Option<String>,
    library_revision: u64,
    dirty_signature: Vec<String>,
    index_len: u64,
    index_modified: Option<SystemTime>,
}

struct PageHitsCacheEntry {
    key: PageHitsCacheKey,
    hits: Arc<Vec<(String, usize)>>,
    created_at: Instant,
}

static PAGE_HITS_CACHE: OnceLock<Mutex<Vec<PageHitsCacheEntry>>> = OnceLock::new();

fn page_hits_cache() -> &'static Mutex<Vec<PageHitsCacheEntry>> {
    PAGE_HITS_CACHE.get_or_init(|| Mutex::new(Vec::new()))
}

/// 仅在命中未过期查询时复用已排序命中列表。
fn page_hits_cache_get(key: &PageHitsCacheKey) -> Option<Arc<Vec<(String, usize)>>> {
    let now = Instant::now();
    let mut guard = page_hits_cache()
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    guard.retain(|entry| now.duration_since(entry.created_at) < PAGE_HITS_CACHE_TTL);
    guard
        .iter()
        .rev()
        .find(|entry| &entry.key == key)
        .map(|entry| entry.hits.clone())
}

/// 写入命中缓存，按容量与 TTL 淘汰最旧条目。
fn page_hits_cache_put(key: PageHitsCacheKey, hits: Arc<Vec<(String, usize)>>) {
    let now = Instant::now();
    let mut guard = page_hits_cache()
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    guard.retain(|entry| {
        now.duration_since(entry.created_at) < PAGE_HITS_CACHE_TTL && entry.key != key
    });
    guard.push(PageHitsCacheEntry {
        key,
        hits,
        created_at: now,
    });
    while guard.len() > PAGE_HITS_CACHE_MAX_ENTRIES {
        guard.remove(0);
    }
}

fn index_file_signature(path: &std::path::Path) -> (u64, Option<SystemTime>) {
    let metadata = fs::metadata(path).ok();
    let len = metadata.as_ref().map(|m| m.len()).unwrap_or(0);
    let modified = metadata.as_ref().and_then(|m| m.modified().ok());
    (len, modified)
}

enum IndexHitsOutcome {
    Hits(Vec<(String, usize)>),
    Degrade,
    Stale,
}

/// 搜索分页单条命中。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NovelSearchPageItem {
    pub novel: NovelMetadata,
    pub match_count: usize,
}

/// 搜索分页结果（同时携带索引状态与降级信息）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NovelSearchPageResult {
    /// index / scan
    pub mode: String,
    pub items: Vec<NovelSearchPageItem>,
    pub has_more: bool,
    pub next_cursor: Option<String>,
    /// 索引模式为全部命中总数；扫描模式为本页命中数（进度见 progress）
    pub total: usize,
    pub progress: SearchIndexProgress,
    pub index: SearchIndexStatus,
    pub degraded: bool,
    pub degraded_reason: Option<String>,
    pub took_ms: u64,
    /// 游标对应世代/模式已过期，调用方应清空结果并从第一页重查
    pub stale: bool,
}

/// 索引构建所需的最小书籍签名（只快照 id 与路径，不克隆整库元数据）。
pub struct BookSignature {
    pub id: String,
    pub file_path: String,
}

/// 索引构建快照：只复制 id 与路径后释放书库锁，解析在锁外进行。
pub(crate) fn snapshot_book_signatures() -> Vec<BookSignature> {
    let Ok(library) = get_library().lock() else {
        return Vec::new();
    };
    library
        .iter()
        .map(|novel| BookSignature {
            id: novel.id.clone(),
            file_path: novel.file_path.clone(),
        })
        .collect()
}

/// 索引构建/同步读取单本书的章节纯文本（不落盘 search_text.json）。
pub(crate) fn get_search_chapters_for_index(
    file_path: &str,
) -> Result<Arc<Vec<SearchChapterText>>, String> {
    get_search_chapters(file_path, None, false)
}

/// 读取当前索引状态快照。
pub fn get_novel_search_index_status() -> SearchIndexStatus {
    search_index::status()
}

/// 请求/继续后台构建索引；`force` 为 true 时强制重建。
pub fn ensure_novel_search_index(force: bool) -> Result<SearchIndexStatus, String> {
    search_index::ensure(force)
}

fn folder_matches(novel: &NovelMetadata, scope: &Option<HashSet<String>>) -> bool {
    match scope {
        None => true,
        Some(scope) => novel
            .folder_id
            .as_deref()
            .map(|folder_id| scope.contains(folder_id))
            .unwrap_or(false),
    }
}

fn scope_allowed_ids(folder_id: &Option<String>) -> Result<HashSet<String>, String> {
    let scope = folder_scope_ids(folder_id)?;
    let library = get_library().lock().map_err(|e| e.to_string())?;
    let mut ids = HashSet::with_capacity(library.len());
    for novel in library.iter() {
        if folder_matches(novel, &scope) {
            ids.insert(novel.id.clone());
        }
    }
    Ok(ids)
}

/// 按给定 id 顺序取回当前权威元数据（缺失的 id 跳过，已删书不会返回幽灵结果）。
fn fetch_novels_by_ids(ids: &[String]) -> Result<Vec<NovelMetadata>, String> {
    if ids.is_empty() {
        return Ok(Vec::new());
    }
    let wanted: HashSet<&str> = ids.iter().map(String::as_str).collect();
    let library = get_library().lock().map_err(|e| e.to_string())?;
    let mut map: HashMap<&str, &NovelMetadata> = HashMap::with_capacity(ids.len());
    for novel in library.iter() {
        if wanted.contains(novel.id.as_str()) {
            map.insert(novel.id.as_str(), novel);
        }
    }
    Ok(ids
        .iter()
        .filter_map(|id| map.get(id.as_str()).map(|novel| (*novel).clone()))
        .collect())
}

#[derive(Debug, Clone)]
enum ParsedCursor {
    Index { generation: u64, offset: usize },
    Scan { revision: u64, offset: usize },
}

enum CursorState {
    First,
    Valid(ParsedCursor),
    Invalid,
}

fn parse_cursor(cursor: Option<&str>) -> CursorState {
    let Some(raw) = cursor.map(str::trim).filter(|value| !value.is_empty()) else {
        return CursorState::First;
    };
    let parts: Vec<&str> = raw.split(':').collect();
    if parts.len() != 3 {
        return CursorState::Invalid;
    }
    let Ok(first) = parts[1].parse::<u64>() else {
        return CursorState::Invalid;
    };
    let Ok(offset) = parts[2].parse::<usize>() else {
        return CursorState::Invalid;
    };
    match parts[0] {
        "idx" => CursorState::Valid(ParsedCursor::Index {
            generation: first,
            offset,
        }),
        "scan" => CursorState::Valid(ParsedCursor::Scan {
            revision: first,
            offset,
        }),
        _ => CursorState::Invalid,
    }
}

fn index_generation(ctx: &search_index::IndexQueryContext) -> u64 {
    ctx.generation
}

fn status_state_reason(status: &SearchIndexStatus) -> &'static str {
    match status.state.as_str() {
        "building" => "index_building",
        "failed" => "index_failed",
        "disabled" => "index_disabled",
        _ => "index_missing",
    }
}

fn empty_page_result(
    mode: &str,
    status: SearchIndexStatus,
    degraded: bool,
    reason: Option<String>,
    started: Instant,
) -> NovelSearchPageResult {
    NovelSearchPageResult {
        mode: mode.to_string(),
        items: Vec::new(),
        has_more: false,
        next_cursor: None,
        total: 0,
        progress: SearchIndexProgress {
            phase: "done".to_string(),
            done: 0,
            total: 0,
        },
        index: status,
        degraded,
        degraded_reason: reason,
        took_ms: started.elapsed().as_millis() as u64,
        stale: false,
    }
}

fn stale_page_result(
    mode: &str,
    status: SearchIndexStatus,
    started: Instant,
) -> NovelSearchPageResult {
    NovelSearchPageResult {
        mode: mode.to_string(),
        items: Vec::new(),
        has_more: true,
        next_cursor: None,
        total: 0,
        progress: SearchIndexProgress {
            phase: "stale".to_string(),
            done: 0,
            total: 0,
        },
        index: status,
        degraded: true,
        degraded_reason: Some("cursor_stale".to_string()),
        took_ms: started.elapsed().as_millis() as u64,
        stale: true,
    }
}

/// 分页搜索入口：优先索引，必要时降级有界扫描；任何异常都不返回假空结果。
pub fn search_novels_page(
    keyword: String,
    folder_id: Option<String>,
    cursor: Option<String>,
    limit: usize,
) -> Result<NovelSearchPageResult, String> {
    let started = Instant::now();
    let limit = if limit == 0 {
        SEARCH_PAGE_DEFAULT_LIMIT
    } else {
        limit.min(SEARCH_PAGE_MAX_LIMIT)
    };
    let status = search_index::status();
    let ready_ctx = search_index::ready_query_context();
    let keyword_indexable = crate::search_index::tokenizer::is_indexable_keyword(&keyword);
    let cursor_state = parse_cursor(cursor.as_deref());

    if keyword.is_empty() {
        let mode = if ready_ctx.is_some() { "index" } else { "scan" };
        let reason = if ready_ctx.is_some() {
            None
        } else {
            Some(status_state_reason(&status).to_string())
        };
        return Ok(empty_page_result(
            mode,
            status,
            reason.is_some(),
            reason,
            started,
        ));
    }

    let degraded_reason: String;
    if let Some(ctx) = ready_ctx {
        if ctx.indexed_books == 0 {
            // 空索引（书库为空时构建过）会永远返回 0 命中；降到扫描保证有书就能搜到
            degraded_reason = "index_empty".to_string();
        } else if !keyword_indexable {
            degraded_reason = "keyword_not_indexable".to_string();
        } else {
            match search_index_novels_page(
                &keyword,
                &folder_id,
                &ctx,
                &cursor_state,
                limit,
                &status,
                &started,
            ) {
                Ok(Some(result)) => return Ok(result),
                Ok(None) => {
                    // 索引不可用/有 dirty 溢出/游标过期等，统一转扫描降级
                    let latest = search_index::status();
                    degraded_reason = if latest.state != "ready" {
                        status_state_reason(&latest).to_string()
                    } else {
                        "index_dirty_overflow".to_string()
                    };
                }
                Err(err) => {
                    degraded_reason = format!("index_error:{}", err);
                }
            }
        }
    } else {
        degraded_reason = status_state_reason(&status).to_string();
    }
    let reason = degraded_reason;
    if let CursorState::Invalid = cursor_state {
        return Ok(stale_page_result("scan", search_index::status(), started));
    }
    // 若调用方拿着索引游标但此时已降级，返回 stale 让其从头重查，避免跨模式拼接
    if let CursorState::Valid(ParsedCursor::Index { .. }) = cursor_state {
        return Ok(stale_page_result("scan", search_index::status(), started));
    }
    scan_novels_page(
        &keyword,
        &folder_id,
        &cursor_state,
        limit,
        &reason,
        &started,
    )
}

/// 尝试在索引模式返回一页；返回 None 表示应降级扫描。
fn search_index_novels_page(
    keyword: &str,
    folder_id: &Option<String>,
    ctx: &search_index::IndexQueryContext,
    cursor_state: &CursorState,
    limit: usize,
    status: &SearchIndexStatus,
    started: &Instant,
) -> Result<Option<NovelSearchPageResult>, String> {
    if let CursorState::Invalid = cursor_state {
        return Ok(Some(stale_page_result("index", status.clone(), *started)));
    }
    let offset = match cursor_state {
        CursorState::First => 0,
        CursorState::Valid(ParsedCursor::Index {
            generation,
            offset,
        }) => {
            if *generation != index_generation(ctx) {
                return Ok(Some(stale_page_result("index", status.clone(), *started)));
            }
            *offset
        }
        CursorState::Valid(ParsedCursor::Scan { .. }) => {
            return Ok(Some(stale_page_result("index", status.clone(), *started)));
        }
        CursorState::Invalid => unreachable!(),
    };

    let generation = index_generation(ctx);
    let mut dirty_signature: Vec<String> = ctx.dirty_ids.iter().cloned().collect();
    dirty_signature.sort();
    let (index_len, index_modified) = index_file_signature(&ctx.path);
    let cache_key = PageHitsCacheKey {
        generation,
        keyword: keyword.to_string(),
        folder_id: folder_id.clone(),
        library_revision: super::library_revision_token(),
        dirty_signature,
        index_len,
        index_modified,
    };
    let hits = if let Some(cached) = page_hits_cache_get(&cache_key) {
        cached
    } else {
        match compute_index_hits(keyword, folder_id, ctx)? {
            IndexHitsOutcome::Hits(computed) => {
                let arc = Arc::new(computed);
                page_hits_cache_put(cache_key, arc.clone());
                arc
            }
            IndexHitsOutcome::Degrade => return Ok(None),
            IndexHitsOutcome::Stale => {
                return Ok(Some(stale_page_result("index", status.clone(), *started)));
            }
        }
    };

    let total = hits.len();
    let page_entries: Vec<(String, usize)> = if offset < total {
        let end = offset.saturating_add(limit).min(total);
        hits[offset..end].to_vec()
    } else {
        Vec::new()
    };
    let page_ids: Vec<String> = page_entries.iter().map(|(id, _)| id.clone()).collect();
    let novels = fetch_novels_by_ids(&page_ids)?;
    let by_id: HashMap<&str, &NovelMetadata> =
        novels.iter().map(|novel| (novel.id.as_str(), novel)).collect();
    let items: Vec<NovelSearchPageItem> = page_entries
        .into_iter()
        .filter_map(|(id, match_count)| {
            by_id.get(id.as_str()).map(|novel| NovelSearchPageItem {
                novel: (*novel).clone(),
                match_count,
            })
        })
        .collect();
    let consumed = offset.saturating_add(limit);
    let has_more = consumed < total;
    let next_cursor = if has_more {
        Some(format!("idx:{}:{}", generation, consumed))
    } else {
        None
    };
    let took_ms = started.elapsed().as_millis() as u64;
    Ok(Some(NovelSearchPageResult {
        mode: "index".to_string(),
        items,
        has_more,
        next_cursor,
        total,
        progress: SearchIndexProgress {
            phase: "done".to_string(),
            done: total,
            total,
        },
        index: search_index::status(),
        degraded: false,
        degraded_reason: None,
        took_ms,
        stale: false,
    }))
}

/// 计算索引模式全量命中：过滤文件夹范围、剔除 dirty 并补扫少量 dirty 书。
fn compute_index_hits(
    keyword: &str,
    folder_id: &Option<String>,
    ctx: &search_index::IndexQueryContext,
) -> Result<IndexHitsOutcome, String> {
    let allowed_ids = scope_allowed_ids(folder_id)?;
    let dirty_relevant: Vec<String> = ctx
        .dirty_ids
        .iter()
        .filter(|id| allowed_ids.contains(*id))
        .cloned()
        .collect();
    // dirty 超过阈值（固定上限，或大书库中超过 2%）时直接整库扫描，避免每页重扫大量脏书
    let dirty_ratio_overflow =
        allowed_ids.len() >= 1000 && dirty_relevant.len() * 50 > allowed_ids.len();
    if dirty_relevant.len() > DIRTY_OVERLAY_MAX || dirty_ratio_overflow {
        return Ok(IndexHitsOutcome::Degrade);
    }
    let dirty_set: HashSet<&str> = dirty_relevant.iter().map(String::as_str).collect();

    let outcome = search_index::query_index(keyword);
    let matched_ids = match outcome {
        IndexQueryOutcome::Hits { generation, ids } => {
            if generation != ctx.generation {
                return Ok(IndexHitsOutcome::Stale);
            }
            ids
        }
        IndexQueryOutcome::UnsupportedKeyword => return Ok(IndexHitsOutcome::Degrade),
        IndexQueryOutcome::NotReady => return Ok(IndexHitsOutcome::Degrade),
        IndexQueryOutcome::Stale => return Ok(IndexHitsOutcome::Stale),
        IndexQueryOutcome::Corrupt(_) => return Ok(IndexHitsOutcome::Degrade),
    };

    let mut hits: Vec<(String, usize)> = matched_ids
        .into_iter()
        .filter(|id| allowed_ids.contains(id) && !dirty_set.contains(id.as_str()))
        .map(|id| (id, 0))
        .collect();

    // dirty 叠加：索引结果排除 dirty 后，仅对少量 dirty 书逐本扫描补充，保证不漏搜
    if !dirty_relevant.is_empty() {
        let keyword_lower = keyword.to_lowercase();
        let novels = fetch_novels_by_ids(&dirty_relevant)?;
        let mut dirty_hits: Vec<(String, usize)> = Vec::new();
        for novel in novels {
            let count = count_matches_for_file(&novel.file_path, &keyword_lower);
            if count > 0 {
                dirty_hits.push((novel.id, count));
            }
        }
        dirty_hits.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        hits.extend(dirty_hits);
    }
    Ok(IndexHitsOutcome::Hits(hits))
}

/// 有界扫描降级：每次请求最多扫描 `SCAN_BOOKS_PER_PAGE` 本，返回游标继续。
fn scan_novels_page(
    keyword: &str,
    folder_id: &Option<String>,
    cursor_state: &CursorState,
    limit: usize,
    degraded_reason: &str,
    started: &Instant,
) -> Result<NovelSearchPageResult, String> {
    let revision = super::library_revision_token();
    let offset = match cursor_state {
        CursorState::First => 0,
        CursorState::Valid(ParsedCursor::Scan {
            revision: cursor_rev,
            offset,
        }) => {
            if *cursor_rev != revision {
                return Ok(stale_page_result(
                    "scan",
                    search_index::status(),
                    *started,
                ));
            }
            *offset
        }
        CursorState::Valid(ParsedCursor::Index { .. }) => {
            return Ok(stale_page_result(
                "scan",
                search_index::status(),
                *started,
            ));
        }
        CursorState::Invalid => {
            return Ok(stale_page_result(
                "scan",
                search_index::status(),
                *started,
            ));
        }
    };

    let scope = folder_scope_ids(folder_id)?;
    let (chunk, total_books) = {
        let library = get_library().lock().map_err(|e| e.to_string())?;
        let mut total = 0usize;
        let mut chunk: Vec<(String, String)> = Vec::new();
        for novel in library.iter() {
            if !folder_matches(novel, &scope) {
                continue;
            }
            if total >= offset && chunk.len() < SCAN_BOOKS_PER_PAGE {
                chunk.push((novel.id.clone(), novel.file_path.clone()));
            }
            total += 1;
        }
        (chunk, total)
    };

    let keyword_lower = keyword.to_lowercase();
    let mut hits: Vec<(String, usize)> = Vec::new();
    for (id, file_path) in chunk {
        let count = count_matches_for_file(&file_path, &keyword_lower);
        if count > 0 {
            hits.push((id, count));
        }
    }
    hits.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    // 扫描降级以「扫描书籍分片」为游标单位，一片最多 200 本，命中全部返回不丢尾
    let _ = limit;
    let hit_ids: Vec<String> = hits.iter().map(|(id, _)| id.clone()).collect();
    let novels = fetch_novels_by_ids(&hit_ids)?;
    let by_id: HashMap<&str, &NovelMetadata> =
        novels.iter().map(|novel| (novel.id.as_str(), novel)).collect();
    let items: Vec<NovelSearchPageItem> = hits
        .into_iter()
        .filter_map(|(id, match_count)| {
            by_id.get(id.as_str()).map(|novel| NovelSearchPageItem {
                novel: (*novel).clone(),
                match_count,
            })
        })
        .collect();

    let scanned_end = offset
        .saturating_add(SCAN_BOOKS_PER_PAGE)
        .min(total_books);
    let has_more = scanned_end < total_books;
    let next_cursor = if has_more {
        Some(format!("scan:{}:{}", revision, scanned_end))
    } else {
        None
    };
    let total = items.len();
    Ok(NovelSearchPageResult {
        mode: "scan".to_string(),
        items,
        has_more,
        next_cursor,
        total,
        progress: SearchIndexProgress {
            phase: "scanning".to_string(),
            done: scanned_end,
            total: total_books,
        },
        index: search_index::status(),
        degraded: true,
        degraded_reason: Some(degraded_reason.to_string()),
        took_ms: started.elapsed().as_millis() as u64,
        stale: false,
    })
}

/// 兼容旧整库搜索入口：仅当索引就绪、无 dirty 且关键词可索引时返回有序 id。
pub(crate) fn legacy_index_search_ids(
    keyword: &str,
    folder_id: &Option<String>,
) -> Option<Vec<String>> {
    let ctx = search_index::ready_query_context()?;
    if ctx.indexed_books == 0 || !ctx.dirty_ids.is_empty() {
        return None;
    }
    if !crate::search_index::tokenizer::is_indexable_keyword(keyword) {
        return None;
    }
    let allowed_ids = scope_allowed_ids(folder_id).ok()?;
    match search_index::query_index(keyword) {
        IndexQueryOutcome::Hits { ids, .. } => Some(
            ids.into_iter()
                .filter(|id| allowed_ids.contains(id))
                .collect(),
        ),
        _ => None,
    }
}

#[cfg(test)]
#[path = "api_search_index_tests.rs"]
mod tests;
