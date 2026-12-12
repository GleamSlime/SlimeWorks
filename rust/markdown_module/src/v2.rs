//! Markdown v2：分块附件、文件夹 vault、递归转换和移动边界。

use super::vault::{self, VaultRecord, FILE_CHUNK_SIZE};
use super::*;
use base64::Engine;
use sha2::Digest;
use std::fs::{File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};

const SESSION_TTL_MS: i64 = 24 * 60 * 60 * 1000;
// 上传会话会立即创建密文临时文件；限制未完成会话数量，避免异常客户端耗尽 inode。
const MAX_ACTIVE_UPLOADS: usize = 128;
const MAX_DOCUMENT_UPLOADS: usize = 8;
const MAX_FILE_NAME: usize = 240;
const B64: base64::engine::general_purpose::GeneralPurpose =
    base64::engine::general_purpose::STANDARD;

pub fn handles(action: &str) -> bool {
    V2_ACTIONS.contains(&action)
}

pub fn handle(root: &Path, action: &str, params: Value) -> Result<Value, String> {
    match action {
        "markdown_upload_start" => upload_start(root, params),
        "markdown_upload_chunk" => upload_chunk(root, params),
        "markdown_upload_complete" => upload_complete(root, params),
        "markdown_upload_abort" => upload_abort(root, params),
        "markdown_download_chunk" => download_chunk(root, params),
        "markdown_get_asset_info" => asset_info(root, params),
        "markdown_encrypt_folder" => encrypt_folder(root, params),
        "markdown_decrypt_folder" => decrypt_folder(root, params),
        "markdown_decrypt_document" => decrypt_document(root, params),
        "markdown_unlock_folder" => unlock_folder(root, params),
        "markdown_lock_folder" => lock_folder(root, params),
        "markdown_vault_status" => vault_status(root, params),
        "markdown_recover_folder" => recover_folder(root, params),
        _ => Err(format!("markdown_unknown_action: {action}")),
    }
}

pub fn active_key<'a>(store: &'a Store, vault_id: &str) -> Result<&'a [u8; 32], String> {
    if !store
        .library
        .vaults
        .iter()
        .any(|vault| vault.id == vault_id)
    {
        return Err("markdown_corrupt_metadata: 文档引用了不存在的加密域".into());
    }
    store
        .vault_keys
        .get(vault_id)
        .map(|key| &**key)
        .ok_or_else(|| "markdown_vault_locked: 请先输入密码解锁".to_string())
}

pub fn ensure_vault_write<'a>(
    store: &'a Store,
    vault_id: &str,
) -> Result<Option<&'a [u8; 32]>, String> {
    if vault_id.is_empty() {
        return Ok(None);
    }
    let record = store
        .library
        .vaults
        .iter()
        .find(|vault| vault.id == vault_id)
        .ok_or_else(|| "markdown_corrupt_metadata: 文档引用了不存在的加密域".to_string())?;
    if record.state != "active" {
        return Err(format!(
            "markdown_conversion_pending: 加密域正在{}，请先完成恢复",
            if record.state == "decrypting" {
                "解密"
            } else {
                "加密"
            }
        ));
    }
    active_key(store, vault_id).map(Some)
}

pub fn inherited_vault(library: &Library, parent: &str) -> Result<String, String> {
    if parent.is_empty() {
        return Ok(String::new());
    }
    let mut current = parent;
    let mut visited = HashSet::new();
    while !current.is_empty() {
        if !visited.insert(current) {
            return Err("markdown_corrupt_metadata: 文件夹存在循环".into());
        }
        let folder = library
            .folders
            .iter()
            .find(|folder| folder.id == current)
            .ok_or_else(|| not_found("父文件夹"))?;
        if !folder.vault_id.is_empty() {
            return Ok(folder.vault_id.clone());
        }
        current = &folder.parent_id;
    }
    Ok(String::new())
}

pub fn folder_json(store: &Store, folder: &Folder) -> Value {
    let mut value = serde_json::to_value(folder).unwrap_or_else(|_| json!({}));
    let locked = !folder.vault_id.is_empty() && !store.vault_keys.contains_key(&folder.vault_id);
    value["encrypted"] = json!(!folder.vault_id.is_empty());
    value["locked"] = json!(locked);
    value["unlocked"] = json!(!folder.vault_id.is_empty() && !locked);
    value
}

pub fn document_json(store: &Store, document: &Document) -> Value {
    let mut value = serde_json::to_value(document).unwrap_or_else(|_| json!({}));
    let locked =
        !document.vault_id.is_empty() && !store.vault_keys.contains_key(&document.vault_id);
    value["encrypted"] = json!(!document.vault_id.is_empty());
    value["locked"] = json!(locked);
    value["unlocked"] = json!(!document.vault_id.is_empty() && !locked);
    value
}

pub fn vault_summaries(library: &Library) -> Vec<Value> {
    library
        .vaults
        .iter()
        .map(|record| {
            json!({
                "vault_id": record.id,
                "id": record.folder_id,
                "folder_id": record.folder_id,
                "state": record.state,
                "version": record.version,
                "kdf": record.kdf,
            })
        })
        .collect()
}

pub fn encode_document(
    store: &Store,
    document: &Document,
    content: &[u8],
) -> Result<Vec<u8>, String> {
    if let Some(key) = ensure_vault_write(store, &document.vault_id)? {
        vault::encrypt_bytes(key, &document.vault_id, "document", &document.id, content)
    } else {
        if vault::is_encrypted_bytes(content) {
            return Err("markdown_invalid_content: 正文不能包含密文文件头".into());
        }
        Ok(content.to_vec())
    }
}

fn safe_file_name(raw: &str) -> Result<String, String> {
    let name = raw.trim();
    if name.is_empty()
        || name.len() > MAX_FILE_NAME
        || name == "."
        || name == ".."
        || name.ends_with('.')
        || name.ends_with(' ')
        || name
            .chars()
            .any(|c| c == '/' || c == '\\' || c == '\0' || c.is_control())
    {
        return Err("markdown_invalid_name: 附件名为空、过长或包含非法字符".into());
    }
    Ok(name.to_string())
}

fn safe_extension(file_name: &str) -> String {
    let extension = Path::new(file_name)
        .extension()
        .and_then(|value| value.to_str())
        .unwrap_or("bin");
    let mut cleaned: String = extension
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .take(12)
        .collect();
    if cleaned.is_empty() {
        cleaned = "bin".into();
    }
    cleaned.to_ascii_lowercase()
}

fn ensure_document(store: &Store, document_id: &str) -> Result<Document, String> {
    store
        .library
        .documents
        .iter()
        .find(|document| document.id == document_id)
        .cloned()
        .ok_or_else(|| not_found("文档"))
}

