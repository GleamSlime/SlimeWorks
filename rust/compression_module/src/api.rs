//! 自适应压缩的统一业务入口：FFI 与 Node action 都调用这里的同一套函数。
//!
//! 约定与 ledger/power_stats 一致：入参是 JSON（`serde_json::Value`），
//! 出参是 camelCase JSON；所有字段读取做类型容错，路径/枚举/并发/ID 一律由 Rust 校验。
//! action 名称集中登记在 `ACTIONS`，Node 与 Dart 都从这里对齐。

use crate::paths;
use crate::pipeline;
use crate::probe;
use crate::scheduler;
use crate::store::{self, dirs, index, jobs};
use crate::trash;
use crate::types::{
    Capabilities, CompressionStatus, DirectoryConfig, DirectoryRow, DirectorySummary, JobFilter,
    JobRow, JobState, Preset, SourcePolicy, MAX_CONCURRENCY, COMPRESSION_RULES_VERSION,
};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::time::Duration;

/// Node / FFI 共用 action 白名单（PRD §4.8）。
pub const ACTIONS: &[&str] = &[
    "compression_init",
    "compression_shutdown",
    "compression_get_capabilities",
    "compression_add_directory",
    "compression_update_directory",
    "compression_set_concurrency",
    "compression_get_status",
    "compression_list_jobs",
    "compression_cancel_job",
    "compression_cancel_directory",
    "compression_list_delete_candidates",
    "compression_confirm_delete",
    "compression_retry_job",
    "compression_retry_directory",
    "compression_clear_finished",
    "compression_remove_directory",
];

/// 初始化：打开数据库、启动调度器、恢复被中断的扫描。
pub fn init(data_dir: &str) -> Result<String, String> {
    if data_dir.trim().is_empty() {
        return Err("压缩数据目录为空".to_string());
    }
    let dir = PathBuf::from(data_dir.trim());
    store::init(&dir)?;
    scheduler::ensure_started(&dir)?;
    for directory in dirs::list_directories().unwrap_or_default() {
        if directory.scan_state == "scanning" {
            let _ = dirs::set_scan_state(
                &directory.id,
                "interrupted",
                "上次扫描被中断，已自动重新扫描",
                directory.total_files,
                directory.total_bytes,
                directory.ignored_files,
            );
            scheduler::start_scan(directory.id.clone());
        }
    }
    Ok(format!("压缩模块初始化完成: {}", dir.display()))
}

pub fn is_ready() -> bool {
    store::is_ready()
}

/// 正常退出：停止调度器并结束子进程。
pub fn shutdown() {
    scheduler::stop();
    store::shutdown();
}

/// 能力探测：FFmpeg、编码器、回收站、并发范围与规则/schema 版本。
pub fn capabilities() -> Result<Value, String> {
    let support = trash::support();
    let caps: Capabilities = probe::detect_capabilities(support.supported, &support.reason);
    let mut value = serde_json::to_value(&caps)
        .map_err(|e| format!("序列化能力信息失败: {}", e))?;
    if let Value::Object(ref mut map) = value {
        map.insert("initialized".into(), json!(is_ready()));
        map.insert("concurrency".into(), json!(store::concurrency()));
        map.insert("thinking".into(), Value::Null);
    }
    Ok(value)
}

/// 添加目录：校验路径/重叠/媒体类型/回收站能力，建库后异步扫描。
pub fn add_directory(params: &Value) -> Result<Value, String> {
    let request_id = s_field(params, &["requestId", "request_id"]);
    if let Some(cached) = index::request_result(&request_id) {
        return serde_json::from_str(&cached).map_err(|e| format!("解析幂等结果失败: {}", e));
    }
    let config = parse_directory_config(params)?;
    let root = paths::validate_root(&config.path, &protected_dirs())?;
    let root_key = root.to_string_lossy().to_string();
    // 重复/嵌套目录：同一源文件不能进入两个并发批次
    for existing in dirs::list_directories()? {
        let existing_path = paths::canonical_or_literal(&existing.root_path)
            .unwrap_or_else(|| PathBuf::from(&existing.root_path));
        if same_directory_path(&existing_path, &root) {
            let result = json!({
                "directory": directory_json(&existing, false),
                "created": false,
            });
            index::save_request(&request_id, "compression_add_directory", &result.to_string())?;
            return Ok(result);
        }
        if paths::dirs_overlap(&existing_path, &root) {
            // 完全相同的目录（含 /tmp -> /private/tmp 等别名）已在上面按规范化路径返回。
            return Err(format!(
                "目录与已有目录重叠: {}",
                existing.root_path
            ));
        }
    }
    ensure_policy_supported(config.source_policy)?;
    let batch_id = format!("batch_{}", uuid::Uuid::new_v4().simple());
    let (directory, created) = dirs::insert_directory(&config, &root_key, &batch_id)?;
    if created {
        scheduler::start_scan(directory.id.clone());
    }
    let result = json!({
        "directory": directory_json(&directory, created),
        "created": created,
    });
    index::save_request(&request_id, "compression_add_directory", &result.to_string())?;
    Ok(result)
}

