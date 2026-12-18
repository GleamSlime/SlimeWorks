use std::collections::HashMap;

use anyhow::{anyhow, Result};
use chrono::{Datelike, Duration, Local, NaiveDate, NaiveDateTime, NaiveTime, TimeZone, Timelike};
use rusqlite::{params, Connection, Row};
use serde_json::json;

use crate::storage;
use crate::tags;
use crate::types::*;

const TEMPLATE_SELECT: &str = "SELECT t.id, t.title, t.tx_type, t.direction, t.amount, t.dest_amount, \
     t.account_id, t.dest_account_id, t.category_id, t.merchant, t.note, t.use_count, t.created_at, t.updated_at, \
     a.name, da.name, c.name, c.icon \
     FROM tx_templates t \
     LEFT JOIN accounts a ON a.id = t.account_id \
     LEFT JOIN accounts da ON da.id = t.dest_account_id \
     LEFT JOIN categories c ON c.id = t.category_id";

const SCHEDULE_SELECT: &str = "SELECT s.id, s.name, s.template_id, s.repeat_rule, s.day_of_month, s.weekday, \
     s.time_of_day, s.start_date, s.end_date, s.enabled, s.last_run_at, s.next_run_at, s.created_at, s.updated_at, \
     t.title FROM schedules s LEFT JOIN tx_templates t ON t.id = s.template_id";

fn now_str() -> String {
    Local::now().format("%Y-%m-%d %H:%M:%S").to_string()
}

fn map_template(row: &Row) -> rusqlite::Result<TxTemplate> {
    Ok(TxTemplate {
        id: row.get(0)?,
        title: row.get(1)?,
        tx_type: row.get(2)?,
        direction: row.get(3)?,
        amount: row.get(4)?,
        dest_amount: row.get(5)?,
        account_id: row.get(6)?,
        dest_account_id: row.get(7)?,
        category_id: row.get(8)?,
        tag_ids: Vec::new(),
        merchant: row.get(9)?,
        note: row.get(10)?,
        use_count: row.get(11)?,
        created_at: row.get(12)?,
        updated_at: row.get(13)?,
        account_name: row.get::<_, Option<String>>(14)?.unwrap_or_default(),
        dest_account_name: row.get::<_, Option<String>>(15)?.unwrap_or_default(),
        category_name: row.get::<_, Option<String>>(16)?.unwrap_or_default(),
        category_icon: row.get::<_, Option<String>>(17)?.unwrap_or_default(),
        tag_names: Vec::new(),
    })
}

fn map_schedule(row: &Row) -> rusqlite::Result<Schedule> {
    Ok(Schedule {
        id: row.get(0)?,
        name: row.get(1)?,
        template_id: row.get(2)?,
        repeat: row.get(3)?,
        day_of_month: row.get(4)?,
        weekday: row.get(5)?,
        time_of_day: row.get(6)?,
        start_date: row.get(7)?,
        end_date: row.get(8)?,
        enabled: row.get::<_, i64>(9)? != 0,
        last_run_at: row.get(10)?,
        next_run_at: row.get(11)?,
        created_at: row.get(12)?,
        updated_at: row.get(13)?,
        template_title: row.get::<_, Option<String>>(14)?.unwrap_or_default(),
    })
}

fn template_tags_map(conn: &Connection) -> Result<HashMap<i64, (Vec<i64>, Vec<String>)>> {
    let mut stmt = conn.prepare(
        "SELECT tt.template_id, t.id, t.name FROM tx_template_tags tt \
         JOIN tags t ON t.id = tt.tag_id ORDER BY t.sort_order ASC, t.id ASC",
    )?;
    let rows = stmt.query_map([], |r| {
        Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?, r.get::<_, String>(2)?))
    })?;
    let mut out: HashMap<i64, (Vec<i64>, Vec<String>)> = HashMap::new();
    for row in rows {
        let (tid, tag_id, name) = row?;
        let entry = out.entry(tid).or_insert_with(|| (Vec::new(), Vec::new()));
        entry.0.push(tag_id);
        entry.1.push(name);
    }
    Ok(out)
}

