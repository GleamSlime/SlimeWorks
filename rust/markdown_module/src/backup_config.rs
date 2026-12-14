//! 备份非敏感配置、加密秘密存储与配置校验。

use super::backup_paths::read_library_strict;
use super::*;

use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use rand::rngs::OsRng;
use rand::RngCore;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};
use std::fs::OpenOptions;
use std::io::Write;
use std::path::{Path, PathBuf};
use zeroize::Zeroizing;

#[derive(Default)]
pub(super) struct SecretStore {
    pub(super) smtp_password: Option<Zeroizing<String>>,
    pub(super) archive_password: Option<Zeroizing<String>>,
    pub(super) vaults: HashMap<String, Zeroizing<String>>,
}

impl SecretStore {
    fn insert(&mut self, key: &str, value: String) {
        let value = Zeroizing::new(value);
        match key {
            "smtp_password" => self.smtp_password = Some(value),
            "archive_password" => self.archive_password = Some(value),
            _ if key.starts_with("vault:") => {
                self.vaults.insert(key[6..].to_string(), value);
            }
            _ => {}
        }
    }

    fn remove(&mut self, key: &str) {
        match key {
            "smtp_password" => self.smtp_password = None,
            "archive_password" => self.archive_password = None,
            _ if key.starts_with("vault:") => {
                self.vaults.remove(&key[6..]);
            }
            _ => {}
        }
    }

    fn to_wire(&self) -> BTreeMap<String, String> {
        let mut output = BTreeMap::new();
        if let Some(value) = &self.smtp_password {
            output.insert("smtp_password".into(), (**value).clone());
        }
        if let Some(value) = &self.archive_password {
            output.insert("archive_password".into(), (**value).clone());
        }
        for (id, value) in &self.vaults {
            output.insert(format!("vault:{id}"), (**value).clone());
        }
        output
    }

    fn from_wire(values: BTreeMap<String, String>) -> Self {
        let mut secrets = Self::default();
        for (key, value) in values {
            secrets.insert(&key, value);
        }
        secrets
    }
}

pub(super) fn safe_file(root: &Path, name: &str) -> Result<PathBuf, String> {
    if root.is_symlink() || !root.is_dir() {
        return Err("markdown_backup_path_unsafe: 备份目录无效".into());
    }
    let path = root.join(name);
    if path.is_symlink() || (path.exists() && !path.is_file()) {
        return Err("markdown_backup_path_unsafe: 备份配置文件不是普通文件".into());
    }
    Ok(path)
}

pub(super) fn read_json<T: for<'de> Deserialize<'de> + Default>(
    root: &Path,
    name: &str,
) -> Result<T, String> {
    let path = safe_file(root, name)?;
    if !path.exists() {
        return Ok(T::default());
    }
    let bytes = fs_read(&path)?;
    serde_json::from_slice(&bytes)
        .map_err(|_| "markdown_backup_config_invalid: 备份配置无法解析".to_string())
}