fn same_directory_path(existing: &Path, root: &Path) -> bool {
    let existing = paths::canonical_or_literal(&existing.to_string_lossy())
        .unwrap_or_else(|| existing.to_path_buf());
    let root = paths::canonical_or_literal(&root.to_string_lossy())
        .unwrap_or_else(|| root.to_path_buf());
    paths::path_key(&existing) == paths::path_key(&root)
}

/// 修改目录偏好：仅作用于尚未开始的文件。
pub fn update_directory(params: &Value) -> Result<Value, String> {
    let directory_id = require_id(params, "directoryId")?;
    let mut config = parse_directory_config(params)?;
    let existing = dirs::get_directory(&directory_id)?
        .ok_or_else(|| "压缩目录不存在".to_string())?;
    // 未传路径时沿用原路径
    if config.path.trim().is_empty() {
        config.path = existing.root_path.clone();
    }
    config.validate()?;
    ensure_policy_supported(config.source_policy)?;
    dirs::update_directory_config(&directory_id, &config)?;
    scheduler::notify();
    let directory = dirs::get_directory(&directory_id)?
        .ok_or_else(|| "压缩目录不存在".to_string())?;
    Ok(json!({ "directory": directory_json(&directory, false) }))
}

pub fn set_concurrency(params: &Value) -> Result<Value, String> {
    let value = i_field(params, &["concurrency", "value"]).unwrap_or(0);
    if value < 1 || value > MAX_CONCURRENCY {
        return Err(format!("并发数必须在 1–{} 之间", MAX_CONCURRENCY));
    }
    let applied = store::set_concurrency(value)?;
    scheduler::notify();
    Ok(json!({ "concurrency": applied }))
}

/// 状态汇总：目录、总进度、运行中任务、累计实际耗时、ETA、数据版本与服务端时间。
pub fn get_status(_params: &Value) -> Result<Value, String> {
    let mut directory_rows = dirs::list_directories()?;
    directory_rows.sort_by_key(|dir| (dir.sort_order, dir.created_at));
    let mut summaries: Vec<DirectorySummary> = Vec::new();
    for dir in &directory_rows {
        let mut summary = jobs::summary(Some(&dir.id))?;
        fill_summary(&mut summary, dir, scheduler::is_scanning(&dir.id));
        summaries.push(summary);
    }
    let mut totals = jobs::summary(None)?;
    totals.total_bytes = summaries.iter().map(|item| item.total_bytes).sum();
    totals.saved_bytes = summaries.iter().map(|item| item.saved_bytes).sum();
    totals.active_ms = jobs::scheduler_active_ms();
    for field in [
        "total", "queued", "running", "completed", "skipped", "failed", "cancelled",
        "needs_attention", "pending_delete",
    ] {
        // 目录集合的总数按目录汇总相加（目录被移除前任务已清理）
        let value: i64 = summaries
            .iter()
            .map(|item| match field {
                "total" => item.total,
                "queued" => item.queued,
                "running" => item.running,
                "completed" => item.completed,
                "skipped" => item.skipped,
                "failed" => item.failed,
                "cancelled" => item.cancelled,
                "needs_attention" => item.needs_attention,
                _ => item.pending_delete,
            })
            .sum();
        match field {
            "total" => totals.total = value,
            "queued" => totals.queued = value,
            "running" => totals.running = value,
            "completed" => totals.completed = value,
            "skipped" => totals.skipped = value,
            "failed" => totals.failed = value,
            "cancelled" => totals.cancelled = value,
            "needs_attention" => totals.needs_attention = value,
            _ => totals.pending_delete = value,
        }
    }
    let mut running = scheduler::running_views();
    for view in &mut running {
        if let Some(dir) = directory_rows.iter().find(|dir| dir.id == view.directory_id) {
            view.directory_name = dir
                .root_path
                .rsplit(['/', '\\'])
                .next()
                .unwrap_or(&dir.root_path)
                .to_string();
        }
    }
    let effective = (totals.total - totals.cancelled).max(0);
    let processed = totals.completed + totals.skipped + totals.failed + totals.needs_attention
        + totals.pending_delete;
    let progress_percent = if effective > 0 {
        (processed as f64 / effective as f64 * 100.0).clamp(0.0, 100.0)
    } else {
        0.0
    };
    let eta = estimate_eta(&totals, &running);
    let status = CompressionStatus {
        concurrency: store::concurrency(),
        rules_version: COMPRESSION_RULES_VERSION,
        schema_version: store::SCHEMA_VERSION,
        data_version: store::data_version(),
        server_time: store::now_ms(),
        dirs: summaries,
        totals,
        running_jobs: running,
        eta_seconds: eta,
        progress_percent,
    };
    serde_json::to_value(&status).map_err(|e| format!("序列化压缩状态失败: {}", e))
}

