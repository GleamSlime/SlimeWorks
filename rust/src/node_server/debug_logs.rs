//! 客户端调试日志的归档、检索与 HTTP 面板。
//!
//! 目录固定为 `<logs>/debug_devices/<device_id>/`，客户端不能传路径。
//! 每个设备每天一个 JSONL 文件，settings.json 只保存节点级访问开关。

use super::NodeServerConfig;
use base64::Engine as _;
use chrono::{Local, NaiveDate};
use hmac::{Hmac, Mac};
use serde_json::{json, Map, Value};
use sha2::{Digest as _, Sha256};
use std::cmp::Ordering;
use std::fs::{self, File, OpenOptions};
use std::io::{BufRead, BufReader, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering as AtomicOrdering};
use std::sync::{Mutex, OnceLock};

static HTTP_ACCESS_ENABLED: AtomicBool = AtomicBool::new(false);
// 配额检查与 append 必须是同一个临界区，否则并发批次可同时通过容量检查。
static WRITE_LOCK: Mutex<()> = Mutex::new(());
static TEMP_FILE_SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

const RETENTION_DAYS: i64 = 30;
const MAX_BATCH_EVENTS: usize = 500;
const MAX_EVENT_CHARS: usize = 12_000;
const MAX_BATCH_BYTES: usize = 3_000_000;
const MAX_SCAN_LINES: usize = 30_000;
const MAX_MATCHED_EVENTS: usize = 10_000;
const DEFAULT_LIMIT: usize = 200;
const MAX_LIMIT: usize = 500;
const MAX_EXPORT: usize = MAX_MATCHED_EVENTS;
const DEFAULT_DAILY_BYTES: u64 = 20 * 1024 * 1024;
// 即使授权码泄露，也不能通过无限伪造设备目录把节点磁盘写满。
const DEFAULT_GLOBAL_DAILY_BYTES: u64 = 200 * 1024 * 1024;
const DEFAULT_MAX_DEVICES: usize = 200;
const READ_TOKEN_TTL_MS: i64 = 30 * 60_000;
const READ_TOKEN_VERSION: u8 = 1;
type ReadTokenMac = Hmac<Sha256>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ReadTokenClaims {
    pub expires_at_ms: i64,
}

fn read_token_secret() -> Result<&'static [u8; 32], String> {
    static SECRET: OnceLock<Option<[u8; 32]>> = OnceLock::new();
    SECRET
        .get_or_init(|| {
            let mut bytes = [0u8; 32];
            // 绝不退回时间种子或全零密钥；随机源失败时拒绝签发临时链接。
            getrandom::getrandom(&mut bytes).ok().map(|_| bytes)
        })
        .as_ref()
        .ok_or_else(|| "节点安全随机源不可用，无法生成临时日志链接".to_string())
}

fn encode_read_token_payload(expires_at_ms: i64) -> String {
    let mut payload = Vec::with_capacity(9);
    payload.push(READ_TOKEN_VERSION);
    payload.extend_from_slice(&expires_at_ms.to_be_bytes());
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(payload)
}

fn sign_read_token(secret: &[u8; 32], payload: &str) -> String {
    let mut mac = ReadTokenMac::new_from_slice(secret).unwrap_or_else(|_| {
        panic!("HMAC-SHA256 接受 32 字节密钥")
    });
    mac.update(payload.as_bytes());
    base64::engine::general_purpose::URL_SAFE_NO_PAD
        .encode(mac.finalize().into_bytes())
}

fn issue_read_token_at(secret: &[u8; 32], now_ms: i64, ttl_ms: i64) -> String {
    let expires_at_ms = now_ms.saturating_add(ttl_ms.max(1));
    let payload = encode_read_token_payload(expires_at_ms);
    let signature = sign_read_token(secret, &payload);
    format!("swlog1.{payload}.{signature}")
}

fn verify_read_token_at(
    secret: &[u8; 32],
    token: &str,
    now_ms: i64,
) -> Result<ReadTokenClaims, String> {
    let mut parts = token.split('.');
    if parts.next() != Some("swlog1") {
        return Err("日志临时链接无效".to_string());
    }
    let payload = parts.next().unwrap_or_default();
    let signature = parts.next().unwrap_or_default();
    if parts.next().is_some() || payload.is_empty() || signature.is_empty() {
        return Err("日志临时链接无效".to_string());
    }
    let expected = sign_read_token(secret, payload);
    if !super::fixed_time_eq(signature.as_bytes(), expected.as_bytes()) {
        return Err("日志临时链接签名无效".to_string());
    }
    let decoded = base64::engine::general_purpose::URL_SAFE_NO_PAD
        .decode(payload.as_bytes())
        .map_err(|_| "日志临时链接内容无效".to_string())?;
    if decoded.len() != 9 || decoded[0] != READ_TOKEN_VERSION {
        return Err("日志临时链接版本无效".to_string());
    }
    let mut expiry_bytes = [0u8; 8];
    expiry_bytes.copy_from_slice(&decoded[1..]);
    let expires_at_ms = i64::from_be_bytes(expiry_bytes);
    if now_ms > expires_at_ms {
        return Err("日志临时链接已过期，请回到 App 重新复制".to_string());
    }
    Ok(ReadTokenClaims { expires_at_ms })
}

/// 仅供节点日志 GET API 判断受限只读凭据；不能用于 `/node/call` 等写操作。
pub fn verify_http_read_token(token: &str) -> bool {
    read_token_secret()
        .map(|secret| verify_read_token_at(secret, token, now_ms()).is_ok())
        .unwrap_or(false)
}

pub fn create_read_token(_config: &NodeServerConfig) -> Result<Value, String> {
    if !HTTP_ACCESS_ENABLED.load(AtomicOrdering::SeqCst) {
        return Err("节点日志访问未开启".to_string());
    }
    let secret = read_token_secret()?;
    let token = issue_read_token_at(secret, now_ms(), READ_TOKEN_TTL_MS);
    Ok(json!({
        "token": token,
        "token_type": "header",
        "expires_in_secs": READ_TOKEN_TTL_MS / 1000,
        "web_path": "/logs",
        "url_fragment": format!("token={token}"),
    }))
}

#[derive(Debug, Clone)]
struct Limits {
    daily_bytes: u64,
    global_daily_bytes: u64,
    max_devices: usize,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            daily_bytes: DEFAULT_DAILY_BYTES,
            global_daily_bytes: DEFAULT_GLOBAL_DAILY_BYTES,
            max_devices: DEFAULT_MAX_DEVICES,
        }
    }
}

fn root() -> Result<PathBuf, String> {
    #[cfg(test)]
    if let Some(path) = TEST_HTTP_ROOT.get() {
        return Ok(path.clone());
    }
    let log_dir = slime_logger::get_log_dir().ok_or_else(|| "日志目录未初始化".to_string())?;
    Ok(PathBuf::from(log_dir).join("debug_devices"))
}

#[cfg(test)]
static TEST_HTTP_ROOT: OnceLock<PathBuf> = OnceLock::new();

