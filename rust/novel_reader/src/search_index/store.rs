//! FTS5 侧车索引的 SQLite 存储与查询封装。
//!
//! 每个 generation 一个独立 `index.sqlite`：`indexed_books` 保存书籍映射，
//! `book_fts` 为 contentless 表（不重复保存正文），仅存 token 流。

use std::path::Path;

use rusqlite::{Connection, OpenFlags, OptionalExtension};

/// 索引 schema 版本；结构变更需提升并触发重建。
pub const SCHEMA_VERSION: u32 = 1;
/// 索引内容版本；排序/字段口径变化需提升并触发重建。
pub const INDEX_VERSION: u32 = 1;

/// 一条已写入 token 流的书籍记录。
pub struct IndexedBookRow<'a> {
    pub novel_id: &'a str,
    pub file_path: &'a str,
    pub mtime_ms: i64,
    pub file_size: i64,
    pub indexed_at_ms: i64,
    pub tokens: &'a str,
}

/// 新建 generation 的 SQLite 文件并初始化 schema 与 meta。
pub fn create_index_db(path: &Path) -> Result<Connection, String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("创建索引目录失败: {}", e))?;
    }
    let conn = Connection::open(path).map_err(|e| format!("打开索引数据库失败: {}", e))?;
    conn.execute_batch(
        "PRAGMA journal_mode=DELETE;
         PRAGMA synchronous=NORMAL;
         PRAGMA temp_store=MEMORY;
         CREATE TABLE meta (
           key TEXT PRIMARY KEY,
           value TEXT NOT NULL
         );
         CREATE TABLE indexed_books (
           rowid INTEGER PRIMARY KEY,
           novel_id TEXT NOT NULL UNIQUE,
           file_path TEXT NOT NULL,
           mtime_ms INTEGER NOT NULL,
           file_size INTEGER NOT NULL,
           indexed_at INTEGER NOT NULL
         );
         CREATE VIRTUAL TABLE book_fts USING fts5(
           tokens,
           content='',
           contentless_delete=1,
           tokenize=\"unicode61 remove_diacritics 0\"
         );
         INSERT INTO meta(key, value) VALUES('schema_version', '1');
         INSERT INTO meta(key, value) VALUES('index_version', '1');
         INSERT INTO meta(key, value) VALUES('tokenizer_version', 'cjk-unigram-v1');",
    )
    .map_err(|e| format!("初始化索引表失败: {}", e))?;
    Ok(conn)
}

