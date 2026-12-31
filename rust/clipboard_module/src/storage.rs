//! 剪切板服务端存储：密文 blob + SQLite 元数据、去重、删除墓碑与同步游标。
//!
//! 节点永远只看到密文与最小元数据（条目 ID、类型、MIME、明文长度、SHA-256、nonce、
//! 创建时间、来源设备）；不持有解密密钥。

use crate::types::{
    ClipboardConfig, CopyKind, ItemInput, ItemMeta, DEFAULT_MAX_ITEMS, DEFAULT_RETENTION_DAYS,
    MAX_KEEP_ITEMS, MAX_RETENTION_DAYS, NONCE_LEN, TAG_LEN,
};
use base64::Engine;
use rusqlite::{params, Connection};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

static DB_CONN: Mutex<Option<Connection>> = Mutex::new(None);
static BLOB_DIR: Mutex<Option<PathBuf>> = Mutex::new(None);
static INIT_LOCK: Mutex<()> = Mutex::new(());

pub fn now_unix() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// 初始化剪切板存储：`data_dir` 为节点/客户端的数据根目录（如节点数据目录下的 `clipboard/`）。
pub fn init(data_dir: &str) -> Result<(), String> {
    let _guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = PathBuf::from(data_dir);
    let blobs = dir.join("blobs");
    std::fs::create_dir_all(&blobs).map_err(|e| format!("创建剪切板目录失败: {e}"))?;
    let db_path = dir.join("clipboard.db");
    if DB_CONN.lock().map(|g| g.is_some()).unwrap_or(false)
        && BLOB_DIR
            .lock()
            .map(|p| p.as_deref() == Some(dir.as_path()))
            .unwrap_or(false)
    {
        return Ok(());
    }
    let conn = Connection::open(&db_path).map_err(|e| format!("打开剪切板数据库失败: {e}"))?;
    conn.execute_batch(
        r#"
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        CREATE TABLE IF NOT EXISTS meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS items (
            item_id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            mime TEXT NOT NULL DEFAULT '',
            size INTEGER NOT NULL,
            sha256 TEXT NOT NULL,
            nonce TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            device_id TEXT NOT NULL DEFAULT '',
            deleted INTEGER NOT NULL DEFAULT 0,
            blob_file TEXT NOT NULL DEFAULT '',
            cursor INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS event_dedup (
            event_id TEXT PRIMARY KEY,
            item_id TEXT NOT NULL,
            received_at INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS changes (
            cursor INTEGER PRIMARY KEY AUTOINCREMENT,
            item_id TEXT NOT NULL,
            ts INTEGER NOT NULL
        );
        "#,
    )
    .map_err(|e| format!("初始化剪切板数据库失败: {e}"))?;
    *DB_CONN.lock().unwrap_or_else(|e| e.into_inner()) = Some(conn);
    *BLOB_DIR.lock().unwrap_or_else(|e| e.into_inner()) = Some(dir);
    Ok(())
}

pub fn is_ready() -> bool {
    DB_CONN.lock().unwrap_or_else(|e| e.into_inner()).is_some()
}

pub fn close() {
    *DB_CONN.lock().unwrap_or_else(|e| e.into_inner()) = None;
    *BLOB_DIR.lock().unwrap_or_else(|e| e.into_inner()) = None;
}

fn with_db<T>(f: impl FnOnce(&Connection, &Path) -> Result<T, String>) -> Result<T, String> {
    let guard = DB_CONN.lock().unwrap_or_else(|e| e.into_inner());
    let conn = guard
        .as_ref()
        .ok_or_else(|| "剪切板模块未初始化".to_string())?;
    let dir = BLOB_DIR
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone()
        .ok_or_else(|| "剪切板模块未初始化".to_string())?;
    f(conn, &dir)
}

/// 条目 ID 白名单：只允许简单标识符，杜绝路径穿越。
pub fn validate_item_id(item_id: &str) -> Result<(), String> {
    let trimmed = item_id.trim();
    if trimmed.is_empty()
        || trimmed.len() > 64
        || trimmed == "."
        || trimmed == ".."
        || trimmed.contains("..")
        || !trimmed
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_'))
    {
        return Err("剪切板条目 ID 不合法".to_string());
    }
    Ok(())
}

fn validate_sha256(raw: &str) -> Result<String, String> {
    let normalized = raw.trim().to_ascii_lowercase();
    if normalized.len() != 64 || !normalized.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err("剪切板条目缺少有效 SHA-256".to_string());
    }
    Ok(normalized)
}

fn blob_path(dir: &Path, item_id: &str) -> PathBuf {
    dir.join("blobs").join(format!("{item_id}.bin"))
}

fn current_cursor(conn: &Connection) -> Result<i64, String> {
    let raw: Option<String> = conn
        .query_row("SELECT value FROM meta WHERE key = 'current_cursor'", [], |row| {
            row.get(0)
        })
        .ok();
    Ok(raw.and_then(|s| s.parse::<i64>().ok()).unwrap_or(0))
}

fn set_current_cursor(conn: &Connection, cursor: i64) -> Result<(), String> {
    conn.execute(
        "INSERT INTO meta (key, value) VALUES ('current_cursor', ?1)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        params![cursor.to_string()],
    )
    .map_err(|e| format!("更新剪切板游标失败: {e}"))?;
    Ok(())
}

fn record_change(conn: &Connection, item_id: &str, ts: i64) -> Result<i64, String> {
    conn.execute(
        "INSERT INTO changes (item_id, ts) VALUES (?1, ?2)",
        params![item_id, ts],
    )
    .map_err(|e| format!("写入剪切板变更失败: {e}"))?;
    let cursor = conn.last_insert_rowid();
    set_current_cursor(conn, cursor)?;
    Ok(cursor)
}

/// 校验条目输入并解码密文。
fn validate_item(item: &ItemInput) -> Result<(CopyKind, String, [u8; NONCE_LEN], Vec<u8>), String> {
    validate_item_id(&item.item_id)?;
    let kind = CopyKind::parse(&item.kind)?;
    if item.mime.len() > 128 {
        return Err("剪切板条目 MIME 过长".to_string());
    }
    if item.device_id.len() > 128 {
        return Err("剪切板来源设备标识过长".to_string());
    }
    let sha256 = validate_sha256(&item.sha256)?;
    let size = usize::try_from(item.size).map_err(|_| "剪切板条目大小非法".to_string())?;
    if size == 0 || size > kind.max_bytes() {
        return Err(format!(
            "剪切板条目超过上限（{} 最大 {} 字节）",
            kind.as_str(),
            kind.max_bytes()
        ));
    }
    let nonce_bytes = base64::engine::general_purpose::STANDARD
        .decode(item.nonce.trim())
        .map_err(|_| "剪切板条目 nonce 不是有效 Base64".to_string())?;
    if nonce_bytes.len() != NONCE_LEN {
        return Err("剪切板条目 nonce 长度必须为 12 字节".to_string());
    }
    let mut nonce = [0u8; NONCE_LEN];
    nonce.copy_from_slice(&nonce_bytes);
    let encoded = item
        .ciphertext_base64
        .as_deref()
        .ok_or_else(|| "缺少密文内容，请通过上传通道提交".to_string())?;
    let ciphertext = base64::engine::general_purpose::STANDARD
        .decode(encoded.trim())
        .map_err(|_| "剪切板密文不是有效 Base64".to_string())?;
    if ciphertext.len() != size + TAG_LEN {
        return Err("剪切板密文长度与明文大小不匹配".to_string());
    }
    Ok((kind, sha256, nonce, ciphertext))
}

fn read_config(conn: &Connection) -> ClipboardConfig {
    let max_items = conn
        .query_row("SELECT value FROM meta WHERE key = 'max_items'", [], |row| {
            row.get::<_, String>(0)
        })
        .ok()
        .and_then(|v| v.parse::<i64>().ok())
        .unwrap_or(DEFAULT_MAX_ITEMS);
    let retention_days = conn
        .query_row(
            "SELECT value FROM meta WHERE key = 'retention_days'",
            [],
            |row| row.get::<_, String>(0),
        )
        .ok()
        .and_then(|v| v.parse::<i64>().ok())
        .unwrap_or(DEFAULT_RETENTION_DAYS);
    ClipboardConfig {
        max_items,
        retention_days,
    }
}

pub fn get_config() -> Result<ClipboardConfig, String> {
    with_db(|conn, _| Ok(read_config(conn)))
}

pub fn set_config(max_items: Option<i64>, retention_days: Option<i64>) -> Result<ClipboardConfig, String> {
    with_db(|conn, _| {
        let mut cfg = read_config(conn);
        if let Some(v) = max_items {
            if !(1..=MAX_KEEP_ITEMS).contains(&v) {
                return Err(format!("剪切板保留条数必须在 1–{MAX_KEEP_ITEMS} 之间"));
            }
            cfg.max_items = v;
        }
        if let Some(v) = retention_days {
            if !(1..=MAX_RETENTION_DAYS).contains(&v) {
                return Err(format!("剪切板保留天数必须在 1–{MAX_RETENTION_DAYS} 之间"));
            }
            cfg.retention_days = v;
        }
        for (key, value) in [
            ("max_items", cfg.max_items.to_string()),
            ("retention_days", cfg.retention_days.to_string()),
        ] {
            conn.execute(
                "INSERT INTO meta (key, value) VALUES (?1, ?2)
                 ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                params![key, value],
            )
            .map_err(|e| format!("保存剪切板配置失败: {e}"))?;
        }
        Ok(cfg)
    })
}

/// 写入一条剪切板条目；按 `event_id` 与 `item_id` 双去重。
pub fn push(event_id: &str, item: &ItemInput) -> Result<(bool, bool, i64), String> {
    let event_id = event_id.trim();
    if event_id.is_empty() || event_id.len() > 128 {
        return Err("缺少有效剪切板事件 ID".to_string());
    }
    let (kind, sha256, _nonce, ciphertext) = validate_item(item)?;
    let nonce_b64 = item.nonce.trim().to_string();
    let created_at = if item.created_at > 0 {
        item.created_at
    } else {
        now_unix()
    };
    with_db(|conn, dir| {
        let now = now_unix();
        let existing_event = conn
            .query_row(
                "SELECT 1 FROM event_dedup WHERE event_id = ?1",
                params![event_id],
                |_| Ok(()),
            )
            .is_ok();
        if existing_event {
            return Ok((false, true, current_cursor(conn)?));
        }
        let existing_item = conn
            .query_row(
                "SELECT 1 FROM items WHERE item_id = ?1",
                params![item.item_id],
                |_| Ok(()),
            )
            .is_ok();
        if existing_item {
            // 同一条目重复上传不重复落盘；补记事件去重，保持幂等。
            conn.execute(
                "INSERT OR IGNORE INTO event_dedup (event_id, item_id, received_at) VALUES (?1, ?2, ?3)",
                params![event_id, item.item_id, now],
            )
            .map_err(|e| format!("写入剪切板事件去重失败: {e}"))?;
            return Ok((false, true, current_cursor(conn)?));
        }
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| format!("开启剪切板事务失败: {e}"))?;
        // 密文先落临时文件再原子改名，避免半截文件被下载。
        let target = blob_path(dir, &item.item_id);
        let tmp = dir
            .join("blobs")
            .join(format!(".{}.tmp-{}", item.item_id, now));
        std::fs::write(&tmp, &ciphertext).map_err(|e| format!("写入剪切板密文失败: {e}"))?;
        std::fs::rename(&tmp, &target).map_err(|e| {
            let _ = std::fs::remove_file(&tmp);
            format!("提交剪切板密文失败: {e}")
        })?;
        let cursor = record_change(conn, &item.item_id, now)?;
        conn.execute(
            "INSERT INTO event_dedup (event_id, item_id, received_at) VALUES (?1, ?2, ?3)",
            params![event_id, item.item_id, now],
        )
        .map_err(|e| format!("写入剪切板事件去重失败: {e}"))?;
        conn.execute(
            "INSERT INTO items
                (item_id, kind, mime, size, sha256, nonce, created_at, device_id, deleted, blob_file, cursor, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, 0, ?9, ?10, ?11)",
            params![
                item.item_id,
                kind.as_str(),
                item.mime.trim(),
                item.size as i64,
                sha256,
                nonce_b64,
                created_at,
                item.device_id.trim(),
                format!("{}.bin", item.item_id),
                cursor,
                now
            ],
        )
        .map_err(|e| format!("写入剪切板条目失败: {e}"))?;
        tx.commit().map_err(|e| format!("提交剪切板事务失败: {e}"))?;
        // 事务提交后再按保留策略清理，清理产生的新墓碑游标也在返回值之后。
        let _ = prune_locked(conn, dir, now);
        let cursor = current_cursor(conn)?;
        Ok((true, false, cursor))
    })
}

