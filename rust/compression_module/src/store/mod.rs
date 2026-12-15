//! SQLite 持久化：连接、schema、设置与历史清理。
//!
//! 与 ledger_module 一致采用「进程级单库 + 互斥锁」：一个数据目录只有一份压缩库，
//! 调度器与 FFI/Node 请求共享同一个连接，避免各处传 Connection。
//! 数据库放在数据目录的独立 `compression/` 子目录，启用 WAL、busy timeout 与显式事务。

pub mod dirs;
pub mod index;
pub mod jobs;

use rusqlite::Connection;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use crate::types::{HISTORY_MAX_ROWS, HISTORY_RETENTION_DAYS};

/// schema 版本：改表结构时提升，并在 `migrate` 里补迁移分支。
pub const SCHEMA_VERSION: i64 = 1;

static DB: Mutex<Option<Connection>> = Mutex::new(None);
static DB_PATH: Mutex<Option<PathBuf>> = Mutex::new(None);
/// 建库互斥：节点上多个连接可能并发首次调用，没有这把锁会重复建表。
static INIT_LOCK: Mutex<()> = Mutex::new(());

/// 当前时间（Unix 毫秒）。
pub fn now_ms() -> i64 {
    chrono::Local::now().timestamp_millis()
}

pub fn is_ready() -> bool {
    DB.lock().map(|guard| guard.is_some()).unwrap_or(false)
}

pub fn database_path() -> Option<PathBuf> {
    DB_PATH.lock().ok().and_then(|guard| guard.clone())
}

/// 打开（或复用）压缩数据库。`db_path` 允许传目录或 `.db` 文件。
pub fn init(db_path: &Path) -> Result<(), String> {
    let _init_guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let resolved = resolve_db_path(db_path);
    if is_ready() {
        let same = DB_PATH
            .lock()
            .ok()
            .and_then(|guard| guard.clone())
            .map(|existing| existing == resolved)
            .unwrap_or(false);
        if same {
            return Ok(());
        }
        return Err(format!(
            "压缩数据库已使用其它路径打开: {}",
            database_path().unwrap_or_default().display()
        ));
    }
    if let Some(parent) = resolved.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("创建压缩数据目录失败 {}: {}", parent.display(), e))?;
    }
    let conn = Connection::open(&resolved)
        .map_err(|e| format!("打开压缩数据库失败 {}: {}", resolved.display(), e))?;
    conn.busy_timeout(Duration::from_secs(10))
        .map_err(|e| format!("设置 busy timeout 失败: {}", e))?;
    conn.execute_batch(
        r#"
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        PRAGMA foreign_keys = ON;
        "#,
    )
    .map_err(|e| format!("初始化压缩数据库失败: {}", e))?;
    create_schema(&conn)?;
    seed_settings(&conn)?;
    cleanup_history(&conn)?;
    {
        let mut guard = DB.lock().map_err(|_| "压缩数据库锁被毒化".to_string())?;
        *guard = Some(conn);
    }
    {
        let mut guard = DB_PATH.lock().map_err(|_| "压缩数据库路径锁被毒化".to_string())?;
        *guard = Some(resolved.clone());
    }
    Ok(())
}

fn resolve_db_path(input: &Path) -> PathBuf {
    if input.extension().and_then(|ext| ext.to_str()) == Some("db") {
        input.to_path_buf()
    } else {
        input.join("compression.db")
    }
}

/// 关闭数据库（正常退出/测试清理）。
pub fn shutdown() {
    if let Ok(mut guard) = DB.lock() {
        if let Some(conn) = guard.take() {
            let _ = conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);");
        }
    }
    if let Ok(mut guard) = DB_PATH.lock() {
        *guard = None;
    }
}

