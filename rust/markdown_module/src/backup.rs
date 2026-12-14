//! 备忘录邮件备份：配置、秘密存储与运行编排。
//!
//! 所有对外错误只包含稳定错误码和不含输入内容的说明；底层 IO/加密错误
//! 不直接拼接进响应，避免主机路径、账号或密文细节进入日志。

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use std::collections::{HashMap, HashSet};
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

pub const ACTIONS: &[&str] = &[
    "markdown_backup_get_config",
    "markdown_backup_save_config",
    "markdown_backup_set_secret",
    "markdown_backup_clear_secret",
    "markdown_backup_status",
    "markdown_backup_test_smtp",
    "markdown_backup_run",
];

const CONFIG_FILE: &str = "backup.json";
const STATE_FILE: &str = "backup_state.json";
const SECRETS_FILE: &str = "backup_secrets.enc";
const MASTER_KEY_FILE: &str = ".backup-master-key";
const LOCK_FILE: &str = "backup.lock";
const SECRET_MAGIC: &[u8; 4] = b"MBS1";
const SECRET_AAD: &[u8] = b"markdown-backup-secrets-v1";
const NONCE_LEN: usize = 12;
const KEY_LEN: usize = 32;
const MIN_VOLUME: u64 = 3 * 1024 * 1024;
const MAX_VOLUME: u64 = 100 * 1024 * 1024;
const DEFAULT_VOLUME: u64 = 20 * 1024 * 1024;
const MAX_RECIPIENTS: usize = 100;
const MAX_SECRET_LEN: usize = 4096;
const CLAIM_KEEP_DAYS: i64 = 30;

#[path = "backup_config.rs"]
mod backup_config;
#[path = "backup_archive.rs"]
mod backup_archive;
#[path = "backup_export.rs"]
mod backup_export;
#[path = "backup_paths.rs"]
mod backup_paths;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct BackupConfig {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default = "default_daily_time")]
    pub daily_time: String,
    #[serde(default = "default_send_mode")]
    pub send_mode: String,
    #[serde(default)]
    pub smtp_host: String,
    #[serde(default = "default_smtp_port")]
    pub smtp_port: u16,
    #[serde(default = "default_true")]
    pub use_ssl: bool,
    #[serde(default)]
    pub smtp_username: String,
    #[serde(default)]
    pub from_address: String,
    #[serde(default)]
    pub recipients: Vec<String>,
    #[serde(default = "default_volume")]
    pub volume_bytes: u64,
}

impl Default for BackupConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            daily_time: default_daily_time(),
            send_mode: default_send_mode(),
            smtp_host: String::new(),
            smtp_port: default_smtp_port(),
            use_ssl: true,
            smtp_username: String::new(),
            from_address: String::new(),
            recipients: Vec::new(),
            volume_bytes: default_volume(),
        }
    }
}