fn mark_deleted(conn: &Connection, dir: &Path, item_id: &str, now: i64) -> Result<bool, String> {
    let cursor = record_change(conn, item_id, now)?;
    let changed = conn
        .execute(
            "UPDATE items SET deleted = 1, cursor = ?2, updated_at = ?3, blob_file = ''
             WHERE item_id = ?1 AND deleted = 0",
            params![item_id, cursor, now],
        )
        .map_err(|e| format!("标记剪切板条目删除失败: {e}"))?;
    if changed > 0 {
        let _ = std::fs::remove_file(blob_path(dir, item_id));
        Ok(true)
    } else {
        // 重复删除不推进无意义游标：回退本次变更记录。
        conn.execute("DELETE FROM changes WHERE cursor = ?1", params![cursor])
            .map_err(|e| format!("清理重复删除游标失败: {e}"))?;
        let prev: i64 = conn
            .query_row("SELECT COALESCE(MAX(cursor), 0) FROM changes", [], |row| {
                row.get(0)
            })
            .map_err(|e| format!("读取剪切板游标失败: {e}"))?;
        set_current_cursor(conn, prev)?;
        Ok(false)
    }
}

pub fn delete_item(item_id: &str) -> Result<(bool, i64), String> {
    validate_item_id(item_id)?;
    with_db(|conn, dir| {
        let now = now_unix();
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| format!("开启剪切板删除事务失败: {e}"))?;
        let deleted = mark_deleted(conn, dir, item_id, now)?;
        tx.commit().map_err(|e| format!("提交剪切板删除事务失败: {e}"))?;
        Ok((deleted, current_cursor(conn)?))
    })
}