/// 只读打开已有索引并设置查询期资源上限。
pub fn open_read_only(path: &Path) -> Result<Connection, String> {
    let conn = Connection::open_with_flags(
        path,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .map_err(|e| format!("打开只读索引失败: {}", e))?;
    conn.execute_batch(
        "PRAGMA busy_timeout=3000;
         PRAGMA cache_size=-16384;
         PRAGMA query_only=1;",
    )
    .map_err(|e| format!("设置索引查询参数失败: {}", e))?;
    Ok(conn)
}

/// 可写打开已有索引（增量同步用）。
pub fn open_writable(path: &Path) -> Result<Connection, String> {
    let conn = Connection::open(path).map_err(|e| format!("打开索引写入连接失败: {}", e))?;
    conn.execute_batch(
        "PRAGMA journal_mode=DELETE;
         PRAGMA synchronous=NORMAL;
         PRAGMA busy_timeout=3000;
         PRAGMA cache_size=-16384;",
    )
    .map_err(|e| format!("设置索引写入参数失败: {}", e))?;
    Ok(conn)
}

/// 读取 meta 表中的版本字段，用于打开时轻量校验。
pub fn read_meta_versions(conn: &Connection) -> Result<(String, String, String), String> {
    let read = |key: &str| -> Result<String, String> {
        conn.query_row(
            "SELECT value FROM meta WHERE key = ?1",
            [key],
            |row| row.get::<_, String>(0),
        )
        .map_err(|e| format!("读取索引 meta 失败({}): {}", key, e))
    };
    Ok((
        read("schema_version")?,
        read("index_version")?,
        read("tokenizer_version")?,
    ))
}

/// 写入构建期 meta 的 generation 与统计值。
pub fn write_meta_generation(
    conn: &Connection,
    generation: u64,
    indexed_count: usize,
    built_at_ms: i64,
) -> Result<(), String> {
    let pairs = [
        ("generation", generation.to_string()),
        ("indexed_count", indexed_count.to_string()),
        ("built_at", built_at_ms.to_string()),
    ];
    for (key, value) in pairs {
        conn.execute(
            "INSERT INTO meta(key, value) VALUES(?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            rusqlite::params![key, value],
        )
        .map_err(|e| format!("写入索引 meta 失败({}): {}", key, e))?;
    }
    Ok(())
}

/// 插入或更新一本书的映射与 token 流（调用方负责事务）。
pub fn upsert_book(conn: &Connection, row: &IndexedBookRow<'_>) -> Result<(), String> {
    let existing_rowid: Option<i64> = conn
        .query_row(
            "SELECT rowid FROM indexed_books WHERE novel_id = ?1",
            [row.novel_id],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| format!("查询索引映射失败: {}", e))?;

    if let Some(rowid) = existing_rowid {
        // contentless_delete=1 支持按 rowid 删除后以同一 rowid 重新插入
        conn.execute("DELETE FROM book_fts WHERE rowid = ?1", [rowid])
            .map_err(|e| format!("删除旧索引行失败: {}", e))?;
        conn.execute(
            "UPDATE indexed_books
             SET file_path = ?1, mtime_ms = ?2, file_size = ?3, indexed_at = ?4
             WHERE rowid = ?5",
            rusqlite::params![
                row.file_path,
                row.mtime_ms,
                row.file_size,
                row.indexed_at_ms,
                rowid
            ],
        )
        .map_err(|e| format!("更新索引映射失败: {}", e))?;
        conn.execute(
            "INSERT INTO book_fts(rowid, tokens) VALUES(?1, ?2)",
            rusqlite::params![rowid, row.tokens],
        )
        .map_err(|e| format!("写入索引 token 失败: {}", e))?;
        return Ok(());
    }

    conn.execute(
        "INSERT INTO indexed_books(novel_id, file_path, mtime_ms, file_size, indexed_at)
         VALUES(?1, ?2, ?3, ?4, ?5)",
        rusqlite::params![
            row.novel_id,
            row.file_path,
            row.mtime_ms,
            row.file_size,
            row.indexed_at_ms
        ],
    )
    .map_err(|e| format!("写入索引映射失败: {}", e))?;
    let rowid = conn.last_insert_rowid();
    conn.execute(
        "INSERT INTO book_fts(rowid, tokens) VALUES(?1, ?2)",
        rusqlite::params![rowid, row.tokens],
    )
    .map_err(|e| format!("写入索引 token 失败: {}", e))?;
    Ok(())
}

/// 按书籍 id 删除其索引行；不存在时视为已删除。
pub fn delete_book(conn: &Connection, novel_id: &str) -> Result<(), String> {
    let existing_rowid: Option<i64> = conn
        .query_row(
            "SELECT rowid FROM indexed_books WHERE novel_id = ?1",
            [novel_id],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| format!("查询索引映射失败: {}", e))?;
    if let Some(rowid) = existing_rowid {
        conn.execute("DELETE FROM book_fts WHERE rowid = ?1", [rowid])
            .map_err(|e| format!("删除索引 token 失败: {}", e))?;
        conn.execute("DELETE FROM indexed_books WHERE rowid = ?1", [rowid])
            .map_err(|e| format!("删除索引映射失败: {}", e))?;
    }
    Ok(())
}

/// 读取已索引书籍数量。
pub fn indexed_count(conn: &Connection) -> Result<usize, String> {
    let count: i64 = conn
        .query_row("SELECT COUNT(*) FROM indexed_books", [], |r| r.get(0))
        .map_err(|e| format!("统计索引书籍数失败: {}", e))?;
    Ok(count.max(0) as usize)
}

/// 按 bm25 排序返回全部命中的 novel_id（过滤在调用方完成）。
pub fn query_match_ids(conn: &Connection, match_phrase: &str) -> Result<Vec<String>, String> {
    let mut stmt = conn
        .prepare(
            "SELECT b.novel_id
             FROM book_fts
             JOIN indexed_books b ON b.rowid = book_fts.rowid
             WHERE book_fts MATCH ?1
             ORDER BY bm25(book_fts), b.rowid",
        )
        .map_err(|e| format!("准备索引查询失败: {}", e))?;
    let rows = stmt
        .query_map([match_phrase], |row| row.get::<_, String>(0))
        .map_err(|e| format!("执行索引查询失败: {}", e))?;
    let mut ids = Vec::new();
    for row in rows {
        ids.push(row.map_err(|e| format!("读取索引查询结果失败: {}", e))?);
    }
    Ok(ids)
}

/// 构建完成后执行 FTS5 optimize，压缩 B-tree 段并稳定磁盘体积。
pub fn optimize_index(conn: &Connection) -> Result<(), String> {
    conn.execute("INSERT INTO book_fts(book_fts) VALUES('optimize')", [])
        .map_err(|e| format!("优化索引失败: {}", e))?;
    Ok(())
}

/// 索引文件体积（单文件，不含临时文件）。
pub fn index_file_size(path: &Path) -> u64 {
    std::fs::metadata(path).map(|m| m.len()).unwrap_or(0)
}