fn valid_device_id(id: &str) -> bool {
    (8..=80).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

fn valid_date(date: &str) -> bool {
    NaiveDate::parse_from_str(date, "%Y-%m-%d")
        .map(|d| d.format("%Y-%m-%d").to_string() == date)
        .unwrap_or(false)
}

fn clean_text(value: &Value, max_chars: usize) -> String {
    let raw = match value {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        other => other.to_string(),
    };
    redact_text(&raw, max_chars)
}

fn sensitive_key(key: &str) -> bool {
    let mut normalized = String::with_capacity(key.len() + 8);
    for ch in key.trim().chars() {
        if ch.is_uppercase() {
            normalized.push('_');
            normalized.push(ch.to_ascii_lowercase());
        } else {
            normalized.push(ch.to_ascii_lowercase());
        }
    }
    let normalized = normalized.trim_matches(|c| c == '_' || c == '-' || c == '.');
    let compact = normalized.replace(['_', '-', '.'], "");
    matches!(
        compact.as_str(),
        "password"
            | "passwd"
            | "pwd"
            | "auth"
            | "authcode"
            | "authorization"
            | "accesscode"
            | "code"
            | "verifycode"
            | "smscode"
            | "token"
            | "accesstoken"
            | "refreshtoken"
            | "cookie"
            | "setcookie"
            | "secret"
            | "apikey"
            | "privatekey"
            | "credential"
            | "credentials"
            | "session"
            | "swauth"
    ) || key.contains("密码")
        || key.contains("授权码")
        || key.contains("验证码")
        || key.contains("令牌")
        || key.contains("密钥")
        || key.contains("凭据")
}

fn secret_patterns() -> &'static [regex::Regex] {
    static PATTERNS: OnceLock<Vec<regex::Regex>> = OnceLock::new();
    PATTERNS.get_or_init(|| {
        vec![
            regex::Regex::new(
                r"(?i)((?:bearer|basic)\s+)[A-Za-z0-9._~+/=-]+",
            )
            .unwrap(),
            regex::Regex::new(
                r"(?i)((?:cookie|set-cookie|authorization)\s*[:=]\s*)[^;\r\n,]+",
            )
            .unwrap(),
            regex::Regex::new(
                r#"(?i)((?:sw_auth|auth|auth_code|access_code|token|access_token|refresh_token|password|passwd|pwd|code|secret|api_key|apikey|cookie|session|credential)=)([^&\s"']+)"#,
            )
            .unwrap(),
            regex::Regex::new(
                r#"(?i)(["']?(?:sw_auth|auth|auth_code|access_code|token|access_token|refresh_token|password|passwd|pwd|code|secret|api_key|apikey|cookie|session|credential|authorization)["']?\s*[:：]\s*)(?:"[^"]*"|'[^']*'|[^\s,"'&}]+)"#,
            )
            .unwrap(),
            regex::Regex::new(
                r#"(?i)((?:\\+["']?(?:sw_auth|auth|auth_code|access_code|token|access_token|refresh_token|password|passwd|pwd|code|secret|api_key|apikey|cookie|session|credential|authorization)\\+["']?\s*[:：]\s*\\?["']?))([^,"'\\}]+)"#,
            )
            .unwrap(),
        ]
    })
}

pub fn sanitize_for_node_log(input: &str) -> String {
    redact_text(input, 500)
}

fn redact_text(input: &str, max_chars: usize) -> String {
    let mut value = input.replace(['\r', '\n'], " ⏎ ");
    for pattern in secret_patterns() {
        value = pattern
            .replace_all(&value, |caps: &regex::Captures<'_>| {
                if let Some(prefix) = caps.get(1) {
                    format!("{}***", prefix.as_str())
                } else {
                    "***".to_string()
                }
            })
            .to_string();
    }
    let mut chars = value.chars();
    let truncated: String = chars.by_ref().take(max_chars).collect();
    if chars.next().is_some() {
        format!("{}…[截断]", truncated)
    } else {
        truncated
    }
}

pub(crate) fn redact_value(key: &str, value: Value, depth: usize) -> Value {
    if depth > 5 {
        return json!("[嵌套过深]");
    }
    if sensitive_key(key) {
        return json!("***");
    }
    match value {
        Value::Object(map) => {
            let mut out = Map::new();
            for (k, v) in map.into_iter().take(80) {
                out.insert(k.clone(), redact_value(&k, v, depth + 1));
            }
            Value::Object(out)
        }
        Value::Array(items) => Value::Array(
            items
                .into_iter()
                .take(50)
                .map(|v| redact_value("", v, depth + 1))
                .collect(),
        ),
        Value::String(s) => Value::String(redact_text(&s, 2000)),
        other => other,
    }
}

fn device_dir(root: &Path, device_id: &str) -> Result<PathBuf, String> {
    if !valid_device_id(device_id) {
        return Err("非法设备 ID".to_string());
    }
    let dir = root.join(device_id);
    ensure_within_root(root, &dir)?;
    Ok(dir)
}

fn ensure_within_root(root: &Path, path: &Path) -> Result<(), String> {
    if !path.starts_with(root) {
        return Err("日志路径越界".to_string());
    }
    let relative = path.strip_prefix(root).unwrap_or_else(|_| Path::new(""));
    for component in relative.components() {
        if matches!(component, Component::ParentDir | Component::RootDir) {
            return Err("非法日志路径".to_string());
        }
    }
    if path.exists() {
        let canonical_root = root
            .canonicalize()
            .map_err(|e| format!("读取日志目录失败: {e}"))?;
        let canonical = path
            .canonicalize()
            .map_err(|e| format!("读取设备目录失败: {e}"))?;
        if !canonical.starts_with(&canonical_root) {
            return Err("日志路径越界".to_string());
        }
    }
    Ok(())
}

fn today() -> String {
    Local::now().format("%Y-%m-%d").to_string()
}

fn now_ms() -> i64 {
    chrono::Utc::now().timestamp_millis()
}

fn atomic_write_json(path: &Path, value: &Value) -> Result<(), String> {
    let parent = path.parent().unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent).map_err(|e| format!("创建日志目录失败: {e}"))?;
    let file_name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("metadata.json");
    let sequence = TEMP_FILE_SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let tmp_name = format!(".{file_name}.{}.{sequence}.tmp", std::process::id());
    let tmp = path.with_file_name(&tmp_name);
    let bytes = serde_json::to_vec(value).map_err(|e| format!("序列化设置失败: {e}"))?;
    {
        let mut file =
            open_new_no_follow_at(parent, &tmp_name).map_err(|e| format!("写入设置失败: {e}"))?;
        file.write_all(&bytes)
            .and_then(|_| file.flush())
            .map_err(|e| format!("保存设置失败: {e}"))?;
    }
    fs::rename(&tmp, path).map_err(|e| format!("替换设置失败: {e}"))?;
    Ok(())
}

fn settings_path(root: &Path) -> PathBuf {
    root.join("settings.json")
}

fn read_http_enabled_at(root: &Path) -> bool {
    fs::read(settings_path(root))
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
        .and_then(|v| v["http_enabled"].as_bool())
        .unwrap_or(false)
}

static STARTUP_OVERRIDE: std::sync::atomic::AtomicI8 = std::sync::atomic::AtomicI8::new(-1);

/// CLI/环境变量的显式值优先于持久化设置；None 表示未显式指定。
pub fn apply_startup_override(enabled: Option<bool>) {
    STARTUP_OVERRIDE.store(
        match enabled {
            Some(true) => 1,
            Some(false) => 0,
            None => -1,
        },
        AtomicOrdering::SeqCst,
    );
}

pub fn resolve_startup_http_enabled() -> bool {
    match STARTUP_OVERRIDE.load(AtomicOrdering::SeqCst) {
        1 => true,
        0 => false,
        _ => root().map(|r| read_http_enabled_at(&r)).unwrap_or(false),
    }
}

pub fn http_enabled(_config: &NodeServerConfig) -> bool {
    HTTP_ACCESS_ENABLED.load(AtomicOrdering::SeqCst)
}

pub fn set_http_enabled(_config: &NodeServerConfig, enabled: bool) -> Result<Value, String> {
    let root = root()?;
    atomic_write_json(&settings_path(&root), &json!({ "http_enabled": enabled }))?;
    HTTP_ACCESS_ENABLED.store(enabled, AtomicOrdering::SeqCst);
    Ok(settings_value(enabled))
}

pub fn initialize_http_access() {
    HTTP_ACCESS_ENABLED.store(resolve_startup_http_enabled(), AtomicOrdering::SeqCst);
}

fn settings_value(enabled: bool) -> Value {
    json!({
        "http_enabled": enabled,
        "retention_days": RETENTION_DAYS,
        "web_path": "/logs",
    })
}

pub fn get_settings(config: &NodeServerConfig) -> Value {
    settings_value(http_enabled(config))
}

fn normalize_device(value: &Value) -> Result<Value, String> {
    let id = value["id"].as_str().unwrap_or("").trim();
    if !valid_device_id(id) {
        return Err("device.id 必须为 8-80 位字母、数字、下划线或短横线".to_string());
    }
    let name = clean_text(&value["name"], 80);
    let platform = clean_text(&value["platform"], 20);
    let app_version = clean_text(&value["app_version"], 40);
    Ok(json!({
        "id": id,
        "name": if name.is_empty() { id.to_string() } else { name },
        "platform": platform,
        "app_version": app_version,
    }))
}