fn cleanup_uploads(root: &Path, store: &mut Store) {
    let now = now_ms();
    let expired: Vec<String> = store
        .uploads
        .iter()
        .filter(|(_, session)| now.saturating_sub(session.last_active) > SESSION_TTL_MS)
        .map(|(id, _)| id.clone())
        .collect();
    for id in expired {
        if let Some(session) = store.uploads.remove(&id) {
            let _ = std::fs::remove_file(session.path);
        }
    }
    let directory = root.join("uploads");
    if let Ok(entries) = std::fs::read_dir(directory) {
        for entry in entries.filter_map(Result::ok) {
            let path = entry.path();
            if path.is_file() {
                if let Ok(metadata) = entry.metadata() {
                    if metadata
                        .modified()
                        .ok()
                        .and_then(|time| time.elapsed().ok())
                        .map(|age| age.as_millis() as i64 > SESSION_TTL_MS)
                        .unwrap_or(false)
                    {
                        let _ = std::fs::remove_file(path);
                    }
                }
            }
        }
    }
}

fn upload_start(root: &Path, params: Value) -> Result<Value, String> {
    let document_id = required_id(&params, "document_id")?;
    let raw_name = params["file_name"].as_str().unwrap_or("attachment");
    let file_name = safe_file_name(raw_name)?;
    let declared_size = match params.get("size") {
        None | Some(Value::Null) => None,
        Some(value) => {
            let size = value
                .as_u64()
                .ok_or_else(|| "markdown_invalid_size: size 必须是非负整数".to_string())?;
            if size > MAX_ASSET {
                return Err("markdown_payload_too_large: 附件不能超过 8 GiB".into());
            }
            Some(size)
        }
    };
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let document = ensure_document(&guard, &document_id)?;
    ensure_vault_write(&guard, &document.vault_id)?;
    // 即使当前是明文目录也加密 part，避免上传期间目录被加密后留下明文。
    let cipher = Some(vault::UploadCipher::new());
    cleanup_uploads(root, &mut guard);
    if guard.uploads.len() >= MAX_ACTIVE_UPLOADS {
        return Err("markdown_upload_busy: 未完成的上传过多，请稍后重试".into());
    }
    if guard
        .uploads
        .values()
        .filter(|session| session.document_id == document_id)
        .count()
        >= MAX_DOCUMENT_UPLOADS
    {
        return Err("markdown_upload_busy: 当前文档有过多未完成上传".into());
    }
    let upload_id = Uuid::new_v4().to_string();
    let path = root.join("uploads").join(format!("{upload_id}.part"));
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&path)
        .map_err(io_error)?;
    guard.uploads.insert(
        upload_id.clone(),
        UploadSession {
            document_id,
            file_name,
            declared_size,
            next_offset: 0,
            received_chunks: 0,
            hasher: sha2::Sha256::new(),
            first_bytes: Vec::new(),
            cipher,
            path,
            last_active: now_ms(),
        },
    );
    Ok(json!({
        "upload_id": upload_id,
        "chunk_size": FILE_CHUNK_SIZE,
        "max_chunk_bytes": FILE_CHUNK_SIZE,
        "next_offset": 0,
        "expires_after_ms": SESSION_TTL_MS,
    }))
}

fn upload_chunk(root: &Path, params: Value) -> Result<Value, String> {
    let upload_id = params["upload_id"].as_str().unwrap_or("");
    valid_id(upload_id)?;
    let offset = params["offset"]
        .as_u64()
        .ok_or_else(|| "markdown_invalid_offset: offset 必须是非负整数".to_string())?;
    let encoded = params["content_base64"]
        .as_str()
        .ok_or_else(|| "markdown_invalid_base64: 缺少 content_base64".to_string())?;
    if encoded.len() > (FILE_CHUNK_SIZE + 2) * 4 / 3 + 8 {
        return Err("markdown_payload_too_large: 单个上传块不能超过 1 MiB".into());
    }
    let bytes = B64
        .decode(encoded)
        .map_err(|_| "markdown_invalid_base64: 附件块无法解码".to_string())?;
    if bytes.len() > FILE_CHUNK_SIZE {
        return Err("markdown_payload_too_large: 单个上传块不能超过 1 MiB".into());
    }
    let chunk_index = match params.get("index") {
        None => None,
        Some(index) => Some(
            index
                .as_u64()
                .ok_or_else(|| "markdown_invalid_offset: index 必须是非负整数".to_string())?,
        ),
    };
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let document_id = guard
        .uploads
        .get(upload_id)
        .ok_or_else(|| "markdown_upload_session_not_found: 上传会话不存在或已过期".to_string())?
        .document_id
        .clone();
    let document = ensure_document(&guard, &document_id)?;
    ensure_vault_write(&guard, &document.vault_id)?;
    let session = guard
        .uploads
        .get_mut(upload_id)
        .ok_or_else(|| "markdown_upload_session_not_found: 上传会话不存在或已过期".to_string())?;
    if offset != session.next_offset {
        return Err(format!(
            "markdown_invalid_offset: 期望 offset={}，实际为 {offset}",
            session.next_offset
        ));
    }
    if let Some(index) = chunk_index {
        if index != session.received_chunks {
            return Err(format!(
                "markdown_invalid_offset: 期望 index={}，实际为 {index}",
                session.received_chunks
            ));
        }
    }
    if let Some(size) = session.declared_size {
        if offset + bytes.len() as u64 > size {
            return Err("markdown_invalid_size: 上传数据超过声明大小".into());
        }
    }
    if offset + bytes.len() as u64 > MAX_ASSET {
        return Err("markdown_payload_too_large: 附件不能超过 8 GiB".into());
    }
    let mut sealed;
    let disk_bytes: &[u8] = match &session.cipher {
        Some(cipher) => {
            sealed = cipher.seal(upload_id, session.received_chunks, &bytes)?;
            // 每个加密 part 记录密文长度，完成时可逐块定位并认证。
            let mut framed = Vec::with_capacity(sealed.len() + 4);
            framed.extend_from_slice(&(sealed.len() as u32).to_be_bytes());
            framed.extend_from_slice(&sealed);
            sealed = framed;
            &sealed
        }
        None => &bytes,
    };
    let mut file = OpenOptions::new()
        .append(true)
        .open(&session.path)
        .map_err(io_error)?;
    file.write_all(disk_bytes).map_err(io_error)?;
    file.flush().map_err(io_error)?;
    session.hasher.update(&bytes);
    if session.first_bytes.len() < 16 {
        let remaining = 16 - session.first_bytes.len();
        session
            .first_bytes
            .extend_from_slice(&bytes[..remaining.min(bytes.len())]);
    }
    session.next_offset += bytes.len() as u64;
    session.received_chunks += 1;
    session.last_active = now_ms();
    Ok(json!({
        "received": bytes.len(),
        "offset": offset,
        "next_offset": session.next_offset,
    }))
}

struct DecryptedUploadReader<'a> {
    file: File,
    cipher: Option<&'a vault::UploadCipher>,
    upload_id: String,
    index: u64,
    buffer: Vec<u8>,
    position: usize,
}

impl<'a> DecryptedUploadReader<'a> {
    fn new(file: File, cipher: Option<&'a vault::UploadCipher>, upload_id: String) -> Self {
        Self {
            file,
            cipher,
            upload_id,
            index: 0,
            buffer: Vec::new(),
            position: 0,
        }
    }

