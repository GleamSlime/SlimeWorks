use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};

use anyhow::{anyhow, Result};
use base64::{engine::general_purpose::STANDARD, Engine as _};
use chrono::Local;
use rusqlite::{params, Connection, Row};
use serde_json::{json, Value};

use crate::storage;
use crate::templates;
use crate::tags;
use crate::types::*;

/// 单个附件上限 10MB：base64 后约 13.4MB，节点通用 body 上限 32MB 足够容纳
pub const MAX_ATTACHMENT_BYTES: usize = 10 * 1024 * 1024;

const ALLOWED_MIME: &[&str] = &[
    "image/jpeg",
    "image/png",
    "image/webp",
    "image/gif",
    "application/pdf",
    "text/plain",
];

fn now_str() -> String {
    Local::now().format("%Y-%m-%d %H:%M:%S").to_string()
}

fn map_attachment(row: &Row) -> rusqlite::Result<Attachment> {
    Ok(Attachment {
        id: row.get(0)?,
        tx_id: row.get(1)?,
        file_name: row.get(2)?,
        mime_type: row.get(3)?,
        size_bytes: row.get(4)?,
        path: row.get(5)?,
        created_at: row.get(6)?,
    })
}

const ATTACHMENT_SELECT: &str =
    "SELECT id, tx_id, file_name, mime_type, size_bytes, rel_path, created_at FROM attachments";

fn attachment_root() -> Result<PathBuf> {
    let dir = storage::db_dir().ok_or_else(|| anyhow!("账本数据库未初始化"))?;
    Ok(dir.join("attachments"))
}

/// 清洗文件名：只留最后一段并移除控制字符，防止路径穿越与非法文件名
fn sanitize_file_name(raw: &str) -> Result<String> {
    let base = raw.rsplit(['/', '\\']).next().unwrap_or("").trim();
    let cleaned: String = base
        .chars()
        .filter(|c| !c.is_control() && *c != '\0')
        .take(120)
        .collect();
    let cleaned = cleaned.trim().trim_matches('.').to_string();
    if cleaned.is_empty() {
        return Err(anyhow!("附件文件名无效"));
    }
    Ok(cleaned)
}

fn validate_mime(mime: &str) -> Result<String> {
    let normalized = mime.trim().to_ascii_lowercase();
    if !ALLOWED_MIME.contains(&normalized.as_str()) {
        return Err(anyhow!("不支持的附件类型: {}", mime));
    }
    Ok(normalized)
}

fn safe_attachment_path(rel_path: &str) -> Result<PathBuf> {
    if rel_path.is_empty() {
        return Err(anyhow!("附件文件路径为空"));
    }
    let rel = Path::new(rel_path);
    if rel.is_absolute() {
        return Err(anyhow!("附件路径不能是绝对路径"));
    }
    for part in rel.components() {
        if matches!(part, std::path::Component::ParentDir | std::path::Component::RootDir | std::path::Component::Prefix(_)) {
            return Err(anyhow!("附件路径非法"));
        }
    }
    let root = attachment_root()?;
    Ok(root.join(rel.file_name().ok_or_else(|| anyhow!("附件路径缺少文件名"))?))
}

fn tx_exists(conn: &Connection, tx_id: i64) -> Result<bool> {
    Ok(conn
        .query_row("SELECT 1 FROM transactions WHERE id = ?1", params![tx_id], |_| Ok(()))
        .is_ok())
}

fn add_attachment_conn(
    conn: &Connection,
    tx_id: i64,
    file_name: &str,
    mime_type: &str,
    data_b64: &str,
) -> Result<Attachment> {
    if tx_id <= 0 || !tx_exists(conn, tx_id)? {
        return Err(anyhow!("流水不存在: {}", tx_id));
    }
    let safe_name = sanitize_file_name(file_name)?;
    let mime = validate_mime(mime_type)?;
    let bytes = STANDARD
        .decode(data_b64.trim())
        .map_err(|_| anyhow!("附件内容不是合法的 Base64"))?;
    if bytes.is_empty() {
        return Err(anyhow!("附件内容为空"));
    }
    if bytes.len() > MAX_ATTACHMENT_BYTES {
        return Err(anyhow!("附件超过 10MB 上限"));
    }
    let stamp = now_str();
    conn.execute(
        "INSERT INTO attachments (tx_id, file_name, mime_type, size_bytes, rel_path, created_at) \
         VALUES (?1, ?2, ?3, ?4, '', ?5)",
        params![tx_id, safe_name, mime, bytes.len() as i64, stamp],
    )?;
    let id = conn.last_insert_rowid();
    let stored_name = format!("{}_{}", id, safe_name);
    let rel_path = format!("attachments/{}", stored_name);
    let dir = attachment_root()?;
    fs::create_dir_all(&dir).map_err(|e| anyhow!("创建附件目录失败: {}", e))?;
    let path = dir.join(&stored_name);
    if let Err(e) = fs::write(&path, &bytes) {
        let _ = conn.execute("DELETE FROM attachments WHERE id = ?1", params![id]);
        return Err(anyhow!("附件落盘失败: {}", e));
    }
    if let Err(e) = conn.execute(
        "UPDATE attachments SET rel_path = ?1 WHERE id = ?2",
        params![rel_path, id],
    ) {
        let _ = fs::remove_file(&path);
        let _ = conn.execute("DELETE FROM attachments WHERE id = ?1", params![id]);
        return Err(e.into());
    }
    Ok(Attachment {
        id,
        tx_id,
        file_name: safe_name,
        mime_type: mime,
        size_bytes: bytes.len() as i64,
        path: rel_path,
        created_at: stamp,
    })
}