fn normalize_event(
    value: &Value,
    device: &Value,
    session: &str,
    received_at: i64,
) -> Result<Value, String> {
    let object = value
        .as_object()
        .ok_or_else(|| "events 中每一项必须是对象".to_string())?;
    let level = object
        .get("level")
        .and_then(Value::as_str)
        .unwrap_or("info")
        .to_ascii_lowercase();
    if !matches!(level.as_str(), "debug" | "info" | "warn" | "error") {
        return Err(format!("非法日志级别: {level}"));
    }
    let category = object
        .get("category")
        .and_then(Value::as_str)
        .unwrap_or("app")
        .chars()
        .take(40)
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.'))
        .collect::<String>();
    if category.is_empty() {
        return Err("category 不能为空".to_string());
    }
    let timestamp_ms = object
        .get("timestamp_ms")
        .and_then(Value::as_i64)
        .filter(|ts| *ts > 0)
        .unwrap_or(received_at);
    let mut event = Map::new();
    event.insert("timestamp_ms".into(), json!(timestamp_ms));
    event.insert("received_at_ms".into(), json!(received_at));
    event.insert("level".into(), json!(level));
    event.insert("category".into(), json!(category));
    event.insert(
        "message".into(),
        json!(clean_text(&object["message"], 4000)),
    );
    event.insert(
        "session".into(),
        json!(clean_text(&Value::String(session.into()), 80)),
    );
    event.insert("device_id".into(), device["id"].clone());
    event.insert("device_name".into(), device["name"].clone());
    event.insert("platform".into(), device["platform"].clone());
    event.insert("app_version".into(), device["app_version"].clone());
    for (key, max) in [
        ("page", 300),
        ("module", 120),
        ("error", 2000),
        ("stack", 6000),
    ] {
        if let Some(v) = object.get(key) {
            let text = clean_text(v, max);
            if !text.is_empty() {
                event.insert(key.into(), json!(text));
            }
        }
    }
    if let Some(duration) = object.get("duration_ms").and_then(Value::as_i64) {
        event.insert("duration_ms".into(), json!(duration.clamp(0, 86_400_000)));
    }
    if let Some(extra) = object.get("extra") {
        let safe = super::node_action_log::sanitize_extra(&category, extra);
        event.insert("extra".into(), safe);
    }
    let normalized = super::node_action_log::sanitize_event(Value::Object(event), value);
    if normalized.to_string().len() > MAX_EVENT_CHARS {
        return Err("单条日志超过大小限制".to_string());
    }
    Ok(normalized)
}

fn global_usage_today(root: &Path, date: &str) -> (u64, usize) {
    let mut bytes = 0u64;
    let mut devices = 0usize;
    for id in device_ids(root) {
        let Ok(dir) = device_dir(root, &id) else {
            continue;
        };
        let Ok(entries) = fs::read_dir(&dir) else {
            continue;
        };
        let mut has_today = false;
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if parse_file_name(&name, &id).as_deref() != Some(date) {
                continue;
            }
            let Ok(file_type) = entry.file_type() else {
                continue;
            };
            if !file_type.is_file() || file_type.is_symlink() {
                continue;
            }
            if let Ok(meta) = entry.metadata() {
                bytes = bytes.saturating_add(meta.len());
                has_today = true;
            }
        }
        if has_today {
            devices += 1;
        }
    }
    (bytes, devices)
}

fn append_at(
    root: &Path,
    device: &Value,
    session: &str,
    events: &[Value],
    limits: &Limits,
) -> Result<Value, String> {
    if events.is_empty() {
        return Err("events 不能为空".to_string());
    }
    if events.len() > MAX_BATCH_EVENTS {
        return Err(format!("单批最多 {MAX_BATCH_EVENTS} 条日志"));
    }
    // 即使此前持锁线程因意外 panic，也不让后续日志永久无法写入。
    let _write_guard = WRITE_LOCK
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    fs::create_dir_all(root).map_err(|e| format!("创建设备日志根目录失败: {e}"))?;
    let id = device["id"].as_str().unwrap_or_default();
    let dir = device_dir(root, id)?;
    let already_known = dir.is_dir();
    let (global_bytes, active_devices) = global_usage_today(root, &today());
    if !already_known && active_devices >= limits.max_devices {
        return Err("今日设备日志数量已达上限".to_string());
    }
    if global_bytes >= limits.global_daily_bytes {
        return Err("节点今日设备日志总容量已达上限".to_string());
    }
    if let Ok(meta) = fs::symlink_metadata(&dir) {
        if !meta.file_type().is_dir() || meta.file_type().is_symlink() {
            return Err("设备日志目录类型非法".to_string());
        }
    }
    fs::create_dir_all(&dir).map_err(|e| format!("创建设备日志目录失败: {e}"))?;
    ensure_within_root(root, &dir)?;

    let received_at = now_ms();
    let date = today();
    let file_name = format!("debug_{id}_{date}.log");
    let path = dir.join(&file_name);
    if path.exists() {
        let meta = fs::symlink_metadata(&path).map_err(|e| format!("读取日志文件失败: {e}"))?;
        if !meta.file_type().is_file() || meta.file_type().is_symlink() {
            return Err("日志文件类型非法".to_string());
        }
        if meta.len() >= limits.daily_bytes {
            return Err("该设备今日日志已达容量上限".to_string());
        }
    }

    let mut lines = Vec::with_capacity(events.len());
    let mut total_bytes = 0usize;
    for event in events {
        let normalized = normalize_event(event, device, session, received_at)?;
        let line =
            serde_json::to_string(&normalized).map_err(|e| format!("序列化日志失败: {e}"))?;
        total_bytes += line.len() + 1;
        if total_bytes > MAX_BATCH_BYTES {
            return Err("单批日志超过请求大小限制".to_string());
        }
        lines.push(line);
    }
    let existing_bytes = if path.exists() {
        fs::metadata(&path).map(|m| m.len()).unwrap_or(0)
    } else {
        0
    };
    let incoming_bytes = lines.iter().map(|line| line.len() as u64 + 1).sum::<u64>();
    if existing_bytes.saturating_add(incoming_bytes) > limits.daily_bytes {
        return Err("该设备今日日志将超过容量上限".to_string());
    }
    if global_bytes.saturating_add(incoming_bytes) > limits.global_daily_bytes {
        return Err("本批日志将超过节点今日总容量".to_string());
    }
    let dir_handle = open_device_dir(&dir).map_err(|e| format!("打开设备日志目录失败: {e}"))?;
    let mut file = open_append_no_follow(&dir_handle, &file_name)
        .map_err(|e| format!("打开设备日志失败: {e}"))?;
    for line in &lines {
        file.write_all(line.as_bytes())
            .and_then(|_| file.write_all(b"\n"))
            .map_err(|e| format!("写入设备日志失败: {e}"))?;
    }
    file.flush().map_err(|e| format!("刷新设备日志失败: {e}"))?;

    let metadata = json!({
        "id": id,
        "name": device["name"],
        "platform": device["platform"],
        "app_version": device["app_version"],
        "last_seen_ms": received_at,
    });
    let _ = write_device_metadata(&dir_handle, &metadata);
    cleanup_at(root, RETENTION_DAYS);
    Ok(json!({ "accepted": lines.len(), "received_at_ms": received_at }))
}

#[cfg(unix)]
struct LogDir(File);

#[cfg(unix)]
fn open_device_dir(path: &Path) -> std::io::Result<LogDir> {
    use std::os::unix::fs::OpenOptionsExt;
    let dir = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC)
        .open(path)?;
    Ok(LogDir(dir))
}

#[cfg(unix)]
fn open_append_no_follow(dir: &LogDir, name: &str) -> std::io::Result<File> {
    openat_file(
        dir,
        name,
        libc::O_CREAT | libc::O_APPEND | libc::O_WRONLY,
        0o600,
    )
}