fn get_template_conn(conn: &Connection, id: i64) -> Result<TxTemplate> {
    let mut tpl = conn
        .query_row(&format!("{} WHERE t.id = ?1", TEMPLATE_SELECT), params![id], map_template)
        .map_err(|_| anyhow!("模板不存在: {}", id))?;
    let mut stmt = conn.prepare(
        "SELECT t.id, t.name FROM tx_template_tags tt JOIN tags t ON t.id = tt.tag_id \
         WHERE tt.template_id = ?1 ORDER BY t.sort_order ASC, t.id ASC",
    )?;
    let rows = stmt.query_map(params![id], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))?;
    for row in rows {
        let (tag_id, name) = row?;
        tpl.tag_ids.push(tag_id);
        tpl.tag_names.push(name);
    }
    Ok(tpl)
}

pub fn list_templates() -> Result<Vec<TxTemplate>> {
    storage::with_db(|conn| {
        let mut stmt = conn.prepare(&format!(
            "{} ORDER BY t.use_count DESC, t.title ASC, t.id ASC",
            TEMPLATE_SELECT
        ))?;
        let rows = stmt.query_map([], map_template)?;
        let mut list = rows.collect::<Result<Vec<_>, _>>()?;
        let mut tags_map = template_tags_map(conn)?;
        for tpl in &mut list {
            if let Some((ids, names)) = tags_map.remove(&tpl.id) {
                tpl.tag_ids = ids;
                tpl.tag_names = names;
            }
        }
        Ok(list)
    })
}

fn validate_template_refs(conn: &Connection, tpl: &TxTemplate) -> Result<()> {
    for (id, what) in [ (tpl.account_id, "账户"), (tpl.dest_account_id, "转入账户"), (tpl.category_id, "类别") ] {
        if id > 0 {
            let exists = match what {
                "类别" => conn.query_row("SELECT 1 FROM categories WHERE id = ?1", params![id], |_| Ok(())).is_ok(),
                _ => conn.query_row("SELECT 1 FROM accounts WHERE id = ?1", params![id], |_| Ok(())).is_ok(),
            };
            if !exists {
                return Err(anyhow!("{}不存在: {}", what, id));
            }
        }
    }
    tags::validate_tag_ids(conn, &tpl.tag_ids)?;
    Ok(())
}

fn replace_template_tags(conn: &Connection, tpl_id: i64, tag_ids: &[i64]) -> Result<()> {
    conn.execute("DELETE FROM tx_template_tags WHERE template_id = ?1", params![tpl_id])?;
    let mut seen: Vec<i64> = Vec::new();
    for id in tag_ids {
        if *id > 0 && !seen.contains(id) {
            seen.push(*id);
        }
    }
    if seen.len() > tags::MAX_TAGS_PER_TX {
        return Err(anyhow!("模板最多挂 {} 个标签", tags::MAX_TAGS_PER_TX));
    }
    for id in seen {
        conn.execute(
            "INSERT OR IGNORE INTO tx_template_tags (template_id, tag_id) VALUES (?1, ?2)",
            params![tpl_id, id],
        )?;
    }
    Ok(())
}

pub(crate) fn upsert_template_conn(conn: &Connection, tpl: &TxTemplate) -> Result<i64> {
    let title = tpl.title.trim();
    if title.is_empty() {
        return Err(anyhow!("模板标题不能为空"));
    }
    validate_template_refs(conn, tpl)?;
    let tx_type = if tpl.tx_type.trim().is_empty() { "expense" } else { tpl.tx_type.trim() };
    let direction = if tpl.direction.trim().is_empty() { DIRECTION_EXPENSE } else { tpl.direction.trim() };
    let stamp = now_str();
    let id = if tpl.id > 0 {
        let affected = conn.execute(
            "UPDATE tx_templates SET title=?1, tx_type=?2, direction=?3, amount=?4, dest_amount=?5, \
             account_id=?6, dest_account_id=?7, category_id=?8, merchant=?9, note=?10, updated_at=?11 WHERE id=?12",
            params![
                title, tx_type, direction, round2(tpl.amount), round2(tpl.dest_amount),
                tpl.account_id, tpl.dest_account_id, tpl.category_id, tpl.merchant, tpl.note, stamp, tpl.id
            ],
        )?;
        if affected == 0 {
            return Err(anyhow!("模板不存在: {}", tpl.id));
        }
        tpl.id
    } else {
        conn.execute(
            "INSERT INTO tx_templates (title, tx_type, direction, amount, dest_amount, account_id, dest_account_id, \
             category_id, merchant, note, use_count, created_at, updated_at) \
             VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,0,?11,?12)",
            params![
                title, tx_type, direction, round2(tpl.amount), round2(tpl.dest_amount),
                tpl.account_id, tpl.dest_account_id, tpl.category_id, tpl.merchant, tpl.note, stamp, stamp
            ],
        )?;
        conn.last_insert_rowid()
    };
    replace_template_tags(conn, id, &tpl.tag_ids)?;
    Ok(id)
}

