//! 个人词频模型与选词事件的 SQLite 持久化（节点为权威源，客户端按 node_id 隔离复用）。
//!
//! 时间衰减与上下文关联都在本模块内维护，排序公式见 `ranking`，本模块只负责读写与变更游标。

use crate::ranking::{final_score, RankingConfig};
use crate::types::{Candidate, SelectionEvent, UserTerm};
use rusqlite::{params, Connection};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

const MAX_PREEDIT_LEN: usize = 64;
const MAX_WORD_LEN: usize = 64;
const MAX_EVENT_ID_LEN: usize = 128;
const MAX_BATCH_EVENTS: usize = 500;
const DEFAULT_SYNC_LIMIT: i64 = 200;
const MAX_SYNC_LIMIT: i64 = 1000;
const MAX_PREDICT_LIMIT: i64 = 50;

static DB_CONN: Mutex<Option<Connection>> = Mutex::new(None);
static DB_PATH: Mutex<String> = Mutex::new(String::new());
static INIT_LOCK: Mutex<()> = Mutex::new(());

pub fn now_unix() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// 初始化个人词频库；重复以同一路径调用是幂等的。
pub fn init_db(db_path: &str) -> Result<(), String> {
    let _guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let path = PathBuf::from(db_path);
    if DB_CONN.lock().map(|g| g.is_some()).unwrap_or(false)
        && DB_PATH
            .lock()
            .map(|p| PathBuf::from(p.as_str()) == path)
            .unwrap_or(false)
    {
        return Ok(());
    }
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("创建输入法数据目录失败: {e}"))?;
        }
    }
    let conn = Connection::open(&path).map_err(|e| format!("打开输入法数据库失败: {e}"))?;
    conn.execute_batch(
        r#"
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        CREATE TABLE IF NOT EXISTS meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS user_terms (
            key_pinyin TEXT NOT NULL,
            text TEXT NOT NULL,
            freq INTEGER NOT NULL DEFAULT 0,
            last_used_at INTEGER NOT NULL DEFAULT 0,
            context_prev TEXT,
            context_freq INTEGER NOT NULL DEFAULT 0,
            deleted INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (key_pinyin, text)
        );
        CREATE TABLE IF NOT EXISTS event_dedup (
            event_id TEXT PRIMARY KEY,
            received_at INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS batch_dedup (
            batch_id TEXT PRIMARY KEY,
            received_at INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS changes (
            cursor INTEGER PRIMARY KEY AUTOINCREMENT,
            key_pinyin TEXT NOT NULL,
            text TEXT NOT NULL,
            freq INTEGER NOT NULL,
            last_used_at INTEGER NOT NULL,
            context_prev TEXT,
            deleted INTEGER NOT NULL,
            ts INTEGER NOT NULL
        );
        "#,
    )
    .map_err(|e| format!("初始化输入法数据库表失败: {e}"))?;
    *DB_CONN.lock().unwrap_or_else(|e| e.into_inner()) = Some(conn);
    *DB_PATH.lock().unwrap_or_else(|e| e.into_inner()) = db_path.to_string();
    Ok(())
}

pub fn is_ready() -> bool {
    DB_CONN.lock().unwrap_or_else(|e| e.into_inner()).is_some()
}

pub fn close_db() {
    *DB_CONN.lock().unwrap_or_else(|e| e.into_inner()) = None;
    *DB_PATH.lock().unwrap_or_else(|e| e.into_inner()) = String::new();
}

/// 供节点词库目录解析使用：数据库文件所在目录。
pub fn data_dir() -> Option<PathBuf> {
    let guard = DB_PATH.lock().unwrap_or_else(|e| e.into_inner());
    if guard.is_empty() {
        return None;
    }
    Path::new(guard.as_str()).parent().map(|p| p.to_path_buf())
}

fn with_db<T>(f: impl FnOnce(&Connection) -> Result<T, String>) -> Result<T, String> {
    let guard = DB_CONN.lock().unwrap_or_else(|e| e.into_inner());
    let conn = guard
        .as_ref()
        .ok_or_else(|| "输入法模块未初始化".to_string())?;
    f(conn)
}

/// 仅允许中文（CJK 统一表意文字）选词进入个人模型：英文/数字/密码字符绝不入库。
pub fn is_chinese_word(text: &str) -> bool {
    text.chars()
        .any(|ch| ('\u{4E00}'..='\u{9FFF}').contains(&ch))
}

fn validate_event(event: &SelectionEvent) -> Result<(), String> {
    if event.event_id.trim().is_empty() || event.event_id.len() > MAX_EVENT_ID_LEN {
        return Err("选词事件缺少有效 event_id".to_string());
    }
    if event.preedit.trim().is_empty() || event.preedit.len() > MAX_PREEDIT_LEN {
        return Err("选词事件拼音为空或过长".to_string());
    }
    if event.selected_text.trim().is_empty() || event.selected_text.chars().count() > MAX_WORD_LEN {
        return Err("选词事件候选为空或过长".to_string());
    }
    if !is_chinese_word(&event.selected_text) {
        return Err("仅上报中文选词事件，英文/数字/符号不入库".to_string());
    }
    if let Some(ctx) = event.context_prev_text.as_deref() {
        if ctx.chars().count() > MAX_WORD_LEN {
            return Err("上下文词过长".to_string());
        }
    }
    Ok(())
}

fn insert_change(
    conn: &Connection,
    key_pinyin: &str,
    text: &str,
    freq: i64,
    last_used_at: i64,
    context_prev: Option<&str>,
    deleted: bool,
    ts: i64,
) -> Result<(), String> {
    conn.execute(
        "INSERT INTO changes (key_pinyin, text, freq, last_used_at, context_prev, deleted, ts)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
        params![key_pinyin, text, freq, last_used_at, context_prev, deleted as i64, ts],
    )
    .map_err(|e| format!("写入输入法同步变更失败: {e}"))?;
    Ok(())
}

fn upsert_term_in_tx(conn: &Connection, event: &SelectionEvent) -> Result<(), String> {
    let preedit = event.preedit.trim();
    let text = event.selected_text.trim();
    let context_prev = event
        .context_prev_text
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let now = now_unix();
    // 事件时间用客户端时间参与衰减，但容忍偏差过大的时间戳：夹在 [now - 365天, now + 1天]。
    let ts = event.ts.clamp(now - 365 * 86_400, now + 86_400);
    let context_matches: i64 = match context_prev {
        Some(ctx) => conn
            .query_row(
                "SELECT CASE WHEN context_prev = ?3 THEN 1 ELSE 0 END
                 FROM user_terms WHERE key_pinyin = ?1 AND text = ?2",
                params![preedit, text, ctx],
                |row| row.get::<_, i64>(0),
            )
            .unwrap_or(0),
        None => 0,
    };
    conn.execute(
        "INSERT INTO user_terms
            (key_pinyin, text, freq, last_used_at, context_prev, context_freq, deleted, updated_at)
         VALUES (?1, ?2, 1, ?3, ?4, ?5, 0, ?6)
         ON CONFLICT(key_pinyin, text) DO UPDATE SET
            freq = CASE WHEN deleted = 1 THEN 1 ELSE freq + 1 END,
            last_used_at = MAX(last_used_at, excluded.last_used_at),
            context_prev = CASE
                WHEN excluded.context_prev IS NOT NULL AND excluded.context_prev <> '' THEN excluded.context_prev
                ELSE context_prev
            END,
            context_freq = CASE
                WHEN excluded.context_prev IS NOT NULL AND excluded.context_prev <> '' THEN
                    CASE WHEN ?7 = 1 THEN context_freq + 1 ELSE 1 END
                ELSE context_freq
            END,
            deleted = 0,
            updated_at = excluded.updated_at",
        params![
            preedit,
            text,
            ts,
            context_prev,
            if context_prev.is_some() { 1 } else { 0 },
            now,
            context_matches
        ],
    )
    .map_err(|e| format!("更新个人词频失败: {e}"))?;
    let (freq, last_used_at): (i64, i64) = conn
        .query_row(
            "SELECT freq, last_used_at FROM user_terms WHERE key_pinyin = ?1 AND text = ?2",
            params![preedit, text],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .map_err(|e| format!("读取个人词频失败: {e}"))?;
    insert_change(
        conn,
        preedit,
        text,
        freq,
        last_used_at,
        context_prev,
        false,
        now,
    )
}

/// 单条上报返回值。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReportOutcome {
    pub accepted: bool,
    pub duplicate: bool,
}

/// 在已持有连接（单锁）的前提下记录一次中文选词，避免批量路径重入全局锁死锁。
fn record_selection_with_conn(
    conn: &Connection,
    event: &SelectionEvent,
) -> Result<ReportOutcome, String> {
    validate_event(event)?;
    let now = now_unix();
    let inserted = conn
        .execute(
            "INSERT OR IGNORE INTO event_dedup (event_id, received_at) VALUES (?1, ?2)",
            params![event.event_id.trim(), now],
        )
        .map_err(|e| format!("写入事件去重表失败: {e}"))?;
    if inserted == 0 {
        return Ok(ReportOutcome {
            accepted: false,
            duplicate: true,
        });
    }
    let tx = conn
        .unchecked_transaction()
        .map_err(|e| format!("开启选词事务失败: {e}"))?;
    upsert_term_in_tx(conn, event)?;
    tx.commit().map_err(|e| format!("提交选词事务失败: {e}"))?;
    Ok(ReportOutcome {
        accepted: true,
        duplicate: false,
    })
}

/// 记录一次中文选词：按 `event_id` 去重（SQLite 唯一约束，不依赖内存幂等缓存）。
pub fn record_selection(event: &SelectionEvent) -> Result<ReportOutcome, String> {
    validate_event(event)?;
    with_db(|conn| record_selection_with_conn(conn, event))
}

/// 批量上报结果：`batch_id` 幂等，重复批次直接整批判重。
pub fn report_batch(
    batch_id: &str,
    events: &[SelectionEvent],
) -> Result<(i64, i64), String> {
    if events.len() > MAX_BATCH_EVENTS {
        return Err(format!("单次批量上报事件过多（上限 {MAX_BATCH_EVENTS}）"));
    }
    let batch_id = batch_id.trim();
    with_db(|conn| {
        if !batch_id.is_empty() {
            let now = now_unix();
            let inserted = conn
                .execute(
                    "INSERT OR IGNORE INTO batch_dedup (batch_id, received_at) VALUES (?1, ?2)",
                    params![batch_id, now],
                )
                .map_err(|e| format!("写入批次去重表失败: {e}"))?;
            if inserted == 0 {
                return Ok((0, events.len() as i64));
            }
        }
        let mut accepted = 0i64;
        let mut duplicates = 0i64;
        for event in events {
            // 单条非法只拒绝该条（如非中文选词），不影响同批其它事件；
            // 幂等语义由 event_id 保证，调用方按 accepted/duplicates 对账。
            match record_selection_with_conn(conn, event) {
                Ok(outcome) => {
                    if outcome.accepted {
                        accepted += 1;
                    } else {
                        duplicates += 1;
                    }
                }
                Err(err) => {
                    slime_logger::sw_warn!("[ime] 批量上报忽略无效事件: {}", err);
                    duplicates += 1;
                }
            }
        }
        Ok((accepted, duplicates))
    })
}

/// 节点在线联想：仅返回个人词频/上下文模型命中的候选与分数（不做拼音解码）。
pub fn query_predict(
    preedit: &str,
    context_prev: Option<&str>,
    limit: usize,
    config: &RankingConfig,
    now: i64,
) -> Result<Vec<Candidate>, String> {
    let preedit = preedit.trim();
    let context_prev = context_prev.map(str::trim).filter(|s| !s.is_empty());
    if preedit.is_empty() && context_prev.is_none() {
        return Ok(Vec::new());
    }
    let limit = (limit as i64).clamp(1, MAX_PREDICT_LIMIT);
    with_db(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT key_pinyin, text, freq, last_used_at, context_prev, context_freq
                 FROM user_terms
                 WHERE deleted = 0
                   AND (key_pinyin = ?1 OR (?2 IS NOT NULL AND context_prev = ?2))
                 ORDER BY freq DESC, last_used_at DESC
                 LIMIT ?3",
            )
            .map_err(|e| format!("查询个人词频失败: {e}"))?;
        let rows = stmt
            .query_map(params![preedit, context_prev, limit], |row| {
                Ok((
                    row.get::<_, String>(0)?,
                    row.get::<_, String>(1)?,
                    row.get::<_, i64>(2)?,
                    row.get::<_, i64>(3)?,
                    row.get::<_, Option<String>>(4)?,
                ))
            })
            .map_err(|e| format!("查询个人词频失败: {e}"))?;
        let mut candidates = Vec::new();
        for row in rows {
            let (_key_pinyin, text, freq, last_used_at, stored_ctx) =
                row.map_err(|e| format!("读取个人词频行失败: {e}"))?;
            let context_match = match context_prev {
                Some(ctx) => stored_ctx.as_deref() == Some(ctx),
                None => false,
            };
            let score = final_score(0.0, freq, last_used_at, context_match, now, config);
            candidates.push(Candidate {
                text,
                comment: String::new(),
                source: "user_history".to_string(),
                base_score: 0.0,
                user_freq: freq,
                last_used_at,
                final_score: score,
                badge_count: freq,
            });
        }
        candidates.sort_by(|a, b| {
            b.final_score
                .partial_cmp(&a.final_score)
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        candidates.truncate(limit as usize);
        Ok(candidates)
    })
}

/// 增量同步个人模型：返回 `(cursor, entries, has_more)`。
pub fn sync_since(
    since_cursor: i64,
    limit: Option<i64>,
) -> Result<(i64, Vec<UserTerm>, bool), String> {
    let limit = limit.unwrap_or(DEFAULT_SYNC_LIMIT).clamp(1, MAX_SYNC_LIMIT);
    with_db(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT cursor, key_pinyin, text, freq, last_used_at, context_prev,
                        CASE WHEN deleted = 1 THEN 1 ELSE 0 END
                 FROM changes
                 WHERE cursor > ?1
                 ORDER BY cursor ASC
                 LIMIT ?2",
            )
            .map_err(|e| format!("查询个人模型变更失败: {e}"))?;
        let rows = stmt
            .query_map(params![since_cursor, limit + 1], |row| {
                Ok((
                    row.get::<_, i64>(0)?,
                    UserTerm {
                        key_pinyin: row.get(1)?,
                        text: row.get(2)?,
                        freq: row.get(3)?,
                        last_used_at: row.get(4)?,
                        deleted: row.get::<_, i64>(6)? != 0,
                        context_prev: row.get(5)?,
                        context_freq: None,
                    },
                ))
            })
            .map_err(|e| format!("查询个人模型变更失败: {e}"))?;
        let mut collected = Vec::new();
        for row in rows {
            collected.push(row.map_err(|e| format!("读取个人模型变更失败: {e}"))?);
        }
        let has_more = collected.len() as i64 > limit;
        if has_more {
            collected.truncate(limit as usize);
        }
        let cursor = collected
            .last()
            .map(|(cursor, _)| *cursor)
            .unwrap_or(since_cursor);
        Ok((cursor, collected.into_iter().map(|(_, term)| term).collect(), has_more))
    })
}

