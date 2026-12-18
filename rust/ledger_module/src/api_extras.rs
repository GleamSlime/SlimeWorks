use crate::files;
use crate::tags;
use crate::templates;
use crate::types::*;

fn json<T: serde::Serialize>(v: &T) -> Result<String, String> {
    serde_json::to_string(v).map_err(|e| format!("序列化失败: {}", e))
}

fn from_json<T: serde::de::DeserializeOwned>(s: &str, what: &str) -> Result<T, String> {
    serde_json::from_str(s).map_err(|e| format!("解析{}失败: {}", what, e))
}

// ── 标签与分组 ───────────────────────────────────────────────────────────────

pub fn ledger_list_tag_groups() -> Result<String, String> {
    json(&tags::list_tag_groups().map_err(|e| e.to_string())?)
}

pub fn ledger_list_tags(group_id: i64) -> Result<String, String> {
    json(&tags::list_tags(group_id).map_err(|e| e.to_string())?)
}

pub fn ledger_upsert_tag_group(group_json: String) -> Result<i64, String> {
    let group: TagGroup = from_json(&group_json, "标签分组")?;
    tags::upsert_tag_group(&group).map_err(|e| e.to_string())
}

pub fn ledger_delete_tag_group(id: i64) -> Result<String, String> {
    tags::delete_tag_group(id).map_err(|e| e.to_string())
}

pub fn ledger_upsert_tag(tag_json: String) -> Result<i64, String> {
    let tag: Tag = from_json(&tag_json, "标签")?;
    tags::upsert_tag(&tag).map_err(|e| e.to_string())
}

pub fn ledger_upsert_tag_by_name(name: String, group_id: i64) -> Result<String, String> {
    json(&tags::upsert_tag_by_name(&name, group_id).map_err(|e| e.to_string())?)
}

pub fn ledger_delete_tag(id: i64) -> Result<String, String> {
    tags::delete_tag(id).map_err(|e| e.to_string())
}

pub fn ledger_merge_tag(from_id: i64, to_id: i64) -> Result<String, String> {
    tags::merge_tag(from_id, to_id).map_err(|e| e.to_string())
}

// ── 记账模板 ─────────────────────────────────────────────────────────────────

pub fn ledger_list_tx_templates() -> Result<String, String> {
    json(&templates::list_templates().map_err(|e| e.to_string())?)
}

pub fn ledger_upsert_tx_template(template_json: String) -> Result<i64, String> {
    let tpl: TxTemplate = from_json(&template_json, "记账模板")?;
    templates::upsert_template(&tpl).map_err(|e| e.to_string())
}

pub fn ledger_delete_tx_template(id: i64) -> Result<String, String> {
    templates::delete_template(id).map_err(|e| e.to_string())
}

pub fn ledger_mark_template_used(id: i64) -> Result<(), String> {
    templates::mark_template_used(id).map_err(|e| e.to_string())
}

// ── 定时规则 ─────────────────────────────────────────────────────────────────

pub fn ledger_list_schedules() -> Result<String, String> {
    json(&templates::list_schedules().map_err(|e| e.to_string())?)
}

pub fn ledger_upsert_schedule(schedule_json: String) -> Result<i64, String> {
    let mut s: Schedule = from_json(&schedule_json, "定时规则")?;
    if s.repeat.trim().is_empty() {
        s.repeat = "monthly".to_string();
    }
    if s.time_of_day.trim().is_empty() {
        s.time_of_day = "09:00".to_string();
    }
    if s.day_of_month <= 0 {
        s.day_of_month = 1;
    }
    if s.weekday <= 0 {
        s.weekday = 1;
    }
    templates::upsert_schedule(&s).map_err(|e| e.to_string())
}

pub fn ledger_set_schedule_enabled(id: i64, enabled: bool) -> Result<(), String> {
    templates::set_schedule_enabled(id, enabled).map_err(|e| e.to_string())
}

pub fn ledger_delete_schedule(id: i64) -> Result<(), String> {
    templates::delete_schedule(id).map_err(|e| e.to_string())
}

pub fn ledger_run_due_schedules() -> Result<String, String> {
    let summary = templates::run_due_schedules().map_err(|e| e.to_string())?;
    json(&summary)
}

// ── 附件 ─────────────────────────────────────────────────────────────────────

pub fn ledger_list_attachments(tx_ids_json: String) -> Result<String, String> {
    let ids: Vec<i64> = if tx_ids_json.trim().is_empty() {
        Vec::new()
    } else {
        from_json(&tx_ids_json, "流水 id 列表")?
    };
    json(&files::list_attachments(&ids).map_err(|e| e.to_string())?)
}

pub fn ledger_add_attachment(
    tx_id: i64,
    file_name: String,
    mime_type: String,
    data_base64: String,
) -> Result<String, String> {
    let att = files::add_attachment(tx_id, &file_name, &mime_type, &data_base64)
        .map_err(|e| e.to_string())?;
    json(&att)
}

pub fn ledger_get_attachment(id: i64) -> Result<String, String> {
    let payload = files::get_attachment_payload(id).map_err(|e| e.to_string())?;
    json(&payload)
}

pub fn ledger_delete_attachment(id: i64) -> Result<(), String> {
    files::delete_attachment(id).map_err(|e| e.to_string())
}

// ── 备份记录 ─────────────────────────────────────────────────────────────────

pub fn ledger_list_backups() -> Result<String, String> {
    json(&files::list_backups().map_err(|e| e.to_string())?)
}

pub fn ledger_add_backup(backup_json: String) -> Result<i64, String> {
    let backup: BackupRecord = from_json(&backup_json, "备份记录")?;
    files::add_backup(&backup).map_err(|e| e.to_string())
}

pub fn ledger_delete_backup(id: i64) -> Result<(), String> {
    files::delete_backup(id).map_err(|e| e.to_string())
}

// ── 旧数据迁移 ───────────────────────────────────────────────────────────────

pub fn ledger_import_legacy(legacy_json: String) -> Result<String, String> {
    let summary = files::import_legacy(&legacy_json).map_err(|e| e.to_string())?;
    json(&summary)
}