pub fn upsert_template(tpl: &TxTemplate) -> Result<i64> {
    storage::with_db(|conn| upsert_template_conn(conn, tpl))
}

fn delete_template_conn(conn: &Connection, id: i64) -> Result<String> {
    let title: String = conn
        .query_row("SELECT title FROM tx_templates WHERE id = ?1", params![id], |r| r.get(0))
        .map_err(|_| anyhow!("模板不存在: {}", id))?;
    let tied: i64 = conn.query_row(
        "SELECT COUNT(*) FROM schedules WHERE template_id = ?1",
        params![id],
        |r| r.get(0),
    )?;
    conn.execute("DELETE FROM tx_templates WHERE id = ?1", params![id])?;
    Ok(if tied > 0 {
        format!("模板「{}」已删除，挂在它上面的 {} 条定时规则一起删了", title, tied)
    } else {
        format!("模板「{}」已删除", title)
    })
}

pub fn delete_template(id: i64) -> Result<String> {
    storage::with_db(|conn| delete_template_conn(conn, id))
}

fn mark_template_used_conn(conn: &Connection, id: i64) -> Result<()> {
    let affected = conn.execute(
        "UPDATE tx_templates SET use_count = use_count + 1, updated_at = ?1 WHERE id = ?2",
        params![now_str(), id],
    )?;
    if affected == 0 {
        return Err(anyhow!("模板不存在: {}", id));
    }
    Ok(())
}

pub fn mark_template_used(id: i64) -> Result<()> {
    storage::with_db(|conn| mark_template_used_conn(conn, id))
}

// ── 定时规则 ────────────────────────────────────────────────────────────────

fn parse_date(text: &str) -> Option<NaiveDate> {
    if text.trim().is_empty() {
        return None;
    }
    NaiveDate::parse_from_str(text.trim(), "%Y-%m-%d").ok()
}

fn parse_hm(text: &str) -> Option<NaiveTime> {
    let parts: Vec<&str> = text.trim().split(':').collect();
    if parts.len() < 2 {
        return None;
    }
    NaiveTime::from_hms_opt(
        parts[0].parse().ok()?,
        parts[1].parse().ok()?,
        parts.get(2).and_then(|s| s.parse().ok()).unwrap_or(0),
    )
}

fn parse_datetime(text: &str) -> Option<NaiveDateTime> {
    if text.len() < 16 {
        return None;
    }
    let take: String = text.chars().take(19).collect();
    NaiveDateTime::parse_from_str(&take, "%Y-%m-%d %H:%M:%S")
        .or_else(|_| NaiveDateTime::parse_from_str(&format!("{}:00", &take[..16]), "%Y-%m-%d %H:%M:%S"))
        .ok()
}

fn last_day_of_month(year: i32, month: u32) -> u32 {
    let (ny, nm) = if month == 12 { (year + 1, 1) } else { (year, month + 1) };
    NaiveDate::from_ymd_opt(ny, nm, 1)
        .and_then(|d| d.pred_opt())
        .map(|d| d.day())
        .unwrap_or(28)
}

