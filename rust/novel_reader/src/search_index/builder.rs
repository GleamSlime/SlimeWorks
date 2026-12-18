//! 索引 generation 的构建、校验、清理与增量同步实现。

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

use slime_logger::{sw_info, sw_warn};

use super::store;
use super::tokenizer;
use super::{
    lock_inner, Inner, Manifest, ReadyInfo, State, INDEX_DB_FILE, INDEX_VERSION, MANIFEST_FILE,
    SCHEMA_VERSION, SYNC_BATCH_SIZE, TOKENIZER_VERSION,
};

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

pub(super) fn index_root() -> PathBuf {
    crate::api::get_app_data_dir()
        .join(".SlimeWorks")
        .join("novel_search")
}

fn generation_dir_name(generation: u64) -> String {
    format!("gen-{:08}", generation)
}

fn generation_dir(root: &Path, generation: u64) -> PathBuf {
    root.join(generation_dir_name(generation))
}

pub(super) fn manifest_path(root: &Path) -> PathBuf {
    root.join(MANIFEST_FILE)
}

fn read_manifest(root: &Path) -> Option<Manifest> {
    let raw = fs::read_to_string(manifest_path(root)).ok()?;
    serde_json::from_str::<Manifest>(&raw).ok()
}

/// 原子写入 manifest（临时文件 + rename），避免读到半截 JSON。
fn write_manifest(root: &Path, manifest: &Manifest) -> Result<(), String> {
    fs::create_dir_all(root).map_err(|e| format!("创建索引目录失败: {}", e))?;
    let json = serde_json::to_string_pretty(manifest)
        .map_err(|e| format!("序列化索引 manifest 失败: {}", e))?;
    let target = manifest_path(root);
    let tmp = root.join(format!(
        ".manifest.{}.{}.tmp",
        std::process::id(),
        now_ms()
    ));
    fs::write(&tmp, json).map_err(|e| format!("写索引 manifest 失败: {}", e))?;
    if let Err(e) = fs::rename(&tmp, &target) {
        let _ = fs::remove_file(&tmp);
        return Err(format!("替换索引 manifest 失败: {}", e));
    }
    Ok(())
}

pub(super) fn list_root_entry_names(root: &Path) -> Vec<String> {
    let Ok(entries) = fs::read_dir(root) else {
        return Vec::new();
    };
    entries
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().to_string_lossy().to_string();
            if name.starts_with("gen-") || name.starts_with(".manifest.") {
                Some(name)
            } else {
                None
            }
        })
        .collect()
}

fn max_existing_generation(root: &Path) -> u64 {
    let Ok(entries) = fs::read_dir(root) else {
        return 0;
    };
    entries
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name().to_string_lossy().to_string();
            let rest = name.strip_prefix("gen-")?.trim_end_matches(".tmp");
            rest.parse::<u64>().ok()
        })
        .max()
        .unwrap_or(0)
}

/// 后台删除指定的索引目录/临时文件，失败只记录告警，不阻塞业务操作。
pub(super) fn spawn_cleanup(root: PathBuf, names: Vec<String>) {
    if names.is_empty() {
        return;
    }
    let spawn = std::thread::Builder::new()
        .name("novel-search-index-cleanup".to_string())
        .spawn(move || {
            for name in names {
                let path = root.join(&name);
                let result = if path.is_dir() {
                    fs::remove_dir_all(&path)
                } else {
                    fs::remove_file(&path)
                };
                if let Err(e) = result {
                    if e.kind() != std::io::ErrorKind::NotFound {
                        sw_warn!("[search_index] 清理旧索引失败 {}: {}", path.display(), e);
                    }
                }
            }
        });
    if let Err(e) = spawn {
        sw_warn!("[search_index] 启动索引清理线程失败: {}", e);
    }
}

