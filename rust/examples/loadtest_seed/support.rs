//! 压测 seed 的各业务模块样本写入逻辑（由 loadtest_seed.rs 引用）。
//!
//! 仅用于隔离目录内的压测数据准备，不编入 slime_node。

use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use base64::Engine as _;
use compression_module::store::jobs::{NewJob, ReusedOutput};
use compression_module::types::{DirectoryConfig, JobState, Preset, SourcePolicy, Stage};
use ledger_module::types::{Account, Category, EmailRule, Transaction};
use mijia_module::types::{MijiaDevice, MijiaSample};
use power_stats::types::PowerSample;
use serde_json::{json, Value};

/// 读取 manifest 中的必填绝对路径字段。
pub fn required_path(manifest: &Value, key: &str) -> Result<PathBuf, Box<dyn std::error::Error>> {
    let raw = manifest[key]
        .as_str()
        .ok_or_else(|| format!("manifest 缺少字段 {key}"))?;
    if !Path::new(raw).is_absolute() {
        return Err(format!("manifest 字段 {key} 必须是绝对路径: {raw}").into());
    }
    Ok(PathBuf::from(raw))
}

/// 校验目标路径位于隔离根内，防止压测写入生产目录。
pub fn ensure_within(child: &Path, root: &Path, what: &str) -> Result<(), Box<dyn std::error::Error>> {
    let child_canon = child.canonicalize().unwrap_or_else(|_| child.to_path_buf());
    let root_canon = root.canonicalize().unwrap_or_else(|_| root.to_path_buf());
    if !child_canon.starts_with(&root_canon) {
        return Err(format!(
            "{what} 不在隔离根内，拒绝写入: {} (root={})",
            child_canon.display(),
            root_canon.display()
        )
        .into());
    }
    Ok(())
}

/// 当前 Unix 秒，供模块采样时间轴使用。
pub fn unix_now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// 写入压缩模块的代表性终态任务，避免调度器在压测期间真的转码。
pub fn seed_compression(
    data_dir: &Path,
    compression_dir: &Path,
) -> Result<(String, String), Box<dyn std::error::Error>> {
    let store_dir =
        rust_lib_slime_works::node_server::get_app_data_path("compression");
    fs::create_dir_all(&store_dir)?;
    ensure_within(&store_dir, data_dir, "压缩存储目录")?;
    compression_module::store::init(&store_dir)
        .map_err(|e| format!("初始化压缩存储失败: {e}"))?;
    let config = DirectoryConfig {
        path: compression_dir.to_string_lossy().to_string(),
        preset: Preset::Quality,
        include_audio: true,
        include_video: true,
        resize_enabled: false,
        max_long_edge: 0,
        video_bitrate_bps: 0,
        source_policy: SourcePolicy::Keep,
    };
    let (directory, _) = compression_module::store::dirs::insert_directory(
        &config,
        &compression_dir.to_string_lossy(),
        "loadtest-batch",
    )
    .map_err(|e| format!("写入压缩目录失败: {e}"))?;
    compression_module::store::dirs::set_scan_state(&directory.id, "idle", "", 12, 48_000, 0)
        .map_err(|e| format!("更新压缩扫描状态失败: {e}"))?;

    let mut first_job = String::new();
    for index in 0..36i64 {
        let source_path = compression_dir.join(format!("clip_{:02}.wav", index % 12));
        let base_job = |reuse: Option<ReusedOutput>| NewJob {
            directory_id: directory.id.clone(),
            rel_path: format!("clip_{:02}.wav", index % 12),
            source_path: source_path.to_string_lossy().to_string(),
            source_size: 3200 + index * 13,
            source_mtime: 1_767_225_600 + index,
            source_fingerprint: format!("seed-fp-{index}"),
            probe_fingerprint: format!("seed-probe-{index}"),
            rule_fingerprint: "seed-rule-v2".to_string(),
            preset: "quality".to_string(),
            media_duration_ms: 50 + index,
            src_video_bitrate: 0,
            src_audio_bitrates: "128".to_string(),
            params_snapshot: String::new(),
            reuse,
        };
        let row = if index < 20 {
            compression_module::store::jobs::insert_job(base_job(Some(ReusedOutput {
                final_path: compression_dir
                    .join(format!("out_{index:02}.m4a"))
                    .to_string_lossy()
                    .to_string(),
                output_size: 1500 + index * 7,
                output_fingerprint: format!("seed-out-fp-{index}"),
                out_video_bitrate: 0,
                out_audio_bitrates: "96".to_string(),
            })))
            .map_err(|e| format!("写入压缩完成任务失败: {e}"))?
        } else {
            let state = match index % 4 {
                0 => JobState::Skipped,
                1 => JobState::Failed,
                2 => JobState::Cancelled,
                _ => JobState::NeedsAttention,
            };
            let (code, msg) = match state {
                JobState::Skipped => ("", "无需压缩"),
                JobState::Failed => ("encode_failed", "示例失败任务"),
                JobState::Cancelled => ("", "用户取消"),
                _ => ("probe_failed", "示例待处理任务"),
            };
            let inserted = compression_module::store::jobs::insert_job(base_job(None))
                .map_err(|e| format!("写入压缩任务失败: {e}"))?;
            compression_module::store::jobs::update_state(
                &inserted.id,
                state,
                Stage::Done,
                code,
                msg,
            )
            .map_err(|e| format!("更新压缩任务状态失败: {e}"))?;
            inserted
        };
        if index < 3 {
            compression_module::store::jobs::set_delete_state(&row.id, "pending", "")
                .map_err(|e| format!("设置待删除确认状态失败: {e}"))?;
        }
        if first_job.is_empty() {
            first_job = row.id;
        }
    }
    Ok((directory.id, first_job))
}