pub fn clear() -> Result<(i64, i64), String> {
    with_db(|conn, dir| {
        let now = now_unix();
        let ids: Vec<String> = {
            let mut stmt = conn
                .prepare("SELECT item_id FROM items WHERE deleted = 0")
                .map_err(|e| format!("读取剪切板历史失败: {e}"))?;
            let rows = stmt
                .query_map([], |row| row.get::<_, String>(0))
                .map_err(|e| format!("读取剪切板历史失败: {e}"))?;
            rows.collect::<Result<Vec<_>, _>>()
                .map_err(|e| format!("读取剪切板历史失败: {e}"))?
        };
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| format!("开启剪切板清空事务失败: {e}"))?;
        let mut cleared = 0i64;
        for id in ids {
            if mark_deleted(conn, dir, &id, now)? {
                cleared += 1;
            }
        }
        tx.commit().map_err(|e| format!("提交剪切板清空事务失败: {e}"))?;
        Ok((cleared, current_cursor(conn)?))
    })
}

/// 保留策略清理：超龄或超出条数上限的条目写墓碑并删除密文。
fn prune_locked(conn: &Connection, dir: &Path, now: i64) -> Result<i64, String> {
    let cfg = read_config(conn);
    let cutoff = now - cfg.retention_days * 86_400;
    let expired: Vec<String> = {
        let mut stmt = conn
            .prepare("SELECT item_id FROM items WHERE deleted = 0 AND created_at < ?1")
            .map_err(|e| format!("查询过期剪切板条目失败: {e}"))?;
        let rows = stmt
            .query_map(params![cutoff], |row| row.get::<_, String>(0))
            .map_err(|e| format!("查询过期剪切板条目失败: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("查询过期剪切板条目失败: {e}"))?
    };
    let mut count = 0i64;
    for id in expired {
        if mark_deleted(conn, dir, &id, now)? {
            count += 1;
        }
    }
    let overflow: Vec<String> = {
        let mut stmt = conn
            .prepare(
                "SELECT item_id FROM items WHERE deleted = 0
                 ORDER BY created_at DESC, cursor DESC
                 LIMIT -1 OFFSET ?1",
            )
            .map_err(|e| format!("查询超量剪切板条目失败: {e}"))?;
        let rows = stmt
            .query_map(params![cfg.max_items], |row| row.get::<_, String>(0))
            .map_err(|e| format!("查询超量剪切板条目失败: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("查询超量剪切板条目失败: {e}"))?
    };
    for id in overflow {
        if mark_deleted(conn, dir, &id, now)? {
            count += 1;
        }
    }
    Ok(count)
}

/// 按游标增量列出条目（含删除墓碑）；`limit` 缺省 100。
pub fn list(since_cursor: i64, limit: Option<i64>) -> Result<(i64, Vec<ItemMeta>, bool), String> {
    let limit = limit.unwrap_or(100).clamp(1, 500);
    with_db(|conn, _| {
        let max = current_cursor(conn)?;
        let mut stmt = conn
            .prepare(
                "SELECT item_id, kind, mime, size, sha256, nonce, created_at, device_id,
                        CASE WHEN deleted = 1 THEN 1 ELSE 0 END, cursor
                 FROM items WHERE cursor > ?1
                 ORDER BY cursor ASC
                 LIMIT ?2",
            )
            .map_err(|e| format!("查询剪切板列表失败: {e}"))?;
        let rows = stmt
            .query_map(params![since_cursor, limit + 1], |row| {
                Ok((
                    row.get::<_, i64>(9)?,
                    ItemMeta {
                        item_id: row.get(0)?,
                        kind: row.get(1)?,
                        mime: row.get(2)?,
                        size: row.get(3)?,
                        sha256: row.get(4)?,
                        nonce: row.get(5)?,
                        created_at: row.get(6)?,
                        device_id: row.get(7)?,
                        deleted: row.get::<_, i64>(8)? != 0,
                    },
                ))
            })
            .map_err(|e| format!("查询剪切板列表失败: {e}"))?;
        let mut collected = Vec::new();
        for row in rows {
            collected.push(row.map_err(|e| format!("读取剪切板列表失败: {e}"))?);
        }
        let has_more = collected.len() as i64 > limit;
        if has_more {
            collected.truncate(limit as usize);
        }
        let cursor = collected
            .last()
            .map(|(c, _)| *c)
            .unwrap_or_else(|| max.max(since_cursor));
        Ok((cursor, collected.into_iter().map(|(_, meta)| meta).collect(), has_more))
    })
}

/// 读取密文 blob 及其元数据；已删除/不存在/超限一律拒绝。
pub fn read_blob(item_id: &str) -> Result<(Vec<u8>, ItemMeta), String> {
    validate_item_id(item_id)?;
    with_db(|conn, dir| {
        let meta = conn
            .query_row(
                "SELECT item_id, kind, mime, size, sha256, nonce, created_at, device_id,
                        CASE WHEN deleted = 1 THEN 1 ELSE 0 END
                 FROM items WHERE item_id = ?1",
                params![item_id],
                |row| {
                    Ok(ItemMeta {
                        item_id: row.get(0)?,
                        kind: row.get(1)?,
                        mime: row.get(2)?,
                        size: row.get(3)?,
                        sha256: row.get(4)?,
                        nonce: row.get(5)?,
                        created_at: row.get(6)?,
                        device_id: row.get(7)?,
                        deleted: row.get::<_, i64>(8)? != 0,
                    })
                },
            )
            .map_err(|_| "剪切板条目不存在".to_string())?;
        if meta.deleted {
            return Err("剪切板条目已删除".to_string());
        }
        let kind = CopyKind::parse(&meta.kind)?;
        let expected_len = (meta.size as usize)
            .checked_add(TAG_LEN)
            .ok_or_else(|| "剪切板条目大小非法".to_string())?;
        if expected_len > kind.max_bytes() + TAG_LEN {
            return Err("剪切板条目超过大小上限".to_string());
        }
        let root = dir
            .join("blobs")
            .canonicalize()
            .map_err(|e| format!("剪切板密文目录不可用: {e}"))?;
        let path = blob_path(dir, &meta.item_id);
        let real = path
            .canonicalize()
            .map_err(|_| "剪切板密文文件缺失".to_string())?;
        if !real.starts_with(&root) {
            return Err("剪切板密文路径越界".to_string());
        }
        let bytes = std::fs::read(&real).map_err(|e| format!("读取剪切板密文失败: {e}"))?;
        if bytes.len() != expected_len {
            return Err("剪切板密文长度异常".to_string());
        }
        Ok((bytes, meta))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 条目id与大小校验拒绝非法输入() {
        assert!(validate_item_id("item-0001").is_ok());
        assert!(validate_item_id("../etc/passwd").is_err());
        assert!(validate_item_id("a/b").is_err());
        assert!(validate_item_id("").is_err());
        assert!(validate_item_id(&"a".repeat(65)).is_err());
        assert!(CopyKind::parse("video").is_err());
        assert_eq!(CopyKind::parse("TEXT").unwrap(), CopyKind::Text);
    }
}