#[cfg(unix)]
fn open_new_no_follow_at(dir: &Path, name: &str) -> std::io::Result<File> {
    let dir = open_device_dir(dir)?;
    openat_file(
        &dir,
        name,
        libc::O_CREAT | libc::O_EXCL | libc::O_WRONLY,
        0o600,
    )
}

#[cfg(unix)]
fn openat_file(dir: &LogDir, name: &str, flags: i32, mode: u32) -> std::io::Result<File> {
    use std::ffi::CString;
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::io::{AsRawFd, FromRawFd};
    let c_name = CString::new(name.as_bytes())?;
    let fd = unsafe {
        libc::openat(
            dir.0.as_raw_fd(),
            c_name.as_ptr(),
            flags | libc::O_NOFOLLOW | libc::O_CLOEXEC,
            mode,
        )
    };
    if fd < 0 {
        return Err(std::io::Error::last_os_error());
    }
    // File 取得 fd 所有权，离开作用域时不会泄漏。
    Ok(unsafe { File::from_raw_fd(fd) })
}

#[cfg(unix)]
fn write_device_metadata(dir: &LogDir, value: &Value) -> Result<(), String> {
    use std::ffi::CString;
    use std::io::Write;
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::io::AsRawFd;
    let bytes = serde_json::to_vec(value).map_err(|e| format!("序列化设备信息失败: {e}"))?;
    let sequence = TEMP_FILE_SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let tmp_name = format!(".device.json.{}.{sequence}.tmp", std::process::id());
    let mut file = openat_file(
        dir,
        &tmp_name,
        libc::O_CREAT | libc::O_EXCL | libc::O_WRONLY,
        0o600,
    )
    .map_err(|e| format!("写入设备信息失败: {e}"))?;
    file.write_all(&bytes)
        .map_err(|e| format!("保存设备信息失败: {e}"))?;
    file.sync_all()
        .map_err(|e| format!("保存设备信息失败: {e}"))?;
    let c_tmp = CString::new(tmp_name.as_bytes()).map_err(|e| e.to_string())?;
    let c_target = CString::new("device.json").map_err(|e| e.to_string())?;
    let result = unsafe {
        libc::renameat(
            dir.0.as_raw_fd(),
            c_tmp.as_ptr(),
            dir.0.as_raw_fd(),
            c_target.as_ptr(),
        )
    };
    if result != 0 {
        return Err(std::io::Error::last_os_error().to_string());
    }
    Ok(())
}

#[cfg(not(unix))]
struct LogDir(PathBuf);

#[cfg(not(unix))]
fn open_device_dir(path: &Path) -> std::io::Result<LogDir> {
    Ok(LogDir(path.to_path_buf()))
}

#[cfg(not(unix))]
fn open_append_no_follow(dir: &LogDir, name: &str) -> std::io::Result<File> {
    use std::os::windows::fs::OpenOptionsExt;
    OpenOptions::new()
        .create(true)
        .append(true)
        // 打开 reparse point 本身，随后用元数据类型检查拒绝链接。
        .custom_flags(0x0020_0000)
        .open(dir.0.join(name))
}

#[cfg(not(unix))]
fn open_new_no_follow_at(dir: &Path, name: &str) -> std::io::Result<File> {
    use std::os::windows::fs::OpenOptionsExt;
    OpenOptions::new()
        .create_new(true)
        .write(true)
        .custom_flags(0x0020_0000)
        .open(dir.join(name))
}

#[cfg(not(unix))]
fn write_device_metadata(dir: &LogDir, value: &Value) -> Result<(), String> {
    atomic_write_json(&dir.0.join("device.json"), value)
}

pub fn append_from_params(params: Value) -> Result<Value, String> {
    let root = root()?;
    let device = normalize_device(&params["device"])?;
    let session = clean_text(&params["session"], 80);
    let events = params["events"]
        .as_array()
        .ok_or_else(|| "events 必须是数组".to_string())?;
    append_at(&root, &device, &session, events, &Limits::default())
}

fn parse_file_name(name: &str, device_id: &str) -> Option<String> {
    let prefix = format!("debug_{device_id}_");
    let date = name.strip_prefix(&prefix)?.strip_suffix(".log")?;
    if valid_date(date) {
        Some(date.to_string())
    } else {
        None
    }
}

fn device_ids(root: &Path) -> Vec<String> {
    let mut result = Vec::new();
    let Ok(entries) = fs::read_dir(root) else {
        return result;
    };
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if !valid_device_id(&name) {
            continue;
        }
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        if file_type.is_dir() && !file_type.is_symlink() {
            result.push(name);
        }
    }
    result.sort();
    result
}

fn read_device_meta(dir: &Path, id: &str) -> Value {
    let mut name = id.to_string();
    let mut platform = String::new();
    let mut app_version = String::new();
    let mut last_seen = 0i64;
    let meta_path = dir.join("device.json");
    if fs::symlink_metadata(&meta_path)
        .map(|m| m.file_type().is_file() && !m.file_type().is_symlink())
        .unwrap_or(false)
    {
        if let Ok(bytes) = fs::read(&meta_path) {
            if let Ok(meta) = serde_json::from_slice::<Value>(&bytes) {
                name = clean_text(&meta["name"], 80);
                if name.is_empty() {
                    name = id.to_string();
                }
                platform = clean_text(&meta["platform"], 20);
                app_version = clean_text(&meta["app_version"], 40);
                last_seen = meta["last_seen_ms"].as_i64().unwrap_or(0);
            }
        }
    }
    json!({
        "id": id,
        "name": name,
        "platform": platform,
        "app_version": app_version,
        "last_seen_ms": last_seen,
    })
}

fn list_devices_at(root: &Path) -> Value {
    cleanup_at(root, RETENTION_DAYS);
    let mut devices = Vec::new();
    for id in device_ids(root) {
        let Ok(dir) = device_dir(root, &id) else {
            continue;
        };
        let Ok(entries) = fs::read_dir(&dir) else {
            continue;
        };
        let mut dates = Vec::new();
        let mut size_bytes = 0u64;
        let mut modified_ms = 0i64;
        for entry in entries.flatten() {
            let file_name = entry.file_name().to_string_lossy().to_string();
            let Some(date) = parse_file_name(&file_name, &id) else {
                continue;
            };
            let Ok(file_type) = entry.file_type() else {
                continue;
            };
            if !file_type.is_file() || file_type.is_symlink() {
                continue;
            }
            let Ok(meta) = entry.metadata() else {
                continue;
            };
            dates.push(date);
            size_bytes = size_bytes.saturating_add(meta.len());
            if let Ok(modified) = meta.modified() {
                if let Ok(duration) = modified.duration_since(std::time::UNIX_EPOCH) {
                    modified_ms = modified_ms.max(duration.as_millis() as i64);
                }
            }
        }
        if dates.is_empty() {
            continue;
        }
        dates.sort();
        dates.dedup();
        let mut device = read_device_meta(&dir, &id);
        if device["last_seen_ms"].as_i64().unwrap_or(0) == 0 {
            device["last_seen_ms"] = json!(modified_ms);
        }
        device["dates"] = json!(dates);
        device["size_bytes"] = json!(size_bytes);
        devices.push(device);
    }
    devices.sort_by(|a, b| {
        b["last_seen_ms"]
            .as_i64()
            .unwrap_or(0)
            .cmp(&a["last_seen_ms"].as_i64().unwrap_or(0))
    });
    json!({ "devices": devices, "timezone": "local" })
}

pub fn list_devices() -> Result<Value, String> {
    Ok(list_devices_at(&root()?))
}

fn cleanup_at(root: &Path, retention_days: i64) {
    let Ok(entries) = fs::read_dir(root) else {
        return;
    };
    let cutoff = Local::now().date_naive() - chrono::Duration::days(retention_days);
    for entry in entries.flatten() {
        let id = entry.file_name().to_string_lossy().to_string();
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        if !valid_device_id(&id) || !file_type.is_dir() || file_type.is_symlink() {
            continue;
        }
        let Ok(files) = fs::read_dir(entry.path()) else {
            continue;
        };
        for file in files.flatten() {
            let name = file.file_name().to_string_lossy().to_string();
            let Some(date) = parse_file_name(&name, &id) else {
                continue;
            };
            let Ok(parsed) = NaiveDate::parse_from_str(&date, "%Y-%m-%d") else {
                continue;
            };
            if parsed < cutoff {
                // 不跟随日志文件符号链接，避免清理误删目录外的同名文件。
                if file
                    .file_type()
                    .map(|t| t.is_file() && !t.is_symlink())
                    .unwrap_or(false)
                {
                    let _ = fs::remove_file(file.path());
                }
            }
        }
    }
}