/// 写入 Markdown 文件夹、文档、图片与分块上传附件样本。
pub fn seed_markdown(
    data_dir: &Path,
    image_path: &Path,
) -> Result<Value, Box<dyn std::error::Error>> {
    let root = rust_lib_slime_works::node_server::get_app_data_path("markdown");
    fs::create_dir_all(&root)?;
    ensure_within(&root, data_dir, "Markdown 数据目录")?;
    markdown_module::init(root.to_string_lossy().to_string())
        .map_err(|e| format!("初始化 Markdown 失败: {e}"))?;
    let action = |name: &str, params: Value| -> Result<Value, Box<dyn std::error::Error>> {
        markdown_module::handle_action(name, params)
            .map_err(|e| format!("Markdown action {name} 失败: {e}").into())
    };
    let folder = action("markdown_create_folder", json!({"name": "压测文档"}))?;
    let folder_id = folder["folder"]["id"].as_str().unwrap_or("").to_string();
    let child = action(
        "markdown_create_folder",
        json!({"name": "子目录", "parent_id": folder_id}),
    )?;
    let child_id = child["folder"]["id"].as_str().unwrap_or("").to_string();
    let mut document_ids = Vec::new();
    for index in 0..6 {
        let target_folder = if index % 2 == 0 {
            folder_id.clone()
        } else {
            child_id.clone()
        };
        let created = action(
            "markdown_create_document",
            json!({"title": format!("压测笔记 {index:02}"), "folder_id": target_folder}),
        )?;
        let doc_id = created["document"]["id"].as_str().unwrap_or("").to_string();
        let saved = action(
            "markdown_save_document",
            json!({
                "id": doc_id,
                "base_version": 1,
                "content": format!("# 压测笔记 {index:02}\n\n这是用于 Markdown 读取压测的正文内容，包含搜索关键词。\n")
            }),
        )?;
        if saved["saved"].as_bool() == Some(false) {
            return Err("Markdown 文档保存冲突".into());
        }
        document_ids.push(doc_id);
    }
    let document_id = document_ids.first().cloned().unwrap_or_default();
    let image_bytes = fs::read(image_path)?;
    let image_b64 = base64::engine::general_purpose::STANDARD.encode(&image_bytes);
    let image = action(
        "markdown_upload_image",
        json!({"document_id": document_id, "content_base64": image_b64}),
    )?;
    let image_ref = image["ref"].as_str().unwrap_or("").to_string();

    // v2 分块上传一个非图片附件，供 download_chunk / asset_info 读取。
    let upload_bytes = b"loadtest markdown chunk payload\n".repeat(8);
    let upload = action(
        "markdown_upload_start",
        json!({
            "document_id": document_id,
            "file_name": "sample.txt",
            "size": upload_bytes.len()
        }),
    )?;
    let upload_id = upload["upload_id"].as_str().unwrap_or("").to_string();
    let encoded = base64::engine::general_purpose::STANDARD.encode(&upload_bytes);
    action(
        "markdown_upload_chunk",
        json!({"upload_id": upload_id, "offset": 0, "content_base64": encoded}),
    )?;
    let completed = action("markdown_upload_complete", json!({"upload_id": upload_id}))?;
    let asset_ref = completed["ref"]
        .as_str()
        .or_else(|| completed["asset"]["reference"].as_str())
        .unwrap_or("")
        .to_string();
    Ok(json!({
        "folder_id": folder_id,
        "child_folder_id": child_id,
        "document_id": document_id,
        "image_ref": image_ref,
        "asset_ref": asset_ref,
        "document_count": document_ids.len(),
    }))
}

