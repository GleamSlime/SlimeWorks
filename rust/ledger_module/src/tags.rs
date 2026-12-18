use std::collections::HashMap;

use anyhow::{anyhow, Result};
use chrono::Local;
use rusqlite::{params, Connection, Row};

use crate::files;
use crate::storage;
use crate::types::*;

/// 一笔流水最多挂的标签数，与 Dart 侧 kLedgerTagLimit 对齐
pub const MAX_TAGS_PER_TX: usize = 20;

fn now_str() -> String {
    Local::now().format("%Y-%m-%d %H:%M:%S").to_string()
}

fn map_tag(row: &Row) -> rusqlite::Result<Tag> {
    Ok(Tag {
        id: row.get(0)?,
        name: row.get(1)?,
        group_id: row.get(2)?,
        color: row.get(3)?,
        sort_order: row.get(4)?,
        created_at: row.get(5)?,
        use_count: row.get(6)?,
    })
}

const TAG_SELECT: &str = "SELECT t.id, t.name, t.group_id, t.color, t.sort_order, t.created_at, \
     (SELECT COUNT(*) FROM transaction_tags tt WHERE tt.tag_id = t.id) AS use_count \
     FROM tags t";

fn tag_exists(conn: &Connection, id: i64) -> Result<bool> {
    Ok(conn
        .query_row("SELECT 1 FROM tags WHERE id = ?1", params![id], |_| Ok(()))
        .is_ok())
}

fn group_exists(conn: &Connection, id: i64) -> Result<bool> {
    Ok(conn
        .query_row("SELECT 1 FROM tag_groups WHERE id = ?1", params![id], |_| Ok(()))
        .is_ok())
}

fn list_tags_conn(conn: &Connection, group_id: i64) -> Result<Vec<Tag>> {
    let (sql, args): (String, Vec<i64>) = if group_id == 0 {
        (format!("{} ORDER BY t.group_id ASC, t.sort_order ASC, t.id ASC", TAG_SELECT), vec![])
    } else {
        (format!("{} WHERE t.group_id = ?1 ORDER BY t.sort_order ASC, t.id ASC", TAG_SELECT), vec![group_id])
    };
    let mut stmt = conn.prepare(&sql)?;
    let rows = if args.is_empty() {
        stmt.query_map([], map_tag)?
    } else {
        stmt.query_map(params![args[0]], map_tag)?
    };
    Ok(rows.collect::<Result<Vec<_>, _>>()?)
}

pub fn list_tags(group_id: i64) -> Result<Vec<Tag>> {
    storage::with_db(|conn| list_tags_conn(conn, group_id))
}

pub(crate) fn get_tag_conn(conn: &Connection, id: i64) -> Result<Tag> {
    conn.query_row(&format!("{} WHERE t.id = ?1", TAG_SELECT), params![id], map_tag)
        .map_err(|_| anyhow!("标签不存在: {}", id))
}

pub fn list_tag_groups() -> Result<Vec<TagGroup>> {
    storage::with_db(|conn| {
        let tags = list_tags_conn(conn, 0)?;
        let mut by_group: HashMap<i64, Vec<Tag>> = HashMap::new();
        for tag in tags {
            by_group.entry(tag.group_id).or_default().push(tag);
        }
        let mut stmt = conn.prepare(
            "SELECT id, name, color, sort_order, created_at FROM tag_groups ORDER BY sort_order ASC, id ASC",
        )?;
        let rows = stmt.query_map([], |r| {
            let id: i64 = r.get(0)?;
            Ok(TagGroup {
                id,
                name: r.get(1)?,
                color: r.get(2)?,
                sort_order: r.get(3)?,
                created_at: r.get(4)?,
                tags: Vec::new(),
            })
        })?;
        let mut groups = rows.collect::<Result<Vec<_>, _>>()?;
        for group in &mut groups {
            group.tags = by_group.remove(&group.id).unwrap_or_default();
        }
        Ok(groups)
    })
}

