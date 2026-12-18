//! 书库全文搜索的 SQLite FTS5 侧车索引。
//!
//! 索引不是权威数据：放在 `<应用数据目录>/.SlimeWorks/novel_search/` 下，
//! 每个 generation 一个独立 `index.sqlite`，通过原子 manifest 切换。
//! 缺失/构建中/损坏时由调用方自动降级到逐本扫描，不阻塞导入与搜索。

mod builder;
mod store;
pub mod tokenizer;

use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

use builder::{
    ensure_initialized, index_root, list_root_entry_names, manifest_path, spawn_cleanup,
    spawn_sync_thread, start_build_locked,
};
use serde::{Deserialize, Serialize};
use slime_logger::sw_warn;

pub use tokenizer::TOKENIZER_VERSION;

const SCHEMA_VERSION: u32 = store::SCHEMA_VERSION;
const INDEX_VERSION: u32 = store::INDEX_VERSION;
const MANIFEST_FILE: &str = "manifest.json";
const INDEX_DB_FILE: &str = "index.sqlite";
/// 单次增量同步批次上限，避免长时间占用索引写连接。
const SYNC_BATCH_SIZE: usize = 200;
/// 自动重建的最大连续失败次数，防止磁盘异常时无限重试。
const MAX_AUTO_BUILD_ATTEMPTS: u32 = 3;
/// dirty 追踪上限：超过后转后台整库重建，避免持续变更让脏集合无限增长。
const MAX_DIRTY_TRACKED: usize = 5000;

/// 索引构建/查询进度。
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SearchIndexProgress {
    pub phase: String,
    pub done: usize,
    pub total: usize,
}

/// 对外暴露的索引状态快照（本机 FFI 与节点 action 共用）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SearchIndexStatus {
    /// missing / building / ready / failed / disabled
    pub state: String,
    pub generation: u64,
    pub index_version: u32,
    pub tokenizer_version: String,
    pub indexed_books: usize,
    pub dirty_books: usize,
    pub progress: SearchIndexProgress,
    pub error: Option<String>,
}

/// 索引查询结果。
pub enum IndexQueryOutcome {
    /// 索引尚未就绪（缺失/构建中/失败/禁用）。
    NotReady,
    /// 关键词含标点/空白或超长，走逐本扫描保持旧语义。
    UnsupportedKeyword,
    /// 查询期间世代变化，结果不可用，调用方应重查或降级。
    Stale,
    /// SQLite 错误；调用方本次立即降级扫描。
    Corrupt(String),
    Hits {
        generation: u64,
        ids: Vec<String>,
    },
}

/// 索引就绪时的查询上下文（查询在锁外执行，避免阻塞状态读取）。
#[derive(Clone)]
pub struct IndexQueryContext {
    pub generation: u64,
    pub path: PathBuf,
    pub dirty_ids: HashSet<String>,
    pub indexed_books: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Manifest {
    schema_version: u32,
    index_version: u32,
    tokenizer_version: String,
    active_generation: u64,
    indexed_books: usize,
    built_at_ms: i64,
}

#[derive(Clone)]
struct ReadyInfo {
    generation: u64,
    path: PathBuf,
    dir: PathBuf,
    indexed_books: usize,
}

enum State {
    Missing,
    Building {
        generation: u64,
        phase: String,
        done: usize,
        total: usize,
    },
    Ready,
    Failed(String),
    #[allow(dead_code)]
    Disabled(String),
}

struct Inner {
    initialized: bool,
    state: State,
    next_generation: u64,
    ready: Option<ReadyInfo>,
    dirty: HashMap<String, u64>,
    mutation_seq: u64,
    invalidation_epoch: u64,
    build_cancel: Option<Arc<AtomicBool>>,
    build_generation: Option<u64>,
    sync_running: bool,
    failed_attempts: u32,
}

impl Inner {
    fn new() -> Self {
        Self {
            initialized: false,
            state: State::Missing,
            next_generation: 0,
            ready: None,
            dirty: HashMap::new(),
            mutation_seq: 0,
            invalidation_epoch: 0,
            build_cancel: None,
            build_generation: None,
            sync_running: false,
            failed_attempts: 0,
        }
    }