/// 写入账本账户、分类、流水、规则、邮件与待确认记录。
pub fn seed_ledger(data_dir: &Path) -> Result<Value, Box<dyn std::error::Error>> {
    let db_path =
        rust_lib_slime_works::node_server::get_app_data_path("ledger/ledger.db");
    if let Some(parent) = db_path.parent() {
        fs::create_dir_all(parent)?;
    }
    ensure_within(&db_path, data_dir, "账本数据库")?;
    ledger_module::api::ledger_init(
        json!({"db_path": db_path.to_string_lossy().to_string()}).to_string(),
    )
    .map_err(|e| format!("初始化账本失败: {e}"))?;

    let account_id = ledger_module::storage::upsert_account(&Account {
        id: 0,
        name: "压测储蓄卡".to_string(),
        account_type: "debit_card".to_string(),
        last4: "8888".to_string(),
        currency: "CNY".to_string(),
        credit_limit: 0.0,
        balance: 12000.0,
        sort_order: 1,
        enabled: true,
        created_at: "2026-01-01T00:00:00Z".to_string(),
    })
    .map_err(|e| format!("写入账本账户失败: {e}"))?;
    let _ = ledger_module::storage::upsert_account(&Account {
        id: 0,
        name: "压测信用卡".to_string(),
        account_type: "credit_card".to_string(),
        last4: "6666".to_string(),
        currency: "CNY".to_string(),
        credit_limit: 50000.0,
        balance: -1200.0,
        sort_order: 2,
        enabled: true,
        created_at: "2026-01-01T00:00:00Z".to_string(),
    })
    .map_err(|e| format!("写入账本账户失败: {e}"))?;
    let category_id = ledger_module::storage::upsert_category(&Category {
        id: 0,
        name: "压测餐饮".to_string(),
        icon: "restaurant".to_string(),
        direction: "expense".to_string(),
        sort_order: 10,
        is_builtin: false,
    })
    .map_err(|e| format!("写入账本分类失败: {e}"))?;

    let merchants = ["压测咖啡", "示例超市", "通勤地铁", "在线书店"];
    let mut txs = Vec::new();
    for index in 0..180i64 {
        let day = 1 + (index % 28);
        let month = 9 + (index / 60) % 3;
        let bill_date = format!("2026-{month:02}-{day:02}");
        txs.push(Transaction {
            id: 0,
            occurred_at: format!("{bill_date}T12:{:02}:00Z", index % 60),
            bill_date,
            direction: if index % 11 == 0 { "income".to_string() } else { "expense".to_string() },
            amount: 12.5 + (index % 20) as f64 * 3.25,
            currency: "CNY".to_string(),
            account_id,
            category_id,
            merchant: merchants[(index as usize) % merchants.len()].to_string(),
            note: format!("压测流水 {index}"),
            source: "manual".to_string(),
            rule_id: 0,
            email_uid: String::new(),
            dedup_key: format!("seed-tx-{index}"),
            status: "posted".to_string(),
            created_at: "2026-10-01T08:00:00Z".to_string(),
            updated_at: "2026-10-01T08:00:00Z".to_string(),
            ..Default::default()
        });
    }
    ledger_module::storage::insert_transactions(&txs)
        .map_err(|e| format!("写入账本流水失败: {e}"))?;
    ledger_module::storage::remember_merchant("压测咖啡", category_id)
        .map_err(|e| format!("写入商户记忆失败: {e}"))?;

    let rule = EmailRule {
        id: 0,
        name: "压测账单邮件".to_string(),
        enabled: false,
        protocol: "imap".to_string(),
        host: "imap.example.com".to_string(),
        port: 993,
        use_ssl: true,
        username: "loadtest@example.com".to_string(),
        mailbox: "INBOX".to_string(),
        sender_match: "bill@example.com".to_string(),
        subject_match: "账单".to_string(),
        default_account_id: account_id,
        ..Default::default()
    };
    let rule_id = ledger_module::storage::upsert_email_rule(&rule)
        .map_err(|e| format!("写入收信规则失败: {e}"))?;
    ledger_module::storage::set_rule_secret_ref(rule_id, "loadtest-seed-secret-ref")
        .map_err(|e| format!("写入规则口令引用失败: {e}"))?;
    ledger_module::storage::record_email(
        rule_id,
        "seed-uid-1",
        "<seed-msg-1@example.com>",
        "bill@example.com",
        "2026年10月账单",
        "2026-10-18T08:00:00Z",
        "2026-10-18",
        1,
        false,
        None,
        None,
        &[],
        64,
    )
    .map_err(|e| format!("写入邮件记录失败: {e}"))?;
    let email_id = ledger_module::storage::list_pending_email(false, 10)
        .map_err(|e| format!("读取邮件记录失败: {e}"))?
        .first()
        .map(|email| email.id)
        .ok_or("示例邮件记录未生成")?;
    // 再写入一封已入账邮件，供 ledger_list_received_emails 读取。
    ledger_module::storage::record_email(
        rule_id,
        "seed-uid-applied",
        "<seed-msg-applied@example.com>",
        "bill@example.com",
        "2026年9月账单",
        "2026-09-18T08:00:00Z",
        "2026-09-18",
        2,
        true,
        None,
        None,
        &[],
        128,
    )
    .map_err(|e| format!("写入已入账邮件记录失败: {e}"))?;
    let mut pending_tx = Transaction {
        id: 0,
        occurred_at: "2026-10-18T08:05:00Z".to_string(),
        bill_date: "2026-10-18".to_string(),
        direction: "expense".to_string(),
        amount: 88.8,
        currency: "CNY".to_string(),
        account_id,
        category_id,
        merchant: "压测商户".to_string(),
        note: "待确认邮件流水".to_string(),
        source: "email".to_string(),
        rule_id,
        email_uid: "seed-uid-1".to_string(),
        dedup_key: "seed-pending-tx-1".to_string(),
        status: "pending".to_string(),
        created_at: "2026-10-18T08:05:00Z".to_string(),
        updated_at: "2026-10-18T08:05:00Z".to_string(),
        ..Default::default()
    };
    pending_tx.id = 0;
    let _pending_id = ledger_module::storage::insert_transaction(&pending_tx)
        .map_err(|e| format!("写入待确认流水失败: {e}"))?;
    let fetch_log = ledger_module::storage::begin_fetch_log(rule_id)
        .map_err(|e| format!("写入收信日志失败: {e}"))?;
    ledger_module::storage::finish_fetch_log(fetch_log, true, 1, 1, 0, "seed 抓取完成")
        .map_err(|e| format!("更新收信日志失败: {e}"))?;
    Ok(json!({
        "account_id": account_id,
        "category_id": category_id,
        "rule_id": rule_id,
        "email_id": email_id,
        "rule_password": true,
    }))
}

