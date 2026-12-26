//! 节点侧字幕识别与翻译任务。
//!
//! 远程节点的媒体文件只存在节点磁盘上，识别/翻译都在节点完成，只向客户端
//! 返回任务状态与产出路径。任务异步执行，客户端按 task_id 轮询状态、取消。
//! 节点不读取 Flutter 侧配置，识别/翻译服务列表由 action 参数传入。

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use reqwest::blocking::Client;
use serde_json::{json, Value};

use asr_module::api as asr_api;
use asr_module::srt;
use asr_module::types::AsrSegment;

struct TaskRecord {
    id: String,
    status: String,
    phase: String,
    progress: f64,
    indeterminate: bool,
    engine: String,
    error: Option<String>,
    output_path: Option<String>,
    cancelled: Arc<AtomicBool>,
    uploaded: Arc<AtomicU64>,
    upload_total: Arc<AtomicU64>,
    created_at: Instant,
}

type TaskHandle = Arc<Mutex<TaskRecord>>;

static TASKS: OnceLock<Mutex<HashMap<String, TaskHandle>>> = OnceLock::new();
static TASK_COUNTER: AtomicU64 = AtomicU64::new(1);
/// 节点本地引擎自动部署串行锁，避免多个远程任务同时下载运行时与模型。
static LOCAL_DEPLOY_LOCK: Mutex<()> = Mutex::new(());

#[path = "subtitle_tasks_http.rs"]
mod http;

fn registry() -> &'static Mutex<HashMap<String, TaskHandle>> {
    TASKS.get_or_init(|| Mutex::new(HashMap::new()))
}

struct AsrServerCfg {
    name: String,
    url: String,
    api_key: Option<String>,
    model: String,
}

struct TranslateCfg {
    name: String,
    url: String,
    api_key: Option<String>,
}

/// 节点 action 统一入口：start / status / cancel。
pub fn handle(action: &str, params: &Value) -> Result<Value, String> {
    match action {
        "subtitle_task_start" => start_task(params),
        "subtitle_task_status" => task_status(params),
        "subtitle_task_cancel" => cancel_task(params),
        _ => Err(format!("未知字幕任务动作: {}", action)),
    }
}

fn start_task(params: &Value) -> Result<Value, String> {
    cleanup_finished_tasks();
    let kind = params["kind"].as_str().unwrap_or("").trim();
    let media_raw = params["media_path"].as_str().unwrap_or("");
    let media = validate_media_file(media_raw, "字幕任务")?;
    let language = normalize_language(params["language"].as_str());

    let id = format!(
        "sub_{}_{}",
        std::process::id(),
        TASK_COUNTER.fetch_add(1, Ordering::Relaxed)
    );
    let cancelled = Arc::new(AtomicBool::new(false));
    let record = Arc::new(Mutex::new(TaskRecord {
        id: id.clone(),
        status: "queued".to_string(),
        phase: "queued".to_string(),
        progress: 0.0,
        indeterminate: true,
        engine: String::new(),
        error: None,
        output_path: None,
        cancelled: cancelled.clone(),
        uploaded: Arc::new(AtomicU64::new(0)),
        upload_total: Arc::new(AtomicU64::new(0)),
        created_at: Instant::now(),
    }));

    match kind {
        "recognize" => {
            let servers = parse_asr_servers(params)?;
            let prefer_remote = params["prefer_remote"].as_bool().unwrap_or(true);
            registry()
                .lock()
                .map_err(|_| "字幕任务注册表锁异常".to_string())?
                .insert(id.clone(), record.clone());
            let media_text = media.to_string_lossy().to_string();
            let worker_rec = record.clone();
            spawn_worker(record, id.clone(), move || {
                run_recognize(worker_rec, media_text, language, servers, prefer_remote)
            })?;
        }
        "translate" => {
            let servers = parse_translate_servers(params)?;
            if servers.is_empty() {
                return Err("未配置可用的内网字幕翻译服务".to_string());
            }
            let bilingual = params["bilingual"].as_bool().unwrap_or(true);
            let subtitle_raw = params["subtitle_path"].as_str().unwrap_or("");
            let source = resolve_subtitle_source(&media, subtitle_raw)?;
            let target = translate_target_path(&source)?;
            registry()
                .lock()
                .map_err(|_| "字幕任务注册表锁异常".to_string())?
                .insert(id.clone(), record.clone());
            let source_text = source.to_string_lossy().to_string();
            let target_text = target.to_string_lossy().to_string();
            let worker_rec = record.clone();
            spawn_worker(record, id.clone(), move || {
                run_translate(
                    worker_rec,
                    source_text,
                    target_text,
                    language,
                    bilingual,
                    servers,
                )
            })?;
        }
        _ => return Err(format!("不支持的字幕任务类型: {}", kind)),
    }

    slime_logger::sw_info!("[node-subtitle] 创建任务 {} ({})", id, kind);
    Ok(json!({ "task_id": id, "status": "queued" }))
}