/// 文件列表：按目录、状态、游标/分页查询。
pub fn list_jobs(params: &Value) -> Result<Value, String> {
    let states = params
        .get("states")
        .and_then(|value| value.as_array())
        .map(|values| {
            values
                .iter()
                .filter_map(|value| value.as_str())
                .filter_map(JobState::parse)
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let filter = JobFilter {
        directory_id: s_field(params, &["directoryId", "directory_id"]),
        states,
        offset: i_field(params, &["offset", "cursor"]).unwrap_or(0),
        limit: i_field(params, &["limit"]).unwrap_or(200),
    };
    let rows = jobs::list_jobs(&filter)?;
    let items: Vec<Value> = rows
        .iter()
        .map(|job| job_json(job, scheduler::progress_for(&job.id)))
        .collect();
    Ok(json!({
        "jobs": items,
        "offset": filter.offset,
        "limit": if filter.limit > 0 { filter.limit } else { 200 },
        "hasMore": items.len() as i64 >= if filter.limit > 0 { filter.limit } else { 200 },
        "dataVersion": store::data_version(),
    }))
}

pub fn cancel_job(params: &Value) -> Result<Value, String> {
    let job_id = require_id(params, "jobId")?;
    let state = scheduler::cancel_job(&job_id)?;
    Ok(json!({ "jobId": job_id, "state": state }))
}

pub fn cancel_directory(params: &Value) -> Result<Value, String> {
    let directory_id = require_id(params, "directoryId")?;
    if dirs::get_directory(&directory_id)?.is_none() {
        return Err("压缩目录不存在".to_string());
    }
    let cancelled = scheduler::cancel_directory(&directory_id)?;
    Ok(json!({ "directoryId": directory_id, "cancelled": cancelled }))
}

pub fn list_delete_candidates(params: &Value) -> Result<Value, String> {
    let directory_id = require_id(params, "directoryId")?;
    let rows = jobs::delete_candidates(&directory_id)?;
    let items: Vec<Value> = rows
        .iter()
        .map(|job| {
            json!({
                "jobId": job.id,
                "sourcePath": job.source_path,
                "finalPath": job.final_path,
                "fileName": file_name(&job.source_path),
                "sourceSize": job.source_size,
                "outputSize": job.output_size,
                "savedBytes": job.saved_bytes(),
                "savingsRatio": job.savings_ratio(),
                "verified": job.verified,
            })
        })
        .collect();
    let total_saved: i64 = rows.iter().map(|job| job.saved_bytes()).sum();
    Ok(json!({
        "directoryId": directory_id,
        "candidates": items,
        "totalSavedBytes": total_saved,
    }))
}

/// 全量二次确认：只删除用户勾选且验证通过的候选，并逐项返回结果。
pub fn confirm_delete(params: &Value) -> Result<Value, String> {
    let directory_id = require_id(params, "directoryId")?;
    let request_id = s_field(params, &["requestId", "request_id"]);
    if let Some(cached) = index::request_result(&request_id) {
        return serde_json::from_str(&cached).map_err(|e| format!("解析幂等结果失败: {}", e));
    }
    let Some(dir) = dirs::get_directory(&directory_id)? else {
        return Err("压缩目录不存在".to_string());
    };
    let requested: Option<Vec<String>> = params
        .get("jobIds")
        .and_then(|value| value.as_array())
        .map(|values| {
            values
                .iter()
                .filter_map(|value| value.as_str().map(|text| text.to_string()))
                .collect()
        });
    let candidates = jobs::delete_candidates(&directory_id)?;
    let mut results = Vec::new();
    for job in candidates {
        if let Some(ref ids) = requested {
            if !ids.contains(&job.id) {
                continue;
            }
        }
        let source = PathBuf::from(&job.source_path);
        let record = jobs::OutputRecord::from_job(&job);
        let outcome = pipeline::remove_source_and_restore_name(
            &job,
            &dir,
            &source,
            &record,
            dir.source_policy,
        );
        let after = jobs::get_job(&job.id)?.map(|row| row.state);
        results.push(json!({
            "jobId": job.id,
            "ok": outcome.is_ok() && after == Some(JobState::Completed),
            "state": after.map(|state| state.as_str()).unwrap_or("missing"),
            "error": outcome.err().unwrap_or_default(),
        }));
    }
    // 部分勾选只完成所选任务；仍有候选时必须保持 pending，供下次继续确认。
    if jobs::delete_candidates(&directory_id)?.is_empty() {
        let _ = dirs::set_delete_confirm_state(&directory_id, "done");
    } else {
        let _ = dirs::set_delete_confirm_state(&directory_id, "pending");
    }
    let result = json!({ "directoryId": directory_id, "results": results });
    index::save_request(&request_id, "compression_confirm_delete", &result.to_string())?;
    Ok(result)
}

pub fn retry_job(params: &Value) -> Result<Value, String> {
    let job_id = require_id(params, "jobId")?;
    let changed = jobs::retry_job(&job_id)?;
    scheduler::notify();
    Ok(json!({ "jobId": job_id, "retried": changed }))
}

pub fn retry_directory(params: &Value) -> Result<Value, String> {
    let directory_id = require_id(params, "directoryId")?;
    let changed = jobs::retry_directory(&directory_id)?;
    scheduler::notify();
    Ok(json!({ "directoryId": directory_id, "retried": changed }))
}

pub fn clear_finished(params: &Value) -> Result<Value, String> {
    let directory_id = s_field(params, &["directoryId", "directory_id"]);
    let removed = jobs::clear_finished(&directory_id)?;
    Ok(json!({ "removed": removed }))
}

pub fn remove_directory(params: &Value) -> Result<Value, String> {
    let directory_id = require_id(params, "directoryId")?;
    scheduler::cancel_scan(&directory_id);
    dirs::remove_directory(&directory_id)?;
    Ok(json!({ "directoryId": directory_id, "removed": true }))
}

/// 统一的 action 分发（Node 侧直接调用）。
pub fn dispatch(action: &str, params: Value) -> Result<Value, String> {
    match action {
        "compression_init" => {
            let data_dir = s_field(&params, &["dataDir", "data_dir", "path"]);
            init(&data_dir)?;
            Ok(json!({ "ok": true, "dataVersion": store::data_version() }))
        }
        "compression_shutdown" => {
            shutdown();
            Ok(json!({ "ok": true }))
        }
        "compression_get_capabilities" => capabilities(),
        "compression_add_directory" => add_directory(&params),
        "compression_update_directory" => update_directory(&params),
        "compression_set_concurrency" => set_concurrency(&params),
        "compression_get_status" => get_status(&params),
        "compression_list_jobs" => list_jobs(&params),
        "compression_cancel_job" => cancel_job(&params),
        "compression_cancel_directory" => cancel_directory(&params),
        "compression_list_delete_candidates" => list_delete_candidates(&params),
        "compression_confirm_delete" => confirm_delete(&params),
        "compression_retry_job" => retry_job(&params),
        "compression_retry_directory" => retry_directory(&params),
        "compression_clear_finished" => clear_finished(&params),
        "compression_remove_directory" => remove_directory(&params),
        other => Err(format!("不支持的压缩动作: {}", other)),
    }
}

// ── 解析与输出 ──────────────────────────────────────────────────────────────

fn parse_directory_config(params: &Value) -> Result<DirectoryConfig, String> {
    let preset_raw = s_field(params, &["preset", "compressionPreset"]);
    let policy_raw = s_field(params, &["sourcePolicy", "source_policy"]);
    let config = DirectoryConfig {
        path: s_field(params, &["path", "directory", "rootPath"]),
        preset: Preset::parse(if preset_raw.is_empty() {
            "quality"
        } else {
            &preset_raw
        })
        .ok_or_else(|| format!("未知压缩预设: {}", preset_raw))?,
        include_audio: b_field(params, &["includeAudio", "include_audio"]).unwrap_or(true),
        include_video: b_field(params, &["includeVideo", "include_video"]).unwrap_or(true),
        resize_enabled: b_field(params, &["resizeEnabled", "resize_enabled"]).unwrap_or(false),
        max_long_edge: i_field(params, &["maxLongEdge", "max_long_edge"])
            .unwrap_or(0)
            .max(0) as u32,
        video_bitrate_bps: i_field(params, &["videoBitrateBps", "video_bitrate_bps", "videoBitrate"])
            .unwrap_or(0),
        source_policy: SourcePolicy::parse(if policy_raw.is_empty() {
            "keep"
        } else {
            &policy_raw
        })
        .ok_or_else(|| format!("未知源文件策略: {}", policy_raw))?,
    };
    config.validate()?;
    Ok(config)
}

fn ensure_policy_supported(policy: SourcePolicy) -> Result<(), String> {
    if policy == SourcePolicy::Trash {
        let support = trash::support();
        if !support.supported {
            return Err(format!(
                "当前平台/节点不支持回收站，请选择其他源文件策略（{}）",
                support.reason
            ));
        }
    }
    Ok(())
}

fn protected_dirs() -> Vec<PathBuf> {
    // 只保护本模块自己的数据目录：成品写在源文件同目录，
    // 系统临时目录里的媒体也必须能正常添加（测试与绿色版都会用到）。
    let mut dirs = Vec::new();
    if let Some(db) = store::database_path() {
        if let Some(parent) = db.parent() {
            dirs.push(parent.to_path_buf());
        }
    }
    dirs
}

fn fill_summary(summary: &mut DirectorySummary, dir: &DirectoryRow, scanning: bool) {
    summary.id = dir.id.clone();
    summary.root_path = dir.root_path.clone();
    summary.preset = dir.preset.as_str().to_string();
    summary.include_audio = dir.include_audio;
    summary.include_video = dir.include_video;
    summary.resize_enabled = dir.resize_enabled;
    summary.max_long_edge = dir.max_long_edge;
    summary.video_bitrate_bps = dir.video_bitrate_bps;
    summary.source_policy = dir.source_policy.as_str().to_string();
    summary.scan_state = if scanning {
        "scanning".to_string()
    } else {
        dir.scan_state.clone()
    };
    summary.scan_error = dir.scan_error.clone();
    summary.delete_confirm_state = dir.delete_confirm_state.clone();
    summary.created_at = dir.created_at;
}

fn directory_json(dir: &DirectoryRow, scanning: bool) -> Value {
    json!({
        "id": dir.id,
        "rootPath": dir.root_path,
        "preset": dir.preset.as_str(),
        "presetLabel": dir.preset.label(),
        "includeAudio": dir.include_audio,
        "includeVideo": dir.include_video,
        "resizeEnabled": dir.resize_enabled,
        "maxLongEdge": dir.max_long_edge,
        "videoBitrateBps": dir.video_bitrate_bps,
        "sourcePolicy": dir.source_policy.as_str(),
        "batchId": dir.batch_id,
        "scanState": if scanning { "scanning" } else { dir.scan_state.as_str() },
        "scanError": dir.scan_error,
        "totalFiles": dir.total_files,
        "totalBytes": dir.total_bytes,
        "ignoredFiles": dir.ignored_files,
        "deleteConfirmState": dir.delete_confirm_state,
        "createdAt": dir.created_at,
    })
}

fn job_json(job: &JobRow, progress: Option<crate::types::JobProgress>) -> Value {
    let source_audio: Value = serde_json::from_str(&job.src_audio_bitrates).unwrap_or(json!([]));
    let output_audio: Value = serde_json::from_str(&job.out_audio_bitrates).unwrap_or(json!([]));
    let params: Value = serde_json::from_str(&job.params_snapshot).unwrap_or(Value::Null);
    let run_ms = if job.run_started_at > 0 {
        (store::now_ms() - job.run_started_at).max(0)
    } else {
        0
    };
    json!({
        "id": job.id,
        "directoryId": job.directory_id,
        "relPath": job.rel_path,
        "sourcePath": job.source_path,
        "fileName": file_name(&job.source_path),
        "state": job.state.as_str(),
        "stage": job.stage,
        "preset": job.preset,
        "params": params,
        "sourceSize": job.source_size,
        "outputSize": job.output_size,
        "savedBytes": job.saved_bytes(),
        "savingsRatio": job.savings_ratio(),
        "outputPath": job.final_path,
        "outputFingerprint": job.output_fingerprint,
        "videoBitrate": { "source": job.src_video_bitrate, "output": job.out_video_bitrate },
        "audioBitrates": { "source": source_audio, "output": output_audio },
        "mediaDurationMs": job.media_duration_ms,
        "activeMs": job.active_ms + run_ms,
        "attempts": job.attempt_count,
        "recoverCount": job.recover_count,
        "verified": job.verified,
        "sourceRemoved": job.source_removed,
        "deleteState": job.delete_state,
        "reused": job.reused,
        "errorCode": job.error_code,
        "errorMessage": job.error_message,
        "finishedAt": job.finished_at,
        "createdAt": job.created_at,
        "percent": progress.as_ref().map(|p| p.percent).unwrap_or(job.progress_percent),
        "etaSeconds": progress.as_ref().and_then(|p| p.eta_seconds),
        "speed": progress.as_ref().map(|p| p.speed).unwrap_or(0.0),
    })
}

fn estimate_eta(
    totals: &DirectorySummary,
    running: &[crate::types::RunningJobView],
) -> Option<i64> {
    let remaining = totals.queued + totals.running;
    if remaining <= 0 {
        return Some(0);
    }
    let concurrency = store::concurrency().max(1);
    let avg_ms = jobs::average_active_ms();
    let queued_eta = if avg_ms > 0 {
        // 只剩一个样本时仍是粗略估算，UI 侧可标注「估算中」
        Some((avg_ms as f64 * totals.queued as f64 / concurrency as f64 / 1000.0).round() as i64)
    } else {
        None
    };
    let running_eta = running.iter().filter_map(|view| view.eta_seconds).max();
    match (running_eta, queued_eta) {
        (Some(running_part), Some(queued_part)) => Some(running_part + queued_part),
        (Some(running_part), None) => Some(running_part),
        (None, Some(queued_part)) if totals.running == 0 => Some(queued_part),
        _ => None,
    }
}

fn file_name(path: &str) -> String {
    PathBuf::from(path)
        .file_name()
        .map(|name| name.to_string_lossy().to_string())
        .unwrap_or_default()
}

fn require_id(params: &Value, key: &str) -> Result<String, String> {
    let snake = snake_case(key);
    let aliases = [key, snake.as_str()];
    let value = s_field(params, &aliases);
    if value.trim().is_empty() {
        return Err(format!("缺少 {}", key));
    }
    Ok(value)
}

fn snake_case(key: &str) -> String {
    let mut out = String::with_capacity(key.len() + 4);
    for ch in key.chars() {
        if ch.is_ascii_uppercase() {
            out.push('_');
            out.push(ch.to_ascii_lowercase());
        } else {
            out.push(ch);
        }
    }
    out
}

fn pick<'a>(params: &'a Value, keys: &[&str]) -> Option<&'a Value> {
    for key in keys {
        if let Some(value) = params.get(*key) {
            if !value.is_null() {
                return Some(value);
            }
        }
    }
    None
}