/// 写入音乐播放列表、本地/远程曲目、收藏、播放记录与均衡器预设。
pub fn seed_music(
    data_dir: &Path,
    music_dir: &Path,
    cue_path: &Path,
) -> Result<Value, Box<dyn std::error::Error>> {
    let db_path = db_module::paths::app_data_dir("SlimeWorks").join("music_player.db");
    ensure_within(&db_path, data_dir, "音乐数据库")?;
    music_player::api::initialize_db()
        .map_err(|e| format!("初始化音乐数据库失败: {e}"))?;
    let default_playlist = music_player::api::ensure_default_playlist()
        .map_err(|e| format!("创建默认播放列表失败: {e}"))?;
    let playlist = music_player::api::create_playlist("压测歌单".to_string())
        .map_err(|e| format!("创建播放列表失败: {e}"))?;
    let mut paths = Vec::new();
    for index in 0..10 {
        let path = music_dir.join(format!("song_{index:02}.wav"));
        if path.is_file() {
            paths.push(path.to_string_lossy().to_string());
        }
    }
    let imported = music_player::api::import_music_paths(playlist.id.clone(), paths)
        .map_err(|e| format!("导入音乐失败: {e}"))?;
    let mut item_id = imported.first().map(|item| item.id.clone()).unwrap_or_default();
    if imported.len() < 6 {
        let remote = music_player::api::add_remote_music_items(
            playlist.id.clone(),
            vec![
                music_player::types::RemoteMusicItem {
                    title: "压测网络曲目".to_string(),
                    url: "https://example.com/loadtest-track.mp3".to_string(),
                    duration_ms: Some(180_000),
                    track_number: Some(1),
                },
                music_player::types::RemoteMusicItem {
                    title: "压测网络曲目 2".to_string(),
                    url: "https://example.com/loadtest-track-2.mp3".to_string(),
                    duration_ms: Some(200_000),
                    track_number: Some(2),
                },
            ],
        )
        .map_err(|e| format!("写入网络曲目失败: {e}"))?;
        if item_id.is_empty() {
            item_id = remote.first().map(|item| item.id.clone()).unwrap_or_default();
        }
    }
    if !item_id.is_empty() {
        let _ = music_player::api::toggle_favorite(item_id.clone());
        let _ = music_player::api::record_play(item_id.clone());
    }
    let _ = default_playlist;
    music_player::api::save_eq_preset("压测均衡".to_string(), vec![0.0; 10])
        .map_err(|e| format!("写入均衡器预设失败: {e}"))?;
    Ok(json!({
        "playlist_id": playlist.id,
        "item_id": item_id,
        "cue_path": cue_path.to_string_lossy(),
    }))
}