pub fn add_attachment(tx_id: i64, file_name: &str, mime_type: &str, data_b64: &str) -> Result<Attachment> {
    storage::with_db(|conn| add_attachment_conn(conn, tx_id, file_name, mime_type, data_b64))
}

pub(crate) fn attachments_by_tx_ids(
    conn: &Connection,
    tx_ids: &[i64],
) -> Result<HashMap<i64, Vec<Attachment>>> {
    let mut out: HashMap<i64, Vec<Attachment>> = HashMap::new();
    if tx_ids.is_empty() {
        return Ok(out);
    }
    let placeholders = vec!["?"; tx_ids.len()].join(",");
    let sql = format!(
        "{} WHERE tx_id IN ({}) ORDER BY id ASC",
        ATTACHMENT_SELECT, placeholders
    );
    let mut stmt = conn.prepare(&sql)?;
    let refs: Vec<&dyn rusqlite::ToSql> = tx_ids.iter().map(|id| id as &dyn rusqlite::ToSql).collect();
    let rows = stmt.query_map(rusqlite::params_from_iter(refs), map_attachment)?;
    for row in rows {
        let att = row?;
        out.entry(att.tx_id).or_default().push(att);
    }
    Ok(out)
}

pub fn list_attachments(tx_ids: &[i64]) -> Result<Vec<Attachment>> {
    storage::with_db(|conn| {
        if tx_ids.is_empty() {
            let mut stmt = conn.prepare(&format!("{} ORDER BY id ASC", ATTACHMENT_SELECT))?;
            let rows = stmt.query_map([], map_attachment)?;
            return Ok(rows.collect::<Result<Vec<_>, _>>()?);
        }
        let mut map = attachments_by_tx_ids(conn, tx_ids)?;
        let mut all = Vec::new();
        for id in tx_ids {
            if let Some(list) = map.remove(id) {
                all.extend(list);
            }
        }
        Ok(all)
    })
}

pub fn get_attachment_payload(id: i64) -> Result<Value> {
    storage::with_db(|conn| {
        let att = conn
            .query_row(&format!("{} WHERE id = ?1", ATTACHMENT_SELECT), params![id], map_attachment)
            .map_err(|_| anyhow!("附件不存在: {}", id))?;
        let path = safe_attachment_path(&att.path)?;
        let bytes = fs::read(&path).map_err(|e| anyhow!("读取附件失败: {}", e))?;
        Ok(json!({
            "id": att.id,
            "tx_id": att.tx_id,
            "file_name": att.file_name,
            "mime_type": att.mime_type,
            "size_bytes": att.size_bytes,
            "data_base64": STANDARD.encode(bytes),
        }))
    })
}

fn delete_attachment_conn(conn: &Connection, id: i64) -> Result<()> {
    let rel_path: String = conn
        .query_row("SELECT rel_path FROM attachments WHERE id = ?1", params![id], |r| r.get(0))
        .map_err(|_| anyhow!("附件不存在: {}", id))?;
    conn.execute("DELETE FROM attachments WHERE id = ?1", params![id])?;
    if !rel_path.is_empty() {
        if let Ok(path) = safe_attachment_path(&rel_path) {
            let _ = fs::remove_file(path);
        }
    }
    Ok(())
}

pub fn delete_attachment(id: i64) -> Result<()> {
    storage::with_db(|conn| delete_attachment_conn(conn, id))
}

/// 删除流水时一并清理附件元数据与磁盘文件
pub(crate) fn delete_tx_attachments(conn: &Connection, tx_id: i64) -> Result<()> {
    let mut stmt = conn.prepare("SELECT rel_path FROM attachments WHERE tx_id = ?1")?;
    let rows = stmt.query_map(params![tx_id], |r| r.get::<_, String>(0))?;
    let paths: Vec<String> = rows.collect::<Result<Vec<_>, _>>()?;
    conn.execute("DELETE FROM attachments WHERE tx_id = ?1", params![tx_id])?;
    for rel in paths {
        if !rel.is_empty() {
            if let Ok(path) = safe_attachment_path(&rel) {
                let _ = fs::remove_file(path);
            }
        }
    }
    Ok(())
}