fn write_private_new(path: &Path, bytes: &[u8], create_new: bool) -> Result<(), String> {
    let mut options = OpenOptions::new();
    options.write(true);
    if create_new {
        options.create_new(true);
    } else {
        options.create(true).truncate(true);
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(path).map_err(|error| {
        if create_new && error.kind() == std::io::ErrorKind::AlreadyExists {
            "markdown_backup_key_exists: 主密钥已存在".to_string()
        } else {
            "markdown_backup_io: 无法写入私有备份文件".to_string()
        }
    })?;
    file.write_all(bytes)
        .map_err(|_| "markdown_backup_io: 无法写入私有备份文件".to_string())?;
    file.sync_all()
        .map_err(|_| "markdown_backup_io: 无法同步私有备份文件".to_string())?;
    Ok(())
}

pub(super) fn atomic_json<T: Serialize>(
    root: &Path,
    name: &str,
    value: &T,
) -> Result<(), String> {
    let path = safe_file(root, name)?;
    let bytes = serde_json::to_vec(value)
        .map_err(|_| "markdown_backup_config_invalid: 备份配置编码失败".to_string())?;
    let temporary = root.join(format!(".{name}.{}.tmp", uuid::Uuid::new_v4()));
    if temporary.exists() || temporary.is_symlink() {
        return Err("markdown_backup_path_unsafe: 临时配置路径冲突".into());
    }
    write_private_new(&temporary, &bytes, true)?;
    if path.is_symlink() {
        let _ = std::fs::remove_file(&temporary);
        return Err("markdown_backup_path_unsafe: 配置路径不能是符号链接".into());
    }
    std::fs::rename(&temporary, &path)
        .map_err(|_| "markdown_backup_io: 无法替换备份配置".to_string())?;
    Ok(())
}

fn load_master_key(root: &Path) -> Result<Zeroizing<[u8; KEY_LEN]>, String> {
    let path = safe_file(root, MASTER_KEY_FILE)?;
    if !path.exists() {
        let mut generated = Zeroizing::new([0u8; KEY_LEN]);
        OsRng.fill_bytes(&mut *generated);
        write_private_new(&path, &*generated, true)?;
        return Ok(generated);
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(&path)
            .map_err(|_| "markdown_backup_io: 无法读取主密钥属性".to_string())?
            .permissions()
            .mode();
        if mode & 0o077 != 0 {
            return Err("markdown_backup_key_permissions: 主密钥权限过宽".into());
        }
    }
    let bytes = fs_read(&path)?;
    if bytes.len() != KEY_LEN {
        return Err("markdown_backup_key_invalid: 主密钥长度无效".into());
    }
    let mut key = Zeroizing::new([0u8; KEY_LEN]);
    key.copy_from_slice(&bytes);
    Ok(key)
}

pub(super) fn load_secrets(root: &Path) -> Result<SecretStore, String> {
    let path = safe_file(root, SECRETS_FILE)?;
    if !path.exists() {
        return Ok(SecretStore::default());
    }
    let key = load_master_key(root)?;
    let bytes = fs_read(&path)?;
    if bytes.len() < 4 + NONCE_LEN + 16 || &bytes[..4] != SECRET_MAGIC {
        return Err("markdown_backup_secrets_invalid: 秘密文件格式无效".into());
    }
    let nonce = &bytes[4..4 + NONCE_LEN];
    let sealed = &bytes[4 + NONCE_LEN..];
    let cipher = Aes256Gcm::new_from_slice(&*key)
        .map_err(|_| "markdown_backup_crypto: 秘密密钥初始化失败".to_string())?;
    let plain = cipher
        .decrypt(
            Nonce::from_slice(nonce),
            Payload {
                msg: sealed,
                aad: SECRET_AAD,
            },
        )
        .map_err(|_| "markdown_backup_secrets_invalid: 无法解密备份秘密".to_string())?;
    let wire: BTreeMap<String, String> = serde_json::from_slice(&plain)
        .map_err(|_| "markdown_backup_secrets_invalid: 秘密内容无效".to_string())?;
    Ok(SecretStore::from_wire(wire))
}

fn save_secrets(root: &Path, secrets: &SecretStore) -> Result<(), String> {
    let key = load_master_key(root)?;
    let plain = serde_json::to_vec(&secrets.to_wire())
        .map_err(|_| "markdown_backup_crypto: 秘密编码失败".to_string())?;
    let mut nonce_bytes = [0u8; NONCE_LEN];
    OsRng.fill_bytes(&mut nonce_bytes);
    let cipher = Aes256Gcm::new_from_slice(&*key)
        .map_err(|_| "markdown_backup_crypto: 秘密密钥初始化失败".to_string())?;
    let sealed = cipher
        .encrypt(
            Nonce::from_slice(&nonce_bytes),
            Payload {
                msg: &plain,
                aad: SECRET_AAD,
            },
        )
        .map_err(|_| "markdown_backup_crypto: 秘密加密失败".to_string())?;
    let mut bytes = Vec::with_capacity(4 + NONCE_LEN + sealed.len());
    bytes.extend_from_slice(SECRET_MAGIC);
    bytes.extend_from_slice(&nonce_bytes);
    bytes.extend_from_slice(&sealed);
    let path = safe_file(root, SECRETS_FILE)?;
    let temporary = root.join(format!(".{SECRETS_FILE}.{}.tmp", uuid::Uuid::new_v4()));
    write_private_new(&temporary, &bytes, true)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&temporary, std::fs::Permissions::from_mode(0o600));
    }
    std::fs::rename(&temporary, &path)
        .map_err(|_| "markdown_backup_io: 无法替换秘密文件".to_string())?;
    Ok(())
}

