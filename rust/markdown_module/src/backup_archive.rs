use super::*;

use super::backup_export::*;
use super::backup_paths::*;
use sha2::{Digest, Sha256};
use std::io::Read;

pub(super) fn build_encrypted_archive(
    snapshot: &Snapshot,
    export: &ExportResult,
    password: &str,
) -> Result<PathBuf, String> {
    let archive = snapshot.root.join("backup.zip");
    let file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode_0600()
        .open(&archive)
        .map_err(|_| "markdown_backup_archive_failed".to_string())?;
    let mut zip = zip::ZipWriter::new(file);
    let options: zip::write::FileOptions<()> = zip::write::FileOptions::default()
        .compression_method(zip::CompressionMethod::Deflated)
        .compression_level(Some(9))
        .with_aes_encryption(zip::AesMode::Aes256, password);
    let recovery_script = write_recovery_script(&snapshot.root)?;
    // 原始密文库只从已校验的快照复制，仍留在 0700 临时工作区。
    create_private_dir(&snapshot.root.join("encrypted-library"))?;
    copy_regular(
        &snapshot.root.join("library.json"),
        &snapshot.root.join("encrypted-library/library.json"),
    )?;
    for name in ["documents", "assets"] {
        let source = snapshot.root.join(name);
        if source.exists() {
            copy_tree_no_symlinks(&source, &snapshot.root.join("encrypted-library").join(name))?;
        }
    }
    let mut entries: Vec<(String, PathBuf)> = export
        .files
        .iter()
        .map(|file| (format!("plaintext/{}", file.archive_path), file.absolute_path.clone()))
        .collect();
    entries.push(("recovery/recover_mswenc.py".into(), recovery_script));
    add_tree_entries(
        &snapshot.root.join("encrypted-library"),
        "encrypted-library",
        &mut entries,
    )?;
    entries.sort_by(|a, b| a.0.cmp(&b.0));
    for (name, path) in entries {
        validate_zip_entry_name(&name)?;
        zip.start_file(name, options)
            .map_err(|_| "markdown_backup_archive_failed".to_string())?;
        let mut input = File::open(path).map_err(|_| "markdown_backup_archive_failed".to_string())?;
        std::io::copy(&mut input, &mut zip)
            .map_err(|_| "markdown_backup_archive_failed".to_string())?;
    }
    zip.finish().map_err(|_| "markdown_backup_archive_failed".to_string())?;
    Ok(archive)
}

pub(super) fn validate_zip_entry_name(name: &str) -> Result<(), String> {
    if name.is_empty()
        || name.starts_with('/')
        || name.contains('\\')
        || name.split('/').any(|part| part.is_empty() || part == "." || part == "..")
    {
        return Err("markdown_backup_path_unsafe".into());
    }
    Ok(())
}

pub(super) fn write_recovery_script(root: &Path) -> Result<PathBuf, String> {
    let path = root.join("recover_mswenc.py");
    write_new_private(&path, RECOVERY_SCRIPT.as_bytes())?;
    Ok(path)
}

pub(super) const RECOVERY_SCRIPT: &str = r#"#!/usr/bin/env python3
"""Recover SlimeWorks MSWENC01 documents and assets without the app."""
import argparse
import base64
import hashlib
import json
import struct
import uuid
from pathlib import Path

MAGIC = b"MSWENC01"
HEADER_LEN = 69


def b64(value):
    return base64.b64decode(value, validate=True)


def derive_dek(record, password):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    salt = b64(record["salt"])
    try:
        from cryptography.hazmat.primitives.kdf.argon2 import Argon2id
        kek = Argon2id(salt=salt, length=32, iterations=record["t_cost"],
                       lanes=record["p_cost"], memory_cost=record["m_cost_kib"]).derive(password.encode())
    except ImportError:
        from argon2.low_level import Type, hash_secret_raw
        kek = hash_secret_raw(password.encode(), salt,
                              time_cost=record["t_cost"], memory_cost=record["m_cost_kib"],
                              parallelism=record["p_cost"], hash_len=32, type=Type.ID)
    aad = ("markdown-vault-wrap-v1:" + record["id"]).encode()
    return AESGCM(kek).decrypt(b64(record["wrap_nonce"]), b64(record["wrapped_dek"]), aad)


def nonce_for(base, index):
    value = int.from_bytes(base[4:12], "big") ^ index
    return base[:4] + value.to_bytes(8, "big")