/// 校验磁盘索引是否完整可用；成功返回 ReadyInfo 与清理名单。
fn validate_disk_index(root: &Path) -> (Option<ReadyInfo>, Vec<String>) {
    let entries = list_root_entry_names(root);
    let Some(manifest) = read_manifest(root) else {
        let stale: Vec<String> = entries
            .into_iter()
            .filter(|name| name.ends_with(".tmp") || name.starts_with(".manifest."))
            .collect();
        return (None, stale);
    };
    let version_ok = manifest.schema_version == SCHEMA_VERSION
        && manifest.index_version == INDEX_VERSION
        && manifest.tokenizer_version == TOKENIZER_VERSION;
    if !version_ok {
        return (None, entries);
    }
    let dir = generation_dir(root, manifest.active_generation);
    let db_path = dir.join(INDEX_DB_FILE);
    let valid = match store::open_read_only(&db_path) {
        Ok(conn) => match store::read_meta_versions(&conn) {
            Ok((schema, index, tokenizer)) => {
                schema == SCHEMA_VERSION.to_string()
                    && index == INDEX_VERSION.to_string()
                    && tokenizer == TOKENIZER_VERSION
            }
            Err(_) => false,
        },
        Err(_) => false,
    };
    if !valid {
        let mut stale = entries;
        stale.retain(|name| name != &generation_dir_name(manifest.active_generation));
        stale.push(generation_dir_name(manifest.active_generation));
        return (None, stale);
    }
    let keep_name = generation_dir_name(manifest.active_generation);
    let stale: Vec<String> = entries
        .into_iter()
        .filter(|name| name != &keep_name)
        .collect();
    let count = store::open_read_only(&db_path)
        .ok()
        .and_then(|conn| store::indexed_count(&conn).ok())
        .unwrap_or(manifest.indexed_books);
    (
        Some(ReadyInfo {
            generation: manifest.active_generation,
            path: db_path,
            dir,
            indexed_books: count,
        }),
        stale,
    )
}

struct CleanupAfterInit {
    root: PathBuf,
    names: Vec<String>,
}

fn initialize_locked(inner: &mut Inner) -> Option<CleanupAfterInit> {
    if inner.initialized {
        return None;
    }
    inner.initialized = true;
    let root = index_root();
    let (ready, stale_names) = validate_disk_index(&root);
    let max_gen = max_existing_generation(&root);
    inner.next_generation = max_gen.max(
        ready
            .as_ref()
            .map(|r| r.generation)
            .unwrap_or(0),
    );
    match ready {
        Some(info) => {
            inner.state = State::Ready;
            inner.ready = Some(info);
        }
        None => {
            inner.state = State::Missing;
            inner.ready = None;
        }
    }
    if stale_names.is_empty() {
        None
    } else {
        Some(CleanupAfterInit {
            root,
            names: stale_names,
        })
    }
}

pub(super) fn ensure_initialized() {
    let cleanup = {
        let mut guard = lock_inner();
        initialize_locked(&mut guard)
    };
    if let Some(cleanup) = cleanup {
        spawn_cleanup(cleanup.root, cleanup.names);
    }
}


pub(super) fn start_build_locked(inner: &mut Inner) -> Result<(), String> {
    if let Some(token) = inner.build_cancel.take() {
        token.store(true, Ordering::SeqCst);
    }
    inner.next_generation += 1;
    let generation_id = inner.next_generation;
    let epoch = inner.invalidation_epoch;
    let start_seq = inner.mutation_seq;
    let cancel = Arc::new(AtomicBool::new(false));
    inner.build_cancel = Some(cancel.clone());
    inner.build_generation = Some(generation_id);
    inner.state = State::Building {
        generation: generation_id,
        phase: "scanning".to_string(),
        done: 0,
        total: 0,
    };
    let spawn = std::thread::Builder::new()
        .name("novel-search-index-build".to_string())
        .spawn(move || {
            run_build(generation_id, epoch, start_seq, cancel);
        });
    if let Err(e) = spawn {
        inner.build_cancel = None;
        inner.build_generation = None;
        inner.failed_attempts = inner.failed_attempts.saturating_add(1);
        inner.state = State::Failed(format!("启动索引构建线程失败: {}", e));
        return Err(format!("启动索引构建线程失败: {}", e));
    }
    Ok(())
}