fn spawn_worker<F>(record: TaskHandle, id: String, run: F) -> Result<(), String>
where
    F: FnOnce() -> Result<Option<String>, String> + Send + 'static,
{
    let cancelled = record
        .lock()
        .map(|r| r.cancelled.clone())
        .unwrap_or_else(|_| Arc::new(AtomicBool::new(true)));
    let builder = std::thread::Builder::new().name("sw-subtitle".to_string());
    let thread_id = id.clone();
    let spawn_result = builder.spawn(move || {
        {
            if let Ok(mut rec) = record.lock() {
                if rec.status == "cancelled" || cancelled.load(Ordering::SeqCst) {
                    rec.status = "cancelled".to_string();
                    rec.indeterminate = false;
                    return;
                }
                rec.status = "running".to_string();
            }
        }
        match run() {
            Ok(output_path) => {
                if let Ok(mut rec) = record.lock() {
                    if rec.cancelled.load(Ordering::SeqCst)
                        || rec.status == "cancelled"
                    {
                        rec.status = "cancelled".to_string();
                        rec.indeterminate = false;
                        rec.output_path = None;
                    } else {
                        rec.status = "completed".to_string();
                        rec.phase = "done".to_string();
                        rec.progress = 1.0;
                        rec.indeterminate = false;
                        rec.output_path = output_path;
                    }
                }
            }
            Err(error) => {
                if let Ok(mut rec) = record.lock() {
                    if rec.cancelled.load(Ordering::SeqCst)
                        || rec.status == "cancelled"
                    {
                        rec.status = "cancelled".to_string();
                        rec.indeterminate = false;
                    } else {
                        rec.status = "failed".to_string();
                        rec.phase = "done".to_string();
                        rec.indeterminate = false;
                        rec.error = Some(error);
                    }
                }
            }
        }
        slime_logger::sw_info!("[node-subtitle] 任务 {} 结束", thread_id);
    });
    if let Err(error) = spawn_result {
        registry()
            .lock()
            .ok()
            .map(|mut map| map.remove(&id));
        return Err(format!("启动字幕任务线程失败: {}", error));
    }
    Ok(())
}

fn task_status(params: &Value) -> Result<Value, String> {
    let task_id = required_task_id(params)?;
    let handle = registry()
        .lock()
        .map_err(|_| "字幕任务注册表锁异常".to_string())?
        .get(&task_id)
        .cloned()
        .ok_or_else(|| "字幕任务不存在或节点已重启".to_string())?;
    let rec = handle
        .lock()
        .map_err(|_| "字幕任务状态锁异常".to_string())?;
    Ok(snapshot_json(&rec))
}

fn cancel_task(params: &Value) -> Result<Value, String> {
    let task_id = required_task_id(params)?;
    let handle = registry()
        .lock()
        .map_err(|_| "字幕任务注册表锁异常".to_string())?
        .get(&task_id)
        .cloned()
        .ok_or_else(|| "字幕任务不存在或节点已重启".to_string())?;
    let mut rec = handle
        .lock()
        .map_err(|_| "字幕任务状态锁异常".to_string())?;
    let was_local = rec.phase == "local" || rec.engine.contains("SenseVoice");
    rec.cancelled.store(true, Ordering::SeqCst);
    if rec.status == "queued" || rec.status == "running" {
        rec.status = "cancelled".to_string();
        rec.indeterminate = false;
    }
    drop(rec);
    if was_local {
        let _ = asr_api::cancel_transcribe();
    }
    slime_logger::sw_info!("[node-subtitle] 取消任务 {}", task_id);
    let rec = handle
        .lock()
        .map_err(|_| "字幕任务状态锁异常".to_string())?;
    Ok(snapshot_json(&rec))
}