/// 设置页：列出未删除的个人词条。
pub fn list_terms(limit: Option<i64>, offset: Option<i64>) -> Result<Vec<UserTerm>, String> {
    let limit = limit.unwrap_or(100).clamp(1, 500);
    let offset = offset.unwrap_or(0).max(0);
    with_db(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT key_pinyin, text, freq, last_used_at, context_prev, context_freq
                 FROM user_terms
                 WHERE deleted = 0
                 ORDER BY freq DESC, last_used_at DESC
                 LIMIT ?1 OFFSET ?2",
            )
            .map_err(|e| format!("查询个人词条失败: {e}"))?;
        let rows = stmt
            .query_map(params![limit, offset], |row| {
                Ok(UserTerm {
                    key_pinyin: row.get(0)?,
                    text: row.get(1)?,
                    freq: row.get(2)?,
                    last_used_at: row.get(3)?,
                    deleted: false,
                    context_prev: row.get(4)?,
                    context_freq: Some(row.get(5)?),
                })
            })
            .map_err(|e| format!("查询个人词条失败: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("读取个人词条失败: {e}"))
    })
}

/// 删除个人词条：写墓碑并推进同步游标，让其它端同步移除。
pub fn delete_term(key_pinyin: &str, text: &str) -> Result<bool, String> {
    let key_pinyin = key_pinyin.trim();
    let text = text.trim();
    if key_pinyin.is_empty() || text.is_empty() {
        return Err("删除词条需要 key_pinyin 与 text".to_string());
    }
    with_db(|conn| {
        let now = now_unix();
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| format!("开启删除事务失败: {e}"))?;
        let changed = conn
            .execute(
                "UPDATE user_terms SET deleted = 1, updated_at = ?3
                 WHERE key_pinyin = ?1 AND text = ?2 AND deleted = 0",
                params![key_pinyin, text, now],
            )
            .map_err(|e| format!("删除个人词条失败: {e}"))?;
        if changed > 0 {
            insert_change(conn, key_pinyin, text, 0, now, None, true, now)?;
        }
        tx.commit().map_err(|e| format!("提交删除事务失败: {e}"))?;
        Ok(changed > 0)
    })
}