fn run_build(
    generation_id: u64,
    epoch: u64,
    start_seq: u64,
    cancel: Arc<AtomicBool>,
) {
    let root = index_root();
    let dir_name = generation_dir_name(generation_id);
    let tmp_dir = root.join(format!("{}.tmp", dir_name));
    let final_dir = generation_dir(&root, generation_id);
    let _ = fs::remove_dir_all(&tmp_dir);

    let result = (|| -> Result<usize, String> {
        if let Err(e) = fs::create_dir_all(&tmp_dir) {
            return Err(format!("创建索引临时目录失败: {}", e));
        }
        let db_path = tmp_dir.join(INDEX_DB_FILE);
        let mut conn = store::create_index_db(&db_path)?;
        let books = crate::api::snapshot_book_signatures();
        let total = books.len();
        {
            let mut guard = lock_inner();
            if let State::Building {
                generation,
                total: slot,
                ..
            } = &mut guard.state
            {
                if *generation == generation_id {
                    *slot = total;
                }
            }
        }

        let mut indexed = 0usize;
        for chunk in books.chunks(50) {
            if cancel.load(Ordering::SeqCst) {
                return Err("__cancelled__".to_string());
            }
            {
                let tx = conn
                    .transaction()
                    .map_err(|e| format!("开启索引写入事务失败: {}", e))?;
                for sig in chunk {
                    if cancel.load(Ordering::SeqCst) {
                        return Err("__cancelled__".to_string());
                    }
                    let Some(tokens) = tokenize_book_file(&sig.file_path) else {
                        // 文件缺失/解析失败按既有搜索语义跳过，不中断整库构建
                        continue;
                    };
                    let (mtime_ms, file_size) = file_signature(&sig.file_path);
                    let row = store::IndexedBookRow {
                        novel_id: &sig.id,
                        file_path: &sig.file_path,
                        mtime_ms,
                        file_size,
                        indexed_at_ms: now_ms(),
                        tokens: &tokens,
                    };
                    store::upsert_book(&tx, &row)?;
                    indexed += 1;
                }
                tx.commit()
                    .map_err(|e| format!("提交索引批次失败: {}", e))?;
            }
            let mut guard = lock_inner();
            if let State::Building {
                generation,
                done,
                phase,
                ..
            } = &mut guard.state
            {
                if *generation == generation_id {
                    *done = (*done + chunk.len()).min(total);
                    *phase = "scanning".to_string();
                }
            }
            drop(guard);
            if cancel.load(Ordering::SeqCst) {
                return Err("__cancelled__".to_string());
            }
        }

        store::optimize_index(&conn)?;
        store::write_meta_generation(&conn, generation_id, indexed, now_ms())?;
        let file_size = store::index_file_size(&db_path);
        let manifest = Manifest {
            schema_version: SCHEMA_VERSION,
            index_version: INDEX_VERSION,
            tokenizer_version: TOKENIZER_VERSION.to_string(),
            active_generation: generation_id,
            indexed_books: indexed,
            built_at_ms: now_ms(),
        };
        drop(conn);
        if final_dir.exists() {
            let _ = fs::remove_dir_all(&final_dir);
        }
        fs::rename(&tmp_dir, &final_dir)
            .map_err(|e| format!("发布索引目录失败: {}", e))?;

        let (previous_dir, should_sync, stale) = {
            let mut guard = lock_inner();
            if guard.invalidation_epoch != epoch
                || guard.build_generation != Some(generation_id)
                || cancel.load(Ordering::SeqCst)
            {
                let _ = fs::remove_dir_all(&final_dir);
                if guard.build_generation == Some(generation_id) {
                    guard.build_cancel = None;
                    guard.build_generation = None;
                }
                return Ok(indexed);
            }
            if let Err(e) = write_manifest(
                &root,
                &Manifest {
                    schema_version: manifest.schema_version,
                    index_version: manifest.index_version,
                    tokenizer_version: manifest.tokenizer_version.clone(),
                    active_generation: generation_id,
                    indexed_books: indexed,
                    built_at_ms: manifest.built_at_ms,
                },
            ) {
                let _ = fs::remove_dir_all(&final_dir);
                return Err(e);
            }
            let previous = guard.ready.take();
            guard.ready = Some(ReadyInfo {
                generation: generation_id,
                path: final_dir.join(INDEX_DB_FILE),
                dir: final_dir.clone(),
                indexed_books: indexed,
            });
            guard.state = State::Ready;
            guard.build_cancel = None;
            guard.build_generation = None;
            guard.failed_attempts = 0;
            // 构建开始后才有变更记录的 id 继续保留为 dirty，由增量同步追平
            guard.dirty.retain(|_, seq| *seq > start_seq);
            let should_sync = !guard.dirty.is_empty() && !guard.sync_running;
            if should_sync {
                guard.sync_running = true;
            }
            let previous_dir = previous.map(|p| p.dir).filter(|d| d != &final_dir);
            (previous_dir, should_sync, Vec::<String>::new())
        };
        let _ = stale;
        if let Some(dir) = previous_dir {
            if let Some(name) = dir.file_name().and_then(|n| n.to_str()) {
                spawn_cleanup(root.clone(), vec![name.to_string()]);
            }
        }
        sw_info!(
            "[search_index] 索引构建完成 generation={} indexed={} size={}B",
            generation_id,
            indexed,
            file_size
        );
        if should_sync {
            spawn_sync_thread();
        }
        Ok(indexed)
    })();

    if let Err(err) = result {
        let _ = fs::remove_dir_all(&tmp_dir);
        if err == "__cancelled__" {
            return;
        }
        let _ = fs::remove_dir_all(&final_dir);
        sw_warn!("[search_index] 索引构建失败: {}", err);
        let mut guard = lock_inner();
        if guard.build_generation == Some(generation_id) && guard.invalidation_epoch == epoch {
            guard.build_cancel = None;
            guard.build_generation = None;
            guard.failed_attempts = guard.failed_attempts.saturating_add(1);
            // 旧索引仍有效时退回 Ready，避免重建失败把可用旧索引一起丢掉
            if guard.ready.is_some() {
                guard.state = State::Ready;
            } else {
                guard.state = State::Failed(err);
            }
        }
    }
}