    fn fill(&mut self) -> std::io::Result<bool> {
        let Some(cipher) = self.cipher else {
            return Ok(false);
        };
        let mut length = [0u8; 4];
        match self.file.read_exact(&mut length) {
            Ok(()) => {}
            Err(error) if error.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(true),
            Err(error) => return Err(error),
        }
        let sealed_len = u32::from_be_bytes(length) as usize;
        if sealed_len > FILE_CHUNK_SIZE + 16 || sealed_len < 16 {
            return Err(std::io::Error::new(
                std::io::ErrorKind::InvalidData,
                "invalid encrypted upload chunk",
            ));
        }
        let mut sealed = vec![0u8; sealed_len];
        self.file.read_exact(&mut sealed)?;
        self.buffer = cipher
            .open(&self.upload_id, self.index, &sealed)
            .map_err(|_| {
                std::io::Error::new(
                    std::io::ErrorKind::InvalidData,
                    "upload authentication failed",
                )
            })?;
        self.index += 1;
        self.position = 0;
        Ok(false)
    }
}

impl Read for DecryptedUploadReader<'_> {
    fn read(&mut self, output: &mut [u8]) -> std::io::Result<usize> {
        if self.cipher.is_none() {
            return self.file.read(output);
        }
        loop {
            if self.position < self.buffer.len() {
                let count = (self.buffer.len() - self.position).min(output.len());
                output[..count].copy_from_slice(&self.buffer[self.position..self.position + count]);
                self.position += count;
                return Ok(count);
            }
            if self.fill()? {
                return Ok(0);
            }
        }
    }
}

fn upload_complete(root: &Path, params: Value) -> Result<Value, String> {
    let upload_id = params["upload_id"].as_str().unwrap_or("");
    valid_id(upload_id)?;
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let session = guard
        .uploads
        .get(upload_id)
        .ok_or_else(|| "markdown_upload_session_not_found: 上传会话不存在或已过期".to_string())?;
    if let Some(size) = session.declared_size {
        if size != session.next_offset {
            return Err(format!(
                "markdown_invalid_size: 声明 {size} 字节，实际收到 {} 字节",
                session.next_offset
            ));
        }
    }
    let document = ensure_document(&guard, &session.document_id)?;
    let key = ensure_vault_write(&guard, &document.vault_id)?;
    let (image_extension, image_mime) = sniff_image(&session.first_bytes)
        .map(|(extension, mime)| (Some(extension), Some(mime)))
        .unwrap_or((None, None));
    let extension = image_extension
        .map(str::to_string)
        .unwrap_or_else(|| safe_extension(&session.file_name));
    let reference = format!("{}.{extension}", Uuid::new_v4());
    let directory = assets_dir(root, &document.id)?;
    if let Some(parent) = directory.parent() {
        if parent.is_symlink() {
            return Err("markdown_path_escape: 附件根目录不能是符号链接".into());
        }
    }
    std::fs::create_dir_all(&directory).map_err(io_error)?;
    let destination = directory.join(&reference);
    if destination.exists() || destination.is_symlink() {
        return Err("markdown_path_escape: 附件 ID 冲突".into());
    }
    let temporary = directory.join(format!(".{}.upload-tmp", Uuid::new_v4()));
    let object_id = asset_object(&document.id, &reference);
    let result = (|| {
        let part = File::open(&session.path).map_err(io_error)?;
        let mut input =
            DecryptedUploadReader::new(part, session.cipher.as_ref(), upload_id.to_string());
        if let Some(key) = key {
            let mut output = File::create(&temporary).map_err(io_error)?;
            vault::encrypt_stream(
                key,
                &document.vault_id,
                "asset",
                &object_id,
                session.next_offset,
                &mut input,
                &mut output,
            )?;
        } else {
            let mut output = File::create(&temporary).map_err(io_error)?;
            std::io::copy(&mut input, &mut output).map_err(io_error)?;
            output.flush().map_err(io_error)?;
        }
        std::fs::rename(&temporary, &destination).map_err(io_error)?;
        Ok(())
    })();
    if let Err(error) = result {
        let _ = std::fs::remove_file(&temporary);
        return Err(error);
    }
    let size = session.next_offset;
    let sha256 = format!("{:x}", session.hasher.clone().finalize());
    let kind = if image_extension.is_some() {
        "image"
    } else {
        "file"
    };
    let mime_type = image_mime.unwrap_or("application/octet-stream");
    let file_name = session.file_name.clone();
    guard
        .library
        .assets
        .retain(|asset| !(asset.document_id == document.id && asset.reference == reference));
    guard.library.assets.push(AssetRecord {
        document_id: document.id.clone(),
        reference: reference.clone(),
        file_name: file_name.clone(),
        size,
        sha256: sha256.clone(),
        kind: kind.into(),
        mime_type: mime_type.into(),
        created_at: now_ms(),
    });
    guard.library.revision = guard.library.revision.saturating_add(1);
    if let Err(error) = write_library(root, &guard.library) {
        guard.library.assets.pop();
        let _ = std::fs::remove_file(&destination);
        return Err(error);
    }
    if let Some(session) = guard.uploads.remove(upload_id) {
        let _ = std::fs::remove_file(session.path);
    }
    let markdown = if kind == "image" {
        format!("![](assets/{reference})")
    } else {
        format!("[{}](assets/{reference})", file_name.replace(']', "\\]"))
    };
    Ok(json!({
        "ref": reference,
        "markdown": markdown,
        "file_name": file_name,
        "size": size,
        "kind": kind,
        "is_image": kind == "image",
        "sha256": sha256,
        "asset": {"mime_type": mime_type, "size": size, "sha256": sha256, "kind": kind},
        "revision": guard.library.revision,
    }))
}

fn upload_abort(root: &Path, params: Value) -> Result<Value, String> {
    let upload_id = params["upload_id"].as_str().unwrap_or("");
    valid_id(upload_id)?;
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(session) = guard.uploads.remove(upload_id) {
        let _ = std::fs::remove_file(session.path);
    }
    Ok(json!({"aborted": true}))
}

fn asset_object(document_id: &str, reference: &str) -> String {
    asset_object_for(document_id, reference)
}

pub fn asset_object_for(document_id: &str, reference: &str) -> String {
    format!("{document_id}:{reference}")
}

fn asset_path(root: &Path, document_id: &str, reference: &str) -> Result<PathBuf, String> {
    let directory = assets_dir(root, document_id)?;
    let path = directory.join(reference);
    if path.is_symlink() || !path.is_file() {
        return Err(not_found("附件"));
    }
    Ok(path)
}

fn asset_record<'a>(
    store: &'a Store,
    document_id: &str,
    reference: &str,
) -> Option<&'a AssetRecord> {
    store
        .library
        .assets
        .iter()
        .find(|asset| asset.document_id == document_id && asset.reference == reference)
}

fn plain_asset_size(path: &Path, document: &Document) -> Result<u64, String> {
    if !document.vault_id.is_empty() {
        return Err("markdown_vault_locked: 附件尚未解锁".into());
    }
    Ok(std::fs::metadata(path).map_err(io_error)?.len())
}