/// 计算从 `from` 起下一次应当执行的时间；支持六种重复节奏
pub fn next_run_after(s: &Schedule, from: chrono::DateTime<Local>) -> Option<chrono::DateTime<Local>> {
    let time = parse_hm(&s.time_of_day)?;
    let anchor = parse_date(&s.start_date).unwrap_or_else(|| from.date_naive());
    let end = parse_date(&s.end_date);
    let start = if anchor > from.date_naive() { anchor } else { from.date_naive() };
    let mut date = start;
    // 最长向后找五年，足以覆盖闰年与月末钳制
    let hard_end = end.unwrap_or_else(|| start + Duration::days(366 * 5));
    let weekday = if s.weekday <= 0 { 7 } else { s.weekday };
    let dom = if s.day_of_month <= 0 { 1 } else { s.day_of_month.clamp(1, 31) as u32 };
    while date <= hard_end {
        let matches = match s.repeat.as_str() {
            "daily" => true,
            "weekly" => date.weekday().number_from_monday() as i64 == weekday,
            "biweekly" => {
                let days = (date - anchor).num_days();
                days >= 0 && (days / 7) % 2 == 0 && date.weekday().number_from_monday() as i64 == weekday
            }
            "monthly" => date.day() == dom.min(last_day_of_month(date.year(), date.month())),
            "quarterly" => {
                let diff = (date.year() * 12 + date.month() as i32) - (anchor.year() * 12 + anchor.month() as i32);
                diff >= 0 && diff % 3 == 0 && date.day() == dom.min(last_day_of_month(date.year(), date.month()))
            }
            "yearly" => {
                let month = anchor.month();
                let day = dom.min(last_day_of_month(date.year(), month));
                date.month() == month && date.day() == day
            }
            _ => false,
        };
        if matches {
            if let Some(naive) = date.and_hms_opt(time.hour(), time.minute(), time.second()) {
                if let Some(local) = Local.from_local_datetime(&naive).single() {
                    if local >= from {
                        return Some(local);
                    }
                }
            }
        }
        date = date.succ_opt()?;
    }
    None
}

fn validate_schedule_conn(conn: &Connection, s: &Schedule) -> Result<()> {
    if s.name.trim().is_empty() {
        return Err(anyhow!("规则名称不能为空"));
    }
    let exists = conn
        .query_row("SELECT 1 FROM tx_templates WHERE id = ?1", params![s.template_id], |_| Ok(()))
        .is_ok();
    if !exists {
        return Err(anyhow!("模板不存在: {}", s.template_id));
    }
    if !matches!(s.repeat.as_str(), "daily" | "weekly" | "biweekly" | "monthly" | "quarterly" | "yearly") {
        return Err(anyhow!("不支持的重复方式: {}", s.repeat));
    }
    if !(1..=31).contains(&s.day_of_month) {
        return Err(anyhow!("每月日期必须在 1-31 之间"));
    }
    if !(1..=7).contains(&s.weekday) {
        return Err(anyhow!("星期必须在 1-7 之间"));
    }
    if parse_hm(&s.time_of_day).is_none() {
        return Err(anyhow!("执行时间格式应为 HH:MM"));
    }
    if !s.start_date.trim().is_empty() && parse_date(&s.start_date).is_none() {
        return Err(anyhow!("开始日期格式应为 YYYY-MM-DD"));
    }
    if !s.end_date.trim().is_empty() {
        let end = parse_date(&s.end_date).ok_or_else(|| anyhow!("结束日期格式应为 YYYY-MM-DD"))?;
        if let Some(start) = parse_date(&s.start_date) {
            if end < start {
                return Err(anyhow!("结束日期不能早于开始日期"));
            }
        }
    }
    Ok(())
}

pub(crate) fn upsert_schedule_conn(conn: &Connection, s: &Schedule) -> Result<i64> {
    validate_schedule_conn(conn, s)?;
    let stamp = now_str();
    let next = next_run_after(s, Local::now())
        .map(|d| d.format("%Y-%m-%d %H:%M").to_string())
        .unwrap_or_default();
    let id = if s.id > 0 {
        let affected = conn.execute(
            "UPDATE schedules SET name=?1, template_id=?2, repeat_rule=?3, day_of_month=?4, weekday=?5, \
             time_of_day=?6, start_date=?7, end_date=?8, enabled=?9, next_run_at=?10, updated_at=?11 WHERE id=?12",
            params![
                s.name.trim(), s.template_id, s.repeat, s.day_of_month, s.weekday,
                s.time_of_day, s.start_date, s.end_date, s.enabled as i64, next, stamp, s.id
            ],
        )?;
        if affected == 0 {
            return Err(anyhow!("定时规则不存在: {}", s.id));
        }
        s.id
    } else {
        conn.execute(
            "INSERT INTO schedules (name, template_id, repeat_rule, day_of_month, weekday, time_of_day, \
             start_date, end_date, enabled, last_run_at, next_run_at, created_at, updated_at) \
             VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,'',?10,?11,?12)",
            params![
                s.name.trim(), s.template_id, s.repeat, s.day_of_month, s.weekday, s.time_of_day,
                s.start_date, s.end_date, s.enabled as i64, next, stamp, stamp
            ],
        )?;
        conn.last_insert_rowid()
    };
    Ok(id)
}

pub fn upsert_schedule(s: &Schedule) -> Result<i64> {
    storage::with_db(|conn| upsert_schedule_conn(conn, s))
}