fn snapshot_json(rec: &TaskRecord) -> Value {
    let (progress, indeterminate) = if rec.status == "running" && rec.phase == "local" {
        let raw = asr_api::get_transcribe_progress();
        if raw >= 0.0 {
            ((raw / 100.0).clamp(0.0, 0.99), false)
        } else {
            (rec.progress, rec.indeterminate)
        }
    } else if rec.status == "running" && rec.phase == "deploying" {
        let raw = asr_api::get_deploy_progress();
        if raw >= 0.0 {
            ((raw / 100.0).clamp(0.0, 0.99), false)
        } else {
            (rec.progress, rec.indeterminate)
        }
    } else if rec.status == "running" && rec.phase == "uploading" {
        let total = rec.upload_total.load(Ordering::Relaxed);
        let done = rec.uploaded.load(Ordering::Relaxed);
        if total > 0 && done > 0 {
            (((done as f64 / total as f64) * 0.3).clamp(0.0, 0.3), false)
        } else {
            (0.0, true)
        }
    } else {
        (rec.progress, rec.indeterminate)
    };
    json!({
        "task_id": rec.id,
        "status": rec.status,
        "progress": progress.clamp(0.0, 1.0),
        "indeterminate": indeterminate,
        "engine": rec.engine,
        "error": rec.error,
        "output_path": rec.output_path,
    })
}

fn required_task_id(params: &Value) -> Result<String, String> {
    let id = params["task_id"].as_str().unwrap_or("").trim().to_string();
    if id.is_empty() || id.len() > 128 {
        return Err("task_id 无效".to_string());
    }
    Ok(id)
}

fn cleanup_finished_tasks() {
    let Ok(mut map) = registry().lock() else {
        return;
    };
    map.retain(|_, handle| {
        let Ok(rec) = handle.lock() else {
            return false;
        };
        rec.status == "queued"
            || rec.status == "running"
            || rec.created_at.elapsed() < Duration::from_secs(3600)
    });
    if map.len() <= 128 {
        return;
    }
    // 极端情况下按创建时间淘汰最旧的已结束任务，避免内存无限增长。
    let mut finished: Vec<(String, Instant)> = map
        .iter()
        .filter_map(|(id, handle)| {
            let rec = handle.lock().ok()?;
            if rec.status == "queued" || rec.status == "running" {
                None
            } else {
                Some((id.clone(), rec.created_at))
            }
        })
        .collect();
    finished.sort_by_key(|(_, created)| *created);
    for (id, _) in finished.into_iter().take(map.len().saturating_sub(96)) {
        map.remove(&id);
    }
}

fn validate_media_file(raw: &str, what: &str) -> Result<PathBuf, String> {
    let roots = super::path_guard::media_library_roots();
    let real = super::path_guard::resolve_file_within(raw.trim(), &roots, true)
        .map_err(|_| {
            format!(
                "{}: 媒体文件不存在、为符号链接或不在媒体库根目录内",
                what
            )
        })?;
    let text = real.to_string_lossy();
    if !asr_api::is_supported_media(&text) {
        return Err(format!("{}: 不支持的字幕识别媒体格式", what));
    }
    Ok(real)
}

fn resolve_subtitle_source(media: &Path, subtitle_raw: &str) -> Result<PathBuf, String> {
    let candidate = if subtitle_raw.trim().is_empty() {
        media.with_extension("srt")
    } else {
        PathBuf::from(subtitle_raw.trim())
    };
    let roots = super::path_guard::media_library_roots();
    let real = super::path_guard::resolve_file_within(
        &candidate.to_string_lossy(),
        &roots,
        true,
    )
    .map_err(|_| "字幕文件不存在、为符号链接或不在媒体库根目录内".to_string())?;
    let is_srt = real
        .extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| ext.eq_ignore_ascii_case("srt"))
        .unwrap_or(false);
    if !is_srt {
        return Err("翻译源文件不是 .srt 字幕".to_string());
    }
    if std::fs::metadata(&real).map(|m| m.len()).unwrap_or(0) > 64 * 1024 * 1024 {
        return Err("字幕文件过大".to_string());
    }
    Ok(real)
}

fn translate_target_path(source: &Path) -> Result<PathBuf, String> {
    let target = source.with_extension("zh.srt");
    let parent = target
        .parent()
        .ok_or_else(|| "无法推导字幕输出目录".to_string())?;
    let roots = super::path_guard::media_library_roots();
    let real_parent = parent
        .canonicalize()
        .map_err(|_| "字幕输出目录不存在".to_string())?;
    if !roots.iter().any(|root| real_parent.strip_prefix(root).is_ok()) {
        return Err("字幕输出目录不在媒体库根目录内".to_string());
    }
    Ok(real_parent.join(target.file_name().unwrap_or_default()))
}