    fn status(&self) -> SearchIndexStatus {
        let (state, generation, indexed_books, progress, error) = match &self.state {
            State::Missing => (
                "missing".to_string(),
                0,
                self.ready.as_ref().map(|r| r.indexed_books).unwrap_or(0),
                SearchIndexProgress {
                    phase: "idle".to_string(),
                    done: 0,
                    total: 0,
                },
                None,
            ),
            State::Building {
                generation,
                phase,
                done,
                total,
            } => (
                "building".to_string(),
                *generation,
                self.ready.as_ref().map(|r| r.indexed_books).unwrap_or(0),
                SearchIndexProgress {
                    phase: phase.clone(),
                    done: *done,
                    total: *total,
                },
                None,
            ),
            State::Ready => {
                let count = self.ready.as_ref().map(|r| r.indexed_books).unwrap_or(0);
                let generation = self.ready.as_ref().map(|r| r.generation).unwrap_or(0);
                (
                    "ready".to_string(),
                    generation,
                    count,
                    SearchIndexProgress {
                        phase: "idle".to_string(),
                        done: count,
                        total: count,
                    },
                    None,
                )
            }
            State::Failed(reason) => (
                "failed".to_string(),
                0,
                self.ready.as_ref().map(|r| r.indexed_books).unwrap_or(0),
                SearchIndexProgress {
                    phase: "failed".to_string(),
                    done: 0,
                    total: 0,
                },
                Some(reason.clone()),
            ),
            State::Disabled(reason) => (
                "disabled".to_string(),
                0,
                0,
                SearchIndexProgress {
                    phase: "disabled".to_string(),
                    done: 0,
                    total: 0,
                },
                Some(reason.clone()),
            ),
        };
        SearchIndexStatus {
            state,
            generation,
            index_version: INDEX_VERSION,
            tokenizer_version: TOKENIZER_VERSION.to_string(),
            indexed_books,
            dirty_books: self.dirty.len(),
            progress,
            error,
        }
    }
}

struct SearchIndexManager {
    inner: Mutex<Inner>,
}

fn manager() -> &'static SearchIndexManager {
    static MANAGER: OnceLock<SearchIndexManager> = OnceLock::new();
    MANAGER.get_or_init(|| SearchIndexManager {
        inner: Mutex::new(Inner::new()),
    })
}

fn lock_inner() -> std::sync::MutexGuard<'static, Inner> {
    manager()
        .inner
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}


/// 读取当前索引状态快照（不触发构建）。
pub fn status() -> SearchIndexStatus {
    ensure_initialized();
    lock_inner().status()
}

/// 启动/重启后台构建；`force` 为 true 时即使已就绪也重建。
pub fn ensure(force: bool) -> Result<SearchIndexStatus, String> {
    ensure_initialized();
    let mut guard = lock_inner();
    let is_building = matches!(&guard.state, State::Building { .. });
    let is_ready = matches!(&guard.state, State::Ready);
    let is_disabled = matches!(&guard.state, State::Disabled(_));
    let is_failed = matches!(&guard.state, State::Failed(_));
    if !force {
        if is_building || is_disabled {
            return Ok(guard.status());
        }
        if is_failed && guard.failed_attempts >= MAX_AUTO_BUILD_ATTEMPTS {
            return Ok(guard.status());
        }
        if is_ready {
            let spawn_sync = !guard.dirty.is_empty() && !guard.sync_running;
            if spawn_sync {
                guard.sync_running = true;
            }
            let status = guard.status();
            drop(guard);
            if spawn_sync {
                spawn_sync_thread();
            }
            return Ok(status);
        }
    } else {
        guard.failed_attempts = 0;
    }
    start_build_locked(&mut guard)?;
    Ok(guard.status())
}


pub fn notify_library_cleared() {
    ensure_initialized();
    let cleanup = {
        let mut guard = lock_inner();
        guard.invalidation_epoch = guard.invalidation_epoch.wrapping_add(1);
        guard.mutation_seq = guard.mutation_seq.wrapping_add(1);
        if let Some(token) = guard.build_cancel.take() {
            token.store(true, Ordering::SeqCst);
        }
        guard.build_generation = None;
        guard.state = State::Missing;
        guard.ready = None;
        guard.dirty.clear();
        guard.sync_running = false;
        let root = index_root();
        let _ = fs::remove_file(manifest_path(&root));
        let names = list_root_entry_names(&root);
        (root, names)
    };
    spawn_cleanup(cleanup.0, cleanup.1);
}

/// 书库新增/内容变化通知；就绪时进入 dirty 集合并后台增量同步。
pub fn notify_books_changed<I>(ids: I)
where
    I: IntoIterator<Item = String>,
{
    let ids: Vec<String> = ids.into_iter().collect();
    if ids.is_empty() {
        return;
    }
    ensure_initialized();
    let mut guard = lock_inner();
    let is_ready = matches!(&guard.state, State::Ready);
    let is_building = matches!(&guard.state, State::Building { .. });
    let mut spawn_sync = false;
    if is_ready || is_building {
        guard.mutation_seq = guard.mutation_seq.wrapping_add(1);
        let seq = guard.mutation_seq;
        for id in ids {
            guard.dirty.insert(id, seq);
        }
        if is_ready && guard.dirty.len() > MAX_DIRTY_TRACKED {
            // 脏集合过大（如批量重导/大量删除）时改为整库重建，避免查询长期降级
            let _ = start_build_locked(&mut guard);
        } else if is_ready && !guard.sync_running {
            guard.sync_running = true;
            spawn_sync = true;
        }
    }
    drop(guard);
    if spawn_sync {
        spawn_sync_thread();
    }
}