#[derive(Debug, Clone)]
struct Query {
    device_id: String,
    date: String,
    start_ms: Option<i64>,
    end_ms: Option<i64>,
    levels: Vec<String>,
    /// 是否在响应中附带级别统计；导出不需要统计，避免重复扫描。
    include_counts: bool,
    /// 仅统计扫描时为 false，让四档计数不受当前勾选级别影响。
    apply_level_filter: bool,
    query: String,
    limit: usize,
    cursor: Option<String>,
    order_desc: bool,
    signature: String,
}

impl Query {
    fn from_value(params: &Value, for_export: bool) -> Result<Self, String> {
        let device_id = params["device_id"]
            .as_str()
            .unwrap_or("")
            .trim()
            .to_string();
        if !device_id.is_empty() && !valid_device_id(&device_id) {
            return Err("非法设备 ID".to_string());
        }
        let date = params["date"].as_str().unwrap_or("").trim().to_string();
        if !date.is_empty() && !valid_date(&date) {
            return Err("非法日期，应为 YYYY-MM-DD".to_string());
        }
        let start_ms = optional_i64(params.get("start_ms"), "start_ms")?;
        let end_ms = optional_i64(params.get("end_ms"), "end_ms")?;
        if let (Some(start), Some(end)) = (start_ms, end_ms) {
            if start > end {
                return Err("start_ms 不能大于 end_ms".to_string());
            }
            if i128::from(end) - i128::from(start) > 31 * 86_400_000 {
                return Err("单次查询时间范围不能超过 31 天".to_string());
            }
        }
        let mut levels = Vec::new();
        if let Some(values) = params["levels"].as_array() {
            for value in values {
                let level = value.as_str().unwrap_or("").to_ascii_lowercase();
                if matches!(level.as_str(), "debug" | "info" | "warn" | "error") {
                    levels.push(level);
                } else {
                    return Err(format!("非法日志级别: {level}"));
                }
            }
        }
        if levels.is_empty() {
            levels = ["debug", "info", "warn", "error"]
                .map(str::to_string)
                .to_vec();
        }
        levels.sort();
        levels.dedup();
        let query = clean_text(&params["query"], 200).to_lowercase();
        let requested_limit =
            optional_i64(params.get("limit"), "limit")?.unwrap_or(DEFAULT_LIMIT as i64);
        if requested_limit < 0 {
            return Err("limit 不能是负数".to_string());
        }
        let requested_limit = requested_limit as usize;
        let limit = if for_export {
            MAX_EXPORT
        } else {
            requested_limit.clamp(1, MAX_LIMIT)
        };
        let order_desc = params["order"].as_str().unwrap_or("desc") != "asc";
        if let Some(order) = params["order"].as_str() {
            if order != "asc" && order != "desc" {
                return Err("order 只能是 asc 或 desc".to_string());
            }
        }
        let cursor = params["cursor"]
            .as_str()
            .filter(|c| !c.is_empty())
            .map(str::to_string);
        let signature_input =
            format!("{device_id}|{date}|{start_ms:?}|{end_ms:?}|{levels:?}|{query}|{order_desc}");
        let mut hasher = sha2::Sha256::new();
        hasher.update(signature_input.as_bytes());
        let signature = format!("{:x}", hasher.finalize())[..16].to_string();
        Ok(Self {
            device_id,
            date,
            start_ms,
            end_ms,
            levels,
            include_counts: !for_export,
            apply_level_filter: true,
            query,
            limit,
            cursor,
            order_desc,
            signature,
        })
    }

    fn matches(&self, event: &Value, file_date: &str) -> bool {
        if !self.date.is_empty() && self.date != file_date {
            return false;
        }
        let ts = event["timestamp_ms"].as_i64().unwrap_or(0);
        if let Some(start) = self.start_ms {
            if ts < start {
                return false;
            }
        }
        if let Some(end) = self.end_ms {
            if ts > end {
                return false;
            }
        }
        let level = event["level"].as_str().unwrap_or("info");
        if self.apply_level_filter && !self.levels.iter().any(|l| l == level) {
            return false;
        }
        if !self.query.is_empty() {
            let haystack = event.to_string().to_lowercase();
            if !haystack.contains(&self.query) {
                return false;
            }
        }
        true
    }
}

fn optional_i64(value: Option<&Value>, name: &str) -> Result<Option<i64>, String> {
    match value {
        None | Some(Value::Null) => Ok(None),
        Some(Value::Number(n)) => n
            .as_i64()
            .map(Some)
            .ok_or_else(|| format!("{name} 必须是整数毫秒时间戳")),
        Some(Value::String(s)) => s
            .parse::<i64>()
            .map(Some)
            .map_err(|_| format!("{name} 必须是整数毫秒时间戳")),
        Some(_) => Err(format!("{name} 必须是整数毫秒时间戳")),
    }
}

#[derive(Debug, Clone)]
struct IndexedEvent {
    event: Value,
    timestamp: i64,
    received: i64,
    device: String,
    file_date: String,
    line: usize,
}

impl IndexedEvent {
    fn compare(&self, other: &Self) -> Ordering {
        self.timestamp
            .cmp(&other.timestamp)
            .then_with(|| self.received.cmp(&other.received))
            .then_with(|| self.device.cmp(&other.device))
            .then_with(|| self.file_date.cmp(&other.file_date))
            .then_with(|| self.line.cmp(&other.line))
    }

    fn cursor_payload(&self, signature: &str, desc: bool) -> Value {
        json!({
            "v": 1,
            "s": signature,
            "d": desc,
            "ts": self.timestamp,
            "r": self.received,
            "dev": self.device,
            "date": self.file_date,
            "line": self.line,
        })
    }
}

fn encode_cursor(event: &IndexedEvent, query: &Query) -> String {
    let bytes = serde_json::to_vec(&event.cursor_payload(&query.signature, query.order_desc))
        .unwrap_or_default();
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes)
}

fn decode_cursor(cursor: &str, query: &Query) -> Result<Value, String> {
    if cursor.len() > 2048 {
        return Err("游标过长".to_string());
    }
    let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD
        .decode(cursor)
        .map_err(|_| "游标格式非法".to_string())?;
    let value: Value = serde_json::from_slice(&bytes).map_err(|_| "游标内容非法".to_string())?;
    if value["v"].as_i64() != Some(1)
        || value["s"].as_str() != Some(query.signature.as_str())
        || value["d"].as_bool() != Some(query.order_desc)
    {
        return Err("游标与当前筛选条件不匹配，请刷新后重试".to_string());
    }
    if !valid_device_id(value["dev"].as_str().unwrap_or(""))
        || !valid_date(value["date"].as_str().unwrap_or(""))
    {
        return Err("游标设备或日期非法".to_string());
    }
    Ok(value)
}

struct ScanResult {
    events: Vec<IndexedEvent>,
    scanned: usize,
    truncated: bool,
    level_counts: [u64; 4],
    total: u64,
}

fn level_index(level: &str) -> Option<usize> {
    match level {
        "debug" => Some(0),
        "info" => Some(1),
        "warn" => Some(2),
        "error" => Some(3),
        _ => None,
    }
}