pub fn list_schedules() -> Result<Vec<Schedule>> {
    storage::with_db(|conn| {
        let mut stmt = conn.prepare(&format!(
            "{} ORDER BY s.enabled DESC, s.next_run_at ASC, s.id ASC",
            SCHEDULE_SELECT
        ))?;
        let rows = stmt.query_map([], map_schedule)?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    })
}

fn set_schedule_enabled_conn(conn: &Connection, id: i64, enabled: bool) -> Result<()> {
    let mut s = conn
        .query_row(&format!("{} WHERE s.id = ?1", SCHEDULE_SELECT), params![id], map_schedule)
        .map_err(|_| anyhow!("定时规则不存在: {}", id))?;
    s.enabled = enabled;
    let next = next_run_after(&s, Local::now())
        .map(|d| d.format("%Y-%m-%d %H:%M").to_string())
        .unwrap_or_default();
    conn.execute(
        "UPDATE schedules SET enabled = ?1, next_run_at = ?2, updated_at = ?3 WHERE id = ?4",
        params![enabled as i64, next, now_str(), id],
    )?;
    Ok(())
}

pub fn set_schedule_enabled(id: i64, enabled: bool) -> Result<()> {
    storage::with_db(|conn| set_schedule_enabled_conn(conn, id, enabled))
}

fn delete_schedule_conn(conn: &Connection, id: i64) -> Result<()> {
    let affected = conn.execute("DELETE FROM schedules WHERE id = ?1", params![id])?;
    if affected == 0 {
        return Err(anyhow!("定时规则不存在: {}", id));
    }
    Ok(())
}

pub fn delete_schedule(id: i64) -> Result<()> {
    storage::with_db(|conn| delete_schedule_conn(conn, id))
}

fn default_account_conn(conn: &Connection) -> Result<i64> {
    conn.query_row(
        "SELECT id FROM accounts WHERE enabled = 1 ORDER BY sort_order ASC, id ASC LIMIT 1",
        [],
        |r| r.get(0),
    )
    .map_err(|_| anyhow!("还没有可用账户，无法执行定时记账"))
}

fn default_category_conn(conn: &Connection, direction: &str) -> Result<i64> {
    let preferred = if direction == DIRECTION_INCOME { "其他收入" } else { "其他支出" };
    conn.query_row("SELECT id FROM categories WHERE name = ?1", params![preferred], |r| r.get(0))
        .or_else(|_| conn.query_row("SELECT id FROM categories WHERE direction = ?1 ORDER BY id ASC LIMIT 1", params![direction], |r| r.get(0)))
        .map_err(|_| anyhow!("没有可用类别，无法执行定时记账"))
}

fn schedule_due_at(s: &Schedule, now: chrono::DateTime<Local>) -> Option<chrono::DateTime<Local>> {
    if !s.enabled {
        return None;
    }
    let parsed = parse_datetime(&s.next_run_at)?;
    let local = Local.from_local_datetime(&parsed).single()?;
    if local > now {
        return None;
    }
    if let Some(end) = parse_date(&s.end_date) {
        if local.date_naive() > end {
            return None;
        }
    }
    Some(local)
}