/// 写入 Sentry 项目与代表性事件日志。
pub fn seed_sentry(data_dir: &Path) -> Result<Value, Box<dyn std::error::Error>> {
    let db_path =
        rust_lib_slime_works::node_server::get_app_data_path("sentry_log/sentry_log.redb");
    if let Some(parent) = db_path.parent() {
        fs::create_dir_all(parent)?;
    }
    ensure_within(&db_path, data_dir, "Sentry 数据文件")?;
    sentry_log::api::sentry_log_init(db_path.to_string_lossy().to_string())
        .map_err(|e| format!("初始化 Sentry 存储失败: {e}"))?;
    let project_id = "1".to_string();
    let mut first_event = String::new();
    for index in 0..160u32 {
        let event_id = format!("{:032x}", index + 1);
        let levels = ["info", "warning", "error", "debug"];
        let level = levels[(index as usize) % levels.len()];
        let event = json!({
            "event_id": event_id,
            "timestamp": format!("2026-12-{:02}T12:{:02}:{:02}Z", 1 + (index % 17), (index / 60) % 60, index % 60),
            "level": level,
            "logger": "loadtest",
            "culprit": "loadtest_seed",
            "transaction": "seed",
            "server_name": "loadtest-node",
            "environment": "loadtest",
            "platform": "other",
            "message": format!("压测日志事件 {index}"),
            "exception": {"values": [{"type": "LoadtestError", "value": format!("示例异常 {index}")}]},
            "tags": {"suite": "loadtest", "module": "sentry"},
            "extra": {"index": index}
        });
        sentry_log::api::sentry_log_store_raw_event(project_id.clone(), event.to_string())
            .map_err(|e| format!("写入 Sentry 事件失败: {e}"))?;
        if first_event.is_empty() {
            first_event = event_id;
        }
    }
    Ok(json!({"project_id": project_id, "event_id": first_event}))
}