fn validate_email_address(value: &str) -> Result<(), String> {
    let value = value.trim();
    if value.len() > 320 || value.is_empty() || value.chars().any(char::is_control) {
        return Err("markdown_backup_invalid_address: 邮箱地址无效".into());
    }
    let mut parts = value.split('@');
    let local = parts.next().unwrap_or("");
    let domain = parts.next().unwrap_or("");
    if parts.next().is_some()
        || local.is_empty()
        || local.len() > 64
        || domain.is_empty()
        || domain.len() > 255
        || local.contains(char::is_whitespace)
        || domain.contains(char::is_whitespace)
        || !domain.contains('.')
        || domain.starts_with('.')
        || domain.ends_with('.')
        || domain.contains("..")
    {
        return Err("markdown_backup_invalid_address: 邮箱地址无效".into());
    }
    Ok(())
}

pub(super) fn validate_config(
    config: &BackupConfig,
    require_delivery: bool,
) -> Result<(), String> {
    let time_valid = config.daily_time.len() == 5
        && config.daily_time.as_bytes().get(2) == Some(&b':')
        && config
            .daily_time
            .get(..2)
            .and_then(|value| value.parse::<u8>().ok())
            .is_some_and(|hour| hour < 24)
        && config
            .daily_time
            .get(3..)
            .and_then(|value| value.parse::<u8>().ok())
            .is_some_and(|minute| minute < 60);
    if !time_valid {
        return Err("markdown_backup_invalid_time: 每日时间必须为 HH:MM".into());
    }
    if !matches!(config.send_mode.as_str(), "changed_only" | "fixed") {
        return Err("markdown_backup_invalid_send_mode: 发送模式无效".into());
    }
    if !(MIN_VOLUME..=MAX_VOLUME).contains(&config.volume_bytes) {
        return Err("markdown_backup_invalid_volume: 每卷必须为 3MiB 至 100MiB".into());
    }
    if config.smtp_port == 0 {
        return Err("markdown_backup_invalid_smtp: SMTP 端口无效".into());
    }
    if !require_delivery {
        return Ok(());
    }
    if config.smtp_host.len() > 253
        || config.smtp_host.is_empty()
        || config.smtp_host.chars().any(char::is_control)
        || config.smtp_host.contains('/')
    {
        return Err("markdown_backup_invalid_smtp: SMTP 主机无效".into());
    }
    validate_email_address(&config.from_address)?;
    if config.recipients.is_empty() || config.recipients.len() > MAX_RECIPIENTS {
        return Err("markdown_backup_invalid_recipients: 至少需要一个收件人".into());
    }
    for recipient in &config.recipients {
        validate_email_address(recipient)?;
    }
    Ok(())
}

fn vault_views(root: &Path, secrets: &SecretStore) -> Vec<Value> {
    let library = read_library_strict(root).ok();
    let Some(library) = library else {
        return Vec::new();
    };
    let mut names = HashMap::new();
    for folder in &library.folders {
        names.insert(folder.id.clone(), folder.name.clone());
    }
    let mut vaults: Vec<Value> = library
        .vaults
        .iter()
        .map(|record| {
            json!({
                "id": record.id,
                "name": names.get(&record.folder_id).cloned().unwrap_or_default(),
                "password_set": secrets.vaults.contains_key(&record.id),
            })
        })
        .collect();
    vaults.sort_by(|a, b| {
        a["id"]
            .as_str()
            .unwrap_or("")
            .cmp(b["id"].as_str().unwrap_or(""))
    });
    vaults
}

pub(super) fn config_json(root: &Path, config: &BackupConfig, secrets: &SecretStore) -> Value {
    let mut value = serde_json::to_value(config).unwrap_or_else(|_| json!({}));
    value["smtp_password_set"] = json!(secrets.smtp_password.is_some());
    value["archive_password_set"] = json!(secrets.archive_password.is_some());
    value["vaults"] = json!(vault_views(root, secrets));
    value
}

pub(super) fn get_config(root: &Path) -> Result<Value, String> {
    let config = read_json::<BackupConfig>(root, CONFIG_FILE)?;
    let secrets = load_secrets(root)?;
    Ok(config_json(root, &config, &secrets))
}