fn run_one_schedule(
    conn: &Connection,
    s: &Schedule,
    now: chrono::DateTime<Local>,
) -> Result<(bool, String)> {
    let Some(occurrence) = schedule_due_at(s, now) else {
        return Ok((false, String::new()));
    };
    let run_key = occurrence.format("%Y-%m-%d %H:%M").to_string();
    // 先占位：唯一键保证同一时刻只执行一次，节点与客户端都不会重复记账
    let inserted = conn.execute(
        "INSERT OR IGNORE INTO schedule_runs (schedule_id, run_key, status, ran_at) VALUES (?1, ?2, 'running', ?3)",
        params![s.id, run_key, now_str()],
    )?;
    let next = next_run_after(s, occurrence + Duration::minutes(1))
        .map(|d| d.format("%Y-%m-%d %H:%M").to_string())
        .unwrap_or_default();
    if inserted == 0 {
        conn.execute(
            "UPDATE schedules SET next_run_at = ?1, updated_at = ?2 WHERE id = ?3",
            params![next, now_str(), s.id],
        )?;
        return Ok((false, "已执行过，跳过".to_string()));
    }
    let result: Result<i64> = (|| {
        let tpl = get_template_conn(conn, s.template_id)?;
        let account_id = if tpl.account_id > 0 { tpl.account_id } else { default_account_conn(conn)? };
        let category_id = if tpl.category_id > 0 { tpl.category_id } else { default_category_conn(conn, &tpl.direction)? };
        let tx = Transaction {
            occurred_at: occurrence.format("%Y-%m-%d %H:%M:%S").to_string(),
            bill_date: occurrence.format("%Y-%m-%d").to_string(),
            direction: tpl.direction.clone(),
            amount: tpl.amount,
            currency: "CNY".to_string(),
            account_id,
            category_id,
            merchant: tpl.merchant.clone(),
            note: tpl.note.clone(),
            source: SOURCE_MANUAL.to_string(),
            status: STATUS_POSTED.to_string(),
            tag_ids: tpl.tag_ids.clone(),
            ..Transaction::default()
        };
        let lookup = storage::TxLookup::load_with(conn)?;
        let tx_id = storage::insert_one(conn, &tx, &lookup, &now_str())?;
        if tx_id <= 0 {
            return Err(anyhow!("流水写入被跳过"));
        }
        tags::replace_tx_tags(conn, tx_id, &tpl.tag_ids)?;
        Ok(tx_id)
    })();
    match result {
        Ok(tx_id) => {
            conn.execute(
                "UPDATE schedule_runs SET tx_id = ?1, status = 'ok', detail = '' \
                 WHERE schedule_id = ?2 AND run_key = ?3",
                params![tx_id, s.id, run_key],
            )?;
            conn.execute(
                "UPDATE schedules SET last_run_at = ?1, next_run_at = ?2, updated_at = ?3 WHERE id = ?4",
                params![occurrence.format("%Y-%m-%d %H:%M:%S").to_string(), next, now_str(), s.id],
            )?;
            Ok((true, format!("已按模板记一笔 #{}", tx_id)))
        }
        Err(e) => {
            conn.execute(
                "UPDATE schedule_runs SET status = 'error', detail = ?1 \
                 WHERE schedule_id = ?2 AND run_key = ?3",
                params![e.to_string(), s.id, run_key],
            )?;
            conn.execute(
                "UPDATE schedules SET last_run_at = ?1, next_run_at = ?2, updated_at = ?3 WHERE id = ?4",
                params![occurrence.format("%Y-%m-%d %H:%M:%S").to_string(), next, now_str(), s.id],
            )?;
            Ok((false, format!("执行失败: {}", e)))
        }
    }
}

/// 执行全部到点的定时规则；由 Rust 调度线程独占调用，结果按 run_key 幂等
pub fn run_due_schedules() -> Result<serde_json::Value> {
    storage::with_db(|conn| {
        let now = Local::now();
        let mut stmt = conn.prepare(&format!("{} WHERE s.enabled = 1", SCHEDULE_SELECT))?;
        let rows = stmt.query_map([], map_schedule)?;
        let schedules = rows.collect::<Result<Vec<_>, _>>()?;
        let mut ran = 0i64;
        let mut skipped = 0i64;
        let mut failed = 0i64;
        let mut details: Vec<String> = Vec::new();
        for s in schedules {
            conn.execute_batch("BEGIN IMMEDIATE")?;
            let outcome = run_one_schedule(conn, &s, now);
            match outcome {
                Ok((true, detail)) => {
                    conn.execute_batch("COMMIT")?;
                    ran += 1;
                    details.push(format!("{}: {}", s.name, detail));
                }
                Ok((false, detail)) => {
                    conn.execute_batch("COMMIT")?;
                    if !detail.is_empty() {
                        skipped += 1;
                        details.push(format!("{}: {}", s.name, detail));
                    }
                }
                Err(e) => {
                    let _ = conn.execute_batch("ROLLBACK");
                    failed += 1;
                    details.push(format!("{}: {}", s.name, e));
                }
            }
        }
        Ok(json!({
            "ran": ran,
            "skipped": skipped,
            "failed": failed,
            "details": details,
        }))
    })
}

/// 当前启用的定时规则数量，供调度状态展示
pub fn active_schedule_count() -> usize {
    storage::with_db(|conn| {
        let count: i64 = conn.query_row(
            "SELECT COUNT(*) FROM schedules WHERE enabled = 1",
            [],
            |r| r.get(0),
        )?;
        Ok(count as usize)
    })
    .unwrap_or(0)
}
