//! 词库清单与下载文件解析。
//!
//! 词库目录结构（节点数据目录 `ime/dict/`）：
//! - `manifest.json`：版本号、最低客户端版本、支持的方案、`full`/`lite` 两档文件名与 SHA-256；
//! - 各档词库包文件（如 `full-1.0.0.tar.gz`）。
//!
//! 这里不负责生成词库内容，只做安全解析：档位白名单、版本匹配、文件名白名单与
//! `canonicalize` 目录边界校验，避免下载路由被路径穿越利用。

use crate::types::DictTier;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs::File;
use std::io::Read;
use std::path::{Path, PathBuf};

/// 单档词库上限（与下载路由大小限制一致，防止误发布超大包）。
pub const MAX_DICT_FILE_BYTES: u64 = 512 * 1024 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TierInfo {
    pub file: String,
    #[serde(default)]
    pub sha256: String,
    #[serde(default)]
    pub size_bytes: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DictManifest {
    pub version: String,
    #[serde(default = "default_schema_version")]
    pub schema_version: u32,
    #[serde(default)]
    pub min_client_version: String,
    #[serde(default)]
    pub schemas: Vec<String>,
    #[serde(default)]
    pub tiers: std::collections::BTreeMap<String, TierInfo>,
}

fn default_schema_version() -> u32 {
    1
}

/// 解析后的可下载词库文件。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolvedDict {
    pub path: PathBuf,
    pub sha256: String,
    pub size_bytes: u64,
    pub version: String,
    pub tier: DictTier,
}

pub fn dict_root(ime_dir: &Path) -> PathBuf {
    ime_dir.join("dict")
}

pub fn manifest_path(ime_dir: &Path) -> PathBuf {
    dict_root(ime_dir).join("manifest.json")
}

/// 读取清单：不存在返回 `Ok(None)`，存在但损坏返回错误（由调用方提示节点词库包异常）。
pub fn read_manifest(ime_dir: &Path) -> Result<Option<DictManifest>, String> {
    let path = manifest_path(ime_dir);
    if !path.exists() {
        return Ok(None);
    }
    let raw = std::fs::read_to_string(&path).map_err(|e| format!("读取词库清单失败: {e}"))?;
    let manifest: DictManifest =
        serde_json::from_str(&raw).map_err(|e| format!("解析词库清单失败: {e}"))?;
    if manifest.version.trim().is_empty() {
        return Err("词库清单缺少版本号".to_string());
    }
    for (tier, info) in &manifest.tiers {
        DictTier::parse(tier)?;
        validate_file_name(&info.file)?;
    }
    Ok(Some(manifest))
}

/// 词库文件名白名单：只允许简单文件名，禁止路径分隔符、`..` 与绝对路径。
fn validate_file_name(name: &str) -> Result<(), String> {
    let trimmed = name.trim();
    if trimmed.is_empty()
        || trimmed.len() > 128
        || trimmed == "."
        || trimmed == ".."
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains("..")
        || !trimmed
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
    {
        return Err(format!("词库文件名不合法: {name}"));
    }
    Ok(())
}

pub fn sha256_file(path: &Path) -> Result<(String, u64), String> {
    let mut file = File::open(path).map_err(|e| format!("打开词库文件失败: {e}"))?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 64 * 1024];
    let mut total = 0u64;
    loop {
        let read = file
            .read(&mut buf)
            .map_err(|e| format!("读取词库文件失败: {e}"))?;
        if read == 0 {
            break;
        }
        total += read as u64;
        if total > MAX_DICT_FILE_BYTES {
            return Err("词库文件超过大小上限".to_string());
        }
        hasher.update(&buf[..read]);
    }
    let digest = hasher.finalize();
    let hex = digest.iter().map(|b| format!("{b:02x}")).collect::<String>();
    Ok((hex, total))
}

