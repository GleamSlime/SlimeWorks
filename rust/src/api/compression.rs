//! 自适应压缩 FFI 面：只做薄封装，全部逻辑在 `compression_module`。
//!
//! 约定与 ledger/power_stats 一致：入参出参都是 snake_case 的 JSON 字符串。
//! 这里所有函数都是同步的——真正的扫描/转码在 Rust 后台线程执行，
//! FFI 调用本身只做校验、落库和查询，不会阻塞 UI isolate。

use flutter_rust_bridge::frb;
use serde_json::Value;

fn parse_params(params_json: &str) -> Result<Value, String> {
    let trimmed = params_json.trim();
    if trimmed.is_empty() {
        return Ok(Value::Null);
    }
    serde_json::from_str(trimmed).map_err(|e| format!("解析压缩参数失败: {}", e))
}

/// 全部压缩 FFI 出口的唯一入口：在这里统一兜 panic。
///
/// 压缩链路要吃外部目录、外部进程（ffmpeg/ffprobe）和解码参数，是最容易在深层
/// 触发 panic 的一块；panic 若穿过 FRB 胶水层，Dart 侧只能看到崩溃而不是错误码。
fn call(action: &str, params_json: &str) -> Result<String, String> {
    crate::panic_boundary::guard_blocking("压缩 FFI", || {
        let params = parse_params(params_json)?;
        let value = compression_module::api::dispatch(action, params)?;
        Ok(value.to_string())
    })?
}

// ── 生命周期 ─────────────────────────────────────────────────────────────────

/// 初始化：`data_dir` 是压缩数据目录（数据库落在其下的 compression.db）。
#[frb(sync)]
pub fn compression_init(data_dir: String) -> Result<String, String> {
    compression_module::api::init(&data_dir)
}

#[frb(sync)]
pub fn compression_is_ready() -> bool {
    compression_module::api::is_ready()
}

/// 应用正常退出时调用：停止调度并结束本模块启动的 FFmpeg 子进程。
#[frb(sync)]
pub fn compression_shutdown() {
    compression_module::api::shutdown();
}

// ── 能力与目录 ───────────────────────────────────────────────────────────────

#[frb(sync)]
pub fn compression_get_capabilities() -> Result<String, String> {
    call("compression_get_capabilities", "")
}

#[frb(sync)]
pub fn compression_add_directory(params_json: String) -> Result<String, String> {
    call("compression_add_directory", &params_json)
}

#[frb(sync)]
pub fn compression_update_directory(params_json: String) -> Result<String, String> {
    call("compression_update_directory", &params_json)
}

#[frb(sync)]
pub fn compression_remove_directory(directory_id: String) -> Result<String, String> {
    call(
        "compression_remove_directory",
        &serde_json::json!({ "directoryId": directory_id }).to_string(),
    )
}

#[frb(sync)]
pub fn compression_set_concurrency(concurrency: i64) -> Result<String, String> {
    call(
        "compression_set_concurrency",
        &serde_json::json!({ "concurrency": concurrency }).to_string(),
    )
}

// ── 状态与任务 ───────────────────────────────────────────────────────────────

#[frb(sync)]
pub fn compression_get_status(params_json: String) -> Result<String, String> {
    call("compression_get_status", &params_json)
}

#[frb(sync)]
pub fn compression_list_jobs(params_json: String) -> Result<String, String> {
    call("compression_list_jobs", &params_json)
}

#[frb(sync)]
pub fn compression_cancel_job(job_id: String) -> Result<String, String> {
    call(
        "compression_cancel_job",
        &serde_json::json!({ "jobId": job_id }).to_string(),
    )
}

#[frb(sync)]
pub fn compression_cancel_directory(directory_id: String) -> Result<String, String> {
    call(
        "compression_cancel_directory",
        &serde_json::json!({ "directoryId": directory_id }).to_string(),
    )
}

#[frb(sync)]
pub fn compression_list_delete_candidates(directory_id: String) -> Result<String, String> {
    call(
        "compression_list_delete_candidates",
        &serde_json::json!({ "directoryId": directory_id }).to_string(),
    )
}

#[frb(sync)]
pub fn compression_confirm_delete(params_json: String) -> Result<String, String> {
    call("compression_confirm_delete", &params_json)
}

#[frb(sync)]
pub fn compression_retry_job(job_id: String) -> Result<String, String> {
    call(
        "compression_retry_job",
        &serde_json::json!({ "jobId": job_id }).to_string(),
    )
}

#[frb(sync)]
pub fn compression_retry_directory(directory_id: String) -> Result<String, String> {
    call(
        "compression_retry_directory",
        &serde_json::json!({ "directoryId": directory_id }).to_string(),
    )
}

#[frb(sync)]
pub fn compression_clear_finished(directory_id: String) -> Result<String, String> {
    call(
        "compression_clear_finished",
        &serde_json::json!({ "directoryId": directory_id }).to_string(),
    )
}