pub(crate) fn upsert_tag_group_conn(conn: &Connection, group: &TagGroup) -> Result<i64> {
    let name = group.name.trim();
    if name.is_empty() {
        return Err(anyhow!("分组名称不能为空"));
    }
    let id = if group.id > 0 {
        let affected = conn.execute(
            "UPDATE tag_groups SET name=?1, color=?2, sort_order=?3 WHERE id=?4",
            params![name, group.color, group.sort_order, group.id],
        )?;
        if affected == 0 {
            return Err(anyhow!("标签分组不存在: {}", group.id));
        }
        group.id
    } else {
        conn.execute(
            "INSERT INTO tag_groups (name, color, sort_order, created_at) VALUES (?1,?2,?3,?4)",
            params![name, group.color, group.sort_order, now_str()],
        )?;
        conn.last_insert_rowid()
    };
    // 新建分组时允许随带标签；更新分组只改分组本身，标签由标签接口维护
    if group.id == 0 {
        for tag in &group.tags {
            let mut copy = tag.clone();
            copy.id = 0;
            copy.group_id = id;
            upsert_tag_conn(conn, &copy)?;
        }
    }
    Ok(id)
}

pub fn upsert_tag_group(group: &TagGroup) -> Result<i64> {
    storage::with_db(|conn| upsert_tag_group_conn(conn, group))
}

fn delete_tag_group_conn(conn: &Connection, id: i64) -> Result<String> {
    let name: String = conn
        .query_row("SELECT name FROM tag_groups WHERE id = ?1", params![id], |r| r.get(0))
        .map_err(|_| anyhow!("标签分组不存在: {}", id))?;
    let tag_count: i64 = conn.query_row(
        "SELECT COUNT(*) FROM tags WHERE group_id = ?1",
        params![id],
        |r| r.get(0),
    )?;
    let tx_count: i64 = conn.query_row(
        "SELECT COUNT(DISTINCT tt.transaction_id) FROM transaction_tags tt \
         JOIN tags t ON t.id = tt.tag_id WHERE t.group_id = ?1",
        params![id],
        |r| r.get(0),
    )?;
    conn.execute("DELETE FROM tag_groups WHERE id = ?1", params![id])?;
    Ok(format!(
        "分组「{}」和组里的 {} 个标签已删除（{} 笔流水已解除关联）",
        name, tag_count, tx_count
    ))
}

pub fn delete_tag_group(id: i64) -> Result<String> {
    storage::with_db(|conn| delete_tag_group_conn(conn, id))
}

pub(crate) fn upsert_tag_conn(conn: &Connection, tag: &Tag) -> Result<i64> {
    let name = tag.name.trim();
    if name.is_empty() {
        return Err(anyhow!("标签名称不能为空"));
    }
    if tag.group_id < 0 {
        return Err(anyhow!("标签分组无效: {}", tag.group_id));
    }
    if tag.group_id > 0 && !group_exists(conn, tag.group_id)? {
        return Err(anyhow!("标签分组不存在: {}", tag.group_id));
    }
    let conflict: Option<i64> = conn
        .query_row(
            "SELECT id FROM tags WHERE name = ?1 AND group_id = ?2",
            params![name, tag.group_id],
            |r| r.get(0),
        )
        .ok();
    if tag.id <= 0 {
        if let Some(existing) = conflict {
            // 同名同分组视为更新，避免出现两个一样的标签
            conn.execute(
                "UPDATE tags SET color=?1, sort_order=?2 WHERE id=?3",
                params![tag.color, tag.sort_order, existing],
            )?;
            return Ok(existing);
        }
        conn.execute(
            "INSERT INTO tags (name, group_id, color, sort_order, created_at) VALUES (?1,?2,?3,?4,?5)",
            params![name, tag.group_id, tag.color, tag.sort_order, now_str()],
        )?;
        return Ok(conn.last_insert_rowid());
    }
    if let Some(other) = conflict {
        if other != tag.id {
            return Err(anyhow!("同分组下已存在同名标签: {}", name));
        }
    }
    let affected = conn.execute(
        "UPDATE tags SET name=?1, group_id=?2, color=?3, sort_order=?4 WHERE id=?5",
        params![name, tag.group_id, tag.color, tag.sort_order, tag.id],
    )?;
    if affected == 0 {
        return Err(anyhow!("标签不存在: {}", tag.id));
    }
    Ok(tag.id)
}