/// 按档位返回清单响应；清单未发布时返回 `version: "0.0.0"`、`ready: false`。
pub fn dictionary_manifest(
    ime_dir: &Path,
    platform: &str,
    arch: &str,
    schema: &str,
    client_version: &str,
    tier_override: Option<&str>,
) -> Result<Value, String> {
    let tier = match tier_override.filter(|t| !t.trim().is_empty()) {
        Some(raw) => DictTier::parse(raw)?,
        None => DictTier::default_for_platform(platform),
    };
    let Some(manifest) = read_manifest(ime_dir)? else {
        return Ok(json!({
            "supported": true,
            "ready": false,
            "version": "0.0.0",
            "tier": tier.as_str(),
            "sha256": "",
            "size_bytes": 0,
            "min_client_version": "0.0.0",
            "schemas": ["luna_pinyin"],
            "schema": schema,
            "platform": platform,
            "arch": arch,
            "client_version": client_version,
            "download_path": "/node/ime/dict",
        }));
    };
    let info = manifest
        .tiers
        .get(tier.as_str())
        .ok_or_else(|| format!("节点未发布 {} 档词库", tier.as_str()))?;
    let file_path = dict_root(ime_dir).join(&info.file);
    ensure_inside_dict_dir(ime_dir, &file_path)?;
    if !file_path.is_file() {
        return Err(format!("节点词库文件缺失: {}", info.file));
    }
    let (computed_sha, computed_size) = sha256_file(&file_path)?;
    if !info.sha256.trim().is_empty() && !info.sha256.eq_ignore_ascii_case(&computed_sha) {
        return Err("节点词库文件与清单 SHA-256 不一致".to_string());
    }
    let sha = if info.sha256.trim().is_empty() {
        computed_sha
    } else {
        info.sha256.to_ascii_lowercase()
    };
    let schemas = if manifest.schemas.is_empty() {
        vec!["luna_pinyin".to_string()]
    } else {
        manifest.schemas.clone()
    };
    Ok(json!({
        "supported": true,
        "ready": true,
        "version": manifest.version,
        "tier": tier.as_str(),
        "sha256": sha,
        "size_bytes": if info.size_bytes > 0 { info.size_bytes } else { computed_size },
        "min_client_version": manifest.min_client_version,
        "schemas": schemas,
        "schema": schema,
        "platform": platform,
        "arch": arch,
        "client_version": client_version,
        "download_path": "/node/ime/dict",
    }))
}

/// 解析下载请求：校验档位、版本匹配与目录边界，并回报 SHA-256（作为 ETag）。
pub fn resolve_dict_file(
    ime_dir: &Path,
    tier: &str,
    version: Option<&str>,
) -> Result<ResolvedDict, String> {
    let tier = DictTier::parse(tier)?;
    let manifest = read_manifest(ime_dir)?
        .ok_or_else(|| "节点尚未发布词库清单".to_string())?;
    if let Some(requested) = version.filter(|v| !v.trim().is_empty()) {
        if requested.trim() != manifest.version {
            return Err(format!(
                "词库版本不匹配: 请求 {}，节点当前 {}",
                requested.trim(),
                manifest.version
            ));
        }
    }
    let info = manifest
        .tiers
        .get(tier.as_str())
        .ok_or_else(|| format!("节点未发布 {} 档词库", tier.as_str()))?;
    let file_path = dict_root(ime_dir).join(&info.file);
    ensure_inside_dict_dir(ime_dir, &file_path)?;
    if !file_path.is_file() {
        return Err(format!("节点词库文件缺失: {}", info.file));
    }
    let (computed_sha, computed_size) = sha256_file(&file_path)?;
    if !info.sha256.trim().is_empty() && !info.sha256.eq_ignore_ascii_case(&computed_sha) {
        return Err("节点词库文件与清单 SHA-256 不一致".to_string());
    }
    let sha = if info.sha256.trim().is_empty() {
        computed_sha
    } else {
        info.sha256.to_ascii_lowercase()
    };
    Ok(ResolvedDict {
        path: file_path,
        sha256: sha,
        size_bytes: if info.size_bytes > 0 { info.size_bytes } else { computed_size },
        version: manifest.version,
        tier,
    })
}

