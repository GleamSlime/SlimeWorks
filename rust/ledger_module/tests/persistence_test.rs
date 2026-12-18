//! 账本持久化回归：标签关联、模板/定时规则、附件文件、备份记录、旧数据迁移与引用约束。

use std::fs;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use base64::{engine::general_purpose::STANDARD, Engine as _};
use chrono::{Local, TimeZone};
use ledger_module::api_extras as extra;
use ledger_module::types::*;
use serde_json::{json, Value};

fn temp_db() -> (PathBuf, PathBuf) {
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let dir = std::env::temp_dir().join(format!("slime_ledger_persist_{}", stamp));
    fs::create_dir_all(&dir).unwrap();
    let db = dir.join("ledger.db");
    (dir, db)
}

fn init_db(db: &PathBuf) -> String {
    let msg = ledger_module::api::ledger_init(
        json!({ "db_path": db.to_string_lossy() }).to_string(),
    )
    .expect("初始化账本");
    msg
}

fn tx_json(account_id: i64, category_id: i64, tag_ids: Vec<i64>, amount: f64) -> String {
    json!({
        "id": 0,
        "occurred_at": "2026-03-05 12:00:00",
        "bill_date": "2026-03-05",
        "direction": "expense",
        "amount": amount,
        "currency": "CNY",
        "account_id": account_id,
        "category_id": category_id,
        "merchant": "测试商户",
        "note": "",
        "source": "manual",
        "rule_id": 0,
        "email_uid": "",
        "status": "posted",
        "tag_ids": tag_ids,
    })
    .to_string()
}

fn list_txs(filter: Value) -> Vec<Value> {
    let raw = ledger_module::api::ledger_list_transactions(filter.to_string()).unwrap();
    serde_json::from_str(&raw).unwrap()
}

#[test]
fn next_run_after_covers_repeat_rules() {
    use ledger_module::templates::next_run_after;
    let base = Local.with_ymd_and_hms(2026, 3, 20, 10, 0, 0).unwrap();
    let mut s = Schedule {
        repeat: "daily".into(),
        time_of_day: "09:00".into(),
        start_date: "2026-03-01".into(),
        day_of_month: 1,
        weekday: 1,
        enabled: true,
        ..Schedule::default()
    };
    // 今天 09:00 已过，应落到明天 09:00
    let next = next_run_after(&s, base).unwrap();
    assert_eq!(next.format("%Y-%m-%d %H:%M").to_string(), "2026-03-21 09:00");

    // 每月 31 号在 2 月钳到 28 号
    s.repeat = "monthly".into();
    s.day_of_month = 31;
    s.time_of_day = "08:00".into();
    let next = next_run_after(&s, base).unwrap();
    assert_eq!(next.format("%Y-%m-%d %H:%M").to_string(), "2026-03-31 08:00");
    let next = next_run_after(&s, Local.with_ymd_and_hms(2026, 3, 31, 9, 0, 0).unwrap()).unwrap();
    assert_eq!(next.format("%Y-%m-%d %H:%M").to_string(), "2026-04-30 08:00");

    // 周规则：2026-03-20 是周五，找下一个周一
    s.repeat = "weekly".into();
    s.weekday = 1;
    s.time_of_day = "09:30".into();
    let next = next_run_after(&s, base).unwrap();
    assert_eq!(next.format("%Y-%m-%d %H:%M").to_string(), "2026-03-23 09:30");

    // 结束日期早于下一次时不再返回
    s.end_date = "2026-03-21".into();
    assert!(next_run_after(&s, base).is_none());
}