fn default_true() -> bool {
    true
}
fn default_daily_time() -> String {
    "20:00".into()
}
fn default_send_mode() -> String {
    "changed_only".into()
}
fn default_smtp_port() -> u16 {
    465
}
fn default_volume() -> u64 {
    DEFAULT_VOLUME
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct BackupState {
    #[serde(default)]
    pub last_scheduled_date: String,
    #[serde(default)]
    pub last_fingerprint: String,
    #[serde(default)]
    pub last_status: String,
    #[serde(default)]
    pub last_error: String,
    #[serde(default)]
    pub last_batch: String,
    #[serde(default)]
    pub volumes_sent: u32,
    #[serde(default)]
    pub volumes_total: u32,
    #[serde(default)]
    pub last_success_at: i64,
    #[serde(default)]
    pub last_run_at: i64,
}

#[derive(Clone)]
pub struct OutgoingAttachment {
    pub file_name: String,
    pub bytes: Vec<u8>,
}

#[derive(Clone)]
pub struct OutgoingEmail {
    pub smtp_host: String,
    pub smtp_port: u16,
    pub use_ssl: bool,
    pub smtp_username: String,
    pub smtp_password: String,
    pub from_address: String,
    pub recipients: Vec<String>,
    pub subject: String,
    pub body_text: String,
    pub attachment: Option<OutgoingAttachment>,
}

/// 邮件模块合并后由其适配器实现；核心备份只依赖这个最小接口。
pub trait BackupMailer: Send + Sync {
    fn send(&self, email: OutgoingEmail) -> Result<(), String>;
    fn test_smtp(&self, email: OutgoingEmail) -> Result<(), String>;
}

#[derive(Default)]
pub struct SmtpMailer;

fn email_account(email: &OutgoingEmail) -> email_module::types::EmailAccountConfig {
    email_module::types::EmailAccountConfig {
        protocol: "smtp".into(),
        host: email.smtp_host.clone(),
        port: email.smtp_port,
        use_ssl: email.use_ssl,
        username: email.smtp_username.clone(),
        password: email.smtp_password.clone(),
        mailbox: String::new(),
        accept_invalid_certs: false,
        timeout_secs: 30,
    }
}

fn outgoing_email(email: OutgoingEmail) -> email_module::outgoing::OutgoingEmail {
    email_module::outgoing::OutgoingEmail {
        from: email.from_address,
        to: email.recipients,
        subject: email.subject,
        text_body: email.body_text,
        attachments: email
            .attachment
            .map(|attachment| {
                vec![email_module::outgoing::OutgoingAttachment::new(
                    attachment.file_name,
                    attachment.bytes,
                )]
            })
            .unwrap_or_default(),
    }
}

impl BackupMailer for SmtpMailer {
    fn send(&self, email: OutgoingEmail) -> Result<(), String> {
        let account = email_account(&email);
        let message = outgoing_email(email);
        email_module::smtp::send(&account, &message)
            .map_err(|_| "markdown_backup_smtp_failed".to_string())
    }

    fn test_smtp(&self, email: OutgoingEmail) -> Result<(), String> {
        self.send(email)
    }
}

static MAILER: OnceLock<Arc<dyn BackupMailer>> = OnceLock::new();

pub fn set_mailer(mailer: Arc<dyn BackupMailer>) {
    let _ = MAILER.set(mailer);
}

fn mailer() -> Arc<dyn BackupMailer> {
    MAILER
        .get()
        .cloned()
        .unwrap_or_else(|| Arc::new(SmtpMailer))
}

fn now_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_secs() as i64)
        .unwrap_or(0)
}

pub fn handles(action: &str) -> bool {
    ACTIONS.contains(&action)
}

pub fn handle(root: &Path, action: &str, params: Value) -> Result<Value, String> {
    match action {
        "markdown_backup_get_config" => get_config(root),
        "markdown_backup_save_config" => save_config(root, params),
        "markdown_backup_set_secret" => set_secret(root, params),
        "markdown_backup_clear_secret" => clear_secret(root, params),
        "markdown_backup_status" => status(root),
        "markdown_backup_test_smtp" => test_smtp(root),
        "markdown_backup_run" => run_action(root, params),
        _ => Err("markdown_unknown_action: 未知备份操作".into()),
    }
}

fn status(root: &Path) -> Result<Value, String> {
    let state = read_json::<BackupState>(root, STATE_FILE)?;
    let config = read_json::<BackupConfig>(root, CONFIG_FILE)?;
    let secrets = load_secrets(root)?;
    let mut value = serde_json::to_value(&state).unwrap_or_else(|_| json!({}));
    value["config"] = config_json(root, &config, &secrets);
    value["running"] = json!(running_processes().contains(root));
    Ok(value)
}

fn smtp_email(config: &BackupConfig, password: String, subject: &str, body: &str) -> OutgoingEmail {
    OutgoingEmail {
        smtp_host: config.smtp_host.clone(),
        smtp_port: config.smtp_port,
        use_ssl: config.use_ssl,
        smtp_username: config.smtp_username.clone(),
        smtp_password: password,
        from_address: config.from_address.clone(),
        recipients: config.recipients.clone(),
        subject: subject.into(),
        body_text: body.into(),
        attachment: None,
    }
}