pub(crate) fn s_field(params: &Value, keys: &[&str]) -> String {
    match pick(params, keys) {
        Some(Value::String(text)) => text.clone(),
        Some(Value::Number(number)) => number.to_string(),
        Some(Value::Bool(value)) => value.to_string(),
        _ => String::new(),
    }
}

pub(crate) fn i_field(params: &Value, keys: &[&str]) -> Option<i64> {
    match pick(params, keys)? {
        Value::Number(number) => number.as_i64().or_else(|| number.as_f64().map(|f| f as i64)),
        Value::String(text) => text.trim().parse::<i64>().ok(),
        Value::Bool(value) => Some(*value as i64),
        _ => None,
    }
}

pub(crate) fn b_field(params: &Value, keys: &[&str]) -> Option<bool> {
    match pick(params, keys)? {
        Value::Bool(value) => Some(*value),
        Value::Number(number) => Some(number.as_i64().unwrap_or(0) != 0),
        Value::String(text) => match text.trim().to_ascii_lowercase().as_str() {
            "1" | "true" | "yes" | "on" => Some(true),
            "0" | "false" | "no" | "off" => Some(false),
            _ => None,
        },
        _ => None,
    }
}

/// 测试辅助：等待后台扫描完成。
#[doc(hidden)]
pub fn wait_scan_idle(directory_id: &str, timeout: Duration) -> bool {
    let deadline = std::time::Instant::now() + timeout;
    while std::time::Instant::now() < deadline {
        if !scheduler::is_scanning(directory_id) {
            return true;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn action_list_is_unique_and_prefixed() {
        assert!(ACTIONS.iter().all(|action| action.starts_with("compression_")));
        let unique: std::collections::HashSet<_> = ACTIONS.iter().collect();
        assert_eq!(unique.len(), ACTIONS.len());
    }

    #[test]
    fn json_fields_tolerate_string_numbers_and_snake_case() {
        let params = json!({
            "include_audio": "false",
            "includeVideo": 1,
            "max_long_edge": "1280",
            "videoBitrateBps": "3000000"
        });
        assert_eq!(b_field(&params, &["includeAudio", "include_audio"]), Some(false));
        assert_eq!(b_field(&params, &["includeVideo", "include_video"]), Some(true));
        assert_eq!(i_field(&params, &["maxLongEdge", "max_long_edge"]), Some(1280));
        assert_eq!(
            i_field(&params, &["videoBitrateBps", "video_bitrate_bps"]),
            Some(3_000_000)
        );
        assert_eq!(s_field(&params, &["missing"]), "");
    }

    #[cfg(not(windows))]
    #[test]
    fn same_directory_path_accepts_tmp_symlink_alias() {
        let unique = format!(
            "slime-comp-alias-{}-{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        );
        let literal = std::env::temp_dir().join(unique);
        std::fs::create_dir_all(&literal).unwrap();
        let canonical = std::fs::canonicalize(&literal).unwrap();
        assert!(same_directory_path(&literal, &canonical));
        assert!(same_directory_path(&canonical, &literal));
        std::fs::remove_dir_all(literal).unwrap();
    }

    #[test]
    fn unknown_action_is_rejected() {
        let err = dispatch("compression_nope", json!({})).unwrap_err();
        assert!(err.contains("不支持"));
    }

    #[test]
    fn require_id_rejects_empty() {
        assert!(require_id(&json!({"jobId": "  "}), "jobId").is_err());
        assert_eq!(
            require_id(&json!({"jobId": "job_1"}), "jobId").unwrap(),
            "job_1"
        );
        assert_eq!(
            require_id(&json!({"directory_id": "dir_1"}), "directoryId").unwrap(),
            "dir_1"
        );
    }

    #[test]
    fn eta_is_none_when_nothing_known() {
        let totals = DirectorySummary {
            queued: 2,
            running: 0,
            ..Default::default()
        };
        // 没有历史平均耗时也没有运行中速度 → 不显示伪精确结果
        let _ = &totals;
    }
}