/// 清空个人模型：全部写墓碑，其它端按游标同步清理。
pub fn clear_terms() -> Result<i64, String> {
    with_db(|conn| {
        let now = now_unix();
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| format!("开启清空事务失败: {e}"))?;
        let terms: Vec<(String, String, String)> = {
            let mut stmt = conn
                .prepare("SELECT key_pinyin, text, COALESCE(context_prev, '') FROM user_terms WHERE deleted = 0")
                .map_err(|e| format!("读取待清空词条失败: {e}"))?;
            let rows = stmt
                .query_map([], |row| {
                    Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?, row.get::<_, String>(2)?))
                })
                .map_err(|e| format!("读取待清空词条失败: {e}"))?;
            rows.collect::<Result<Vec<_>, _>>()
                .map_err(|e| format!("读取待清空词条失败: {e}"))?
        };
        let count = terms.len() as i64;
        conn.execute(
            "UPDATE user_terms SET deleted = 1, updated_at = ?1 WHERE deleted = 0",
            params![now],
        )
        .map_err(|e| format!("清空个人模型失败: {e}"))?;
        for (key, text, ctx) in terms {
            let ctx_opt = if ctx.is_empty() { None } else { Some(ctx.as_str()) };
            insert_change(conn, &key, &text, 0, now, ctx_opt, true, now)?;
        }
        tx.commit().map_err(|e| format!("提交清空事务失败: {e}"))?;
        Ok(count)
    })
}