def decrypt_file(path, vault, kind, object_id, dek):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    raw = Path(path).read_bytes()
    if len(raw) < HEADER_LEN or raw[:8] != MAGIC or raw[8] != 1:
        raise ValueError("invalid MSWENC01 header")
    chunk_size = struct.unpack(">I", raw[9:13])[0]
    nonce_base = raw[13:25]
    if raw[25:61].decode() != vault:
        raise ValueError("vault mismatch")
    plaintext_len = struct.unpack(">Q", raw[61:69])[0]
    frames = max(1, (plaintext_len + chunk_size - 1) // chunk_size)
    offset = HEADER_LEN
    output = bytearray()
    aes = AESGCM(dek)
    for index in range(frames):
        sealed_len = struct.unpack(">I", raw[offset:offset + 4])[0]
        offset += 4
        sealed = raw[offset:offset + sealed_len]
        offset += sealed_len
        last = index + 1 == frames
        aad = raw[:HEADER_LEN] + kind.encode() + b"\0" + object_id.encode() + b"\0" + index.to_bytes(8, "big") + bytes([last])
        output.extend(aes.decrypt(nonce_for(nonce_base, index), sealed, aad))
    if offset != len(raw) or len(output) != plaintext_len:
        raise ValueError("truncated file or invalid plaintext length")
    return bytes(output)


def safe_child(root, value):
    if not value or value in (".", "..") or "/" in value or "\\" in value or "\0" in value:
        raise ValueError("unsafe path component")
    if root.is_symlink() or not root.is_dir():
        raise ValueError("unsafe parent directory")
    path = root / value
    if path.is_symlink():
        raise ValueError("symlink refused")
    return path


def optional_directory(root, name):
    path = root / name
    if path.is_symlink():
        raise ValueError("unsafe library directory")
    if not path.exists():
        return None
    if not path.is_dir():
        raise ValueError("unsafe library directory")
    return path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--library", required=True)
    parser.add_argument("--vault-id", required=True)
    parser.add_argument("--password", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    library_root = Path(args.library)
    if library_root.is_symlink() or not library_root.is_dir():
        raise ValueError("unsafe library directory")
    vault_id = str(uuid.UUID(args.vault_id))
    if vault_id != args.vault_id:
        raise ValueError("invalid vault id")
    library_file = library_root / "library.json"
    if library_file.is_symlink() or not library_file.is_file():
        raise ValueError("invalid library index")
    library = json.loads(library_file.read_text())
    documents_root = optional_directory(library_root, "documents")
    assets_root = optional_directory(library_root, "assets")
    record = next(v for v in library["vaults"] if v["id"] == vault_id)
    dek = derive_dek(record, args.password)
    output = Path(args.output)
    if output.is_symlink():
        raise ValueError("symlink refused")
    output.mkdir(mode=0o700, parents=True, exist_ok=True)
    if not output.is_dir():
        raise ValueError("unsafe output directory")
    manifest = []
    for document in library["documents"]:
        if document.get("vault_id") != vault_id:
            continue
        document_id = str(uuid.UUID(document["id"]))
        if document_id != document["id"]:
            raise ValueError("invalid document id")
        if documents_root is None:
            raise ValueError("missing documents directory")
        source = safe_child(documents_root, document_id + ".md")
        plain = decrypt_file(source, vault_id, "document", document_id, dek)
        target = safe_child(output, document_id + ".md")
        target.write_bytes(plain)
        manifest.append({"path": target.name, "sha256": hashlib.sha256(plain).hexdigest()})
    for asset in library.get("assets", []):
        document = next((d for d in library["documents"] if d["id"] == asset["document_id"]), None)
        if not document or document.get("vault_id") != vault_id:
            continue
        document_id = str(uuid.UUID(document["id"]))
        reference = asset["reference"]
        if assets_root is None:
            raise ValueError("missing assets directory")
        document_assets = optional_directory(assets_root, document_id)
        if document_assets is None:
            raise ValueError("missing asset directory")
        source = safe_child(document_assets, reference)
        object_id = document_id + ":" + reference
        plain = decrypt_file(source, vault_id, "asset", object_id, dek)
        directory = output / document_id
        if directory.is_symlink():
            raise ValueError("symlink refused")
        directory.mkdir(mode=0o700, exist_ok=True)
        if not directory.is_dir():
            raise ValueError("unsafe output directory")
        target = safe_child(directory, reference)
        target.write_bytes(plain)
        manifest.append({"path": document_id + "/" + reference, "sha256": hashlib.sha256(plain).hexdigest()})
    (output / "recovered-manifest.json").write_text(json.dumps({"files": manifest}, ensure_ascii=False, indent=2))
    print("recovered files:", len(manifest))


if __name__ == "__main__":
    main()
"#;

pub(super) fn add_tree_entries(root: &Path, prefix: &str, entries: &mut Vec<(String, PathBuf)>) -> Result<(), String> {
    if !root.exists() {
        return Ok(());
    }
    for entry in std::fs::read_dir(root).map_err(|_| "markdown_backup_archive_failed".to_string())? {
        let entry = entry.map_err(|_| "markdown_backup_archive_failed".to_string())?;
        let path = entry.path();
        let name = entry.file_name().to_string_lossy().to_string();
        if path.is_symlink() {
            return Err("markdown_backup_path_unsafe".into());
        }
        let entry_name = format!("{prefix}/{name}");
        if path.is_dir() {
            add_tree_entries(&path, &entry_name, entries)?;
        } else if path.is_file() {
            entries.push((entry_name, path));
        }
    }
    Ok(())
}

#[derive(Clone)]
pub(super) struct VolumePlan {
    pub(super) total: u32,
    raw_budget: u64,
    archive_size: u64,
    archive_sha256: String,
}

impl VolumePlan {
    pub(super) fn open_volume(&self, archive: &Path, index: u32) -> Result<Volume, String> {
        if index == 0 || index > self.total {
            return Err("markdown_backup_volume_failed".into());
        }
        let offset = self.raw_budget.saturating_mul(u64::from(index - 1));
        let length = self.raw_budget.min(self.archive_size.saturating_sub(offset));
        let file = File::open(archive).map_err(|_| "markdown_backup_volume_failed".to_string())?;
        let mut reader = std::io::BufReader::new(file);
        std::io::Seek::seek(&mut reader, std::io::SeekFrom::Start(offset))
            .map_err(|_| "markdown_backup_volume_failed".to_string())?;
        let mut bytes = Vec::with_capacity(length as usize);
        reader
            .take(length)
            .read_to_end(&mut bytes)
            .map_err(|_| "markdown_backup_volume_failed".to_string())?;
        if bytes.len() as u64 != length || bytes.is_empty() {
            return Err("markdown_backup_volume_failed".into());
        }
        Ok(Volume {
            sha256: hex_sha256(&bytes),
            bytes,
        })
    }
}

pub(super) struct Volume {
    pub(super) bytes: Vec<u8>,
    sha256: String,
}

pub(super) fn plan_volumes(archive: &Path, budget: u64) -> Result<VolumePlan, String> {
    // 为 MIME 头、Base64 与邮件模块额外封装保留 256KiB；Base64 按 4/3 膨胀。
    let raw_budget = budget
        .saturating_sub(256 * 1024)
        .saturating_mul(3)
        .saturating_div(4);
    if raw_budget < 1024 * 1024 {
        return Err("markdown_backup_invalid_volume".into());
    }
    let file = File::open(archive).map_err(|_| "markdown_backup_volume_failed".to_string())?;
    let archive_size = file
        .metadata()
        .map_err(|_| "markdown_backup_volume_failed".to_string())?
        .len();
    if archive_size == 0 {
        return Err("markdown_backup_archive_empty".into());
    }
    let mut reader = std::io::BufReader::new(file);
    let mut hasher = Sha256::new();
    let mut buffer = [0u8; 256 * 1024];
    loop {
        let count = reader
            .read(&mut buffer)
            .map_err(|_| "markdown_backup_volume_failed".to_string())?;
        if count == 0 {
            break;
        }
        hasher.update(&buffer[..count]);
    }
    let total = u32::try_from(archive_size.div_ceil(raw_budget))
        .map_err(|_| "markdown_backup_volume_failed".to_string())?;
    Ok(VolumePlan {
        total,
        raw_budget,
        archive_size,
        archive_sha256: format!("{:x}", hasher.finalize()),
    })
}

pub(super) fn volume_email(
    config: &BackupConfig,
    password: String,
    batch: &str,
    index: u32,
    plan: &VolumePlan,
    volume: Volume,
) -> OutgoingEmail {
    let file_name = format!("{batch}.zip.{index:03}");
    OutgoingEmail {
        smtp_host: config.smtp_host.clone(),
        smtp_port: config.smtp_port,
        use_ssl: config.use_ssl,
        smtp_username: config.smtp_username.clone(),
        smtp_password: password,
        from_address: config.from_address.clone(),
        recipients: config.recipients.clone(),
        subject: format!("备忘录备份 {batch} 分卷 {index}/{}", plan.total),
        body_text: format!(
            "批次：{batch}\n分卷：{index}/{}\n原始 ZIP 字节数：{}\n整包 SHA-256：{}\n本卷 SHA-256：{}\n请保留全部分卷，按文件名编号顺序直接拼接为 ZIP；先核对整包 SHA-256，再输入独立备份密码解压。",
            plan.total, plan.archive_size, plan.archive_sha256, volume.sha256
        ),
        attachment: Some(OutgoingAttachment {
            file_name,
            bytes: volume.bytes,
        }),
    }
}