// ── 备份记录 ────────────────────────────────────────────────────────────────

const BACKUP_SELECT: &str = "SELECT id, file_name, size_bytes, created_at FROM backup_records";

fn map_backup(row: &Row) -> rusqlite::Result<BackupRecord> {
    Ok(BackupRecord {
        id: row.get(0)?,
        file_name: row.get(1)?,
        size_bytes: row.get(2)?,
        created_at: row.get(3)?,
    })
}

pub fn list_backups() -> Result<Vec<BackupRecord>> {
    storage::with_db(|conn| {
        let mut stmt = conn.prepare(&format!(
            "{} ORDER BY created_at DESC, id DESC LIMIT 50",
            BACKUP_SELECT
        ))?;
        let rows = stmt.query_map([], map_backup)?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    })
}

fn add_backup_conn(conn: &Connection, backup: &BackupRecord) -> Result<i64> {
    let name = backup.file_name.trim();
    if name.is_empty() {
        return Err(anyhow!("备份文件名不能为空"));
    }
    if name.contains('/') || name.contains('\\') {
        return Err(anyhow!("备份文件名不能包含路径分隔符"));
    }
    if backup.size_bytes < 0 {
        return Err(anyhow!("备份文件大小不能为负"));
    }
    let created = if backup.created_at.trim().is_empty() { now_str() } else { backup.created_at.trim().to_string() };
    conn.execute(
        "INSERT INTO backup_records (file_name, size_bytes, created_at) VALUES (?1, ?2, ?3)",
        params![name, backup.size_bytes, created],
    )?;
    let id = conn.last_insert_rowid();
    // 只保留最近 20 条记录，避免无界增长
    conn.execute(
        "DELETE FROM backup_records WHERE id NOT IN \
         (SELECT id FROM backup_records ORDER BY created_at DESC, id DESC LIMIT 20)",
        [],
    )?;
    Ok(id)
}

pub fn add_backup(backup: &BackupRecord) -> Result<i64> {
    storage::with_db(|conn| add_backup_conn(conn, backup))
}

pub fn delete_backup(id: i64) -> Result<()> {
    storage::with_db(|conn| {
        let affected = conn.execute("DELETE FROM backup_records WHERE id = ?1", params![id])?;
        if affected == 0 {
            return Err(anyhow!("备份记录不存在: {}", id));
        }
        Ok(())
    })
}

// ── 旧 SharedPreferences 桩数据迁移 ─────────────────────────────────────────

#[derive(Debug, Default, serde::Deserialize)]
#[serde(default)]
struct LegacyPayload {
    groups: Vec<TagGroup>,
    tags: Vec<Tag>,
    templates: Vec<TxTemplate>,
    schedules: Vec<Schedule>,
    backups: Vec<BackupRecord>,
    attachments: Vec<Attachment>,
}