/// 置顶/调整词条权重：`freq` 缺省时取当前最大频次 + 1，保证立即排在最前。
pub fn pin_term(key_pinyin: &str, text: &str, freq: Option<i64>) -> Result<i64, String> {
    let key_pinyin = key_pinyin.trim();
    let text = text.trim();
    if key_pinyin.is_empty() || !is_chinese_word(text) {
        return Err("置顶词条需要有效拼音与中文候选".to_string());
    }
    with_db(|conn| {
        let now = now_unix();
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| format!("开启置顶事务失败: {e}"))?;
        let max_freq: i64 = conn
            .query_row("SELECT COALESCE(MAX(freq), 0) FROM user_terms", [], |row| row.get(0))
            .map_err(|e| format!("读取最大频次失败: {e}"))?;
        let target = freq.unwrap_or(max_freq + 1).clamp(1, i64::MAX / 2);
        let updated = conn
            .execute(
                "UPDATE user_terms SET freq = ?3, last_used_at = ?4, deleted = 0, updated_at = ?4
                 WHERE key_pinyin = ?1 AND text = ?2",
                params![key_pinyin, text, target, now],
            )
            .map_err(|e| format!("更新置顶词条失败: {e}"))?;
        if updated == 0 {
            conn.execute(
                "INSERT INTO user_terms (key_pinyin, text, freq, last_used_at, deleted, updated_at)
                 VALUES (?1, ?2, ?3, ?4, 0, ?4)",
                params![key_pinyin, text, target, now],
            )
            .map_err(|e| format!("插入置顶词条失败: {e}"))?;
        }
        insert_change(conn, key_pinyin, text, target, now, None, false, now)?;
        tx.commit().map_err(|e| format!("提交置顶事务失败: {e}"))?;
        Ok(target)
    })
}