fn download_chunk(root: &Path, params: Value) -> Result<Value, String> {
    let document_id = required_id(&params, "document_id")?;
    let reference = valid_asset_ref(params["ref"].as_str().unwrap_or(""))?;
    let offset = params["offset"].as_u64().unwrap_or(0);
    let length = params["length"].as_u64().unwrap_or(FILE_CHUNK_SIZE as u64);
    if length == 0 || length > FILE_CHUNK_SIZE as u64 {
        return Err("markdown_payload_too_large: 下载块长度必须为 1..=1 MiB".into());
    }
    let store = store(root)?;
    let guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let document = ensure_document(&guard, &document_id)?;
    let path = asset_path(root, &document_id, &reference)?;
    let encrypted = vault::is_encrypted_file(&path)?;
    let (size, key) = if !document.vault_id.is_empty() {
        let key = active_key(&guard, &document.vault_id)?;
        if !encrypted {
            return Err("markdown_conversion_pending: 附件尚未完成加密转换".into());
        }
        (vault::plaintext_len(&path, &document.vault_id)?, Some(key))
    } else {
        if encrypted {
            return Err("markdown_conversion_pending: 附件密文与索引状态不一致".into());
        }
        (plain_asset_size(&path, &document)?, None)
    };
    if offset > size {
        return Err("markdown_invalid_offset: 下载偏移超过文件大小".into());
    }
    let length = length as usize;
    let mut output = Vec::with_capacity(length.min(64 * 1024));
    if offset < size {
        if let Some(key) = key {
            let object_id = asset_object(&document_id, &reference);
            let mut frame_index = offset / FILE_CHUNK_SIZE as u64;
            let mut within = (offset % FILE_CHUNK_SIZE as u64) as usize;
            while output.len() < length {
                let (frame, _) = vault::read_frame_at(
                    key,
                    &document.vault_id,
                    "asset",
                    &object_id,
                    &path,
                    frame_index,
                )?;
                if within >= frame.len() {
                    return Err("markdown_cipher_format: 分块偏移无效".into());
                }
                let available = frame.len() - within;
                let take = available.min(length - output.len());
                output.extend_from_slice(&frame[within..within + take]);
                frame_index += 1;
                within = 0;
                if offset + output.len() as u64 >= size {
                    break;
                }
            }
        } else {
            let mut file = File::open(&path).map_err(io_error)?;
            file.seek(SeekFrom::Start(offset)).map_err(io_error)?;
            let mut limited = file.take(length as u64);
            limited.read_to_end(&mut output).map_err(io_error)?;
        }
    }
    let next_offset = offset + output.len() as u64;
    if next_offset > size {
        return Err("markdown_cipher_format: 读取长度超过明文大小".into());
    }
    let eof = next_offset == size;
    let record = asset_record(&guard, &document_id, &reference);
    let file_name = record
        .map(|asset| asset.file_name.clone())
        .unwrap_or_else(|| reference.clone());
    let sha256 = match record {
        Some(asset) => asset.sha256.clone(),
        None => hash_file(&path)?,
    };
    Ok(json!({
        "content_base64": B64.encode(&output),
        "size": size,
        "offset": offset,
        "next_offset": next_offset,
        "eof": eof,
        "file_name": file_name,
        "sha256": sha256,
        "mime_type": record.map(|asset| asset.mime_type.as_str()).unwrap_or("application/octet-stream"),
        "kind": record.map(|asset| asset.kind.as_str()).unwrap_or("file"),
    }))
}

fn hash_file(path: &Path) -> Result<String, String> {
    let mut file = File::open(path).map_err(io_error)?;
    let mut hasher = sha2::Sha256::new();
    let mut buffer = [0u8; 64 * 1024];
    loop {
        let read = file.read(&mut buffer).map_err(io_error)?;
        if read == 0 {
            break;
        }
        hasher.update(&buffer[..read]);
    }
    Ok(format!("{:x}", hasher.finalize()))
}

fn asset_info(root: &Path, params: Value) -> Result<Value, String> {
    let document_id = required_id(&params, "document_id")?;
    let reference = valid_asset_ref(params["ref"].as_str().unwrap_or(""))?;
    let store = store(root)?;
    let guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let document = ensure_document(&guard, &document_id)?;
    let path = asset_path(root, &document_id, &reference)?;
    let record = asset_record(&guard, &document_id, &reference);
    let locked =
        !document.vault_id.is_empty() && !guard.vault_keys.contains_key(&document.vault_id);
    let size = if locked {
        record.map(|asset| asset.size).unwrap_or(0)
    } else if !document.vault_id.is_empty() {
        vault::plaintext_len(&path, &document.vault_id)?
    } else {
        std::fs::metadata(&path).map_err(io_error)?.len()
    };
    Ok(json!({
        "document_id": document_id,
        "ref": reference,
        "file_name": record.map(|asset| asset.file_name.clone()).unwrap_or_else(|| reference.clone()),
        "size": size,
        "sha256": record.map(|asset| asset.sha256.clone()).unwrap_or_default(),
        "kind": record.map(|asset| asset.kind.clone()).unwrap_or_else(|| "file".into()),
        "mime_type": record.map(|asset| asset.mime_type.clone()).unwrap_or_else(|| "application/octet-stream".into()),
        "vault_id": document.vault_id,
        "encrypted": !document.vault_id.is_empty(),
        "locked": locked,
        "unlocked": !document.vault_id.is_empty() && !locked,
    }))
}

pub fn subtree_ids(library: &Library, root_id: &str) -> Result<(Vec<String>, Vec<String>), String> {
    subtree(library, root_id)
}

fn subtree(library: &Library, root_id: &str) -> Result<(Vec<String>, Vec<String>), String> {
    if !library.folders.iter().any(|folder| folder.id == root_id) {
        return Err(not_found("文件夹"));
    }
    let mut folder_ids = vec![root_id.to_string()];
    let mut index = 0;
    while index < folder_ids.len() {
        let parent = folder_ids[index].clone();
        for folder in &library.folders {
            if folder.parent_id == parent && !folder_ids.contains(&folder.id) {
                folder_ids.push(folder.id.clone());
            }
        }
        index += 1;
    }
    let document_ids = library
        .documents
        .iter()
        .filter(|document| folder_ids.contains(&document.folder_id))
        .map(|document| document.id.clone())
        .collect();
    Ok((folder_ids, document_ids))
}

fn find_vault_record<'a>(library: &'a Library, target_id: &str) -> Option<&'a VaultRecord> {
    if let Some(folder) = library.folders.iter().find(|folder| folder.id == target_id) {
        if !folder.vault_id.is_empty() {
            if let Some(record) = library
                .vaults
                .iter()
                .find(|record| record.id == folder.vault_id)
            {
                return Some(record);
            }
        }
    }
    if let Some(document) = library
        .documents
        .iter()
        .find(|document| document.id == target_id)
    {
        if !document.vault_id.is_empty() {
            if let Some(record) = library
                .vaults
                .iter()
                .find(|record| record.id == document.vault_id)
            {
                return Some(record);
            }
        }
    }
    library
        .vaults
        .iter()
        .find(|record| record.id == target_id || record.folder_id == target_id)
}

fn vault_for_folder(library: &Library, folder_id: &str) -> Result<String, String> {
    if let Some(record) = find_vault_record(library, folder_id) {
        return Ok(record.id.clone());
    }
    let known = library.folders.iter().any(|folder| folder.id == folder_id)
        || library
            .documents
            .iter()
            .any(|document| document.id == folder_id);
    if known {
        Err("markdown_not_encrypted: 目标尚未加密".into())
    } else {
        Err(not_found("文件夹或加密域"))
    }
}