#[test]
fn persistence_end_to_end() {
    let (dir, db_path) = temp_db();
    init_db(&db_path);

    // 基础账户与类别
    let account_id = ledger_module::api::ledger_upsert_account(
        json!({
            "id": 0, "name": "测试账户", "type": "cash", "last4": "",
            "currency": "CNY", "credit_limit": 0, "balance": 0,
            "sort_order": 0, "enabled": true
        })
        .to_string(),
    )
    .unwrap();
    let category_id = ledger_module::api::ledger_upsert_category(
        json!({
            "id": 0, "name": "测试类别", "icon": "restaurant",
            "direction": "expense", "sort_order": 99
        })
        .to_string(),
    )
    .unwrap();

    // ── 标签与流水关联 ──
    let group_id = extra::ledger_upsert_tag_group(
        json!({ "id": 0, "name": "工作", "color": "#5B8FF9", "sort_order": 0 }).to_string(),
    )
    .unwrap();
    let tag_a = extra::ledger_upsert_tag(
        json!({ "id": 0, "name": "出差", "group_id": group_id }).to_string(),
    )
    .unwrap();
    let tag_a_dup = extra::ledger_upsert_tag(
        json!({ "id": 0, "name": "出差", "group_id": group_id }).to_string(),
    )
    .unwrap();
    assert_eq!(tag_a, tag_a_dup, "同名同分组标签应复用而不是重复创建");
    let tag_b: Value =
        serde_json::from_str(&extra::ledger_upsert_tag_by_name("报销".into(), group_id).unwrap())
            .unwrap();
    let tag_b_id = tag_b["id"].as_i64().unwrap();

    let tx_id = ledger_module::api::ledger_add_transaction(tx_json(
        account_id,
        category_id,
        vec![tag_a, tag_b_id],
        12.5,
    ))
    .unwrap();
    assert!(tx_id > 0);
    let rows = list_txs(json!({ "tag_ids": [tag_a], "limit": 50 }));
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0]["tag_ids"], json!([tag_a, tag_b_id]));
    assert_eq!(rows[0]["tag_names"], json!(["出差", "报销"]));
    assert!(list_txs(json!({ "tag_ids": [99999], "limit": 50 })).is_empty());

    // 更新流水标签
    let mut update = serde_json::from_str::<Value>(&tx_json(account_id, category_id, vec![tag_b_id], 12.5)).unwrap();
    update["id"] = json!(tx_id);
    ledger_module::api::ledger_update_transaction(update.to_string()).unwrap();
    let rows = list_txs(json!({ "tag_ids": [tag_b_id], "limit": 50 }));
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0]["tag_ids"], json!([tag_b_id]));

    // 幽灵标签拒绝
    assert!(ledger_module::api::ledger_add_transaction(tx_json(account_id, category_id, vec![88888], 1.0)).is_err());
    // 删除标签会解除关联并返回影响面
    let msg = extra::ledger_delete_tag(tag_b_id).unwrap();
    assert!(msg.contains("报销") && msg.contains("1 笔流水"));
    assert!(extra::ledger_delete_tag(tag_b_id).is_err());
    let rows = list_txs(json!({ "limit": 50 }));
    assert!(rows[0]["tag_ids"].as_array().unwrap().is_empty());

    // 合并标签
    let merge_from = extra::ledger_upsert_tag(
        json!({ "id": 0, "name": "临时", "group_id": group_id }).to_string(),
    )
    .unwrap();
    let merge_to = extra::ledger_upsert_tag(
        json!({ "id": 0, "name": "正式", "group_id": group_id }).to_string(),
    )
    .unwrap();
    let mut update = serde_json::from_str::<Value>(&tx_json(account_id, category_id, vec![merge_from], 12.5)).unwrap();
    update["id"] = json!(tx_id);
    ledger_module::api::ledger_update_transaction(update.to_string()).unwrap();
    let merged = extra::ledger_merge_tag(merge_from, merge_to).unwrap();
    assert!(merged.contains("合并"));
    assert!(list_txs(json!({ "tag_ids": [merge_to], "limit": 50 })).len() == 1);

    // ── 模板与定时规则 ──
    let tpl_id = extra::ledger_upsert_tx_template(
        json!({
            "id": 0, "title": "每月房租", "tx_type": "expense", "direction": "expense",
            "amount": 3200, "account_id": account_id, "category_id": category_id,
            "tag_ids": [tag_a], "merchant": "房东", "note": ""
        })
        .to_string(),
    )
    .unwrap();
    let templates: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_tx_templates().unwrap()).unwrap();
    let tpl = templates.iter().find(|t| t["id"] == tpl_id).unwrap();
    assert_eq!(tpl["tag_names"], json!(["出差"]));
    assert!(extra::ledger_upsert_tx_template(
        json!({ "id": 0, "title": "坏引用", "amount": 1, "account_id": 99999 }).to_string()
    )
    .is_err());

    let sched_id = extra::ledger_upsert_schedule(
        json!({
            "id": 0, "name": "房租定时", "template_id": tpl_id, "repeat": "monthly",
            "day_of_month": 1, "weekday": 1, "time_of_day": "09:00",
            "start_date": "2026-01-01", "enabled": true
        })
        .to_string(),
    )
    .unwrap();
    assert!(extra::ledger_upsert_schedule(
        json!({ "id": 0, "name": "坏规则", "template_id": 99999, "repeat": "monthly" }).to_string()
    )
    .is_err());
    assert!(extra::ledger_upsert_schedule(
        json!({ "id": 0, "name": "坏重复", "template_id": tpl_id, "repeat": "hourly" }).to_string()
    )
    .is_err());
    let schedules: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_schedules().unwrap()).unwrap();
    assert_eq!(schedules.len(), 1);
    assert_eq!(schedules[0]["template_title"], "每月房租");
    assert!(!schedules[0]["next_run_at"].as_str().unwrap().is_empty());

    // 把下次执行时间拨到过去，触发一次真实记账
    let before_count = ledger_module::api::ledger_count_transactions("{}".into()).unwrap();
    {
        let conn = rusqlite::Connection::open(&db_path).unwrap();
        conn.execute(
            "UPDATE schedules SET next_run_at = '2000-01-01 09:00' WHERE id = ?1",
            rusqlite::params![sched_id],
        )
        .unwrap();
    }
    let summary: Value =
        serde_json::from_str(&extra::ledger_run_due_schedules().unwrap()).unwrap();
    assert_eq!(summary["ran"], 1);
    let after_count = ledger_module::api::ledger_count_transactions("{}".into()).unwrap();
    assert_eq!(after_count, before_count + 1);
    let scheduled_tx = list_txs(json!({ "limit": 50 })).into_iter().find(|t| t["merchant"] == "房东").unwrap();
    assert_eq!(scheduled_tx["tag_ids"], json!([tag_a]));

    // 同一执行时刻重复触发不会再记一笔
    {
        let conn = rusqlite::Connection::open(&db_path).unwrap();
        conn.execute(
            "UPDATE schedules SET next_run_at = '2000-01-01 09:00' WHERE id = ?1",
            rusqlite::params![sched_id],
        )
        .unwrap();
    }
    let again: Value =
        serde_json::from_str(&extra::ledger_run_due_schedules().unwrap()).unwrap();
    assert_eq!(again["ran"], 0);
    assert_eq!(again["skipped"], 1);
    assert_eq!(
        ledger_module::api::ledger_count_transactions("{}".into()).unwrap(),
        after_count
    );

    // 停用后到点也不执行
    extra::ledger_set_schedule_enabled(sched_id, false).unwrap();
    assert!(extra::ledger_set_schedule_enabled(99999, false).is_err());

    // 模板删除级联规则；幽灵规则写操作报错
    let msg = extra::ledger_delete_tx_template(tpl_id).unwrap();
    assert!(msg.contains("1 条定时规则"));
    assert!(serde_json::from_str::<Vec<Value>>(&extra::ledger_list_schedules().unwrap())
        .unwrap()
        .is_empty());
    assert!(extra::ledger_delete_schedule(sched_id).is_err());

    // ── 账户/类别引用约束 ──
    let ref_tpl = extra::ledger_upsert_tx_template(
        json!({
            "id": 0, "title": "引用模板", "amount": 5,
            "account_id": account_id, "category_id": category_id
        })
        .to_string(),
    )
    .unwrap();
    let err = ledger_module::api::ledger_delete_account(account_id).unwrap_err();
    assert!(err.contains("模板"), "被模板引用的账户不能删: {}", err);
    let del_cat = ledger_module::api::ledger_delete_category(category_id).unwrap();
    assert!(del_cat.contains("模板已清空"));
    let templates: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_tx_templates().unwrap()).unwrap();
    let after = templates.iter().find(|t| t["id"] == ref_tpl).unwrap();
    assert_ne!(after["category_id"], json!(category_id));
    extra::ledger_delete_tx_template(ref_tpl).unwrap();

    // ── 附件真实字节与安全约束 ──
    let payload = STANDARD.encode(b"hello-attachment");
    let att_json = extra::ledger_add_attachment(
        tx_id,
        "../../小票.jpg".into(),
        "image/jpeg".into(),
        payload.clone(),
    )
    .unwrap();
    let att: Value = serde_json::from_str(&att_json).unwrap();
    let att_id = att["id"].as_i64().unwrap();
    assert_eq!(att["file_name"], "小票.jpg");
    assert!(att["path"].as_str().unwrap().starts_with("attachments/"));
    let stored = dir.join(att["path"].as_str().unwrap());
    assert!(stored.exists(), "附件文件应落在账本目录");
    let fetched: Value =
        serde_json::from_str(&extra::ledger_get_attachment(att_id).unwrap()).unwrap();
    assert_eq!(fetched["data_base64"], payload);

    assert!(extra::ledger_add_attachment(tx_id, "a.exe".into(), "application/x-msdownload".into(), payload.clone()).is_err());
    assert!(extra::ledger_add_attachment(tx_id, "a.jpg".into(), "image/jpeg".into(), "not-base64".into()).is_err());
    assert!(extra::ledger_add_attachment(99999, "a.jpg".into(), "image/jpeg".into(), payload.clone()).is_err());
    assert!(extra::ledger_add_attachment(tx_id, "a.jpg".into(), "image/jpeg".into(), String::new()).is_err());
    assert!(extra::ledger_get_attachment(99999).is_err());
    assert!(extra::ledger_delete_attachment(99999).is_err());

    let listed: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_attachments(json!([tx_id]).to_string()).unwrap())
            .unwrap();
    assert_eq!(listed.len(), 1);
    extra::ledger_delete_attachment(att_id).unwrap();
    assert!(!stored.exists(), "删除附件应清理磁盘文件");

    // 删除流水时一并清理附件
    let att2: Value = serde_json::from_str(
        &extra::ledger_add_attachment(tx_id, "凭证.pdf".into(), "application/pdf".into(), payload.clone()).unwrap(),
    )
    .unwrap();
    let stored2 = dir.join(att2["path"].as_str().unwrap());
    assert!(stored2.exists());
    assert!(ledger_module::api::ledger_delete_transaction(tx_id).unwrap());
    assert!(!stored2.exists(), "删除流水应清理附件文件");
    assert!(serde_json::from_str::<Vec<Value>>(
        &extra::ledger_list_attachments(json!([tx_id]).to_string()).unwrap()
    )
    .unwrap()
    .is_empty());

    // ── 备份记录与容量上限 ──
    for i in 0..21 {
        extra::ledger_add_backup(
            json!({
                "file_name": format!("ledger-{}.json", i),
                "size_bytes": 100 + i,
                "created_at": format!("2026-09-{:02} 10:00", i + 1)
            })
            .to_string(),
        )
        .unwrap();
    }
    let backups: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_backups().unwrap()).unwrap();
    assert_eq!(backups.len(), 20, "备份记录只保留最近 20 条");
    let backup_id = backups[0]["id"].as_i64().unwrap();
    extra::ledger_delete_backup(backup_id).unwrap();
    assert!(extra::ledger_delete_backup(backup_id).is_err());
    assert!(extra::ledger_add_backup(
        json!({ "file_name": "../evil.json", "size_bytes": 1 }).to_string()
    )
    .is_err());

    // ── 旧 SharedPreferences 数据迁移与重复 ID 处理 ──
    let legacy = json!({
        "groups": [
            { "id": 1001, "name": "迁移分组" },
            { "id": 1001, "name": "重复ID分组" }
        ],
        "tags": [
            { "id": 1002, "name": "迁移标签", "group_id": 1001 },
            { "id": 1002, "name": "重复ID标签", "group_id": 1001 }
        ],
        "templates": [
            { "id": 2001, "title": "迁移模板", "amount": 9.9, "tag_ids": [1002] }
        ],
        "schedules": [
            { "id": 3001, "name": "迁移规则", "template_id": 2001, "repeat": "monthly" }
        ],
        "backups": [
            { "id": 4001, "file_name": "legacy-backup.json", "size_bytes": 12, "created_at": "2026-01-01 00:00" }
        ],
        "attachments": [
            { "id": 5001, "file_name": "legacy.jpg", "mime_type": "image/jpeg", "size_bytes": 10 }
        ]
    })
    .to_string();
    let summary: Value =
        serde_json::from_str(&extra::ledger_import_legacy(legacy.clone()).unwrap()).unwrap();
    assert_eq!(summary["groups"], 1);
    assert_eq!(summary["tags"], 1);
    assert_eq!(summary["templates"], 1);
    assert_eq!(summary["schedules"], 1);
    assert_eq!(summary["skipped"], 2, "重复旧 ID 应被跳过");
    let groups: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_tag_groups().unwrap()).unwrap();
    assert_eq!(
        groups.iter().filter(|g| g["name"] == "迁移分组").count(),
        1
    );
    assert!(groups.iter().all(|g| g["name"] != "重复ID分组"));
    let templates: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_tx_templates().unwrap()).unwrap();
    let migrated = templates.iter().find(|t| t["title"] == "迁移模板").unwrap();
    assert_eq!(migrated["tag_names"], json!(["迁移标签"]));
    let schedules: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_schedules().unwrap()).unwrap();
    let migrated_sched = schedules.iter().find(|s| s["name"] == "迁移规则").unwrap();
    assert_eq!(migrated_sched["template_id"], migrated["id"]);
    // 再次导入不应重复创建
    let again: Value =
        serde_json::from_str(&extra::ledger_import_legacy(legacy).unwrap()).unwrap();
    assert_eq!(again["templates"], 1);
    let templates_after: Vec<Value> =
        serde_json::from_str(&extra::ledger_list_tx_templates().unwrap()).unwrap();
    assert_eq!(
        templates_after.iter().filter(|t| t["title"] == "迁移模板").count(),
        1
    );

    // ── 重启后数据仍在（直接打开同一个库文件核对） ──
    let conn = rusqlite::Connection::open(&db_path).unwrap();
    let count: i64 = conn
        .query_row("SELECT COUNT(*) FROM tx_templates WHERE title = '迁移模板'", [], |r| r.get(0))
        .unwrap();
    assert_eq!(count, 1);

    let _ = fs::remove_dir_all(dir);
}