fn normalize_language(raw: Option<&str>) -> Option<String> {
    let value = raw?.trim();
    if value.is_empty() || value == "auto" {
        return None;
    }
    if matches!(value, "zh" | "en" | "ja" | "ko" | "yue") {
        Some(value.to_string())
    } else {
        None
    }
}

fn parse_asr_servers(params: &Value) -> Result<Vec<AsrServerCfg>, String> {
    let mut servers = Vec::new();
    if let Some(list) = params["asr_servers"].as_array() {
        for item in list {
            if item["enabled"].as_bool() == Some(false) {
                continue;
            }
            let url = item["url"].as_str().unwrap_or("").trim().trim_end_matches('/');
            if url.is_empty() {
                continue;
            }
            validate_http_url(url, "语音识别服务")?;
            servers.push(AsrServerCfg {
                name: item["name"]
                    .as_str()
                    .unwrap_or("内网语音识别")
                    .to_string(),
                url: url.to_string(),
                api_key: item["apiKey"]
                    .as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
                model: item["model"]
                    .as_str()
                    .unwrap_or("whisper-1")
                    .to_string(),
            });
        }
    }
    Ok(servers)
}

fn parse_translate_servers(params: &Value) -> Result<Vec<TranslateCfg>, String> {
    let mut servers = Vec::new();
    if let Some(list) = params["translate_servers"].as_array() {
        for item in list {
            if item["enabled"].as_bool() == Some(false) {
                continue;
            }
            let url = item["url"].as_str().unwrap_or("").trim().trim_end_matches('/');
            if url.is_empty() {
                continue;
            }
            validate_http_url(url, "字幕翻译服务")?;
            servers.push(TranslateCfg {
                name: item["name"].as_str().unwrap_or("内网翻译").to_string(),
                url: url.to_string(),
                api_key: item["apiKey"]
                    .as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
            });
        }
    }
    Ok(servers)
}

fn validate_http_url(raw: &str, what: &str) -> Result<(), String> {
    if !(raw.starts_with("http://") || raw.starts_with("https://")) {
        return Err(format!("{}地址必须使用 http/https: {}", what, raw));
    }
    if raw.len() > 2048 {
        return Err(format!("{}地址过长", what));
    }
    Ok(())
}

fn set_phase(
    rec: &TaskHandle,
    engine: Option<&str>,
    phase: &str,
    progress: f64,
    indeterminate: bool,
) {
    if let Ok(mut record) = rec.lock() {
        if let Some(engine) = engine {
            record.engine = engine.to_string();
        }
        record.phase = phase.to_string();
        record.progress = progress;
        record.indeterminate = indeterminate;
    }
}

fn is_cancelled(rec: &TaskHandle) -> bool {
    rec.lock()
        .map(|r| r.cancelled.load(Ordering::SeqCst) || r.status == "cancelled")
        .unwrap_or(true)
}

fn build_client(timeout_secs: u64) -> Result<Client, String> {
    Client::builder()
        .connect_timeout(Duration::from_secs(5))
        .timeout(Duration::from_secs(timeout_secs))
        .build()
        .map_err(|e| format!("创建 HTTP 客户端失败: {}", e))
}

/// 节点本地 SenseVoice 未部署时自动部署一次；并发任务共用部署锁并复用结果。
fn ensure_local_engine_ready(rec: &TaskHandle) -> Result<(), String> {
    if asr_api::is_ready() {
        return Ok(());
    }
    if is_cancelled(rec) {
        return Err("任务已取消".to_string());
    }
    set_phase(rec, Some("节点 SenseVoice（部署中）"), "deploying", 0.0, true);
    slime_logger::sw_info!("[node-subtitle] 节点本地识别引擎未部署，开始自动部署");
    let _guard = LOCAL_DEPLOY_LOCK
        .lock()
        .map_err(|_| "本地识别引擎部署锁异常".to_string())?;
    if asr_api::is_ready() {
        return Ok(());
    }
    asr_api::deploy_all().map_err(|e| format!("自动部署本地语音识别引擎失败: {}", e))?;
    if !asr_api::is_ready() {
        return Err("自动部署后本地语音识别引擎仍未就绪".to_string());
    }
    slime_logger::sw_info!("[node-subtitle] 节点本地识别引擎自动部署完成");
    Ok(())
}