fn scan_events(
    root: &Path,
    query: &Query,
    collect_events: bool,
) -> Result<ScanResult, String> {
    let ids = if query.device_id.is_empty() {
        device_ids(root)
    } else {
        if !valid_device_id(&query.device_id) {
            return Err("非法设备 ID".to_string());
        }
        vec![query.device_id.clone()]
    };
    let mut events = Vec::new();
    let mut scanned = 0usize;
    let mut truncated = false;
    let mut level_counts = [0u64; 4];
    let mut total = 0u64;
    'outer: for id in ids {
        let dir = device_dir(root, &id)?;
        let Ok(entries) = fs::read_dir(&dir) else {
            continue;
        };
        let mut files = Vec::new();
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if let Some(date) = parse_file_name(&name, &id) {
                if query.date.is_empty() || query.date == date {
                    files.push((date, entry.path()));
                }
            }
        }
        files.sort();
        for (file_date, path) in files {
            let Ok(file_type) = fs::symlink_metadata(&path).map(|m| m.file_type()) else {
                continue;
            };
            if !file_type.is_file() || file_type.is_symlink() {
                continue;
            }
            let file = match File::open(&path) {
                Ok(file) => file,
                Err(_) => continue,
            };
            for (line_index, line) in BufReader::new(file).lines().enumerate() {
                let Ok(line) = line else { continue };
                scanned += 1;
                if scanned > MAX_SCAN_LINES {
                    truncated = true;
                    break 'outer;
                }
                let Ok(event) = serde_json::from_str::<Value>(&line) else {
                    // 坏行不影响同文件其它事件；旧文本暂时忽略。
                    continue;
                };
                if !query.matches(&event, &file_date) {
                    continue;
                }
                let level = event["level"].as_str().unwrap_or("info");
                let Some(level_index) = level_index(level) else {
                    continue;
                };
                total = total.saturating_add(1);
                level_counts[level_index] = level_counts[level_index].saturating_add(1);
                if collect_events {
                    events.push(IndexedEvent {
                        timestamp: event["timestamp_ms"].as_i64().unwrap_or(0),
                        received: event["received_at_ms"].as_i64().unwrap_or(0),
                        device: id.clone(),
                        file_date: file_date.clone(),
                        line: line_index,
                        event,
                    });
                }
                if total as usize >= MAX_MATCHED_EVENTS {
                    truncated = true;
                    break 'outer;
                }
            }
        }
    }
    Ok(ScanResult {
        events,
        scanned,
        truncated,
        level_counts,
        total,
    })
}

fn query_at(root: &Path, query: Query) -> Result<Value, String> {
    cleanup_at(root, RETENTION_DAYS);
    let counts = if query.include_counts && query.cursor.is_none() {
        let mut count_query = query.clone();
        count_query.include_counts = false;
        count_query.apply_level_filter = false;
        count_query.cursor = None;
        count_query.limit = MAX_MATCHED_EVENTS;
        let summary = scan_events(root, &count_query, false)?;
        Some(json!({
            "debug": summary.level_counts[0],
            "info": summary.level_counts[1],
            "warn": summary.level_counts[2],
            "error": summary.level_counts[3],
            "total": summary.total,
            "truncated": summary.truncated,
        }))
    } else {
        None
    };
    let scan = scan_events(root, &query, true)?;
    let mut events = scan.events;
    let scanned = scan.scanned;
    let truncated = scan.truncated;
    events.sort_by(|a, b| {
        let ord = a.compare(b);
        if query.order_desc {
            ord.reverse()
        } else {
            ord
        }
    });

    let mut start_index = 0;
    if let Some(cursor) = query.cursor.as_deref() {
        let payload = decode_cursor(cursor, &query)?;
        let ts = payload["ts"].as_i64().unwrap_or(0);
        let received = payload["r"].as_i64().unwrap_or(0);
        let device = payload["dev"].as_str().unwrap_or("");
        let date = payload["date"].as_str().unwrap_or("");
        let line = payload["line"].as_u64().unwrap_or(0) as usize;
        let found = events.iter().position(|e| {
            e.timestamp == ts
                && e.received == received
                && e.device == device
                && e.file_date == date
                && e.line == line
        });
        match found {
            Some(index) => start_index = index + 1,
            None => return Err("游标对应的日志已清理，请刷新查询".to_string()),
        }
    }
    let available = events.len().saturating_sub(start_index);
    let take = available.min(query.limit);
    let page = &events[start_index..start_index + take];
    let has_more = available > take;
    let next_cursor = if has_more {
        page.last().map(|e| encode_cursor(e, &query))
    } else {
        None
    };
    Ok(json!({
        "events": page.iter().map(|e| e.event.clone()).collect::<Vec<_>>(),
        "next_cursor": next_cursor,
        "has_more": has_more,
        "scanned": scanned.min(MAX_SCAN_LINES),
        "truncated": truncated,
        "counts": counts,
        "order": if query.order_desc { "desc" } else { "asc" },
    }))
}

pub fn query_events(params: Value) -> Result<Value, String> {
    let query = Query::from_value(&params, false)?;
    query_at(&root()?, query)
}

/// PC 端导出当前筛选的全部结果；与 HTTP 下载共用游标分页和上限。
pub fn export_events_action(params: Value) -> Result<Value, String> {
    let events = export_events(&params)?;
    Ok(json!({ "events": events, "export_limit": MAX_EXPORT }))
}

fn export_events(params: &Value) -> Result<Vec<Value>, String> {
    let root = root()?;
    let mut query = Query::from_value(params, true)?;
    let mut all = Vec::new();
    for _ in 0..(MAX_EXPORT / MAX_LIMIT + 1) {
        query.limit = MAX_LIMIT;
        let page = query_at(&root, query.clone())?;
        if page["truncated"] == true {
            return Err(
                "导出达到节点扫描或匹配上限，请缩小时间范围、指定设备或提高筛选精度后重试"
                    .to_string(),
            );
        }
        let events = page["events"].as_array().cloned().unwrap_or_default();
        let count = events.len();
        all.extend(events);
        if all.len() >= MAX_EXPORT && page["has_more"] == true {
            return Err("导出超过 10000 条上限，请缩小筛选范围后重试".to_string());
        }
        if page["has_more"] != true {
            break;
        }
        query.cursor = page["next_cursor"].as_str().map(str::to_string);
        if query.cursor.is_none() || count == 0 {
            break;
        }
    }
    Ok(all)
}

/// HTTP 响应由原生 TCP 与 hyper 两条路径共用。
pub struct LogHttpResponse {
    pub status: u16,
    pub content_type: String,
    pub body: Vec<u8>,
    pub download_name: Option<String>,
}

impl LogHttpResponse {
    fn json(status: u16, value: Value) -> Self {
        Self {
            status,
            content_type: "application/json; charset=utf-8".to_string(),
            body: serde_json::to_vec(&value).unwrap_or_default(),
            download_name: None,
        }
    }

    pub fn error(status: u16, message: &str) -> Self {
        Self::json(status, json!({ "success": false, "error": message }))
    }
}

fn query_params(query: &str) -> Result<Value, String> {
    let mut params = Map::new();
    for (key, value) in url::form_urlencoded::parse(query.as_bytes()) {
        if key == "levels" {
            let entries = params
                .entry(key.to_string())
                .or_insert_with(|| Value::Array(Vec::new()));
            if let Some(values) = entries.as_array_mut() {
                values.extend(value.split(',').map(|v| Value::String(v.to_string())));
            }
        } else if matches!(key.as_ref(), "start_ms" | "end_ms" | "limit") {
            let Ok(number) = value.parse::<i64>() else {
                return Err(format!("{key} 必须是整数"));
            };
            params.insert(key.to_string(), json!(number));
        } else {
            params.insert(key.to_string(), Value::String(value.into_owned()));
        }
    }
    Ok(Value::Object(params))
}