fn test_smtp(root: &Path) -> Result<Value, String> {
    let config = read_json::<BackupConfig>(root, CONFIG_FILE)?;
    validate_config(&config, true)?;
    let secrets = load_secrets(root)?;
    let password = secrets
        .smtp_password
        .as_deref()
        .cloned()
        .unwrap_or_default();
    mailer()
        .test_smtp(smtp_email(
            &config,
            password,
            "SlimeWorks 备忘录备份测试",
            "这是一封测试邮件。",
        ))
        .map_err(stable_error)?;
    Ok(json!({"ok": true}))
}

fn stable_error(error: String) -> String {
    let code = error.split(':').next().unwrap_or("markdown_backup_failed");
    if code.starts_with("markdown_") && !code.contains(char::is_whitespace) {
        code.to_string()
    } else {
        "markdown_backup_failed".to_string()
    }
}

#[derive(Clone)]
struct RunOptions {
    force: bool,
    scheduled_date: Option<String>,
    now: i64,
}

fn run_action(root: &Path, params: Value) -> Result<Value, String> {
    let options = RunOptions {
        force: params["force"].as_bool().unwrap_or(false),
        scheduled_date: params["scheduled_date"]
            .as_str()
            .or_else(|| params["date"].as_str())
            .map(str::to_string),
        now: now_secs(),
    };
    let result = run_backup_with(root, options, mailer())?;
    let state = read_json::<BackupState>(root, STATE_FILE)?;
    let mut value = serde_json::to_value(state).unwrap_or_else(|_| json!({}));
    value["status"] = json!(result.status);
    value["batch"] = json!(result.batch);
    value["fingerprint"] = json!(result.fingerprint);
    value["volumes_sent"] = json!(result.volumes_sent);
    value["volumes_total"] = json!(result.volumes_total);
    Ok(value)
}

#[cfg(test)]
pub(crate) fn run_for_test(
    root: &Path,
    force: bool,
    mailer: Arc<dyn BackupMailer>,
) -> Result<RunResult, String> {
    let now = now_secs();
    run_backup_with(
        root,
        RunOptions {
            force,
            scheduled_date: Some(local_date(now)),
            now,
        },
        mailer,
    )
}

#[cfg(test)]
pub(crate) fn local_date_for_test() -> String {
    local_date(now_secs())
}

#[cfg(test)]
pub(crate) fn status_for_test(root: &Path) -> BackupState {
    read_json::<BackupState>(root, STATE_FILE).unwrap()
}

#[derive(Clone, Debug, Serialize, Deserialize, Default)]
pub(crate) struct RunResult {
    pub(crate) status: String,
    pub(crate) batch: String,
    pub(crate) volumes_sent: u32,
    pub(crate) volumes_total: u32,
    #[serde(default)]
    pub(crate) fingerprint: String,
}

static RUNNING: OnceLock<Mutex<HashSet<PathBuf>>> = OnceLock::new();
#[cfg(test)]
static AVAILABLE_SPACE_OVERRIDE: OnceLock<Mutex<HashMap<PathBuf, u64>>> = OnceLock::new();

#[cfg(test)]
pub(crate) fn set_available_space_override_for_test(root: &Path, value: Option<u64>) {
    let mut overrides = AVAILABLE_SPACE_OVERRIDE
        .get_or_init(|| Mutex::new(HashMap::new()))
        .lock()
        .unwrap_or_else(|error| error.into_inner());
    if let Some(value) = value {
        overrides.insert(root.to_path_buf(), value);
    } else {
        overrides.remove(root);
    }
}

fn available_space(root: &Path) -> u64 {
    #[cfg(test)]
    {
        if let Some(value) = AVAILABLE_SPACE_OVERRIDE
            .get()
            .and_then(|values| values.lock().ok())
            .and_then(|values| values.get(root).copied())
        {
            return value;
        }
    }
    fs2::available_space(root).unwrap_or(u64::MAX)
}