fn run_recognize(
    rec: TaskHandle,
    media: String,
    language: Option<String>,
    servers: Vec<AsrServerCfg>,
    prefer_remote: bool,
) -> Result<Option<String>, String> {
    let mut remote_errors: Vec<String> = Vec::new();
    if prefer_remote {
        let client = build_client(45 * 60)?;
        for server in &servers {
            if is_cancelled(&rec) {
                return Err("任务已取消".to_string());
            }
            let engine = format!("内网 {}", server.name);
            set_phase(&rec, Some(&engine), "uploading", 0.0, true);
            match http::transcribe_remote(&rec, &client, server, &media, language.as_deref()) {
                Ok(segments) => {
                    if is_cancelled(&rec) {
                        return Err("任务已取消".to_string());
                    }
                    set_phase(&rec, None, "waiting", 0.92, true);
                    let out_dir = Path::new(&media)
                        .parent()
                        .map(Path::to_path_buf)
                        .unwrap_or_else(|| PathBuf::from("."));
                    let written = srt::write_srt(&media, &segments, &out_dir)?;
                    slime_logger::sw_info!(
                        "[node-subtitle] 内网识别完成: {} 段 → {}",
                        segments.len(),
                        written
                    );
                    return Ok(Some(written));
                }
                Err(error) => {
                    if is_cancelled(&rec) {
                        return Err("任务已取消".to_string());
                    }
                    remote_errors.push(format!("{}: {}", server.name, error));
                }
            }
        }
    }

    if let Err(error) = ensure_local_engine_ready(&rec) {
        let mut message = format!("远程节点本地语音识别引擎不可用: {}", error);
        if !remote_errors.is_empty() {
            message.push_str(&format!("（{}）", remote_errors.join("; ")));
        }
        return Err(message);
    }
    if is_cancelled(&rec) {
        return Err("任务已取消".to_string());
    }
    set_phase(&rec, Some("节点 SenseVoice"), "local", 0.0, false);
    asr_module::audio::set_ffmpeg_paths(
        Some(media_collection::api::ffmpeg_cmd()),
        Some(media_collection::api::ffprobe_cmd()),
    );
    let result = asr_api::transcribe_to_srt(media, None, language);
    match result {
        Ok(done) => {
            if is_cancelled(&rec) {
                return Err("任务已取消".to_string());
            }
            slime_logger::sw_info!(
                "[node-subtitle] 节点本地识别完成: {} 段 → {}",
                done.segment_count,
                done.srt_path
            );
            Ok(Some(done.srt_path))
        }
        Err(error) => {
            let mut message = error;
            if !remote_errors.is_empty() {
                message.push_str(&format!("（{}）", remote_errors.join("; ")));
            }
            Err(message)
        }
    }
}