/// 写入电力统计与米家自动化配置和采样，供只读状态/统计接口读取。
pub fn seed_automation(
    data_dir: &Path,
    media_root: &Path,
    data_base: &Path,
) -> Result<Value, Box<dyn std::error::Error>> {
    let now = unix_now();
    let meter_id = "lt-meter-001".to_string();
    let power_dir =
        rust_lib_slime_works::node_server::get_app_data_path("power_stats");
    fs::create_dir_all(&power_dir)?;
    ensure_within(&power_dir, data_dir, "电力统计目录")?;
    let power_db = power_dir.join("power_stats.db");
    power_stats::storage::init_db(&power_db.to_string_lossy())
        .map_err(|e| format!("初始化电力统计库失败: {e}"))?;
    for index in 0..180i64 {
        power_stats::storage::insert_sample(
            &meter_id,
            &PowerSample {
                timestamp: now - (180 - index) * 600,
                remaining_kwh: 100.0 - index as f64 * 0.12,
                remaining_yuan: 60.0 - index as f64 * 0.07,
                price: 0.6,
            },
        )
        .map_err(|e| format!("写入电力采样失败: {e}"))?;
    }
    fs::write(
        power_dir.join("node_config.json"),
        serde_json::to_string_pretty(&json!({
            "meter_id": meter_id,
            "enabled": false,
            "interval_secs": 60,
            "persist": true
        }))?,
    )?;

    let did = "lt-did-0001".to_string();
    let mijia_dir = rust_lib_slime_works::node_server::get_app_data_path("mijia");
    fs::create_dir_all(&mijia_dir)?;
    ensure_within(&mijia_dir, data_dir, "米家数据目录")?;
    let mijia_db = mijia_dir.join("mijia.db");
    mijia_module::storage::init_db(&mijia_db.to_string_lossy())
        .map_err(|e| format!("初始化米家库失败: {e}"))?;
    let devices = vec![MijiaDevice {
        did: did.clone(),
        name: "压测插座".to_string(),
        model: "cuco.plug.v2".to_string(),
        localip: "127.0.0.1".to_string(),
        home_id: "lt-home".to_string(),
        position: 1,
        supported: true,
    }];
    mijia_module::storage::kv_set(
        "devices_snapshot",
        &serde_json::to_string(&devices)?,
    )
    .map_err(|e| format!("写入米家设备快照失败: {e}"))?;
    for index in 0..180i64 {
        mijia_module::storage::insert_sample(
            &did,
            &MijiaSample {
                timestamp: now - (180 - index) * 600,
                power_w: 20.0 + (index % 15) as f64,
                cumulative_kwh: 12.5 + index as f64 * 0.02,
                today_kwh: 1.2 + index as f64 * 0.005,
                voltage: 220.0,
                current_a: 0.1,
                temperature: 36.0,
                switch_on: true,
            },
        )
        .map_err(|e| format!("写入米家采样失败: {e}"))?;
    }
    fs::write(
        mijia_dir.join("node_config.json"),
        serde_json::to_string_pretty(&json!({
            "username": "loadtest@example.com",
            "enabled": false,
            "interval_secs": 300,
            "persist": true
        }))?,
    )?;
    let _ = (media_root, data_base);
    Ok(json!({"power_meter_id": meter_id, "mijia_did": did}))
}