/// 书库删除通知：与内容变化共用 dirty 追踪，查询先排除、后台再删索引行。
pub fn notify_books_removed(ids: Vec<String>) {
    notify_books_changed(ids);
}


/// 获取就绪索引的查询上下文；未就绪返回 None。
pub fn ready_query_context() -> Option<IndexQueryContext> {
    ensure_initialized();
    let guard = lock_inner();
    if !matches!(&guard.state, State::Ready) {
        return None;
    }
    let (generation, path, indexed_books, dirty_ids) = {
        let ready = guard.ready.as_ref()?;
        (
            ready.generation,
            ready.path.clone(),
            ready.indexed_books,
            guard.dirty.keys().cloned().collect(),
        )
    };
    let exists = path.is_file();
    drop(guard);
    if !exists {
        mark_corrupt(generation, "索引文件缺失".to_string());
        return None;
    }
    Some(IndexQueryContext {
        generation,
        path,
        dirty_ids,
        indexed_books,
    })
}

/// 在就绪索引上执行查询；查询在锁外执行并校验世代。
pub fn query_index(keyword: &str) -> IndexQueryOutcome {
    let Some(phrase) = tokenizer::build_match_phrase(keyword) else {
        return IndexQueryOutcome::UnsupportedKeyword;
    };
    let Some(ctx) = ready_query_context() else {
        return IndexQueryOutcome::NotReady;
    };
    let conn = match store::open_read_only(&ctx.path) {
        Ok(conn) => conn,
        Err(e) => {
            mark_corrupt(ctx.generation, e.clone());
            return IndexQueryOutcome::Corrupt(e);
        }
    };
    let ids = match store::query_match_ids(&conn, &phrase) {
        Ok(ids) => ids,
        Err(e) => {
            mark_corrupt(ctx.generation, e.clone());
            return IndexQueryOutcome::Corrupt(e);
        }
    };
    let still_current = {
        let guard = lock_inner();
        matches!(&guard.state, State::Ready)
            && guard.ready.as_ref().map(|r| r.generation) == Some(ctx.generation)
    };
    if !still_current {
        return IndexQueryOutcome::Stale;
    }
    IndexQueryOutcome::Hits {
        generation: ctx.generation,
        ids,
    }
}

/// 标记索引损坏：当前请求降级扫描，下一次 ensure 时重建。
fn mark_corrupt(generation: u64, reason: String) {
    let cleanup = {
        let mut guard = lock_inner();
        let is_current = matches!(&guard.state, State::Ready)
            && guard.ready.as_ref().map(|r| r.generation) == Some(generation);
        if !is_current {
            return;
        }
        let root = index_root();
        let _ = fs::remove_file(manifest_path(&root));
        let dir_name = guard
            .ready
            .as_ref()
            .and_then(|r| r.dir.file_name())
            .and_then(|n| n.to_str())
            .map(str::to_string);
        guard.ready = None;
        guard.state = State::Failed(format!("索引损坏: {}", reason));
        guard.failed_attempts = guard.failed_attempts.saturating_add(1);
        (root, dir_name)
    };
    if let (root, Some(name)) = cleanup {
        spawn_cleanup(root, vec![name]);
    }
    sw_warn!("[search_index] 索引损坏 generation={} reason={}", generation, reason);
}

/// 清空内存中的索引状态（仅测试收尾用，不删除磁盘文件）。
#[cfg(test)]
pub(crate) fn reset_for_tests() {
    notify_library_cleared();
}

/// 模拟进程重启后重新探测磁盘 manifest（仅测试用）。
#[cfg(test)]
pub(crate) fn reload_from_disk_for_tests() {
    {
        let mut guard = lock_inner();
        if let Some(token) = guard.build_cancel.take() {
            token.store(true, Ordering::SeqCst);
        }
        guard.invalidation_epoch = guard.invalidation_epoch.wrapping_add(1);
        guard.initialized = false;
        guard.state = State::Missing;
        guard.ready = None;
        guard.dirty.clear();
        guard.next_generation = 0;
        guard.build_generation = None;
        guard.sync_running = false;
        guard.failed_attempts = 0;
    }
    ensure_initialized();
}