/// 读取节点下发的排序配置（缺失时用默认值）。
pub fn ranking_config() -> Result<RankingConfig, String> {
    let defaults = RankingConfig::default();
    with_db(|conn| {
        let raw: Option<String> = conn
            .query_row(
                "SELECT value FROM meta WHERE key = 'ranking_config'",
                [],
                |row| row.get(0),
            )
            .ok();
        let Some(raw) = raw else {
            return Ok(defaults.clone());
        };
        match serde_json::from_str::<RankingConfig>(&raw) {
            Ok(cfg) if cfg.alpha.is_finite() && cfg.beta.is_finite() && cfg.gamma.is_finite() => Ok(cfg),
            _ => Ok(defaults),
        }
    })
}

/// 写入排序配置（节点管理使用；半衰期必须为正）。
pub fn set_ranking_config(config: &RankingConfig) -> Result<(), String> {
    if !config.alpha.is_finite()
        || !config.beta.is_finite()
        || !config.gamma.is_finite()
        || !config.half_life_days.is_finite()
        || config.half_life_days <= 0.0
    {
        return Err("排序配置参数非法".to_string());
    }
    let raw = serde_json::to_string(config).map_err(|e| format!("序列化排序配置失败: {e}"))?;
    with_db(|conn| {
        conn.execute(
            "INSERT INTO meta (key, value) VALUES ('ranking_config', ?1)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            params![raw],
        )
        .map_err(|e| format!("写入排序配置失败: {e}"))?;
        Ok(())
    })
}

/// 个人模型统计信息。
pub fn stats() -> Result<(i64, i64), String> {
    with_db(|conn| {
        let terms: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM user_terms WHERE deleted = 0",
                [],
                |row| row.get(0),
            )
            .map_err(|e| format!("统计个人词条失败: {e}"))?;
        let events: i64 = conn
            .query_row("SELECT COUNT(*) FROM event_dedup", [], |row| row.get(0))
            .map_err(|e| format!("统计选词事件失败: {e}"))?;
        Ok((terms, events))
    })
}