/// 写入桌面端游戏库样本（节点无对应远程 action，仅补齐 seed 数据）。
pub fn seed_game_library(
    data_dir: &Path,
    cover_path: &Path,
) -> Result<Value, Box<dyn std::error::Error>> {
    let db_path = rust_lib_slime_works::node_server::get_app_data_path("game_library.db");
    if let Some(parent) = db_path.parent() {
        fs::create_dir_all(parent)?;
    }
    ensure_within(&db_path, data_dir, "游戏库数据库")?;
    game_library::api::game_library_init(db_path.to_string_lossy().to_string())?;
    let runtime = tokio::runtime::Builder::new_current_thread()
        .build()
        .map_err(|e| format!("创建游戏库 seed runtime 失败: {e}"))?;
    runtime.block_on(async {
        use game_library::{Category, Game, GameProgress, PlaySession};
        let now = unix_now();
        let category = Category {
            id: "lt-game-category".to_string(),
            name: "压测分类".to_string(),
            emoji: "🎮".to_string(),
            is_system: false,
            game_count: 0,
            created_at: now,
        };
        game_library::api::game_library_upsert_category(category)
            .await
            .map_err(|e| format!("写入游戏分类失败: {e}"))?;
        let statuses = ["playing", "completed", "on_hold", "not_started"];
        for index in 0..12i64 {
            let game_id = format!("lt-game-{index:02}");
            let game = Game {
                id: game_id.clone(),
                name: format!("压测游戏 {index:02}"),
                cover_path: cover_path.to_string_lossy().to_string(),
                company: "Loadtest Studio".to_string(),
                summary: format!("用于游戏库 seed 的示例条目 {index}"),
                rating: 7.5 + (index % 3) as f64 * 0.5,
                release_date: "2026-01-01".to_string(),
                path: format!("/tmp/slime-loadtest-game-{index}.exe"),
                status: statuses[(index as usize) % statuses.len()].to_string(),
                created_at: now,
                updated_at: now,
                last_played_at: Some(now - index * 3600),
                total_play_time_sec: index * 1800,
                tags: vec!["压测".to_string(), "示例".to_string()],
                exe_paths: vec![format!("/tmp/slime-loadtest-game-{index}.exe")],
                game_dir: "/tmp".to_string(),
            };
            game_library::api::game_library_add_game(game)
                .await
                .map_err(|e| format!("写入游戏失败: {e}"))?;
            if index < 4 {
                game_library::api::game_library_add_game_to_category(
                    game_id.clone(),
                    "lt-game-category".to_string(),
                )
                .await
                .map_err(|e| format!("写入游戏分类关联失败: {e}"))?;
            }
            game_library::api::game_library_add_play_session(PlaySession {
                id: format!("lt-session-{index:02}"),
                game_id: game_id.clone(),
                start_time: now - index * 7200,
                end_time: now - index * 7200 + 1800,
                duration_sec: 1800,
            })
            .await
            .map_err(|e| format!("写入游戏时长失败: {e}"))?;
            game_library::api::game_library_upsert_progress(GameProgress {
                id: format!("lt-progress-{index:02}"),
                game_id: game_id.clone(),
                chapter: "第一章".to_string(),
                route: "示例路线".to_string(),
                note: "压测进度".to_string(),
                updated_at: now,
            })
            .await
            .map_err(|e| format!("写入游戏进度失败: {e}"))?;
        }
        game_library::api::game_library_toggle_favorite("lt-game-00".to_string(), true)
            .await
            .map_err(|e| format!("写入游戏收藏失败: {e}"))?;
        Ok::<(), Box<dyn std::error::Error>>(())
    })?;
    game_library::api::game_library_close();
    Ok(json!({"games": 12, "categories": 1, "play_sessions": 12, "progress": 12}))
}

/// 写入设备调试日志样本（复用公开 append 接口与节点同一日志根）。
pub fn seed_debug_logs(data_dir: &Path) -> Result<Value, Box<dyn std::error::Error>> {
    let log_base = data_dir.to_string_lossy().to_string();
    let _ = slime_logger::init_logger(&log_base);
    let device = json!({
        "id": "loadtest-pc-01",
        "name": "压测桌面端",
        "platform": "linux",
        "app_version": "0.0.0-loadtest"
    });
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    let mut events = Vec::new();
    for index in 0..120i64 {
        let levels = ["info", "warn", "error", "debug"];
        events.push(json!({
            "timestamp_ms": now_ms - (120 - index) * 1000,
            "level": levels[(index as usize) % levels.len()],
            "category": "loadtest",
            "message": format!("设备调试日志样本 {index}"),
        }));
    }
    let result = rust_lib_slime_works::node_server::debug_logs::append_from_params(json!({
        "device": device,
        "session": "seed-session",
        "events": events
    }))
    .map_err(|e| format!("写入调试日志失败: {e}"))?;
    let date = result["date"]
        .as_str()
        .map(str::to_string)
        .unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%d").to_string());
    Ok(json!({"device_id": "loadtest-pc-01", "date": date}))
}