fn create_schema(conn: &Connection) -> Result<(), String> {
    conn.execute_batch(
        r#"
        CREATE TABLE IF NOT EXISTS settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS directories (
            id TEXT PRIMARY KEY,
            root_path TEXT NOT NULL,
            preset TEXT NOT NULL,
            include_audio INTEGER NOT NULL DEFAULT 1,
            include_video INTEGER NOT NULL DEFAULT 1,
            resize_enabled INTEGER NOT NULL DEFAULT 0,
            max_long_edge INTEGER NOT NULL DEFAULT 0,
            video_bitrate_bps INTEGER NOT NULL DEFAULT 0,
            source_policy TEXT NOT NULL DEFAULT 'keep',
            batch_id TEXT NOT NULL,
            scan_state TEXT NOT NULL DEFAULT 'scanning',
            scan_error TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            sort_order INTEGER NOT NULL DEFAULT 0,
            total_files INTEGER NOT NULL DEFAULT 0,
            total_bytes INTEGER NOT NULL DEFAULT 0,
            ignored_files INTEGER NOT NULL DEFAULT 0,
            removed INTEGER NOT NULL DEFAULT 0,
            delete_confirm_state TEXT NOT NULL DEFAULT 'none'
        );
        CREATE INDEX IF NOT EXISTS idx_dirs_root ON directories(root_path);

        CREATE TABLE IF NOT EXISTS jobs (
            id TEXT PRIMARY KEY,
            directory_id TEXT NOT NULL,
            rel_path TEXT NOT NULL,
            source_path TEXT NOT NULL,
            source_size INTEGER NOT NULL DEFAULT 0,
            source_mtime INTEGER NOT NULL DEFAULT 0,
            source_fingerprint TEXT NOT NULL DEFAULT '',
            probe_fingerprint TEXT NOT NULL DEFAULT '',
            rule_fingerprint TEXT NOT NULL DEFAULT '',
            state TEXT NOT NULL,
            stage TEXT NOT NULL DEFAULT 'discovered',
            preset TEXT NOT NULL DEFAULT '',
            params_snapshot TEXT NOT NULL DEFAULT '',
            attempt_count INTEGER NOT NULL DEFAULT 0,
            recover_count INTEGER NOT NULL DEFAULT 0,
            active_ms INTEGER NOT NULL DEFAULT 0,
            run_started_at INTEGER NOT NULL DEFAULT 0,
            temp_path TEXT NOT NULL DEFAULT '',
            output_path TEXT NOT NULL DEFAULT '',
            final_path TEXT NOT NULL DEFAULT '',
            output_fingerprint TEXT NOT NULL DEFAULT '',
            output_size INTEGER NOT NULL DEFAULT 0,
            media_duration_ms INTEGER NOT NULL DEFAULT 0,
            src_video_bitrate INTEGER NOT NULL DEFAULT 0,
            src_audio_bitrates TEXT NOT NULL DEFAULT '',
            out_video_bitrate INTEGER NOT NULL DEFAULT 0,
            out_audio_bitrates TEXT NOT NULL DEFAULT '',
            verified INTEGER NOT NULL DEFAULT 0,
            source_removed INTEGER NOT NULL DEFAULT 0,
            delete_state TEXT NOT NULL DEFAULT 'none',
            delete_request_id TEXT NOT NULL DEFAULT '',
            pending_op TEXT NOT NULL DEFAULT '',
            error_code TEXT NOT NULL DEFAULT '',
            error_message TEXT NOT NULL DEFAULT '',
            reused INTEGER NOT NULL DEFAULT 0,
            finished_at INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            progress_percent REAL NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_jobs_dir ON jobs(directory_id);
        CREATE INDEX IF NOT EXISTS idx_jobs_state ON jobs(state);
        CREATE INDEX IF NOT EXISTS idx_jobs_dedup ON jobs(source_fingerprint, rule_fingerprint);
        CREATE UNIQUE INDEX IF NOT EXISTS idx_jobs_source ON jobs(directory_id, source_path);

        -- 内容指纹缓存：未变化文件再次扫描不重复全量读取
        CREATE TABLE IF NOT EXISTS fingerprint_cache (
            path TEXT PRIMARY KEY,
            size INTEGER NOT NULL,
            mtime INTEGER NOT NULL,
            file_id TEXT NOT NULL DEFAULT '',
            content_fingerprint TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        );

        -- 成品身份索引：源文件改回原名后仍能识别「这是本工具按某规则生成的成品」
        CREATE TABLE IF NOT EXISTS output_index (
            output_fingerprint TEXT NOT NULL,
            rule_fingerprint TEXT NOT NULL,
            final_path TEXT NOT NULL,
            directory_id TEXT NOT NULL,
            job_id TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            PRIMARY KEY (output_fingerprint, rule_fingerprint, final_path)
        );
        CREATE INDEX IF NOT EXISTS idx_output_path ON output_index(final_path);

        -- request_id 幂等：添加目录、取消、重试、删除确认重试不产生重复副作用
        CREATE TABLE IF NOT EXISTS requests (
            request_id TEXT PRIMARY KEY,
            action TEXT NOT NULL,
            result_json TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL
        );
        "#
    )
    .map_err(|e| format!("创建压缩数据库表失败: {}", e))?;
    Ok(())
}

fn seed_settings(conn: &Connection) -> Result<(), String> {
    let defaults = [
        ("schema_version", SCHEMA_VERSION.to_string()),
        ("concurrency", crate::types::DEFAULT_CONCURRENCY.to_string()),
        ("data_version", "1".to_string()),
    ];
    for (key, value) in defaults {
        conn.execute(
            "INSERT INTO settings(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO NOTHING",
            rusqlite::params![key, value],
        )
        .map_err(|e| format!("写入压缩默认设置失败: {}", e))?;
    }
    Ok(())
}

/// 终态记录保留 30 天、总量上限 5 万条；待确认删除的记录不清理。
fn cleanup_history(conn: &Connection) -> Result<(), String> {
    let cutoff = now_ms() - HISTORY_RETENTION_DAYS * 24 * 3600 * 1000;
    conn.execute(
        "DELETE FROM jobs WHERE state IN ('completed','skipped','failed','cancelled','needs_attention')
           AND finished_at > 0 AND finished_at < ?1
           AND delete_state != 'candidate'",
        rusqlite::params![cutoff],
    )
    .map_err(|e| format!("清理过期压缩记录失败: {}", e))?;
    let total: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM jobs WHERE state IN ('completed','skipped','failed','cancelled','needs_attention')",
            [],
            |row| row.get(0),
        )
        .unwrap_or(0);
    if total > HISTORY_MAX_ROWS {
        let excess = total - HISTORY_MAX_ROWS;
        conn.execute(
            "DELETE FROM jobs WHERE id IN (
                 SELECT id FROM jobs
                 WHERE state IN ('completed','skipped','failed','cancelled','needs_attention')
                   AND delete_state != 'candidate'
                 ORDER BY finished_at ASC LIMIT ?1)",
            rusqlite::params![excess],
        )
        .map_err(|e| format!("裁剪压缩历史失败: {}", e))?;
    }
    // 已完成历史被清理后，仍挂着「待确认」的目录批次需要重新计算
    Ok(())
}