/// 删除不再被任何文件夹或文档引用的密钥记录，返回应从进程内存清除的 ID。
pub fn retain_referenced_vaults(library: &mut Library) -> Vec<String> {
    let used_ids: HashSet<String> = library
        .folders
        .iter()
        .map(|folder| folder.vault_id.clone())
        .chain(
            library
                .documents
                .iter()
                .map(|document| document.vault_id.clone()),
        )
        .filter(|id| !id.is_empty())
        .collect();
    let mut removed = Vec::new();
    library.vaults.retain(|record| {
        let used = used_ids.contains(&record.id);
        if !used {
            removed.push(record.id.clone());
        }
        used
    });
    removed
}

/// 一个 vault 可能仍被已移出原文件夹的条目共享。只有确认没有任何索引引用
/// 时才能删除 DEK；否则必须把记录恢复为 active，供剩余密文继续使用。
fn finish_vault_references(guard: &mut Store, vault_id: &str) {
    let removed = retain_referenced_vaults(&mut guard.library);
    if removed.contains(&vault_id.to_string()) {
        guard.vault_keys.remove(vault_id);
        return;
    }
    if let Some(record) = guard
        .library
        .vaults
        .iter_mut()
        .find(|record| record.id == vault_id)
    {
        record.state = "active".into();
    }
}

pub fn forget_document_assets(library: &mut Library, document_ids: &[String]) {
    library
        .assets
        .retain(|asset| !document_ids.contains(&asset.document_id));
}

fn record_for_folder<'a>(library: &'a Library, folder_id: &str) -> Result<&'a VaultRecord, String> {
    let vault_id = vault_for_folder(library, folder_id)?;
    library
        .vaults
        .iter()
        .find(|record| record.id == vault_id)
        .ok_or_else(|| "markdown_corrupt_metadata: 找不到加密域密钥记录".into())
}

fn unlock_folder(root: &Path, params: Value) -> Result<Value, String> {
    let id = required_id(&params, "id")?;
    let password = params["password"].as_str().unwrap_or("");
    vault::validate_password(password)?;
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let record = record_for_folder(&guard.library, &id)?.clone();
    let key = vault::unlock_vault(&record, password)?;
    guard.vault_keys.insert(record.id.clone(), key);
    Ok(vault_status_value(&guard, &record))
}

fn lock_folder(root: &Path, params: Value) -> Result<Value, String> {
    let id = required_id(&params, "id")?;
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let vault_id = vault_for_folder(&guard.library, &id)?;
    guard.vault_keys.remove(&vault_id);
    let record = guard
        .library
        .vaults
        .iter()
        .find(|record| record.id == vault_id)
        .cloned()
        .ok_or_else(|| "markdown_corrupt_metadata: 找不到加密域".to_string())?;
    Ok(vault_status_value(&guard, &record))
}

fn vault_status_value(store: &Store, record: &VaultRecord) -> Value {
    let unlocked = store.vault_keys.contains_key(&record.id);
    let mut value = json!({
        "id": record.folder_id,
        "folder_id": record.folder_id,
        "vault_id": record.id,
        "encrypted": true,
        "locked": !unlocked,
        "unlocked": unlocked,
        "state": record.state,
        "kdf": record.kdf,
        "version": record.version,
    });
    if let Some(folder) = store
        .library
        .folders
        .iter()
        .find(|folder| folder.id == record.folder_id)
    {
        value["folder"] = folder_json(store, folder);
    }
    value
}

fn vault_status(root: &Path, params: Value) -> Result<Value, String> {
    let id = required_id(&params, "id")?;
    let store = store(root)?;
    let guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let folder = guard
        .library
        .folders
        .iter()
        .find(|folder| folder.id == id)
        .ok_or_else(|| not_found("文件夹"))?;
    if folder.vault_id.is_empty() {
        return Ok(json!({
            "id": id,
            "folder_id": id,
            "vault_id": "",
            "encrypted": false,
            "locked": false,
            "unlocked": false,
            "state": "plain",
        }));
    }
    let record = guard
        .library
        .vaults
        .iter()
        .find(|record| record.id == folder.vault_id)
        .ok_or_else(|| "markdown_corrupt_metadata: 找不到加密域".to_string())?;
    Ok(vault_status_value(&guard, record))
}

fn encrypt_folder(root: &Path, params: Value) -> Result<Value, String> {
    let id = required_id(&params, "id")?;
    let password = params["password"].as_str().unwrap_or("");
    vault::validate_password(password)?;
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let existing_vault = guard
        .library
        .folders
        .iter()
        .find(|folder| folder.id == id)
        .ok_or_else(|| not_found("文件夹"))?
        .vault_id
        .clone();
    if !existing_vault.is_empty() {
        let record = guard
            .library
            .vaults
            .iter()
            .find(|record| record.id == existing_vault)
            .cloned()
            .ok_or_else(|| "markdown_corrupt_metadata: 找不到加密域".to_string())?;
        if record.state == "encrypting" && record.folder_id == id {
            let key = vault::unlock_vault(&record, password)?;
            guard.vault_keys.insert(record.id.clone(), key);
            return finish_encrypt(root, &mut guard, &record);
        }
        return Err("markdown_already_encrypted: 文件夹已加密".into());
    }
    if inherited_vault(&guard.library, &id)? != "" {
        return Err("markdown_nested_vault: 不能在加密域内再建立独立密码域".into());
    }
    let (folder_ids, document_ids) = subtree(&guard.library, &id)?;
    if let Some(other) = guard
        .library
        .documents
        .iter()
        .filter(|document| document_ids.contains(&document.id))
        .find(|document| !document.vault_id.is_empty())
    {
        return Err(format!(
            "markdown_nested_vault: 子树包含其他加密域（文档 {}）",
            other.id
        ));
    }
    if guard
        .library
        .folders
        .iter()
        .filter(|folder| folder_ids.contains(&folder.id))
        .any(|folder| !folder.vault_id.is_empty())
    {
        return Err("markdown_nested_vault: 子文件夹已属于其他加密域".into());
    }
    let vault_id = Uuid::new_v4().to_string();
    let (record, key) = vault::create_vault(vault_id.clone(), id.clone(), password)?;
    let previous = guard.library.clone();
    guard.library.vaults.push(record.clone());
    for folder in &mut guard.library.folders {
        if folder_ids.contains(&folder.id) {
            folder.vault_id = vault_id.clone();
        }
    }
    for document in &mut guard.library.documents {
        if document_ids.contains(&document.id) {
            document.vault_id = vault_id.clone();
        }
    }
    guard.library.revision = guard.library.revision.saturating_add(1);
    if let Err(error) = write_library(root, &guard.library) {
        guard.library = previous;
        return Err(error);
    }
    guard.vault_keys.insert(vault_id.clone(), key);
    match convert_subtree(root, &mut guard, &folder_ids, &document_ids, true) {
        Ok((documents, assets)) => {
            let mut record = record;
            record.state = "active".into();
            if let Some(stored) = guard
                .library
                .vaults
                .iter_mut()
                .find(|item| item.id == vault_id)
            {
                stored.state = "active".into();
            }
            guard.library.revision = guard.library.revision.saturating_add(1);
            if let Err(error) = write_library(root, &guard.library) {
                return Err(error);
            }
            Ok(encrypt_result(&guard, &record, documents, assets))
        }
        Err(error) => Err(format!(
            "markdown_conversion_incomplete: 递归加密中断，可使用原密码重试恢复；{error}"
        )),
    }
}