static CONFIG_WRITE_LOCK: Mutex<()> = Mutex::new(());

pub(super) fn lock_config_writes(root: &Path) -> Result<(std::sync::MutexGuard<'static, ()>, File), String> {
    let process = CONFIG_WRITE_LOCK
        .lock()
        .unwrap_or_else(|error| error.into_inner());
    let file = OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .open(root.join("backup-config.lock"))
        .map_err(|_| "markdown_backup_io: 无法打开配置锁".to_string())?;
    fs2::FileExt::lock_exclusive(&file)
        .map_err(|_| "markdown_backup_io: 无法锁定配置".to_string())?;
    Ok((process, file))
}

fn running_processes() -> std::sync::MutexGuard<'static, HashSet<PathBuf>> {
    RUNNING
        .get_or_init(|| Mutex::new(HashSet::new()))
        .lock()
        .unwrap_or_else(|error| error.into_inner())
}

struct RunLock {
    file: File,
    root: PathBuf,
    entered: bool,
}

impl RunLock {
    fn acquire(root: &Path) -> Result<Self, String> {
        let path = safe_file(root, LOCK_FILE)?;
        let file = OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .mode_0600()
            .open(&path)
            .map_err(|_| "markdown_backup_lock_failed".to_string())?;
        fs2::FileExt::try_lock_exclusive(&file)
            .map_err(|_| "markdown_backup_already_running".to_string())?;
        if !running_processes().insert(root.to_path_buf()) {
            let _ = fs2::FileExt::unlock(&file);
            return Err("markdown_backup_already_running".into());
        }
        Ok(Self {
            file,
            root: root.to_path_buf(),
            entered: true,
        })
    }
}

trait OpenOptionsMode {
    fn mode_0600(&mut self) -> &mut Self;
}

impl OpenOptionsMode for OpenOptions {
    fn mode_0600(&mut self) -> &mut Self {
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            self.mode(0o600)
        }
        #[cfg(not(unix))]
        {
            self
        }
    }
}

impl Drop for RunLock {
    fn drop(&mut self) {
        if self.entered {
            let _ = fs2::FileExt::unlock(&self.file);
            running_processes().remove(&self.root);
        }
    }
}

fn claim_path(root: &Path, date: &str) -> Result<PathBuf, String> {
    if date.len() != 10
        || !date.as_bytes()[..4].iter().all(u8::is_ascii_digit)
        || date.as_bytes()[4] != b'-'
        || !date.as_bytes()[5..7].iter().all(u8::is_ascii_digit)
        || date.as_bytes()[7] != b'-'
        || !date.as_bytes()[8..].iter().all(u8::is_ascii_digit)
    {
        return Err("markdown_backup_invalid_date: 计划日期无效".into());
    }
    safe_file(root, &format!("backup-claim-{date}.json"))
}

fn acquire_claim(root: &Path, date: &str) -> Result<PathBuf, String> {
    let path = claim_path(root, date)?;
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(&path).map_err(|error| {
        if error.kind() == std::io::ErrorKind::AlreadyExists {
            "markdown_backup_already_claimed".to_string()
        } else {
            "markdown_backup_claim_failed".to_string()
        }
    })?;
    file.write_all(format!("{{\"date\":\"{date}\"}}").as_bytes())
        .map_err(|_| "markdown_backup_claim_failed".to_string())?;
    Ok(path)
}