/// 只读访问连接。
pub fn with_conn<T>(f: impl FnOnce(&Connection) -> Result<T, String>) -> Result<T, String> {
    let guard = DB.lock().map_err(|_| "压缩数据库锁被毒化".to_string())?;
    let conn = guard
        .as_ref()
        .ok_or_else(|| "压缩模块未初始化".to_string())?;
    f(conn)
}

/// 需要事务/可变连接的访问。
pub fn with_conn_mut<T>(f: impl FnOnce(&mut Connection) -> Result<T, String>) -> Result<T, String> {
    let mut guard = DB.lock().map_err(|_| "压缩数据库锁被毒化".to_string())?;
    let conn = guard
        .as_mut()
        .ok_or_else(|| "压缩模块未初始化".to_string())?;
    f(conn)
}

pub fn get_setting(conn: &Connection, key: &str) -> Option<String> {
    conn.query_row(
        "SELECT value FROM settings WHERE key = ?1",
        rusqlite::params![key],
        |row| row.get::<_, String>(0),
    )
    .ok()
}

pub fn set_setting(conn: &Connection, key: &str, value: &str) -> Result<(), String> {
    conn.execute(
        "INSERT INTO settings(key, value) VALUES(?1, ?2)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        rusqlite::params![key, value],
    )
    .map_err(|e| format!("写入压缩设置失败: {}", e))?;
    Ok(())
}

pub fn concurrency() -> i64 {
    with_conn(|conn| {
        let value = get_setting(conn, "concurrency")
            .and_then(|raw| raw.parse::<i64>().ok())
            .unwrap_or(crate::types::DEFAULT_CONCURRENCY);
        Ok(value.clamp(1, crate::types::MAX_CONCURRENCY))
    })
    .unwrap_or(crate::types::DEFAULT_CONCURRENCY)
}

pub fn set_concurrency(value: i64) -> Result<i64, String> {
    let clamped = value.clamp(1, crate::types::MAX_CONCURRENCY);
    with_conn(|conn| set_setting(conn, "concurrency", &clamped.to_string()))?;
    bump_data_version();
    Ok(clamped)
}

/// 数据版本：任何写操作后递增，客户端据此丢弃过期状态。
pub fn bump_data_version() {
    let _ = with_conn(|conn| {
        conn.execute(
            "UPDATE settings SET value = CAST(CAST(value AS INTEGER) + 1 AS TEXT)
             WHERE key = 'data_version'",
            [],
        )
        .map_err(|e| format!("递增数据版本失败: {}", e))?;
        Ok(())
    });
}

pub fn data_version() -> i64 {
    with_conn(|conn| {
        Ok(get_setting(conn, "data_version")
            .and_then(|raw| raw.parse::<i64>().ok())
            .unwrap_or(1))
    })
    .unwrap_or(1)
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// store 的进程级单例只能串行测试。
    pub(crate) static TEST_LOCK: Mutex<()> = Mutex::new(());

    pub(crate) fn with_test_store<T>(f: impl FnOnce() -> T) -> T {
        let _guard = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        shutdown();
        let dir = tempfile::tempdir().unwrap();
        init(dir.path()).unwrap();
        let result = f();
        shutdown();
        result
    }

    #[test]
    fn init_seeds_settings_and_is_idempotent() {
        with_test_store(|| {
            assert!(is_ready());
            assert_eq!(concurrency(), 1);
            assert_eq!(set_concurrency(9).unwrap(), 4);
            assert_eq!(concurrency(), 4);
            let version = data_version();
            bump_data_version();
            assert!(data_version() > version);
            assert!(database_path().unwrap().ends_with("compression.db"));
        });
    }

    #[test]
    fn init_with_db_file_path_uses_it_directly() {
        let _guard = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        shutdown();
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("custom.db");
        init(&file).unwrap();
        assert_eq!(database_path().unwrap(), file);
        shutdown();
    }
}