fn encrypt_result(store: &Store, record: &VaultRecord, documents: usize, assets: usize) -> Value {
    let mut result = vault_status_value(store, record);
    result["documents"] = json!(documents);
    result["assets"] = json!(assets);
    result["vault_id"] = json!(record.id);
    result
}

fn finish_encrypt(root: &Path, guard: &mut Store, record: &VaultRecord) -> Result<Value, String> {
    let (folder_ids, document_ids) = subtree(&guard.library, &record.folder_id)?;
    let (documents, assets) = convert_subtree(root, guard, &folder_ids, &document_ids, true)?;
    if let Some(stored) = guard
        .library
        .vaults
        .iter_mut()
        .find(|item| item.id == record.id)
    {
        stored.state = "active".into();
    }
    guard.library.revision = guard.library.revision.saturating_add(1);
    write_library(root, &guard.library)?;
    let stored = guard
        .library
        .vaults
        .iter()
        .find(|item| item.id == record.id)
        .cloned()
        .unwrap_or_else(|| record.clone());
    Ok(encrypt_result(guard, &stored, documents, assets))
}

fn decrypt_folder(root: &Path, params: Value) -> Result<Value, String> {
    let id = required_id(&params, "id")?;
    let password = params["password"].as_str().unwrap_or("");
    vault::validate_password(password)?;
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let record = record_for_folder(&guard.library, &id)?.clone();
    let key = vault::unlock_vault(&record, password)?;
    guard.vault_keys.insert(record.id.clone(), key);
    if record.state == "encrypting" {
        // 加密尚未完成时先完成加密，再执行解密，避免遗漏仍是明文的文件。
        finish_encrypt(root, &mut guard, &record)?;
    }
    let (folder_ids, document_ids) = subtree(&guard.library, &record.folder_id)?;
    if let Some(stored) = guard
        .library
        .vaults
        .iter_mut()
        .find(|item| item.id == record.id)
    {
        stored.state = "decrypting".into();
    }
    guard.library.revision = guard.library.revision.saturating_add(1);
    write_library(root, &guard.library)?;
    match convert_subtree(root, &mut guard, &folder_ids, &document_ids, false) {
        Ok((documents, assets)) => {
            for folder in &mut guard.library.folders {
                if folder_ids.contains(&folder.id) {
                    folder.vault_id.clear();
                }
            }
            for document in &mut guard.library.documents {
                if document_ids.contains(&document.id) {
                    document.vault_id.clear();
                }
            }
            finish_vault_references(&mut guard, &record.id);
            guard.library.revision = guard.library.revision.saturating_add(1);
            write_library(root, &guard.library)?;
            let folder = guard
                .library
                .folders
                .iter()
                .find(|folder| folder.id == record.folder_id)
                .map(|folder| folder_json(&guard, folder));
            Ok(json!({
                "folder": folder,
                "id": record.folder_id,
                "folder_id": record.folder_id,
                "vault_id": record.id,
                "encrypted": false,
                "locked": false,
                "unlocked": false,
                "decrypted": true,
                "documents": documents,
                "assets": assets,
            }))
        }
        Err(error) => Err(format!(
            "markdown_conversion_incomplete: 递归解密中断，可使用原密码重试恢复；{error}"
        )),
    }
}

fn decrypt_document(root: &Path, params: Value) -> Result<Value, String> {
    let id = required_id(&params, "id")?;
    let password = params["password"].as_str().unwrap_or("");
    vault::validate_password(password)?;
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let document = ensure_document(&guard, &id)?;
    if document.vault_id.is_empty() {
        return Err("markdown_not_encrypted: 文档尚未加密".into());
    }
    let record = guard
        .library
        .vaults
        .iter()
        .find(|record| record.id == document.vault_id)
        .cloned()
        .ok_or_else(|| "markdown_corrupt_metadata: 找不到文档的加密域".to_string())?;
    let key = vault::unlock_vault(&record, password)?;
    guard.vault_keys.insert(record.id.clone(), key);
    let key = *active_key(&guard, &record.id)?;
    convert_document(root, &document, &key, false)
        .map_err(|error| format!("文档 {id} 解密失败：{error}"))?;
    for path in asset_files(root, &id)? {
        convert_asset(root, &document, &path, &key, false)?;
    }
    let index = guard
        .library
        .documents
        .iter()
        .position(|item| item.id == id)
        .ok_or_else(|| not_found("文档"))?;
    guard.library.documents[index].vault_id.clear();
    finish_vault_references(&mut guard, &record.id);
    guard.library.revision = guard.library.revision.saturating_add(1);
    write_library(root, &guard.library)?;
    let document = guard.library.documents[index].clone();
    Ok(json!({
        "document": document_json(&guard, &document),
        "id": id,
        "vault_id": record.id,
        "encrypted": false,
        "locked": false,
        "unlocked": false,
        "decrypted": true,
    }))
}

fn recover_folder(root: &Path, params: Value) -> Result<Value, String> {
    let id = required_id(&params, "id")?;
    let password = params["password"].as_str().unwrap_or("");
    vault::validate_password(password)?;
    let store = store(root)?;
    let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
    let record = record_for_folder(&guard.library, &id)?.clone();
    let key = vault::unlock_vault(&record, password)?;
    guard.vault_keys.insert(record.id.clone(), key);
    if record.state == "decrypting" {
        // 继续解密并清除 vault；复用 decrypt_folder 的已验证路径。
        let (folder_ids, document_ids) = subtree(&guard.library, &record.folder_id)?;
        let (documents, assets) =
            convert_subtree(root, &mut guard, &folder_ids, &document_ids, false)?;
        for folder in &mut guard.library.folders {
            if folder_ids.contains(&folder.id) {
                folder.vault_id.clear();
            }
        }
        for document in &mut guard.library.documents {
            if document_ids.contains(&document.id) {
                document.vault_id.clear();
            }
        }
        finish_vault_references(&mut guard, &record.id);
        guard.library.revision += 1;
        write_library(root, &guard.library)?;
        Ok(json!({"recovered": true, "documents": documents, "assets": assets, "encrypted": false}))
    } else {
        let result = finish_encrypt(root, &mut guard, &record)?;
        Ok(
            json!({"recovered": true, "documents": result["documents"], "assets": result["assets"], "encrypted": true}),
        )
    }
}