fn import_legacy_conn(conn: &Connection, payload: LegacyPayload) -> Result<Value> {
    let mut group_map: HashMap<i64, i64> = HashMap::new();
    let mut tag_map: HashMap<i64, i64> = HashMap::new();
    let mut template_map: HashMap<i64, i64> = HashMap::new();
    let mut imported_groups = 0i64;
    let mut imported_tags = 0i64;
    let mut imported_templates = 0i64;
    let mut imported_schedules = 0i64;
    let mut imported_backups = 0i64;
    let mut imported_attachments = 0i64;
    let mut skipped = 0i64;

    for group in payload.groups {
        if group.id > 0 && group_map.contains_key(&group.id) {
            skipped += 1;
            continue;
        }
        let existing: Option<i64> = conn
            .query_row("SELECT id FROM tag_groups WHERE name = ?1 LIMIT 1", params![group.name.trim()], |r| r.get(0))
            .ok();
        let new_id = match existing {
            Some(id) => id,
            None => {
                let mut g = group.clone();
                g.id = 0;
                g.tags.clear();
                tags::upsert_tag_group_conn(conn, &g)?
            }
        };
        if group.id > 0 {
            group_map.insert(group.id, new_id);
        }
        imported_groups += 1;
    }

    for tag in payload.tags {
        if tag.id > 0 && tag_map.contains_key(&tag.id) {
            skipped += 1;
            continue;
        }
        let group_id = if tag.group_id > 0 {
            match group_map.get(&tag.group_id) {
                Some(id) => *id,
                None => 0,
            }
        } else {
            0
        };
        let existing: Option<i64> = conn
            .query_row(
                "SELECT id FROM tags WHERE name = ?1 AND group_id = ?2",
                params![tag.name.trim(), group_id],
                |r| r.get(0),
            )
            .ok();
        let new_id = match existing {
            Some(id) => id,
            None => {
                let mut t = tag.clone();
                t.id = 0;
                t.group_id = group_id;
                tags::upsert_tag_conn(conn, &t)?
            }
        };
        if tag.id > 0 {
            tag_map.insert(tag.id, new_id);
        }
        imported_tags += 1;
    }

    for tpl in payload.templates {
        if tpl.id > 0 && template_map.contains_key(&tpl.id) {
            skipped += 1;
            continue;
        }
        let mapped_tags: Vec<i64> = tpl
            .tag_ids
            .iter()
            .filter_map(|id| tag_map.get(id).copied())
            .collect();
        let existing: Option<i64> = conn
            .query_row("SELECT id FROM tx_templates WHERE title = ?1 LIMIT 1", params![tpl.title.trim()], |r| r.get(0))
            .ok();
        let new_id = match existing {
            Some(id) => id,
            None => {
                let mut t = tpl.clone();
                t.id = 0;
                t.tag_ids = mapped_tags;
                templates::upsert_template_conn(conn, &t)?
            }
        };
        if tpl.id > 0 {
            template_map.insert(tpl.id, new_id);
        }
        imported_templates += 1;
    }

    for sch in payload.schedules {
        let template_id = match template_map.get(&sch.template_id) {
            Some(id) => *id,
            None => {
                skipped += 1;
                continue;
            }
        };
        let existing: Option<i64> = conn
            .query_row(
                "SELECT id FROM schedules WHERE name = ?1 AND template_id = ?2 LIMIT 1",
                params![sch.name.trim(), template_id],
                |r| r.get(0),
            )
            .ok();
        if existing.is_none() {
            let mut s = sch.clone();
            s.id = 0;
            s.template_id = template_id;
            if s.repeat.trim().is_empty() {
                s.repeat = "monthly".to_string();
            }
            if s.day_of_month <= 0 {
                s.day_of_month = 1;
            }
            if s.weekday <= 0 {
                s.weekday = 1;
            }
            if s.time_of_day.trim().is_empty() {
                s.time_of_day = "09:00".to_string();
            }
            templates::upsert_schedule_conn(conn, &s)?;
        }
        imported_schedules += 1;
    }

    for backup in payload.backups {
        let existing: Option<i64> = conn
            .query_row(
                "SELECT id FROM backup_records WHERE file_name = ?1 AND created_at = ?2 LIMIT 1",
                params![backup.file_name.trim(), backup.created_at.trim()],
                |r| r.get(0),
            )
            .ok();
        if existing.is_none() {
            let mut b = backup.clone();
            b.id = 0;
            add_backup_conn(conn, &b)?;
        }
        imported_backups += 1;
    }

    for att in payload.attachments {
        let name = att.file_name.trim();
        if name.is_empty() {
            skipped += 1;
            continue;
        }
        let existing: Option<i64> = conn
            .query_row(
                "SELECT id FROM attachments WHERE file_name = ?1 AND size_bytes = ?2 AND tx_id = 0 LIMIT 1",
                params![name, att.size_bytes],
                |r| r.get(0),
            )
            .ok();
        if existing.is_none() {
            // 旧桩只有元信息没有字节，保留记录但不伪造附件文件
            conn.execute(
                "INSERT INTO attachments (tx_id, file_name, mime_type, size_bytes, rel_path, created_at) \
                 VALUES (0, ?1, ?2, ?3, '', ?4)",
                params![name, att.mime_type, att.size_bytes, if att.created_at.is_empty() { now_str() } else { att.created_at }],
            )?;
        }
        imported_attachments += 1;
    }

    Ok(json!({
        "groups": imported_groups,
        "tags": imported_tags,
        "templates": imported_templates,
        "schedules": imported_schedules,
        "backups": imported_backups,
        "attachments": imported_attachments,
        "skipped": skipped,
    }))
}

pub fn import_legacy(legacy_json: &str) -> Result<Value> {
    let payload: LegacyPayload = serde_json::from_str(legacy_json)
        .map_err(|e| anyhow!("旧账本数据解析失败: {}", e))?;
    storage::with_db(|conn| {
        conn.execute_batch("BEGIN IMMEDIATE")?;
        match import_legacy_conn(conn, payload) {
            Ok(summary) => {
                conn.execute_batch("COMMIT")?;
                Ok(summary)
            }
            Err(e) => {
                let _ = conn.execute_batch("ROLLBACK");
                Err(e)
            }
        }
    })
}