fn cleanup_claims(root: &Path, now: i64) {
    let Ok(entries) = std::fs::read_dir(root) else {
        return;
    };
    for entry in entries.filter_map(Result::ok) {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        let Some(date) = name
            .strip_prefix("backup-claim-")
            .and_then(|value| value.strip_suffix(".json"))
        else {
            continue;
        };
        let Ok(timestamp) = chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d")
            .map(|date| date.and_hms_opt(0, 0, 0).unwrap().and_utc().timestamp())
        else {
            continue;
        };
        if now.saturating_sub(timestamp) > CLAIM_KEEP_DAYS * 86400 {
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

fn fs_read(path: &Path) -> Result<Vec<u8>, String> {
    std::fs::read(path).map_err(|_| "markdown_backup_io: 读取备份文件失败".to_string())
}

fn run_backup_with(
    root: &Path,
    options: RunOptions,
    sender: Arc<dyn BackupMailer>,
) -> Result<RunResult, String> {
    let _lock = RunLock::acquire(root)?;
    let mut state = read_json::<BackupState>(root, STATE_FILE)?;
    state.last_run_at = options.now;
    let config = read_json::<BackupConfig>(root, CONFIG_FILE)?;
    if !config.enabled && !options.force {
        return Err("markdown_backup_disabled".into());
    }
    validate_config(&config, true)?;
    let scheduled_date = options
        .scheduled_date
        .clone()
        .unwrap_or_else(|| local_date(options.now));
    let claim = if options.force {
        None
    } else {
        match acquire_claim(root, &scheduled_date) {
            Ok(path) => Some(path),
            Err(error) if error == "markdown_backup_already_claimed"
                && matches!(state.last_status.as_str(), "success" | "skipped_unchanged") =>
            {
                return Ok(RunResult {
                    status: "skipped".into(),
                    batch: state.last_batch.clone(),
                    volumes_sent: state.volumes_sent,
                    volumes_total: state.volumes_total,
                    fingerprint: state.last_fingerprint.clone(),
                });
            }
            Err(error) => return Err(error),
        }
    };
    // 手动运行（force）只更新 last_run 等运行状态，不能吞掉当天稍后的计划任务。
    if !options.force {
        state.last_scheduled_date = scheduled_date;
    }
    let _ = atomic_json(root, STATE_FILE, &state);
    cleanup_claims(root, options.now);

    let previous_batch = state.last_batch.clone();
    let outcome = execute_locked(root, &config, &mut state, options.force, sender);
    if let Err(error) = &outcome {
        // 只有本次发送循环写入的新批次才能保留 partial_failure；
        // 上次遗留的部分失败不能污染下一次在预检/导出阶段的失败状态。
        let current_partial = state.last_status == "partial_failure"
            && state.last_batch != previous_batch
            && !state.last_batch.is_empty();
        if !current_partial {
            state.last_status = "failed".into();
            state.volumes_sent = 0;
            state.volumes_total = 0;
        }
        state.last_error = stable_error(error.clone());
        let _ = atomic_json(root, STATE_FILE, &state);
    }
    drop(claim);
    outcome
}

fn local_date(now: i64) -> String {
    chrono::DateTime::from_timestamp(now, 0)
        .unwrap_or_default()
        .with_timezone(&chrono::Local)
        .format("%Y-%m-%d")
        .to_string()
}

fn execute_locked(
    root: &Path,
    config: &BackupConfig,
    state: &mut BackupState,
    force: bool,
    sender: Arc<dyn BackupMailer>,
) -> Result<RunResult, String> {
    let library = read_library_strict(root)?;
    let secrets = load_secrets(root)?;
    let source_bytes = source_estimate(root)?;
    let required = space_requirement(source_bytes);
    let available = available_space(root);
    if available < required {
        let _ = try_space_notification(sender, config, secrets.smtp_password.as_deref().map(|value| value.as_str()));
        return Err(format!(
            "markdown_backup_space_insufficient: required_bytes={required}, available_bytes={available}"
        ));
    }
    let archive_password = secrets
        .archive_password
        .as_deref()
        .ok_or_else(|| "markdown_backup_archive_password_missing".to_string())?;
    if archive_password.is_empty() {
        return Err("markdown_backup_archive_password_missing".into());
    }
    for record in &library.vaults {
        let password = secrets.vaults.get(&record.id).ok_or_else(|| {
            "markdown_backup_vault_password_missing: 请补全所有加密文件夹密码".to_string()
        })?;
        let key = super::vault::unlock_vault(record, password)
            .map_err(|_| "markdown_backup_vault_password_wrong".to_string())?;
        drop(key);
    }
    let snapshot = {
        // 与 store 创建及所有文档写操作共用同一把锁，覆盖首次建库的无锁窗口。
        // prepare_root/load_library 只在 store 尚未建立时执行，复制期间阻塞写入。
        let store = super::store(root)?;
        let guard = store.lock().unwrap_or_else(|error| error.into_inner());
        if guard.library.revision != library.revision {
            return Err("markdown_backup_snapshot_changed".into());
        }
        Snapshot::create(root, &library)?
    };
    let keys = unlock_snapshot_vaults(&snapshot.root, &library, &secrets)?;
    let export = export_plaintext(&snapshot, &library, &keys)?;
    let fingerprint = export.fingerprint.clone();
    if !force
        && config.send_mode == "changed_only"
        && state.last_fingerprint == fingerprint
        && matches!(state.last_status.as_str(), "success" | "skipped_unchanged")
    {
        state.last_status = "skipped_unchanged".into();
        state.last_error = String::new();
        state.last_run_at = now_secs();
        atomic_json(root, STATE_FILE, state)?;
        return Ok(RunResult {
            status: "skipped_unchanged".into(),
            batch: state.last_batch.clone(),
            volumes_sent: state.volumes_sent,
            volumes_total: state.volumes_total,
            fingerprint,
        });
    }
    let batch = format!("mb-{}", uuid::Uuid::new_v4());
    let archive_path = build_encrypted_archive(&snapshot, &export, archive_password)?;
    let plan = plan_volumes(&archive_path, config.volume_bytes)?;
    let total = plan.total;
    state.last_batch = batch.clone();
    state.volumes_total = total;
    state.volumes_sent = 0;
    state.last_status = "running".into();
    state.last_error = String::new();
    atomic_json(root, STATE_FILE, state)?;
    for index in 1..=total {
        let volume = plan.open_volume(&archive_path, index).map_err(|error| {
            state.volumes_sent = index.saturating_sub(1);
            state.last_status = "partial_failure".into();
            state.last_error = stable_error(error.clone());
            let _ = atomic_json(root, STATE_FILE, &*state);
            error
        })?;
        let password = secrets.smtp_password.as_ref().map(|value| value.to_string()).unwrap_or_default();
        let email = volume_email(config, password, &batch, index, &plan, volume);
        sender.send(email).map_err(|_| {
            state.volumes_sent = index - 1;
            state.last_status = "partial_failure".into();
            state.last_error = "markdown_backup_smtp_failed".into();
            let _ = atomic_json(root, STATE_FILE, &*state);
            "markdown_backup_smtp_failed".to_string()
        })?;
        state.volumes_sent = index;
        let _ = atomic_json(root, STATE_FILE, &*state);
    }
    state.last_status = "success".into();
    state.last_error = String::new();
    state.last_fingerprint = fingerprint.clone();
    state.last_success_at = now_secs();
    state.last_run_at = now_secs();
    atomic_json(root, STATE_FILE, state)?;
    Ok(RunResult {
        status: "success".into(),
        batch,
        volumes_sent: total,
        volumes_total: total,
        fingerprint,
    })
}

fn try_space_notification(
    sender: Arc<dyn BackupMailer>,
    config: &BackupConfig,
    password: Option<&str>,
) -> Result<(), String> {
    if config.smtp_host.is_empty() || config.recipients.is_empty() {
        return Ok(());
    }
    sender.send(smtp_email(
        config,
        password.unwrap_or_default().to_string(),
        "备忘录备份失败：可用空间不足",
        "备份在复制前停止，未发送部分备份。请清理磁盘空间后手动重试。",
    ))
}


use backup_archive::*;
use backup_config::*;
use backup_export::*;
use backup_paths::*;

#[cfg(test)]
#[path = "backup_tests.rs"]
mod backup_tests;