fn ensure_inside_dict_dir(ime_dir: &Path, candidate: &Path) -> Result<(), String> {
    let root = dict_root(ime_dir)
        .canonicalize()
        .map_err(|e| format!("词库目录不可用: {e}"))?;
    let real = candidate
        .canonicalize()
        .map_err(|_| "词库文件不存在".to_string())?;
    if !real.starts_with(&root) {
        return Err("词库文件路径越界".to_string());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "sw_ime_manifest_{}_{}_{}",
            name,
            std::process::id(),
            crate::storage::now_unix()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dict_root(&dir)).unwrap();
        dir
    }

    fn write_fixture(dir: &Path, file_name: &str, content: &[u8], sha_override: Option<&str>) -> String {
        std::fs::write(dict_root(dir).join(file_name), content).unwrap();
        let (sha, size) = sha256_file(&dict_root(dir).join(file_name)).unwrap();
        let manifest = json!({
            "version": "1.0.0",
            "schema_version": 1,
            "min_client_version": "1.0.0",
            "schemas": ["luna_pinyin"],
            "tiers": {
                "full": {"file": file_name, "sha256": sha_override.unwrap_or(&sha), "size_bytes": size},
                "lite": {"file": file_name, "sha256": sha, "size_bytes": size}
            }
        });
        std::fs::write(manifest_path(dir), manifest.to_string()).unwrap();
        sha
    }

    #[test]
    fn 清单缺失时返回未就绪且默认档位按平台() {
        let dir = temp_dir("missing");
        let value = dictionary_manifest(&dir, "ios", "arm64", "luna_pinyin", "1.0", None).unwrap();
        assert_eq!(value["ready"], false);
        assert_eq!(value["tier"], "lite");
        let value = dictionary_manifest(&dir, "windows", "x64", "luna_pinyin", "1.0", None).unwrap();
        assert_eq!(value["tier"], "full");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn 正常发布可解析并校验sha() {
        let dir = temp_dir("ok");
        let sha = write_fixture(&dir, "full-1.0.0.tar.gz", b"fake-dict-bytes", None);
        let value = dictionary_manifest(&dir, "macos", "arm64", "luna_pinyin", "1.0", None).unwrap();
        assert_eq!(value["ready"], true);
        assert_eq!(value["sha256"], sha);
        let resolved = resolve_dict_file(&dir, "full", Some("1.0.0")).unwrap();
        assert_eq!(resolved.sha256, sha);
        assert_eq!(resolved.size_bytes, 15);
        assert!(resolve_dict_file(&dir, "full", Some("9.9.9")).is_err());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn 损坏包与路径穿越被拒绝() {
        let dir = temp_dir("bad");
        write_fixture(&dir, "full-1.0.0.tar.gz", b"fake", Some("deadbeef"));
        assert!(resolve_dict_file(&dir, "full", None).is_err());
        // 篡改清单里的文件名做路径穿越
        let manifest = json!({
            "version": "1.0.0",
            "tiers": {"full": {"file": "../ime_user.db", "sha256": "", "size_bytes": 0}}
        });
        std::fs::write(manifest_path(&dir), manifest.to_string()).unwrap();
        assert!(read_manifest(&dir).is_err());
        // 不存在的档位
        let dir2 = temp_dir("tier");
        write_fixture(&dir2, "full-1.0.0.tar.gz", b"fake", None);
        assert!(resolve_dict_file(&dir2, "huge", None).is_err());
        assert!(resolve_dict_file(&dir2, "lite", None).is_ok());
        let _ = std::fs::remove_dir_all(&dir);
        let _ = std::fs::remove_dir_all(&dir2);
    }
}