pub fn upsert_tag(tag: &Tag) -> Result<i64> {
    storage::with_db(|conn| upsert_tag_conn(conn, tag))
}

pub fn upsert_tag_by_name(name: &str, group_id: i64) -> Result<Tag> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err(anyhow!("标签名称不能为空"));
    }
    storage::with_db(|conn| {
        if group_id > 0 && !group_exists(conn, group_id)? {
            return Err(anyhow!("标签分组不存在: {}", group_id));
        }
        let existing: Option<i64> = conn
            .query_row(
                "SELECT id FROM tags WHERE name = ?1 AND group_id = ?2",
                params![trimmed, group_id],
                |r| r.get(0),
            )
            .ok();
        let id = match existing {
            Some(id) => id,
            None => {
                conn.execute(
                    "INSERT INTO tags (name, group_id, color, sort_order, created_at) VALUES (?1,?2,'',0,?3)",
                    params![trimmed, group_id, now_str()],
                )?;
                conn.last_insert_rowid()
            }
        };
        get_tag_conn(conn, id)
    })
}

fn delete_tag_conn(conn: &Connection, id: i64) -> Result<String> {
    let tag = get_tag_conn(conn, id)?;
    let tx_count: i64 = conn.query_row(
        "SELECT COUNT(*) FROM transaction_tags WHERE tag_id = ?1",
        params![id],
        |r| r.get(0),
    )?;
    conn.execute("DELETE FROM tags WHERE id = ?1", params![id])?;
    Ok(format!("标签「{}」已删除（{} 笔流水已解除关联）", tag.name, tx_count))
}

pub fn delete_tag(id: i64) -> Result<String> {
    storage::with_db(|conn| delete_tag_conn(conn, id))
}

fn merge_tag_conn(conn: &Connection, from_id: i64, to_id: i64) -> Result<String> {
    if from_id == to_id {
        return Err(anyhow!("不能把标签合并到自己"));
    }
    let from = get_tag_conn(conn, from_id)?;
    let to = get_tag_conn(conn, to_id)?;
    let moved_tx = conn.execute(
        "INSERT OR IGNORE INTO transaction_tags (transaction_id, tag_id) \
         SELECT transaction_id, ?1 FROM transaction_tags WHERE tag_id = ?2",
        params![to_id, from_id],
    )?;
    let moved_tpl = conn.execute(
        "INSERT OR IGNORE INTO tx_template_tags (template_id, tag_id) \
         SELECT template_id, ?1 FROM tx_template_tags WHERE tag_id = ?2",
        params![to_id, from_id],
    )?;
    conn.execute("DELETE FROM tags WHERE id = ?1", params![from_id])?;
    Ok(format!(
        "标签「{}」已合并到「{}」（{} 笔流水、{} 张模板改挂）",
        from.name, to.name, moved_tx, moved_tpl
    ))
}

pub fn merge_tag(from_id: i64, to_id: i64) -> Result<String> {
    storage::with_db(|conn| merge_tag_conn(conn, from_id, to_id))
}

/// 校验标签 id 全部存在且不超上限，避免写入幽灵外键
pub(crate) fn validate_tag_ids(conn: &Connection, tag_ids: &[i64]) -> Result<Vec<i64>> {
    let mut unique: Vec<i64> = Vec::new();
    for id in tag_ids {
        if *id > 0 && !unique.contains(id) {
            unique.push(*id);
        }
    }
    if unique.len() > MAX_TAGS_PER_TX {
        return Err(anyhow!("一笔最多挂 {} 个标签", MAX_TAGS_PER_TX));
    }
    for id in &unique {
        if !tag_exists(conn, *id)? {
            return Err(anyhow!("标签不存在: {}", id));
        }
    }
    Ok(unique)
}