/// 读取文件签名（mtime 毫秒 + 大小）。
fn file_signature(file_path: &str) -> (i64, i64) {
    match fs::metadata(file_path) {
        Ok(meta) => {
            let mtime_ms = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_millis() as i64)
                .unwrap_or(0);
            (mtime_ms, meta.len() as i64)
        }
        Err(_) => (0, 0),
    }
}

/// 解析单本书为 token 串；失败返回 None（构建/同步时跳过该书）。
fn tokenize_book_file(file_path: &str) -> Option<String> {
    let chapters = crate::api::get_search_chapters_for_index(file_path).ok()?;
    let mut out = String::new();
    let mut last_was_sep = true;
    let mut first = true;
    for chapter in chapters.iter() {
        if !first {
            tokenizer::append_chapter_separator(&mut out, &mut last_was_sep);
        }
        tokenizer::append_text_tokens(&mut out, &chapter.text, &mut last_was_sep);
        first = false;
    }
    Some(out)
}

/// 书库清空：立即失效代数、摘掉 manifest、取消构建，物理文件后台删除。

pub(super) fn spawn_sync_thread() {
    let spawned = std::thread::Builder::new()
        .name("novel-search-index-sync".to_string())
        .spawn(run_sync);
    if let Err(e) = spawned {
        sw_warn!("[search_index] 启动索引增量同步线程失败: {}", e);
        let mut guard = lock_inner();
        guard.sync_running = false;
    }
}

fn run_sync() {
    loop {
        let (path, generation, batch) = {
            let mut guard = lock_inner();
            if !matches!(guard.state, State::Ready) {
                guard.sync_running = false;
                return;
            }
            let Some(ready) = guard.ready.clone() else {
                guard.sync_running = false;
                return;
            };
            let mut batch: Vec<(String, u64)> = guard
                .dirty
                .iter()
                .take(SYNC_BATCH_SIZE)
                .map(|(id, seq)| (id.clone(), *seq))
                .collect();
            if batch.is_empty() {
                guard.sync_running = false;
                return;
            }
            batch.sort_by_key(|(_, seq)| *seq);
            (ready.path, ready.generation, batch)
        };

        let Ok(mut conn) = store::open_writable(&path) else {
            let mut guard = lock_inner();
            guard.sync_running = false;
            return;
        };
        let mut processed: Vec<(String, u64)> = Vec::with_capacity(batch.len());
        for (id, seq) in batch {
            let ok = sync_one_book(&mut conn, &id);
            if !ok {
                // 写入失败（磁盘满/锁冲突）：保留 dirty，等下次 ensure/变更重试
                let mut guard = lock_inner();
                guard.sync_running = false;
                return;
            }
            processed.push((id, seq));
        }
        drop(conn);

        let mut guard = lock_inner();
        if !matches!(guard.state, State::Ready)
            || guard.ready.as_ref().map(|r| r.generation) != Some(generation)
        {
            guard.sync_running = false;
            return;
        }
        for (id, seq) in processed {
            if guard.dirty.get(&id).copied() == Some(seq) {
                guard.dirty.remove(&id);
            }
        }
    }
}

/// 同步单本书：存在则重建 token 并 upsert，已删除或解析失败则移除旧行。
fn sync_one_book(conn: &mut rusqlite::Connection, novel_id: &str) -> bool {
    let novel = match crate::api::get_novel_by_id(novel_id) {
        Ok(value) => value,
        Err(_) => return false,
    };
    let tokens = novel
        .as_ref()
        .and_then(|n| tokenize_book_file(&n.file_path));
    let tx = match conn.transaction() {
        Ok(tx) => tx,
        Err(_) => return false,
    };
    let result = match (novel.as_ref(), tokens) {
        (Some(meta), Some(tokens)) => {
            let mtime_ms = meta.modified_at.timestamp_millis();
            let row = store::IndexedBookRow {
                novel_id: &meta.id,
                file_path: &meta.file_path,
                mtime_ms,
                file_size: meta.file_size as i64,
                indexed_at_ms: now_ms(),
                tokens: &tokens,
            };
            store::upsert_book(&tx, &row)
        }
        _ => store::delete_book(&tx, novel_id),
    };
    if result.is_err() {
        return false;
    }
    tx.commit().is_ok()
}