fn run_translate(
    rec: TaskHandle,
    source_srt: String,
    target_srt: String,
    language: Option<String>,
    bilingual: bool,
    servers: Vec<TranslateCfg>,
) -> Result<Option<String>, String> {
    set_phase(&rec, None, "translating", 0.0, true);
    let client = build_client(5 * 60)?;
    let server = http::pick_translate_server(&client, &servers)?;
    set_phase(
        &rec,
        Some(&format!("内网 {}", server.name)),
        "translating",
        0.0,
        true,
    );

    let segments = srt::read_srt(&source_srt)?;
    if segments.is_empty() {
        return Err("字幕文件为空或不是标准 SRT 格式".to_string());
    }
    if is_cancelled(&rec) {
        return Err("任务已取消".to_string());
    }
    let texts: Vec<String> = segments.iter().map(|s| s.text.clone()).collect();
    let batches = split_batches(&texts);
    let mut out = vec![String::new(); texts.len()];
    let mut untranslated = 0usize;
    let mut done = 0usize;
    let mut last_progress = 0.0f64;
    let source_code = nmt_source_code(language.as_deref().unwrap_or("auto"));

    for (start, end) in batches {
        if is_cancelled(&rec) {
            return Err("任务已取消".to_string());
        }
        set_phase(&rec, None, "translating", last_progress, true);
        let batch = &texts[start..end];
        match http::translate_batch(&client, server, batch, &source_code) {
            Ok(translated) => {
                for (idx, text) in translated.into_iter().enumerate() {
                    out[start + idx] = text;
                }
            }
            Err(error) => {
                untranslated += batch.len();
                for idx in 0..batch.len() {
                    out[start + idx] = batch[idx].clone();
                }
                slime_logger::sw_info!(
                    "[node-subtitle] 翻译批次失败，保留原文 {} 段: {}",
                    batch.len(),
                    error
                );
            }
        }
        done += batch.len();
        let progress = if texts.is_empty() {
            0.0
        } else {
            (done as f64 / texts.len() as f64) * 0.99
        };
        last_progress = progress;
        set_phase(&rec, None, "translating", progress, false);
    }

    if !texts.is_empty() && untranslated >= texts.len() {
        return Err(format!(
            "字幕翻译全部失败（{} 段均未译出），未写出文件；请确认翻译服务是否正在运行",
            texts.len()
        ));
    }
    if is_cancelled(&rec) {
        return Err("任务已取消".to_string());
    }
    let output_segments: Vec<AsrSegment> = segments
        .iter()
        .enumerate()
        .map(|(idx, seg)| AsrSegment {
            start_ms: seg.start_ms,
            end_ms: seg.end_ms,
            text: if bilingual {
                format!("{}\n{}", seg.text, out[idx])
            } else {
                out[idx].clone()
            },
        })
        .collect();
    let written = srt::write_srt(&source_srt, &output_segments, Path::new(&target_srt))?;
    if untranslated > 0 {
        if let Ok(mut record) = rec.lock() {
            let base_name = record
                .engine
                .strip_prefix("内网 ")
                .map(str::to_string);
            if let Some(name) = base_name {
                record.engine = format!("内网 {}（{} 段未译）", name, untranslated);
            }
        }
    }
    slime_logger::sw_info!(
        "[node-subtitle] 字幕翻译完成: {} 段 → {}（未译 {} 段）",
        segments.len(),
        written,
        untranslated
    );
    if is_cancelled(&rec) {
        return Err("任务已取消".to_string());
    }
    Ok(Some(written))
}

fn nmt_source_code(code: &str) -> String {
    match code {
        "ko" | "ja" | "zh" | "en" => code.to_string(),
        _ => "auto".to_string(),
    }
}

fn split_batches(texts: &[String]) -> Vec<(usize, usize)> {
    const MAX_CHARS: usize = 1500;
    const MAX_SEGMENTS: usize = 60;
    let mut batches = Vec::new();
    let mut start = 0usize;
    let mut chars = 0usize;
    for (i, text) in texts.iter().enumerate() {
        let len = text.chars().count();
        if i > start && (chars + len > MAX_CHARS || i - start >= MAX_SEGMENTS) {
            batches.push((start, i));
            start = i;
            chars = 0;
        }
        chars += len;
    }
    if start < texts.len() {
        batches.push((start, texts.len()));
    }
    batches
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn split_batches_respects_limits() {
        let texts = vec!["a".repeat(1000), "b".repeat(1000), "c".repeat(100)];
        let batches = split_batches(&texts);
        assert_eq!(batches, vec![(0, 1), (1, 3)]);
    }

    #[test]
    fn parse_remote_segments_handles_verbose_json() {
        let data = json!({
            "segments": [
                {"start": 0.0, "end": 1.5, "text": " 你好 "},
                {"start": 1.5, "end": 1.5, "text": "忽略"},
                {"start": "2", "end": "3.2", "text": "world"}
            ]
        });
        let segments = http::parse_remote_segments(&data).unwrap();
        assert_eq!(segments.len(), 2);
        assert_eq!(segments[0].start_ms, 0);
        assert_eq!(segments[0].end_ms, 1500);
        assert_eq!(segments[0].text, "你好");
        assert_eq!(segments[1].start_ms, 2000);
        assert_eq!(segments[1].end_ms, 3200);
    }

    #[test]
    fn normalize_translated_requires_matching_count() {
        let ok = http::normalize_translated(&json!(["一", "二"]), 2).unwrap();
        assert_eq!(ok, vec!["一", "二"]);
        assert!(http::normalize_translated(&json!(["一"]), 2).is_err());
        let fallback = http::normalize_translated(&json!("一\n二"), 2).unwrap();
        assert_eq!(fallback, vec!["一", "二"]);
    }

    #[test]
    fn normalize_language_rejects_unknown() {
        assert_eq!(normalize_language(Some("ko")), Some("ko".to_string()));
        assert_eq!(normalize_language(Some("auto")), None);
        assert_eq!(normalize_language(Some("xx")), None);
    }
}
