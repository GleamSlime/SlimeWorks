//! 书库全文搜索侧车索引的 FFI 接口（独立文件避免生成绑定超过文件规模上限）。

use super::novel_reader::{convert_metadata, NovelSearchResult};

/// 侧车全文索引构建/查询进度
#[derive(Debug, Clone)]
pub struct SearchIndexProgress {
    pub phase: String,
    pub done: usize,
    pub total: usize,
}

/// 侧车全文索引状态
#[derive(Debug, Clone)]
pub struct SearchIndexStatus {
    pub state: String,
    pub generation: u64,
    pub index_version: u32,
    pub tokenizer_version: String,
    pub indexed_books: usize,
    pub dirty_books: usize,
    pub progress: SearchIndexProgress,
    pub error: Option<String>,
}

/// 分页搜索结果（索引模式/扫描降级共用）
#[derive(Debug, Clone)]
pub struct NovelSearchPageResult {
    pub mode: String,
    pub items: Vec<NovelSearchResult>,
    pub has_more: bool,
    pub next_cursor: Option<String>,
    pub total: usize,
    pub progress: SearchIndexProgress,
    pub index: SearchIndexStatus,
    pub degraded: bool,
    pub degraded_reason: Option<String>,
    pub took_ms: u64,
    pub stale: bool,
}

fn convert_search_index_progress(
    progress: novel_reader::search_index::SearchIndexProgress,
) -> SearchIndexProgress {
    SearchIndexProgress {
        phase: progress.phase,
        done: progress.done,
        total: progress.total,
    }
}

fn convert_search_index_status(
    status: novel_reader::search_index::SearchIndexStatus,
) -> SearchIndexStatus {
    SearchIndexStatus {
        state: status.state,
        generation: status.generation,
        index_version: status.index_version,
        tokenizer_version: status.tokenizer_version,
        indexed_books: status.indexed_books,
        dirty_books: status.dirty_books,
        progress: convert_search_index_progress(status.progress),
        error: status.error,
    }
}

fn convert_search_page_result(
    result: novel_reader::api::NovelSearchPageResult,
) -> NovelSearchPageResult {
    NovelSearchPageResult {
        mode: result.mode,
        items: result
            .items
            .into_iter()
            .map(|item| NovelSearchResult {
                novel: convert_metadata(item.novel),
                match_count: item.match_count,
            })
            .collect(),
        has_more: result.has_more,
        next_cursor: result.next_cursor,
        total: result.total,
        progress: convert_search_index_progress(result.progress),
        index: convert_search_index_status(result.index),
        degraded: result.degraded,
        degraded_reason: result.degraded_reason,
        took_ms: result.took_ms,
        stale: result.stale,
    }
}

/// 分页搜索书库正文（优先 FTS5 侧车索引，未就绪/异常自动降级扫描）
pub fn search_novels_page(
    keyword: String,
    folder_id: Option<String>,
    cursor: Option<String>,
    limit: usize,
) -> anyhow::Result<NovelSearchPageResult> {
    let result = novel_reader::api::search_novels_page(keyword, folder_id, cursor, limit)
        .map_err(|e| anyhow::anyhow!(e))?;
    Ok(convert_search_page_result(result))
}

/// 读取书库搜索索引状态
pub fn get_novel_search_index_status() -> anyhow::Result<SearchIndexStatus> {
    Ok(convert_search_index_status(
        novel_reader::api::get_novel_search_index_status(),
    ))
}

/// 请求构建书库搜索索引（后台执行，返回当前状态）
pub fn ensure_novel_search_index(force: bool) -> anyhow::Result<SearchIndexStatus> {
    let status = novel_reader::api::ensure_novel_search_index(force)
        .map_err(|e| anyhow::anyhow!(e))?;
    Ok(convert_search_index_status(status))
}