/// 返回 None 表示不是 `/logs` 路由。授权由调用方与本函数共同校验。
pub fn handle_http(
    method: &str,
    path_with_query: &str,
    config: &NodeServerConfig,
    authorized: bool,
) -> Option<LogHttpResponse> {
    let route = path_with_query.split('?').next().unwrap_or(path_with_query);
    if route != "/logs" && route != "/logs/" && !route.starts_with("/logs/api/") {
        return None;
    }
    if route == "/logs" || route == "/logs/" {
        let html = include_str!("debug_logs_panel.html");
        return Some(LogHttpResponse {
            status: 200,
            content_type: "text/html; charset=utf-8".to_string(),
            body: html.as_bytes().to_vec(),
            download_name: None,
        });
    }
    if !authorized {
        return Some(LogHttpResponse::error(401, "需要 X-SW-Auth 节点授权"));
    }
    if !http_enabled(config) {
        return Some(LogHttpResponse::error(403, "节点日志访问未开启"));
    }
    if method != "GET" {
        return Some(LogHttpResponse::error(405, "日志 API 只支持 GET"));
    }
    let query = path_with_query
        .split_once('?')
        .map(|(_, q)| q)
        .unwrap_or("");
    let params = match query_params(query) {
        Ok(params) => params,
        Err(error) => return Some(LogHttpResponse::error(400, &error)),
    };
    if route == "/logs/api/download" {
        return match export_events(&params) {
            Ok(events) => {
                let body = events
                    .iter()
                    .map(|event| serde_json::to_string(event).unwrap_or_default())
                    .collect::<Vec<_>>()
                    .join("\n");
                Some(LogHttpResponse {
                    status: 200,
                    content_type: "application/x-ndjson; charset=utf-8".to_string(),
                    body: format!("{body}\n").into_bytes(),
                    download_name: Some(format!("device_logs_{}.jsonl", today())),
                })
            }
            Err(error) => Some(log_query_error(&error)),
        };
    }
    let result = match route {
        "/logs/api/devices" => list_devices().map(|data| json!({ "success": true, "data": data })),
        "/logs/api/events" => {
            query_events(params).map(|data| json!({ "success": true, "data": data }))
        }
        _ => Err("未知日志 API".to_string()),
    };
    match result {
        Ok(value) => Some(LogHttpResponse::json(200, value)),
        Err(error) => Some(log_query_error(&error)),
    }
}