/// 保存流程的 UUID `.bak` 是旧索引版本的正文副本。只接受通过当前对象认证
/// 且长度匹配的备份，恢复后清理同一崩溃留下的未提交新正文。
pub fn restore_saved_document_backup(
    root: &Path,
    document: &Document,
    key: &[u8; 32],
) -> Result<Vec<u8>, String> {
    let directory = root.join("documents");
    let prefix = format!("{}.", document.id);
    let mut candidates: Vec<PathBuf> = std::fs::read_dir(&directory)
        .map_err(io_error)?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|candidate| {
            let name = candidate.file_name().and_then(|n| n.to_str()).unwrap_or("");
            name.starts_with(&prefix) && name.ends_with(".bak") && !name.ends_with(".convert-bak")
        })
        .collect();
    candidates.sort();
    let path = document_path(root, &document.id)?;
    for backup in candidates.into_iter().rev() {
        if backup.is_symlink() || !backup.is_file() {
            continue;
        }
        let Ok(bytes) = std::fs::read(&backup) else {
            continue;
        };
        let Ok(plain) =
            vault::decrypt_bytes(key, &document.vault_id, "document", &document.id, &bytes)
        else {
            continue;
        };
        if plain.len() as u64 != document.size || String::from_utf8(plain.clone()).is_err() {
            continue;
        }
        if path.exists() {
            let uncommitted =
                directory.join(format!("{}.{}.uncommitted", document.id, Uuid::new_v4()));
            std::fs::rename(&path, &uncommitted).map_err(io_error)?;
            let _ = std::fs::remove_file(uncommitted);
        }
        std::fs::rename(&backup, &path).map_err(io_error)?;
        return Ok(plain);
    }
    Err("markdown_conversion_pending: 正文缺失或与索引不一致，且没有可认证的保存备份".into())
}

pub fn conversion_backup_path(path: &Path) -> PathBuf {
    let name = path
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or("file");
    path.with_file_name(format!("{name}.convert-bak"))
}

/// 恢复“旧文件已移到备份、新文件尚未 rename”的崩溃窗口。返回 false 表示
/// 主文件与备份都不存在，调用方必须报 pending，绝不能当成空文档。
pub fn restore_conversion_backup(path: &Path) -> Result<bool, String> {
    if path.is_symlink() {
        return Err("markdown_path_escape: 正文或附件不能是符号链接".into());
    }
    let backup = conversion_backup_path(path);
    if path.exists() {
        if backup.exists() {
            // 主文件已就位，备份是上一版本；只有主文件通过调用方认证后
            // 才能清理。这里不自动删除，避免掩盖真实篡改。
        }
        return Ok(true);
    }
    if backup.is_symlink() || !backup.is_file() {
        return Err("markdown_conversion_pending: 文件缺失且没有可恢复的转换备份".into());
    }
    std::fs::rename(&backup, path).map_err(io_error)?;
    Ok(true)
}

fn atomic_replace(path: &Path, temporary: &Path, backup: &Path) -> Result<(), String> {
    let had_original = path.exists();
    if had_original {
        std::fs::rename(path, backup).map_err(io_error)?;
    }
    if let Err(error) = std::fs::rename(temporary, path) {
        if had_original {
            let _ = std::fs::rename(backup, path);
        }
        let _ = std::fs::remove_file(temporary);
        return Err(io_error(error));
    }
    if had_original {
        let _ = std::fs::remove_file(backup);
    }
    Ok(())
}

fn convert_document(
    root: &Path,
    document: &Document,
    key: &[u8; 32],
    encrypt: bool,
) -> Result<bool, String> {
    let path = document_path(root, &document.id)?;
    restore_conversion_backup(&path)?;
    let bytes = std::fs::read(&path).map_err(io_error)?;
    let encrypted = vault::is_encrypted_bytes(&bytes);
    let plain = if encrypt {
        if encrypted {
            vault::decrypt_bytes(key, &document.vault_id, "document", &document.id, &bytes)?;
            let backup = conversion_backup_path(&path);
            if backup.exists() {
                std::fs::remove_file(backup).map_err(io_error)?;
            }
            return Ok(false);
        }
        String::from_utf8(bytes.clone())
            .map_err(|_| "markdown_corrupt_metadata: 正文不是 UTF-8".to_string())?;
        bytes
    } else {
        if !encrypted {
            return Ok(false);
        }
        let plain =
            vault::decrypt_bytes(key, &document.vault_id, "document", &document.id, &bytes)?;
        if plain.len() as u64 != document.size {
            return Err("markdown_corrupt_metadata: 解密正文长度与索引不一致".into());
        }
        String::from_utf8(plain.clone())
            .map_err(|_| "markdown_corrupt_metadata: 正文不是 UTF-8".to_string())?;
        plain
    };
    let output = if encrypt {
        vault::encrypt_bytes(key, &document.vault_id, "document", &document.id, &plain)?
    } else {
        plain
    };
    let temporary =
        root.join("documents")
            .join(format!("{}.{}.convert-tmp", document.id, Uuid::new_v4()));
    let backup = conversion_backup_path(&path);
    std::fs::write(&temporary, output).map_err(io_error)?;
    atomic_replace(&path, &temporary, &backup)?;
    if backup.exists() {
        std::fs::remove_file(&backup).map_err(io_error)?;
    }
    Ok(true)
}

pub fn asset_files_for_copy(root: &Path, document_id: &str) -> Result<Vec<PathBuf>, String> {
    asset_files(root, document_id)
}

fn asset_files(root: &Path, document_id: &str) -> Result<Vec<PathBuf>, String> {
    let directory = assets_dir(root, document_id)?;
    if !directory.is_dir() {
        return Ok(Vec::new());
    }
    let mut files = Vec::new();
    for entry in std::fs::read_dir(&directory).map_err(io_error)? {
        let entry = entry.map_err(io_error)?;
        let file_type = entry.file_type().map_err(io_error)?;
        if file_type.is_symlink() || !file_type.is_file() {
            return Err("markdown_path_escape: 附件目录包含符号链接或子目录".into());
        }
        let name = entry.file_name();
        let name = name.to_str().ok_or("markdown_invalid_id: 附件名无效")?;
        if let Some(reference) = name.strip_suffix(".convert-bak") {
            // 崩溃可能发生在“旧附件改名备份、新附件尚未 rename”之间。
            // 主文件缺失时必须先恢复备份，否则枚举会漏掉唯一的附件副本。
            valid_asset_ref(reference)?;
            let primary = directory.join(reference);
            if !primary.exists() {
                std::fs::rename(entry.path(), &primary).map_err(io_error)?;
            }
            files.push(primary);
            continue;
        }
        if name.ends_with(".convert-tmp") || name.ends_with(".upload-tmp") {
            continue;
        }
        valid_asset_ref(name)?;
        files.push(entry.path());
    }
    Ok(files)
}