pub(super) fn save_config(root: &Path, params: Value) -> Result<Value, String> {
    let _write_guard = lock_config_writes(root)?;
    // 保存采用部分更新，避免旧客户端漏字段时意外清空 SMTP 等设置。
    let current = read_json::<BackupConfig>(root, CONFIG_FILE)?;
    let mut config = current;
    if let Some(value) = params.get("enabled").and_then(Value::as_bool) {
        config.enabled = value;
    }
    if let Some(value) = params.get("daily_time").and_then(Value::as_str) {
        config.daily_time = value.to_string();
    }
    if let Some(value) = params.get("send_mode").and_then(Value::as_str) {
        config.send_mode = value.to_string();
    }
    if let Some(value) = params.get("smtp_host").and_then(Value::as_str) {
        config.smtp_host = value.trim().to_string();
    }
    if let Some(value) = params.get("smtp_port").and_then(Value::as_u64) {
        config.smtp_port = u16::try_from(value)
            .map_err(|_| "markdown_backup_invalid_smtp: SMTP 端口无效".to_string())?;
    }
    if let Some(value) = params.get("use_ssl").and_then(Value::as_bool) {
        config.use_ssl = value;
    }
    if let Some(value) = params.get("smtp_username").and_then(Value::as_str) {
        config.smtp_username = value.trim().to_string();
    }
    if let Some(value) = params.get("from_address").and_then(Value::as_str) {
        config.from_address = value.trim().to_string();
    }
    if let Some(values) = params.get("recipients").and_then(Value::as_array) {
        config.recipients = values
            .iter()
            .filter_map(Value::as_str)
            .map(str::trim)
            .map(str::to_string)
            .collect();
    }
    if let Some(value) = params.get("volume_bytes").and_then(Value::as_u64) {
        config.volume_bytes = value;
    }
    validate_config(&config, config.enabled)?;
    atomic_json(root, CONFIG_FILE, &config)?;
    let secrets = load_secrets(root)?;
    Ok(config_json(root, &config, &secrets))
}

fn normalize_secret_key(kind: &str, params: &Value) -> Result<String, String> {
    match kind {
        "smtp_password" | "archive_password" => Ok(kind.to_string()),
        "vault_password" | "vault" => {
            let id = params["vault_id"]
                .as_str()
                .or_else(|| params["id"].as_str())
                .ok_or_else(|| "markdown_backup_invalid_vault: 缺少 vault ID".to_string())?;
            normalize_vault_key(id)
        }
        _ => {
            if let Some(id) = kind.strip_prefix("vault:") {
                normalize_vault_key(id)
            } else {
                Err("markdown_backup_invalid_secret_kind: 未知秘密类型".into())
            }
        }
    }
}

fn normalize_vault_key(id: &str) -> Result<String, String> {
    let parsed = uuid::Uuid::parse_str(id)
        .map_err(|_| "markdown_backup_invalid_vault: vault ID 无效".to_string())?;
    Ok(format!("vault:{}", parsed.hyphenated()))
}

pub(super) fn set_secret(root: &Path, params: Value) -> Result<Value, String> {
    let _write_guard = lock_config_writes(root)?;
    let kind = params["kind"].as_str().unwrap_or("");
    let value = params["value"].as_str().unwrap_or("");
    if value.is_empty() || value.len() > MAX_SECRET_LEN {
        return Err("markdown_backup_invalid_secret: 秘密长度无效".into());
    }
    let key = normalize_secret_key(kind, &params)?;
    if key.starts_with("vault:") {
        let library = read_library_strict(root)?;
        let id = &key[6..];
        if !library.vaults.iter().any(|record| record.id == id) {
            return Err("markdown_backup_vault_not_found: 加密域不存在".into());
        }
    }
    let mut secrets = load_secrets(root)?;
    secrets.insert(&key, value.to_string());
    save_secrets(root, &secrets)?;
    Ok(json!({"saved": true}))
}

pub(super) fn clear_secret(root: &Path, params: Value) -> Result<Value, String> {
    let _write_guard = lock_config_writes(root)?;
    let kind = params["kind"].as_str().unwrap_or("");
    let key = normalize_secret_key(kind, &params)?;
    let mut secrets = load_secrets(root)?;
    secrets.remove(&key);
    save_secrets(root, &secrets)?;
    Ok(json!({"cleared": true}))
}