fn log_query_error(error: &str) -> LogHttpResponse {
    let status = if error.contains("非法")
        || error.contains("不能")
        || error.contains("最多")
        || error.contains("超过")
        || error.contains("游标")
    {
        400
    } else {
        500
    };
    LogHttpResponse::error(status, error)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicU16;

    struct TestRoot(PathBuf);
    impl TestRoot {
        fn new() -> Self {
            static SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let unique = format!(
                "slime_debug_log_test_{}_{}_{}",
                std::process::id(),
                now_ms(),
                SEQ.fetch_add(1, AtomicOrdering::SeqCst)
            );
            let path = std::env::temp_dir().join(unique);
            fs::create_dir_all(&path).unwrap();
            Self(path)
        }
        fn path(&self) -> &Path {
            &self.0
        }
    }
    impl Drop for TestRoot {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn device(id: &str) -> Value {
        json!({"id": id, "name": "测试手机", "platform": "ios", "app_version": "1.0"})
    }

    fn event(level: &str, message: impl AsRef<str>) -> Value {
        let message = message.as_ref();
        json!({
            "timestamp_ms": now_ms(),
            "level": level,
            "category": "click",
            "message": message,
            "extra": {"keyword": "凡人修仙传", "password": "secret"}
        })
    }

    #[test]
    fn rejects_path_traversal_and_bad_dates() {
        assert!(!valid_device_id("../evil"));
        assert!(!valid_device_id("a/b"));
        assert!(!valid_device_id("/etc/passwd"));
        assert!(!valid_date("2026-12-04x"));
        assert!(valid_date("2026-12-04"));
        let root = Path::new("/tmp/root");
        assert!(device_dir(root, "../../etc").is_err());
    }

    #[test]
    fn redacts_nested_and_url_secrets() {
        let safe = redact_value(
            "params",
            json!({
                "authCode": "123456",
                "search": "保留我",
                "nested": {"token": "abc", "x": "sw_auth=deadbeef&q=1"}
            }),
            0,
        )
        .to_string();
        assert!(!safe.contains("123456"));
        assert!(!safe.contains("deadbeef"));
        assert!(!safe.contains("abc"));
        assert!(safe.contains("保留我"));

        let text = redact_text(
            "password: hunter2, \"token\":\"json-secret\", {sw_auth: header-secret}",
            2000,
        );
        assert!(!text.contains("hunter2"));
        assert!(!text.contains("json-secret"));
        assert!(!text.contains("header-secret"));
        let spaced = redact_text("password: \"correct horse battery staple\"", 2000);
        assert!(!spaced.contains("correct horse"));
        let auth = redact_text("\"Authorization\":\"Basic dXNlcjpwYXNz\"", 2000);
        assert!(!auth.contains("dXNlcjpwYXNz"));
        let escaped = redact_text(
            r#"config_json={\"password\":\"escaped-secret\",\"keyword\":\"保留\"}"#,
            2000,
        );
        assert!(!escaped.contains("escaped-secret"));
        assert!(escaped.contains("保留"));
    }

    #[test]
    fn archives_multiple_devices_and_queries_with_filters() {
        let test = TestRoot::new();
        let root = test.path();
        let d1 = device("dev_first_device");
        let d2 = device("dev_second_device");
        append_at(
            root,
            &d1,
            "session",
            &[
                event("info", "点击设置"),
                event("error", "失败 sw_auth=secret"),
            ],
            &Limits::default(),
        )
        .unwrap();
        append_at(
            root,
            &d2,
            "session",
            &[event("debug", "另一台设备")],
            &Limits::default(),
        )
        .unwrap();

        let devices = list_devices_at(root);
        assert_eq!(devices["devices"].as_array().unwrap().len(), 2);
        let query = Query::from_value(
            &json!({"device_id": "dev_first_device", "levels": ["error"], "query": "失败"}),
            false,
        )
        .unwrap();
        let result = query_at(root, query).unwrap();
        let events = result["events"].as_array().unwrap();
        assert_eq!(events.len(), 1);
        assert!(!events[0].to_string().contains("secret"));
        assert_eq!(events[0]["device_id"], "dev_first_device");
    }

    #[test]
    fn quota_and_bad_rows_are_isolated() {
        let test = TestRoot::new();
        let root = test.path();
        let limits = Limits {
            daily_bytes: 1,
            ..Limits::default()
        };
        assert!(append_at(
            root,
            &device("dev_quota_test"),
            "s",
            &[event("info", "x")],
            &limits
        )
        .is_err());

        append_at(
            root,
            &device("dev_bad_rows"),
            "s",
            &[event("info", "good")],
            &Limits::default(),
        )
        .unwrap();
        let files: Vec<_> = fs::read_dir(root.join("dev_bad_rows"))
            .unwrap()
            .map(|e| e.unwrap().path())
            .filter(|p| p.extension().is_some_and(|e| e == "log"))
            .collect();
        let mut file = OpenOptions::new().append(true).open(&files[0]).unwrap();
        writeln!(file, "这不是 JSON").unwrap();
        let result = query_at(root, Query::from_value(&json!({}), false).unwrap()).unwrap();
        assert_eq!(result["events"].as_array().unwrap().len(), 1);
    }

    #[cfg(unix)]
    #[test]
    fn symlink_log_files_are_never_read() {
        let test = TestRoot::new();
        let root = test.path();
        append_at(
            root,
            &device("dev_symlink_test"),
            "s",
            &[event("info", "good")],
            &Limits::default(),
        )
        .unwrap();
        let dir = root.join("dev_symlink_test");
        let date = today();
        let link = dir.join(format!("debug_dev_symlink_test_{date}.log"));
        fs::remove_file(&link).unwrap();
        let outside = root.join("outside.txt");
        fs::write(&outside, "{\"message\":\"must-not-read\"}\n").unwrap();
        std::os::unix::fs::symlink(&outside, &link).unwrap();
        let result = query_at(root, Query::from_value(&json!({}), false).unwrap()).unwrap();
        assert!(result["events"].as_array().unwrap().is_empty());
        let devices = list_devices_at(root);
        assert!(devices["devices"].as_array().unwrap().is_empty());
    }

    #[test]
    fn global_quota_cannot_be_bypassed_with_new_device_ids() {
        let test = TestRoot::new();
        let root = test.path();
        let limits = Limits {
            global_daily_bytes: 1000,
            max_devices: 1,
            ..Limits::default()
        };
        append_at(
            root,
            &device("dev_global_first"),
            "s",
            &[event("info", "first")],
            &limits,
        )
        .unwrap();
        let rejected = append_at(
            root,
            &device("dev_global_second"),
            "s",
            &[event("info", "second")],
            &limits,
        );
        assert!(rejected.is_err(), "第二个设备必须受全局设备数限制");

        let limits = Limits {
            global_daily_bytes: 1,
            ..Limits::default()
        };
        assert!(append_at(
            root,
            &device("dev_global_bytes"),
            "s",
            &[event("info", "x")],
            &limits
        )
        .is_err());
    }

    #[cfg(unix)]
    #[test]
    fn device_metadata_symlink_is_not_followed() {
        let test = TestRoot::new();
        let root = test.path();
        let id = "dev_meta_symlink";
        append_at(
            root,
            &device(id),
            "s",
            &[event("info", "good")],
            &Limits::default(),
        )
        .unwrap();
        let dir = root.join(id);
        let outside = root.join("outside-meta.json");
        fs::write(&outside, r#"{"name":"leaked-meta"}"#).unwrap();
        fs::remove_file(dir.join("device.json")).unwrap();
        std::os::unix::fs::symlink(&outside, dir.join("device.json")).unwrap();
        let meta = read_device_meta(&dir, id);
        assert_eq!(meta["name"], id);
    }

    #[test]
    fn extreme_time_range_is_rejected_without_overflow() {
        let error = Query::from_value(&json!({ "start_ms": i64::MIN, "end_ms": i64::MAX }), false)
            .unwrap_err();
        assert!(error.contains("31 天"));
        let error = Query::from_value(&json!({ "limit": -1 }), false).unwrap_err();
        assert!(error.contains("limit"));
    }

    #[test]
    fn settings_default_off_and_persist() {
        let test = TestRoot::new();
        let root = test.path();
        assert!(!read_http_enabled_at(root));
        atomic_write_json(&settings_path(root), &json!({"http_enabled": true})).unwrap();
        assert!(read_http_enabled_at(root));
    }

    #[test]
    fn cursor_is_bound_to_filters_and_paginates() {
        let test = TestRoot::new();
        let root = test.path();
        let events = (0..5)
            .map(|i| event("info", format!("事件 {i}")))
            .collect::<Vec<_>>();
        append_at(
            root,
            &device("dev_page_test"),
            "s",
            &events,
            &Limits::default(),
        )
        .unwrap();
        let mut query = Query::from_value(&json!({"limit": 2, "order": "asc"}), false).unwrap();
        let first = query_at(root, query.clone()).unwrap();
        assert_eq!(first["events"].as_array().unwrap().len(), 2);
        assert_eq!(first["has_more"], true);
        query.cursor = first["next_cursor"].as_str().map(str::to_string);
        let second = query_at(root, query.clone()).unwrap();
        assert_eq!(second["events"].as_array().unwrap().len(), 2);
        assert_ne!(
            first["events"][0]["message"],
            second["events"][0]["message"]
        );
        let mut changed = query.clone();
        changed.query = "不存在的筛选".to_string();
        assert!(query_at(root, changed).is_err());
    }

    #[test]
    fn http_handler_requires_access_for_data_but_not_shell() {
        let test = TestRoot::new();
        TEST_HTTP_ROOT.set(test.path().to_path_buf()).ok();
        let config = NodeServerConfig {
            host: "127.0.0.1".into(),
            port: 1,
            ..NodeServerConfig::default()
        };
        HTTP_ACCESS_ENABLED.store(false, AtomicOrdering::SeqCst);
        let shell = handle_http("GET", "/logs", &config, false).unwrap();
        assert_eq!(shell.status, 200);
        assert!(String::from_utf8_lossy(&shell.body).contains("<!doctype html>"));
        let denied = handle_http("GET", "/logs/api/devices?sw_auth=x", &config, false).unwrap();
        assert_eq!(denied.status, 401);
        let forbidden = handle_http("GET", "/logs/api/devices", &config, true).unwrap();
        assert_eq!(forbidden.status, 403);
        HTTP_ACCESS_ENABLED.store(true, AtomicOrdering::SeqCst);
        let ok = handle_http("GET", "/logs/api/devices", &config, true).unwrap();
        assert_eq!(ok.status, 200);
        let bad_number = handle_http(
            "GET",
            "/logs/api/events?start_ms=not-a-number",
            &config,
            true,
        )
        .unwrap();
        assert_eq!(bad_number.status, 400);
    }

    #[test]
    fn signed_read_token_is_other_action_and_expiry_bound() {
        let secret = [7u8; 32];
        let now = 1_800_000_000_000i64;
        let token = issue_read_token_at(&secret, now, 30 * 60_000);
        let claims = verify_read_token_at(&secret, &token, now + 60_000).unwrap();
        assert!(claims.expires_at_ms > now);
        assert!(verify_read_token_at(&secret, &token, claims.expires_at_ms + 1).is_err());
        assert!(verify_read_token_at(&[8u8; 32], &token, now + 60_000).is_err());
        assert!(verify_read_token_at(&secret, &format!("{token}x"), now + 60_000).is_err());
        assert!(verify_read_token_at(&secret, "not-a-token", now + 60_000).is_err());
    }

    #[test]
    fn level_counts_ignore_level_filter_but_keep_other_filters() {
        let test = TestRoot::new();
        let root = test.path();
        append_at(
            root,
            &device("dev_count_test"),
            "s",
            &[
                event("error", "同一关键词 失败"),
                event("error", "其它错误"),
                event("warn", "同一关键词 警告"),
                event("info", "同一关键词 信息"),
            ],
            &Limits::default(),
        )
        .unwrap();
        let data = query_at(
            root,
            Query::from_value(
                &json!({
                    "device_id": "dev_count_test",
                    "query": "同一关键词",
                    "levels": ["error"]
                }),
                false,
            )
            .unwrap(),
        )
        .unwrap();
        assert_eq!(data["events"].as_array().unwrap().len(), 1);
        assert_eq!(data["counts"]["error"], 1);
        assert_eq!(data["counts"]["warn"], 1);
        assert_eq!(data["counts"]["info"], 1);
        assert_eq!(data["counts"]["debug"], 0);
        assert_eq!(data["counts"]["total"], 3);
    }

    #[test]
    fn export_keeps_level_filter_without_computing_counts() {
        let test = TestRoot::new();
        let root = test.path();
        append_at(
            root,
            &device("dev_export_levels"),
            "s",
            &[
                event("error", "上传失败"),
                event("warn", "上传失败重试"),
                event("info", "上传失败"),
            ],
            &Limits::default(),
        )
        .unwrap();
        let params = json!({
            "device_id": "dev_export_levels",
            "levels": ["error"],
            "query": "失败"
        });
        let query = Query::from_value(&params, true).unwrap();
        let page = query_at(root, query).unwrap();
        let events = page["events"].as_array().unwrap();
        assert_eq!(events.len(), 1);
        assert_eq!(events[0]["level"], "error");
    }

    #[test]
    fn token_authorizes_only_log_reads_not_node_actions() {
        let test = TestRoot::new();
        TEST_HTTP_ROOT.set(test.path().to_path_buf()).ok();
        let config = NodeServerConfig {
            host: "127.0.0.1".into(),
            port: 1,
            auth_code_hash: Some("expected-digest".into()),
            ..NodeServerConfig::default()
        };
        HTTP_ACCESS_ENABLED.store(true, AtomicOrdering::SeqCst);
        let now = now_ms();
        let token = issue_read_token_at(read_token_secret().unwrap(), now, 30 * 60_000);
        let path = "/logs/api/devices";
        assert!(super::super::is_authorized(
            &config,
            Some(&token),
            "GET",
            path
        ));
        assert!(!super::super::is_authorized(
            &config,
            Some(&token),
            "POST",
            "/node/call"
        ));
        let response = handle_http("GET", path, &config, true).unwrap();
        assert_eq!(response.status, 200);
        assert!(!String::from_utf8_lossy(&response.body).contains(&token));
    }

    #[allow(dead_code)]
    fn _assert_send_sync(_: AtomicU16) {}
}