/// 用一组标签 id 替换流水关联；校验全部存在且不超上限，避免幽灵外键
pub(crate) fn replace_tx_tags(conn: &Connection, tx_id: i64, tag_ids: &[i64]) -> Result<()> {
    let unique = validate_tag_ids(conn, tag_ids)?;
    conn.execute("DELETE FROM transaction_tags WHERE transaction_id = ?1", params![tx_id])?;
    for id in unique {
        conn.execute(
            "INSERT OR IGNORE INTO transaction_tags (transaction_id, tag_id) VALUES (?1, ?2)",
            params![tx_id, id],
        )?;
    }
    Ok(())
}

fn tx_tags_map(conn: &Connection, tx_ids: &[i64]) -> Result<HashMap<i64, (Vec<i64>, Vec<String>)>> {
    let mut out: HashMap<i64, (Vec<i64>, Vec<String>)> = HashMap::new();
    if tx_ids.is_empty() {
        return Ok(out);
    }
    let placeholders = vec!["?"; tx_ids.len()].join(",");
    let sql = format!(
        "SELECT tt.transaction_id, t.id, t.name FROM transaction_tags tt \
         JOIN tags t ON t.id = tt.tag_id WHERE tt.transaction_id IN ({}) \
         ORDER BY t.sort_order ASC, t.id ASC",
        placeholders
    );
    let mut stmt = conn.prepare(&sql)?;
    let refs: Vec<&dyn rusqlite::ToSql> = tx_ids.iter().map(|id| id as &dyn rusqlite::ToSql).collect();
    let rows = stmt.query_map(rusqlite::params_from_iter(refs), |r| {
        Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?))
    })?;
    for row in rows {
        let (tx_id, tag_id, tag_name) = row?;
        let entry = out.entry(tx_id).or_insert_with(|| (Vec::new(), Vec::new()));
        entry.0.push(tag_id);
        entry.1.push(tag_name);
    }
    Ok(out)
}

/// 给流水列表补上标签与附件联查字段
pub(crate) fn enrich_tx_list(conn: &Connection, txs: &mut [Transaction]) -> Result<()> {
    if txs.is_empty() {
        return Ok(());
    }
    let ids: Vec<i64> = txs.iter().map(|t| t.id).collect();
    let mut tags_map = tx_tags_map(conn, &ids)?;
    let mut attachments_map = files::attachments_by_tx_ids(conn, &ids)?;
    for tx in txs.iter_mut() {
        if let Some((ids, names)) = tags_map.remove(&tx.id) {
            tx.tag_ids = ids;
            tx.tag_names = names;
        }
        if let Some(list) = attachments_map.remove(&tx.id) {
            tx.attachments = list;
        }
    }
    Ok(())
}

pub(crate) fn enrich_tx(conn: &Connection, tx: &mut Transaction) -> Result<()> {
    let mut one = std::slice::from_mut(tx);
    enrich_tx_list(conn, &mut one)
}

/// 删除账户前检查模板与邮件规则引用，返回 (模板数, 规则数)
pub(crate) fn account_references(conn: &Connection, account_id: i64) -> Result<(i64, i64)> {
    let templates: i64 = conn.query_row(
        "SELECT COUNT(*) FROM tx_templates WHERE account_id = ?1 OR dest_account_id = ?1",
        params![account_id],
        |r| r.get(0),
    )?;
    let rules: i64 = conn.query_row(
        "SELECT COUNT(*) FROM email_rules WHERE default_account_id = ?1",
        params![account_id],
        |r| r.get(0),
    )?;
    Ok((templates, rules))
}

/// 删除类别时清掉模板里的引用，避免留下指向已删类别的幽灵 id
pub(crate) fn clear_template_category(conn: &Connection, category_id: i64, fallback: i64) -> Result<i64> {
    let affected = conn.execute(
        "UPDATE tx_templates SET category_id = ?1 WHERE category_id = ?2",
        params![fallback, category_id],
    )?;
    Ok(affected as i64)
}