fn convert_asset(
    _root: &Path,
    document: &Document,
    path: &Path,
    key: &[u8; 32],
    encrypt: bool,
) -> Result<bool, String> {
    restore_conversion_backup(path)?;
    let reference = path
        .file_name()
        .and_then(|name| name.to_str())
        .ok_or("markdown_invalid_id: 附件名无效")?
        .to_string();
    let encrypted = vault::is_encrypted_file(path)?;
    let backup = conversion_backup_path(path);
    if encrypt && encrypted {
        vault::verify_file(
            key,
            &document.vault_id,
            "asset",
            &asset_object(&document.id, &reference),
            path,
        )?;
        if backup.exists() {
            std::fs::remove_file(&backup).map_err(io_error)?;
        }
        return Ok(false);
    }
    if !encrypt && !encrypted {
        if backup.exists() {
            std::fs::remove_file(&backup).map_err(io_error)?;
        }
        return Ok(false);
    }
    let directory = path.parent().ok_or("markdown_path_escape: 附件路径无效")?;
    let temporary = directory.join(format!(".{}.convert-tmp", Uuid::new_v4()));
    let object_id = asset_object(&document.id, &reference);
    let result = (|| {
        let mut input = File::open(path).map_err(io_error)?;
        let mut output = File::create(&temporary).map_err(io_error)?;
        let size = if encrypt {
            input.metadata().map_err(io_error)?.len()
        } else {
            vault::plaintext_len(path, &document.vault_id)?
        };
        if encrypt {
            vault::encrypt_stream(
                key,
                &document.vault_id,
                "asset",
                &object_id,
                size,
                &mut input,
                &mut output,
            )?;
        } else {
            vault::decrypt_stream(
                key,
                &document.vault_id,
                "asset",
                &object_id,
                &mut input,
                &mut output,
            )?;
        }
        drop(output);
        atomic_replace(path, &temporary, &backup)?;
        Ok(())
    })();
    if let Err(error) = result {
        let _ = std::fs::remove_file(&temporary);
        return Err(error);
    }
    Ok(true)
}

fn convert_subtree(
    root: &Path,
    guard: &mut Store,
    folder_ids: &[String],
    document_ids: &[String],
    encrypt: bool,
) -> Result<(usize, usize), String> {
    let mut documents_done = 0usize;
    let mut assets_done = 0usize;
    let documents: Vec<Document> = guard
        .library
        .documents
        .iter()
        .filter(|document| document_ids.contains(&document.id))
        .cloned()
        .collect();
    for document in documents {
        let vault_id = document.vault_id.clone();
        if vault_id.is_empty() {
            continue;
        }
        let key = active_key(guard, &vault_id)?;
        let key: [u8; 32] = *key;
        let changed = convert_document(root, &document, &key, encrypt)
            .map_err(|error| format!("文档 {} 转换失败：{error}", document.id))?;
        if changed {
            documents_done += 1;
        }
        let paths = asset_files(root, &document.id)?;
        let references: HashSet<String> = paths
            .iter()
            .filter_map(|path| {
                path.file_name()
                    .and_then(|name| name.to_str())
                    .map(str::to_string)
            })
            .collect();
        for asset in guard
            .library
            .assets
            .iter()
            .filter(|asset| asset.document_id == document.id)
        {
            if !references.contains(&asset.reference) {
                return Err(format!(
                    "文档 {} 的已登记附件 {} 缺少正式文件或转换备份，禁止完成转换或删除密钥",
                    document.id, asset.reference
                ));
            }
        }
        for path in paths {
            let changed =
                convert_asset(root, &document, &path, &key, encrypt).map_err(|error| {
                    let reference = path
                        .file_name()
                        .and_then(|name| name.to_str())
                        .unwrap_or("无效名称");
                    format!("文档 {} 的附件 {reference} 转换失败：{error}", document.id)
                })?;
            if changed {
                assets_done += 1;
            }
            let reference = path.file_name().unwrap().to_string_lossy().to_string();
            if !guard
                .library
                .assets
                .iter()
                .any(|asset| asset.document_id == document.id && asset.reference == reference)
            {
                let size = if encrypt {
                    std::fs::metadata(path).map_err(io_error)?.len()
                } else {
                    std::fs::metadata(path).map_err(io_error)?.len()
                };
                guard.library.assets.push(AssetRecord {
                    document_id: document.id.clone(),
                    reference: reference.clone(),
                    file_name: reference.clone(),
                    size,
                    sha256: String::new(),
                    kind: "file".into(),
                    mime_type: "application/octet-stream".into(),
                    created_at: now_ms(),
                });
            }
        }
        cleanup_document_scratch(root, &document.id)?;
    }
    let _ = folder_ids;
    Ok((documents_done, assets_done))
}

/// 保存和上传崩溃可能留下独立的明文副本。仅在正文及全部登记附件转换成功
/// 后调用；符号链接不跟随，直接拒绝，避免删除到文档目录之外。
fn cleanup_document_scratch(root: &Path, document_id: &str) -> Result<(), String> {
    let documents = root.join("documents");
    let prefix = format!("{document_id}.");
    if documents.is_dir() {
        for entry in std::fs::read_dir(&documents).map_err(io_error)? {
            let path = entry.map_err(io_error)?.path();
            let name = path
                .file_name()
                .and_then(|name| name.to_str())
                .unwrap_or("");
            if !name.starts_with(&prefix)
                || !(name.ends_with(".tmp")
                    || name.ends_with(".bak")
                    || name.ends_with(".uncommitted"))
            {
                continue;
            }
            if path.is_symlink() || !path.is_file() {
                return Err("markdown_path_escape: 正文临时文件不能是符号链接".into());
            }
            std::fs::remove_file(path).map_err(io_error)?;
        }
    }
    let assets = assets_dir(root, document_id)?;
    if assets.is_dir() {
        for entry in std::fs::read_dir(&assets).map_err(io_error)? {
            let path = entry.map_err(io_error)?.path();
            let name = path
                .file_name()
                .and_then(|name| name.to_str())
                .unwrap_or("");
            if !name.ends_with(".upload-tmp") {
                continue;
            }
            if path.is_symlink() || !path.is_file() {
                return Err("markdown_path_escape: 附件临时文件不能是符号链接".into());
            }
            std::fs::remove_file(path).map_err(io_error)?;
        }
    }
    Ok(())
}

/// 移动前检查边界。跨域一律明确拒绝；明文进入已解锁域时，索引先继承目标
/// vault，再由调用方提交后调用 `convert_moved_documents` 续做实际转换。
pub fn check_move(store: &Store, source_vault: &str, target_vault: &str) -> Result<(), String> {
    if !source_vault.is_empty() {
        ensure_vault_write(store, source_vault)?;
    }
    if !target_vault.is_empty() {
        ensure_vault_write(store, target_vault)?;
    }
    if !source_vault.is_empty() && !target_vault.is_empty() && source_vault != target_vault {
        return Err(
            "markdown_cross_vault_move: 不同加密域之间必须先分别解密，当前不允许直接移动".into(),
        );
    }
    Ok(())
}

pub fn convert_moved_document(
    root: &Path,
    store: &Store,
    document: &Document,
) -> Result<(), String> {
    if document.vault_id.is_empty() {
        return Ok(());
    }
    let path = document_path(root, &document.id)?;
    if vault::is_encrypted_file(&path)? {
        return Ok(());
    }
    let key = active_key(store, &document.vault_id)?;
    let key = *key;
    convert_document(root, document, &key, true)?;
    for asset in asset_files(root, &document.id)? {
        if !vault::is_encrypted_file(&asset)? {
            convert_asset(root, document, &asset, &key, true)?;
        }
    }
    Ok(())
}

pub fn convert_moved_folder(
    root: &Path,
    store: &mut Store,
    folder_ids: &[String],
) -> Result<(), String> {
    let document_ids: Vec<String> = store
        .library
        .documents
        .iter()
        .filter(|document| folder_ids.contains(&document.folder_id))
        .map(|document| document.id.clone())
        .collect();
    convert_subtree(root, store, folder_ids, &document_ids, true).map(|_| ())
}
