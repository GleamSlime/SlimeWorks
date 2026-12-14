//! Markdown 文档库：自管理文件夹、正文与图片附件。

use base64::Engine;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Component, Path, PathBuf};
use std::sync::{Mutex, OnceLock, RwLock};
use std::time::{SystemTime, UNIX_EPOCH};
use uuid::Uuid;

const MAX_CONTENT: usize = 5 * 1024 * 1024;
const MAX_ASSET: u64 = 8 * 1024 * 1024 * 1024;
const MAX_NAME: usize = 120;
const MAX_DEPTH: usize = 32;
const MAX_NODES: usize = 10_000;

// 节点契约测试直接扫描本文件；新增 action 必须同时登记在这里。
pub const V2_ACTIONS: &[&str] = &[
    "markdown_upload_start",
    "markdown_upload_chunk",
    "markdown_upload_complete",
    "markdown_upload_abort",
    "markdown_download_chunk",
    "markdown_get_asset_info",
    "markdown_encrypt_folder",
    "markdown_decrypt_folder",
    "markdown_decrypt_document",
    "markdown_unlock_folder",
    "markdown_lock_folder",
    "markdown_vault_status",
    "markdown_recover_folder",
];

#[derive(Clone, Serialize, Deserialize)]
struct Folder {
    id: String,
    parent_id: String,
    name: String,
    created_at: i64,
    updated_at: i64,
    #[serde(default)]
    vault_id: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct Document {
    id: String,
    folder_id: String,
    title: String,
    version: u64,
    size: u64,
    created_at: i64,
    updated_at: i64,
    #[serde(default)]
    vault_id: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct AssetRecord {
    document_id: String,
    reference: String,
    file_name: String,
    size: u64,
    sha256: String,
    kind: String,
    mime_type: String,
    created_at: i64,
}

#[derive(Clone, Serialize, Deserialize)]
struct Library {
    schema_version: u32,
    revision: u64,
    folders: Vec<Folder>,
    documents: Vec<Document>,
    #[serde(default)]
    assets: Vec<AssetRecord>,
    #[serde(default)]
    vaults: Vec<vault::VaultRecord>,
}

impl Library {
    fn empty() -> Self {
        Self {
            schema_version: 2,
            revision: 0,
            folders: Vec::new(),
            documents: Vec::new(),
            assets: Vec::new(),
            vaults: Vec::new(),
        }
    }
}

struct UploadSession {
    document_id: String,
    file_name: String,
    declared_size: Option<u64>,
    next_offset: u64,
    received_chunks: u64,
    hasher: sha2::Sha256,
    first_bytes: Vec<u8>,
    cipher: Option<vault::UploadCipher>,
    path: PathBuf,
    last_active: i64,
}

struct Store {
    library: Library,
    vault_keys: HashMap<String, zeroize::Zeroizing<[u8; 32]>>,
    uploads: HashMap<String, UploadSession>,
}

static ROOT: OnceLock<RwLock<Option<PathBuf>>> = OnceLock::new();
static LOCKS: OnceLock<Mutex<HashMap<PathBuf, Arc<Mutex<Store>>>>> = OnceLock::new();

use std::sync::Arc;
mod backup; pub use backup::set_mailer;
mod v2;
mod vault;

fn root_slot() -> &'static RwLock<Option<PathBuf>> {
    ROOT.get_or_init(|| RwLock::new(None))
}

fn locks() -> &'static Mutex<HashMap<PathBuf, Arc<Mutex<Store>>>> {
    LOCKS.get_or_init(|| Mutex::new(HashMap::new()))
}

pub fn init(root: String) -> Result<(), String> {
    let path = PathBuf::from(root);
    prepare_root(&path)?;
    let mut guard = root_slot().write().unwrap_or_else(|e| e.into_inner());
    *guard = Some(path);
    Ok(())
}

pub fn is_ready() -> bool {
    root_slot()
        .read()
        .map(|guard| guard.is_some())
        .unwrap_or(false)
}

pub fn handle_action(action: &str, params: Value) -> Result<Value, String> {
    let root = root_slot()
        .read()
        .unwrap_or_else(|e| e.into_inner())
        .clone()
        .ok_or_else(|| "markdown_not_initialized".to_string())?;
    handle_at(&root, action, params)
}

fn prepare_root(root: &Path) -> Result<(), String> {
    if root.is_symlink() || (root.exists() && !root.is_dir()) {
        return Err("markdown_path_escape: 文档库根目录不是安全目录".into());
    }
    fs::create_dir_all(root).map_err(io_error)?;
    for name in ["documents", "assets", "uploads"] {
        let path = root.join(name);
        if path.is_symlink() || (path.exists() && !path.is_dir()) {
            return Err(format!(
                "markdown_path_escape: {name} 目录不能是符号链接或普通文件"
            ));
        }
        fs::create_dir_all(&path).map_err(io_error)?;
        if path.is_symlink() || !path.is_dir() {
            return Err(format!("markdown_path_escape: {name} 目录校验失败"));
        }
    }
    let metadata = root.join("library.json");
    if metadata.is_symlink() || (metadata.exists() && !metadata.is_file()) {
        return Err("markdown_path_escape: 索引文件不能是符号链接或目录".into());
    }
    if metadata.exists() || has_library_backup(root)? {
        load_library(root)?;
    } else {
        let library = Library::empty();
        write_library(root, &library)?;
    }
    Ok(())
}
fn store(root: &Path) -> Result<Arc<Mutex<Store>>, String> {
    let mut map = locks().lock().unwrap_or_else(|e| e.into_inner());
    if let Some(existing) = map.get(root) {
        return Ok(Arc::clone(existing));
    }
    // 初始化必须与同进程其他 store 创建互斥；否则索引原子替换期间的暂时缺失
    // 可能被另一个线程误判为“新库”，写入空索引。
    prepare_root(root)?;
    reset_orphan_uploads(root);
    let library = load_library(root)?;
    let store = Arc::new(Mutex::new(Store {
        library,
        vault_keys: HashMap::new(),
        uploads: HashMap::new(),
    }));
    map.insert(root.to_path_buf(), Arc::clone(&store));
    Ok(store)
}

fn reset_orphan_uploads(root: &Path) {
    // 上传密钥只存在于 Store 内存；新进程无法解开旧 part，且必须避免把
    // 加密域未完成上传的明文残留留在磁盘。所有旧会话直接废弃。
    let directory = root.join("uploads");
    if let Ok(entries) = fs::read_dir(directory) {
        for entry in entries.filter_map(Result::ok) {
            let path = entry.path();
            if path.is_file() && path.extension().and_then(|value| value.to_str()) == Some("part") {
                let _ = fs::remove_file(path);
            }
        }
    }
}

fn has_library_backup(root: &Path) -> Result<bool, String> {
    Ok(!library_backup_paths(root)?.is_empty())
}

fn library_backup_paths(root: &Path) -> Result<Vec<PathBuf>, String> {
    let paths: Vec<PathBuf> = fs::read_dir(root)
        .map_err(io_error)?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|path| {
            let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
            name.starts_with("library.") && name.ends_with(".bak")
        })
        .collect();
    Ok(paths)
}

fn load_library(root: &Path) -> Result<Library, String> {
    let path = root.join("library.json");
    if !path.exists() {
        // write_library 先把旧主索引改名为 backup，再把新索引 rename 到主路径。
        // 崩溃若停在两步之间，只能恢复备份，绝不能把已有文档库当成空库。
        let mut candidates = Vec::new();
        for backup in library_backup_paths(root)? {
            if backup.is_symlink() || !backup.is_file() {
                continue;
            }
            if let Ok(bytes) = fs::read(&backup) {
                if let Ok(candidate) = serde_json::from_slice::<Library>(&bytes) {
                    if let Ok(candidate) = validate_library(candidate) {
                        let modified = fs::metadata(&backup)
                            .and_then(|metadata| metadata.modified())
                            .ok();
                        candidates.push((candidate.revision, modified, candidate, backup));
                    }
                }
            }
        }
        // 文件名含随机 UUID，不能按字典序判断新旧。revision 是索引提交序号；
        // 同 revision 时再用修改时间稳定选择，绝不恢复更旧的目录视图。
        candidates.sort_by(|a, b| {
            a.0.cmp(&b.0)
                .then(a.1.cmp(&b.1))
                .then(a.3.file_name().cmp(&b.3.file_name()))
        });
        if let Some((_, _, _, backup)) = candidates.pop() {
            fs::rename(&backup, &path).map_err(io_error)?;
        }
    }
    if !path.exists() {
        return Err("markdown_corrupt_metadata: 主索引缺失且没有可恢复备份".into());
    }
    let bytes = fs::read(&path).map_err(io_error)?;
    let library: Library =
        serde_json::from_slice(&bytes).map_err(|e| format!("markdown_corrupt_metadata: {e}"))?;
    validate_library(library)
}

fn validate_library(mut library: Library) -> Result<Library, String> {
    if library.schema_version != 1 && library.schema_version != 2 {
        return Err("markdown_corrupt_metadata: 不支持的索引版本".into());
    }
    library.schema_version = 2;
    let mut ids = HashSet::new();
    for folder in &library.folders {
        valid_id(&folder.id)?;
        if !folder.parent_id.is_empty() {
            valid_id(&folder.parent_id)?;
        }
        if !ids.insert(folder.id.clone()) {
            return Err("markdown_corrupt_metadata: 重复文件夹 ID".into());
        }
        valid_name(&folder.name, false)?;
    }
    for document in &library.documents {
        valid_id(&document.id)?;
        if !document.folder_id.is_empty() {
            valid_id(&document.folder_id)?;
        }
        if !ids.insert(document.id.clone()) {
            return Err("markdown_corrupt_metadata: 重复条目 ID".into());
        }
        valid_name(&document.title, true)?;
    }
    Ok(library)
}

fn write_library(root: &Path, library: &Library) -> Result<(), String> {
    validate_library(library.clone())?;
    let path = root.join("library.json");
    if path.is_symlink() {
        return Err("markdown_path_escape: 索引文件不能是符号链接".into());
    }
    let temporary = root.join(format!("library.{}.tmp", Uuid::new_v4()));
    let bytes = serde_json::to_vec_pretty(library)
        .map_err(|error| format!("markdown_metadata_encode: {error}"))?;
    fs::write(&temporary, bytes).map_err(io_error)?;
    if path.exists() {
        let backup = root.join(format!("library.{}.bak", Uuid::new_v4()));
        fs::rename(&path, &backup).map_err(|error| {
            let _ = fs::remove_file(&temporary);
            format!("markdown_storage_write_failed: {error}")
        })?;
        if let Err(error) = fs::rename(&temporary, &path) {
            let _ = fs::rename(&backup, &path);
            let _ = fs::remove_file(&temporary);
            return Err(format!("markdown_storage_write_failed: {error}"));
        }
        let _ = fs::remove_file(backup);
    } else if let Err(error) = fs::rename(&temporary, &path) {
        let _ = fs::remove_file(&temporary);
        return Err(format!("markdown_storage_write_failed: {error}"));
    }
    Ok(())
}

fn read_document_content(
    root: &Path,
    store: &Store,
    document: &Document,
) -> Result<String, String> {
    let path = document_path(root, &document.id)?;
    if document.vault_id.is_empty() {
        v2::restore_conversion_backup(&path)?;
    } else if path.exists() || v2::conversion_backup_path(&path).exists() {
        // 两者都缺失时继续尝试保存流程的 UUID .bak，不能在这里提前返回。
        v2::restore_conversion_backup(&path)?;
    }
    if !document.vault_id.is_empty() {
        let key = v2::active_key(store, &document.vault_id)?;
        let read = match fs::read(&path) {
            Ok(bytes) => bytes,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                let plain = v2::restore_saved_document_backup(root, document, key)?;
                return String::from_utf8(plain)
                    .map_err(|_| "markdown_corrupt_metadata: 正文不是 UTF-8".into());
            }
            Err(error) => return Err(io_error(error)),
        };
        let plain =
            match vault::decrypt_bytes(key, &document.vault_id, "document", &document.id, &read) {
                Ok(plain) if plain.len() as u64 == document.size => plain,
                Ok(_) => v2::restore_saved_document_backup(root, document, key)?,
                Err(error)
                    if error.starts_with("markdown_cipher_truncated")
                        && vault::declared_plaintext_len(&read, &document.vault_id)
                            .is_some_and(|len| len != document.size) =>
                {
                    v2::restore_saved_document_backup(root, document, key)?
                }
                Err(error) => return Err(error),
            };
        if plain.len() as u64 != document.size {
            return Err("markdown_corrupt_metadata: 解密正文长度与索引不一致".into());
        }
        return String::from_utf8(plain)
            .map_err(|_| "markdown_corrupt_metadata: 正文不是 UTF-8".into());
    }
    let bytes = fs::read(&path).map_err(io_error)?;
    if vault::is_encrypted_bytes(&bytes) {
        return Err(
            "markdown_conversion_pending: 正文密文与索引状态不一致，请重试加密/解密".into(),
        );
    }
    if bytes.len() as u64 != document.size {
        // 崩溃可能停在“新正文已就位、索引尚未提交”。保存流程会保留与旧索引
        // 匹配的正文备份；只有大小吻合时才恢复，不猜测或接受未知文件。
        let directory = root.join("documents");
        let prefix = format!("{}.", document.id);
        let mut backups: Vec<PathBuf> = fs::read_dir(&directory)
            .map_err(io_error)?
            .filter_map(Result::ok)
            .map(|entry| entry.path())
            .filter(|candidate| {
                let name = candidate.file_name().and_then(|n| n.to_str()).unwrap_or("");
                name.starts_with(&prefix) && name.ends_with(".bak")
            })
            .collect();
        backups.sort();
        for backup in backups.into_iter().rev() {
            let backup_bytes = fs::read(&backup).map_err(io_error)?;
            if backup_bytes.len() as u64 == document.size {
                fs::rename(&backup, &path).map_err(io_error)?;
                return String::from_utf8(backup_bytes)
                    .map_err(|_| "markdown_corrupt_metadata: 正文不是 UTF-8".into());
            }
        }
        return Err("markdown_corrupt_metadata: 正文大小与索引不一致".into());
    }
    String::from_utf8(bytes).map_err(|_| "markdown_corrupt_metadata: 正文不是 UTF-8".into())
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn io_error(error: std::io::Error) -> String {
    format!("markdown_storage_io: {error}")
}

fn not_found(kind: &str) -> String {
    format!("markdown_not_found: {kind}不存在")
}

fn invalid_id() -> String {
    "markdown_invalid_id: ID 必须是 UUID".into()
}

fn valid_id(id: &str) -> Result<(), String> {
    Uuid::parse_str(id).map(|_| ()).map_err(|_| invalid_id())
}

fn required_id(params: &Value, key: &str) -> Result<String, String> {
    let id = params[key].as_str().unwrap_or("");
    valid_id(id)?;
    Ok(id.to_string())
}

fn optional_parent(params: &Value, key: &str) -> Result<String, String> {
    let id = params[key].as_str().unwrap_or("");
    if id.is_empty() {
        Ok(String::new())
    } else {
        valid_id(id)?;
        Ok(id.to_string())
    }
}

fn valid_name(raw: &str, document: bool) -> Result<String, String> {
    let mut name = raw.trim();
    if document && name.to_ascii_lowercase().ends_with(".md") {
        name = name[..name.len() - 3].trim_end();
    }
    if name.is_empty()
        || name == "."
        || name == ".."
        || name.len() > MAX_NAME
        || name.ends_with('.')
        || name.ends_with(' ')
        || name
            .chars()
            .any(|c| c == '/' || c == '\\' || c == '\0' || c.is_control())
    {
        return Err("markdown_invalid_name: 名称为空、过长或包含非法字符".into());
    }
    let stem = name.split('.').next().unwrap_or(name).to_ascii_uppercase();
    let reserved = matches!(
        stem.as_str(),
        "CON"
            | "PRN"
            | "AUX"
            | "NUL"
            | "COM1"
            | "COM2"
            | "COM3"
            | "COM4"
            | "COM5"
            | "COM6"
            | "COM7"
            | "COM8"
            | "COM9"
            | "LPT1"
            | "LPT2"
            | "LPT3"
            | "LPT4"
            | "LPT5"
            | "LPT6"
            | "LPT7"
            | "LPT8"
            | "LPT9"
    );
    if reserved {
        return Err("markdown_invalid_name: Windows 保留名称".into());
    }
    Ok(name.to_string())
}

fn duplicate(
    library: &Library,
    parent: &str,
    name: &str,
    ignore_id: Option<&str>,
) -> Result<(), String> {
    let folded = name.to_lowercase();
    let folder_hit = library.folders.iter().any(|item| {
        item.parent_id == parent
            && Some(item.id.as_str()) != ignore_id
            && item.name.to_lowercase() == folded
    });
    let document_hit = library.documents.iter().any(|item| {
        item.folder_id == parent
            && Some(item.id.as_str()) != ignore_id
            && item.title.to_lowercase() == folded
    });
    if folder_hit || document_hit {
        return Err("markdown_duplicate_name: 同一目录已有同名条目".into());
    }
    Ok(())
}

fn folder_depth(library: &Library, id: &str) -> Result<usize, String> {
    let by_id: HashMap<&str, &Folder> = library
        .folders
        .iter()
        .map(|folder| (folder.id.as_str(), folder))
        .collect();
    let mut depth = 0;
    let mut current = id;
    let mut visited = HashSet::new();
    while !current.is_empty() {
        if !visited.insert(current) {
            return Err("markdown_corrupt_metadata: 文件夹存在循环".into());
        }
        let folder = by_id.get(current).ok_or_else(|| not_found("文件夹"))?;
        depth += 1;
        current = &folder.parent_id;
    }
    Ok(depth)
}

fn ensure_parent(library: &Library, parent: &str) -> Result<(), String> {
    if parent.is_empty() {
        return Ok(());
    }
    if !library.folders.iter().any(|folder| folder.id == parent) {
        return Err(not_found("父文件夹"));
    }
    if folder_depth(library, parent)? >= MAX_DEPTH {
        return Err("markdown_invalid_parent: 文件夹深度不能超过 32 层".into());
    }
    Ok(())
}

fn ensure_move_target(library: &Library, id: &str, parent: &str) -> Result<(), String> {
    if parent.is_empty() {
        return Ok(());
    }
    if id == parent {
        return Err("markdown_invalid_parent: 不能移动到自身".into());
    }
    let mut current = parent;
    let mut visited = HashSet::new();
    while !current.is_empty() {
        if current == id || !visited.insert(current) {
            return Err("markdown_invalid_parent: 不能移动到自身或子文件夹".into());
        }
        let folder = library
            .folders
            .iter()
            .find(|folder| folder.id == current)
            .ok_or_else(|| not_found("目标文件夹"))?;
        current = &folder.parent_id;
    }
    ensure_parent(library, parent)
}

fn document_path(root: &Path, id: &str) -> Result<PathBuf, String> {
    valid_id(id)?;
    let directory = root.join("documents");
    if directory.is_symlink() || !directory.is_dir() {
        return Err("markdown_path_escape: 正文目录不是安全目录".into());
    }
    let path = directory.join(format!("{id}.md"));
    if path.is_symlink() {
        return Err("markdown_path_escape: 正文文件不能是符号链接".into());
    }
    Ok(path)
}

fn assets_dir(root: &Path, document_id: &str) -> Result<PathBuf, String> {
    valid_id(document_id)?;
    let documents = root.join("assets");
    let path = documents.join(document_id);
    if path.is_symlink() {
        return Err("markdown_path_escape: 附件目录不能是符号链接".into());
    }
    if path.exists() && !path.is_dir() {
        return Err("markdown_path_escape: 附件路径不是目录".into());
    }
    Ok(path)
}

fn valid_asset_ref(reference: &str) -> Result<String, String> {
    if reference.is_empty()
        || reference.len() > 160
        || reference.contains('/')
        || reference.contains('\\')
        || reference.contains("..")
        || reference.contains('?')
        || reference.contains('#')
    {
        return Err("markdown_path_escape: 非法附件引用".into());
    }
    let valid = Path::new(reference).components().count() == 1
        && matches!(
            Path::new(reference).components().next(),
            Some(Component::Normal(_))
        );
    if !valid {
        return Err("markdown_path_escape: 非法附件引用".into());
    }
    Ok(reference.to_string())
}

fn commit_tree<T>(
    root: &Path,
    library: &mut Library,
    previous: &Library,
    output: T,
) -> Result<T, String> {
    library.revision = library.revision.saturating_add(1);
    if let Err(error) = write_library(root, library) {
        *library = previous.clone();
        return Err(error);
    }
    Ok(output)
}

pub(crate) fn handle_at(root: &Path, action: &str, params: Value) -> Result<Value, String> {
    if v2::handles(action) {
        return v2::handle(root, action, params);
    }
    if backup::handles(action) { return backup::handle(root, action, params); }
    match action {
        "markdown_get_tree" => {
            let store = store(root)?;
            let guard = store.lock().unwrap_or_else(|e| e.into_inner());
            Ok(json!({
                "revision": guard.library.revision,
                "folders": guard.library.folders.iter().map(|folder| v2::folder_json(&guard, folder)).collect::<Vec<_>>(),
                "documents": guard.library.documents.iter().map(|document| v2::document_json(&guard, document)).collect::<Vec<_>>(),
                "vaults": v2::vault_summaries(&guard.library),
            }))
        }
        "markdown_create_folder" => {
            let parent = optional_parent(&params, "parent_id")?;
            let name = valid_name(params["name"].as_str().unwrap_or(""), false)?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            ensure_parent(&guard.library, &parent)?;
            duplicate(&guard.library, &parent, &name, None)?;
            if guard.library.folders.len() + guard.library.documents.len() >= MAX_NODES {
                return Err("markdown_payload_too_large: 条目数量达到上限".into());
            }
            let vault_id = v2::inherited_vault(&guard.library, &parent)?;
            v2::ensure_vault_write(&guard, &vault_id)?;
            let timestamp = now_ms();
            let folder = Folder {
                id: Uuid::new_v4().to_string(),
                parent_id: parent,
                name,
                created_at: timestamp,
                updated_at: timestamp,
                vault_id,
            };
            let previous = guard.library.clone();
            guard.library.folders.push(folder.clone());
            let output = json!({"folder": folder});
            commit_tree(root, &mut guard.library, &previous, output)
                .map(|data| json!({"folder": data["folder"], "revision": guard.library.revision}))
        }
        "markdown_rename_folder" => {
            let id = required_id(&params, "id")?;
            let name = valid_name(params["name"].as_str().unwrap_or(""), false)?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let index = guard
                .library
                .folders
                .iter()
                .position(|item| item.id == id)
                .ok_or_else(|| not_found("文件夹"))?;
            let parent = guard.library.folders[index].parent_id.clone();
            duplicate(&guard.library, &parent, &name, Some(&id))?;
            let previous = guard.library.clone();
            guard.library.folders[index].name = name;
            guard.library.folders[index].updated_at = now_ms();
            let folder = guard.library.folders[index].clone();
            commit_tree(root, &mut guard.library, &previous, folder)
                .map(|folder| json!({"folder": folder, "revision": guard.library.revision}))
        }
        "markdown_move_folder" => {
            let id = required_id(&params, "id")?;
            let parent = optional_parent(&params, "parent_id")?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let index = guard
                .library
                .folders
                .iter()
                .position(|item| item.id == id)
                .ok_or_else(|| not_found("文件夹"))?;
            let name = guard.library.folders[index].name.clone();
            ensure_move_target(&guard.library, &id, &parent)?;
            duplicate(&guard.library, &parent, &name, Some(&id))?;
            let (folder_ids, document_ids) = v2::subtree_ids(&guard.library, &id)?;
            let source_vault = guard.library.folders[index].vault_id.clone();
            let target_vault = v2::inherited_vault(&guard.library, &parent)?;
            v2::check_move(&guard, &source_vault, &target_vault)?;
            for member in &guard.library.folders {
                if folder_ids.contains(&member.id)
                    && !member.vault_id.is_empty()
                    && member.vault_id != source_vault
                {
                    return Err(
                        "markdown_cross_vault_move: 子树包含多个加密域，不能整体移动".into(),
                    );
                }
            }
            for document in &guard.library.documents {
                if document_ids.contains(&document.id)
                    && !document.vault_id.is_empty()
                    && document.vault_id != source_vault
                {
                    return Err("markdown_cross_vault_move: 子树包含其他加密域的文档".into());
                }
            }
            let assign_vault = if source_vault.is_empty() {
                target_vault.clone()
            } else {
                source_vault.clone()
            };
            let converting = !assign_vault.is_empty() && source_vault.is_empty();
            let previous = guard.library.clone();
            guard.library.folders[index].parent_id = parent;
            guard.library.folders[index].updated_at = now_ms();
            if converting {
                for folder in &mut guard.library.folders {
                    if folder_ids.contains(&folder.id) {
                        folder.vault_id = assign_vault.clone();
                    }
                }
                for document in &mut guard.library.documents {
                    if document_ids.contains(&document.id) {
                        document.vault_id = assign_vault.clone();
                    }
                }
            }
            let folder = guard.library.folders[index].clone();
            commit_tree(root, &mut guard.library, &previous, ())?;
            if converting {
                if let Err(error) = v2::convert_moved_folder(root, &mut guard, &folder_ids) {
                    return Err(format!("markdown_conversion_incomplete: 移动后的递归加密未完成，可重试恢复；{error}"));
                }
            }
            Ok(
                json!({"folder": v2::folder_json(&guard, &folder), "revision": guard.library.revision}),
            )
        }
        "markdown_delete_folder" => {
            let id = required_id(&params, "id")?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            if !guard.library.folders.iter().any(|item| item.id == id) {
                return Err(not_found("文件夹"));
            }
            let mut folder_ids = vec![id.clone()];
            let mut index = 0;
            while index < folder_ids.len() {
                let parent = folder_ids[index].clone();
                for folder in &guard.library.folders {
                    if folder.parent_id == parent && !folder_ids.contains(&folder.id) {
                        folder_ids.push(folder.id.clone());
                    }
                }
                index += 1;
            }
            let documents: Vec<Document> = guard
                .library
                .documents
                .iter()
                .filter(|doc| folder_ids.contains(&doc.folder_id))
                .cloned()
                .collect();
            for folder in &guard.library.folders {
                if folder_ids.contains(&folder.id) {
                    v2::ensure_vault_write(&guard, &folder.vault_id)?;
                }
            }
            for document in &documents {
                v2::ensure_vault_write(&guard, &document.vault_id)?;
            }
            let previous = guard.library.clone();
            guard
                .library
                .folders
                .retain(|folder| !folder_ids.contains(&folder.id));
            guard
                .library
                .documents
                .retain(|doc| !folder_ids.contains(&doc.folder_id));
            // 先让索引提交删除，再清理正文和附件。文件清理失败只留下不可达
            // 数据，不会让仍在索引中的文档因正文缺失而拒读。
            v2::forget_document_assets(
                &mut guard.library,
                &documents
                    .iter()
                    .map(|doc| doc.id.clone())
                    .collect::<Vec<_>>(),
            );
            let removed_vaults = v2::retain_referenced_vaults(&mut guard.library);
            for vault_id in removed_vaults {
                guard.vault_keys.remove(&vault_id);
            }
            // 元数据清理与目录删除在同一个 revision 中原子提交；失败时恢复
            // 内存索引与已移除的密钥，不清理任何正文或附件。
            guard.library.revision = guard.library.revision.saturating_add(1);
            if let Err(error) = write_library(root, &guard.library) {
                guard.library = previous;
                return Err(error);
            }
            for document in &documents {
                if let Err(error) = remove_document_files(root, &document.id) {
                    eprintln!(
                        "[markdown] 文档 {} 的索引已删除，但文件清理失败：{error}",
                        document.id
                    );
                }
            }
            Ok(json!({"revision": guard.library.revision}))
        }
        "markdown_create_document" => {
            let folder = optional_parent(&params, "folder_id")?;
            let title = valid_name(params["title"].as_str().unwrap_or(""), true)?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            ensure_parent(&guard.library, &folder)?;
            duplicate(&guard.library, &folder, &title, None)?;
            if guard.library.folders.len() + guard.library.documents.len() >= MAX_NODES {
                return Err("markdown_payload_too_large: 条目数量达到上限".into());
            }
            let vault_id = v2::inherited_vault(&guard.library, &folder)?;
            let key = v2::ensure_vault_write(&guard, &vault_id)?;
            let timestamp = now_ms();
            let document = Document {
                id: Uuid::new_v4().to_string(),
                folder_id: folder,
                title,
                version: 1,
                size: 0,
                created_at: timestamp,
                updated_at: timestamp,
                vault_id: vault_id.clone(),
            };
            let path = document_path(root, &document.id)?;
            if let Some(key) = key {
                let encrypted =
                    vault::encrypt_bytes(key, &vault_id, "document", &document.id, &[])?;
                fs::write(&path, encrypted).map_err(io_error)?;
            } else {
                fs::write(&path, []).map_err(io_error)?;
            }
            let previous = guard.library.clone();
            guard.library.documents.push(document.clone());
            commit_tree(root, &mut guard.library, &previous, document)
                .map(|document| json!({"document": document, "content": ""}))
        }
        "markdown_get_document" => {
            let id = required_id(&params, "id")?;
            let store = store(root)?;
            let guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let document = guard
                .library
                .documents
                .iter()
                .find(|item| item.id == id)
                .ok_or_else(|| not_found("文档"))?
                .clone();
            let content = read_document_content(root, &guard, &document)?;
            Ok(json!({"document": v2::document_json(&guard, &document), "content": content}))
        }
        "markdown_save_document" => {
            let id = required_id(&params, "id")?;
            let content = params["content"].as_str().unwrap_or("");
            if content.as_bytes().len() > MAX_CONTENT {
                return Err("markdown_payload_too_large: 正文不能超过 5 MiB".into());
            }
            let base_version = params["base_version"]
                .as_u64()
                .ok_or_else(|| "markdown_invalid_version: base_version 必须是整数".to_string())?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let index = guard
                .library
                .documents
                .iter()
                .position(|item| item.id == id)
                .ok_or_else(|| not_found("文档"))?;
            let current_document = guard.library.documents[index].clone();
            let vault_id = current_document.vault_id.clone();
            v2::ensure_vault_write(&guard, &vault_id)?;
            if !vault_id.is_empty() {
                let path = document_path(root, &id)?;
                if vault::is_encrypted_file(&path)? {
                    // active 域中的明文只可能来自未完成的异常移动；禁止覆盖。
                } else {
                    return Err("markdown_conversion_pending: 加密域正文尚未完成转换".into());
                }
            } else if vault::is_encrypted_file(&document_path(root, &id)?)? {
                return Err("markdown_conversion_pending: 正文密文与索引状态不一致".into());
            }
            if guard.library.documents[index].version != base_version {
                let current = guard.library.documents[index].clone();
                let external = read_document_content(root, &guard, &current)?;
                return Ok(json!({
                    "saved": false,
                    "conflict": {"document": current, "content": external},
                }));
            }
            let path = document_path(root, &id)?;
            let encoded = v2::encode_document(&guard, &current_document, content.as_bytes())?;
            let temporary = root
                .join("documents")
                .join(format!("{}.{}.tmp", id, Uuid::new_v4()));
            fs::write(&temporary, encoded).map_err(io_error)?;
            let backup = root
                .join("documents")
                .join(format!("{}.{}.bak", id, Uuid::new_v4()));
            let had_previous = path.exists();
            if had_previous {
                // 保存期间保留旧正文；若索引提交失败，可用它恢复到旧版本。
                fs::rename(&path, &backup).map_err(|error| {
                    let _ = fs::remove_file(&temporary);
                    format!("markdown_storage_write_failed: {error}")
                })?;
            }
            if let Err(error) = fs::rename(&temporary, &path) {
                if had_previous {
                    let _ = fs::rename(&backup, &path);
                }
                let _ = fs::remove_file(&temporary);
                return Err(format!("markdown_storage_write_failed: {error}"));
            }
            let previous = guard.library.clone();
            {
                let document = &mut guard.library.documents[index];
                document.version = document.version.saturating_add(1);
                document.size = content.as_bytes().len() as u64;
                document.updated_at = now_ms();
            }
            let document = guard.library.documents[index].clone();
            if let Err(error) = write_library(root, &guard.library) {
                guard.library = previous;
                if had_previous {
                    let _ = fs::remove_file(&path);
                    if let Err(restore_error) = fs::rename(&backup, &path) {
                        eprintln!(
                            "[markdown] 文档 {id} 索引提交失败且旧正文恢复失败：{restore_error}"
                        );
                    }
                } else {
                    let _ = fs::remove_file(&path);
                }
                return Err(error);
            }
            if had_previous {
                let _ = fs::remove_file(&backup);
            }
            Ok(json!({"saved": true, "document": document}))
        }
        "markdown_rename_document" => {
            let id = required_id(&params, "id")?;
            let title = valid_name(params["title"].as_str().unwrap_or(""), true)?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let index = guard
                .library
                .documents
                .iter()
                .position(|item| item.id == id)
                .ok_or_else(|| not_found("文档"))?;
            let folder = guard.library.documents[index].folder_id.clone();
            duplicate(&guard.library, &folder, &title, Some(&id))?;
            let previous = guard.library.clone();
            guard.library.documents[index].title = title;
            guard.library.documents[index].updated_at = now_ms();
            let document = guard.library.documents[index].clone();
            commit_tree(root, &mut guard.library, &previous, document)
                .map(|document| json!({"document": document}))
        }
        "markdown_move_document" => {
            let id = required_id(&params, "id")?;
            let folder_id = optional_parent(&params, "folder_id")?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let index = guard
                .library
                .documents
                .iter()
                .position(|item| item.id == id)
                .ok_or_else(|| not_found("文档"))?;
            ensure_parent(&guard.library, &folder_id)?;
            let title = guard.library.documents[index].title.clone();
            duplicate(&guard.library, &folder_id, &title, Some(&id))?;
            let source_vault = guard.library.documents[index].vault_id.clone();
            let target_vault = v2::inherited_vault(&guard.library, &folder_id)?;
            v2::check_move(&guard, &source_vault, &target_vault)?;
            let new_vault = if !source_vault.is_empty() {
                source_vault.clone()
            } else {
                target_vault
            };
            let converting = !new_vault.is_empty() && source_vault.is_empty();
            let previous = guard.library.clone();
            guard.library.documents[index].folder_id = folder_id;
            guard.library.documents[index].vault_id = new_vault;
            guard.library.documents[index].updated_at = now_ms();
            let mut document = guard.library.documents[index].clone();
            commit_tree(root, &mut guard.library, &previous, ())?;
            if converting {
                if let Err(error) = v2::convert_moved_document(root, &guard, &document) {
                    return Err(format!(
                        "markdown_conversion_incomplete: 移动后的加密未完成，可重试恢复；{error}"
                    ));
                }
            }
            document = guard.library.documents[index].clone();
            Ok(json!({"document": v2::document_json(&guard, &document)}))
        }
        "markdown_delete_document" => {
            let id = required_id(&params, "id")?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let document = guard
                .library
                .documents
                .iter()
                .find(|item| item.id == id)
                .cloned()
                .ok_or_else(|| not_found("文档"))?;
            v2::ensure_vault_write(&guard, &document.vault_id)?;
            let previous = guard.library.clone();
            guard.library.documents.retain(|item| item.id != id);
            v2::forget_document_assets(&mut guard.library, &[id.clone()]);
            let removed_vaults = v2::retain_referenced_vaults(&mut guard.library);
            for vault_id in removed_vaults {
                guard.vault_keys.remove(&vault_id);
            }
            guard.library.revision = guard.library.revision.saturating_add(1);
            if let Err(error) = write_library(root, &guard.library) {
                guard.library = previous;
                return Err(error);
            }
            if let Err(error) = remove_document_files(root, &id) {
                eprintln!("[markdown] 文档 {id} 的索引已删除，但文件清理失败：{error}");
            }
            Ok(json!({"deleted": true}))
        }
        "markdown_upload_image" => {
            let document_id = required_id(&params, "document_id")?;
            let encoded = params["content_base64"].as_str().unwrap_or("");
            let bytes = base64::engine::general_purpose::STANDARD
                .decode(encoded)
                .map_err(|_| "markdown_invalid_base64: 图片数据无法解码".to_string())?;
            if bytes.len() as u64 > MAX_ASSET {
                return Err("markdown_payload_too_large: 附件不能超过 8 GiB".into());
            }
            let (extension, mime) = sniff_image(&bytes)?;
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let document = guard
                .library
                .documents
                .iter()
                .find(|doc| doc.id == document_id)
                .cloned()
                .ok_or_else(|| not_found("文档"))?;
            let key = v2::ensure_vault_write(&guard, &document.vault_id)?;
            let directory = assets_dir(root, &document_id)?;
            if let Some(parent) = directory.parent() {
                if parent.is_symlink() {
                    return Err("markdown_path_escape: 附件根目录不能是符号链接".into());
                }
            }
            fs::create_dir_all(&directory).map_err(io_error)?;
            let reference = format!("{}.{}", Uuid::new_v4(), extension);
            let path = directory.join(&reference);
            if path.exists() {
                return Err("markdown_path_escape: 附件 ID 冲突".into());
            }
            let stored = if let Some(key) = key {
                vault::encrypt_bytes(
                    key,
                    &document.vault_id,
                    "asset",
                    &v2::asset_object_for(&document_id, &reference),
                    &bytes,
                )?
            } else {
                bytes.clone()
            };
            fs::write(&path, &stored).map_err(io_error)?;
            let sha256 = vault::hash_bytes(&bytes);
            guard.library.assets.push(AssetRecord {
                document_id: document_id.clone(),
                reference: reference.clone(),
                file_name: format!("attachment.{extension}"),
                size: bytes.len() as u64,
                sha256: sha256.clone(),
                kind: "image".into(),
                mime_type: mime.into(),
                created_at: now_ms(),
            });
            let previous = guard.library.clone();
            guard.library.revision = guard.library.revision.saturating_add(1);
            if let Err(error) = write_library(root, &guard.library) {
                guard.library = previous;
                let _ = fs::remove_file(&path);
                return Err(error);
            }
            Ok(json!({
                "ref": reference,
                "markdown": format!("![](assets/{reference})"),
                "file_name": format!("attachment.{extension}"),
                "size": bytes.len(),
                "kind": "image",
                "is_image": true,
                "sha256": sha256,
                "asset": {"mime_type": mime, "size": bytes.len(), "sha256": sha256},
            }))
        }
        "markdown_get_image" => {
            let document_id = required_id(&params, "document_id")?;
            let reference = valid_asset_ref(params["ref"].as_str().unwrap_or(""))?;
            let store = store(root)?;
            let guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let document = guard
                .library
                .documents
                .iter()
                .find(|doc| doc.id == document_id)
                .cloned()
                .ok_or_else(|| not_found("文档"))?;
            let directory = assets_dir(root, &document_id)?;
            let path = directory.join(&reference);
            if !path.is_file() || path.is_symlink() {
                return Err(not_found("图片"));
            }
            let stored = fs::read(&path).map_err(io_error)?;
            let bytes = if !document.vault_id.is_empty() {
                let key = v2::active_key(&guard, &document.vault_id)?;
                vault::decrypt_bytes(
                    key,
                    &document.vault_id,
                    "asset",
                    &v2::asset_object_for(&document_id, &reference),
                    &stored,
                )?
            } else {
                stored
            };
            let (_, mime) = sniff_image(&bytes)?;
            Ok(json!({
                "content_base64": base64::engine::general_purpose::STANDARD.encode(bytes),
                "mime_type": mime,
            }))
        }
        "markdown_copy_document" => {
            let source_id = required_id(&params, "source_id")?;
            let folder_id = optional_parent(&params, "folder_id")?;
            let title = valid_name(params["title"].as_str().unwrap_or(""), true)?;
            let content = params["content"].as_str().unwrap_or("");
            if content.as_bytes().len() > MAX_CONTENT {
                return Err("markdown_payload_too_large: 正文不能超过 5 MiB".into());
            }
            let store = store(root)?;
            let mut guard = store.lock().unwrap_or_else(|e| e.into_inner());
            let source = guard
                .library
                .documents
                .iter()
                .find(|doc| doc.id == source_id)
                .cloned()
                .ok_or_else(|| not_found("源文档"))?;
            ensure_parent(&guard.library, &folder_id)?;
            duplicate(&guard.library, &folder_id, &title, None)?;
            let inherited = v2::inherited_vault(&guard.library, &folder_id)?;
            if !source.vault_id.is_empty() && !inherited.is_empty() && source.vault_id != inherited
            {
                return Err(
                    "markdown_cross_vault_move: 不同加密域之间必须先分别解密，当前不允许直接复制"
                        .into(),
                );
            }
            let target_vault = if source.vault_id.is_empty() {
                inherited
            } else {
                source.vault_id.clone()
            };
            v2::check_move(&guard, &source.vault_id, &target_vault)?;
            let key = v2::ensure_vault_write(&guard, &target_vault)?;
            let target_id = Uuid::new_v4().to_string();
            let timestamp = now_ms();
            let document = Document {
                id: target_id.clone(),
                folder_id,
                title,
                version: 1,
                size: content.as_bytes().len() as u64,
                created_at: timestamp,
                updated_at: timestamp,
                vault_id: target_vault.clone(),
            };
            let encoded = v2::encode_document(&guard, &document, content.as_bytes())?;
            fs::write(document_path(root, &target_id)?, encoded).map_err(io_error)?;
            let target_assets = assets_dir(root, &target_id)?;
            if let Err(error) = copy_document_assets(root, &guard, &source, &document, key) {
                let _ = fs::remove_file(document_path(root, &target_id)?);
                let _ = fs::remove_dir_all(target_assets);
                return Err(error);
            }
            let copied_assets: Vec<AssetRecord> = guard
                .library
                .assets
                .iter()
                .filter(|asset| asset.document_id == source_id)
                .map(|asset| AssetRecord {
                    document_id: target_id.clone(),
                    ..asset.clone()
                })
                .collect();
            guard.library.assets.extend(copied_assets);
            let previous = guard.library.clone();
            guard.library.documents.push(document.clone());
            if let Err(error) = commit_tree(root, &mut guard.library, &previous, ()) {
                if let Ok(path) = document_path(root, &target_id) {
                    let _ = fs::remove_file(path);
                }
                let _ = fs::remove_dir_all(target_assets);
                return Err(error);
            }
            Ok(json!({"document": v2::document_json(&guard, &document), "content": content}))
        }
        _ => Err(format!("markdown_unknown_action: {action}")),
    }
}

fn remove_document_files(root: &Path, id: &str) -> Result<(), String> {
    let path = document_path(root, id)?;
    if path.exists() {
        fs::remove_file(path).map_err(io_error)?;
    }
    let directory = assets_dir(root, id)?;
    if directory.is_dir() {
        fs::remove_dir_all(directory).map_err(io_error)?;
    }
    Ok(())
}

fn copy_document_assets(
    root: &Path,
    store: &Store,
    source: &Document,
    target: &Document,
    target_key: Option<&[u8; 32]>,
) -> Result<(), String> {
    let source_dir = assets_dir(root, &source.id)?;
    if !source_dir.is_dir() {
        return Ok(());
    }
    let target_dir = assets_dir(root, &target.id)?;
    fs::create_dir_all(&target_dir).map_err(io_error)?;
    let source_key = if source.vault_id.is_empty() {
        None
    } else {
        Some(v2::active_key(store, &source.vault_id)?)
    };
    for path in v2::asset_files_for_copy(root, &source.id)? {
        let reference = path
            .file_name()
            .and_then(|name| name.to_str())
            .ok_or("markdown_invalid_id: 附件名无效")?;
        let target_path = target_dir.join(reference);
        let source_object = v2::asset_object_for(&source.id, reference);
        let target_object = v2::asset_object_for(&target.id, reference);
        match (source_key, target_key) {
            (None, None) => {
                fs::copy(&path, &target_path).map_err(io_error)?;
            }
            (None, Some(key)) => {
                let mut input = fs::File::open(&path).map_err(io_error)?;
                let len = input.metadata().map_err(io_error)?.len();
                let mut output = fs::File::create(&target_path).map_err(io_error)?;
                if let Err(error) = vault::encrypt_stream(
                    key,
                    &target.vault_id,
                    "asset",
                    &target_object,
                    len,
                    &mut input,
                    &mut output,
                ) {
                    drop(output);
                    let _ = fs::remove_file(target_path);
                    return Err(error);
                }
            }
            (Some(key), None) => {
                let mut input = fs::File::open(&path).map_err(io_error)?;
                let mut output = fs::File::create(&target_path).map_err(io_error)?;
                if let Err(error) = vault::decrypt_stream(
                    key,
                    &source.vault_id,
                    "asset",
                    &source_object,
                    &mut input,
                    &mut output,
                ) {
                    drop(output);
                    let _ = fs::remove_file(target_path);
                    return Err(error);
                }
            }
            (Some(source_key_bytes), Some(target_key_bytes)) => {
                let mut input = fs::File::open(&path).map_err(io_error)?;
                let mut output = fs::File::create(&target_path).map_err(io_error)?;
                if let Err(error) = vault::reencrypt_stream(
                    source_key_bytes,
                    &source.vault_id,
                    &source_object,
                    target_key_bytes,
                    &target.vault_id,
                    &target_object,
                    &mut input,
                    &mut output,
                ) {
                    drop(output);
                    let _ = fs::remove_file(target_path);
                    return Err(error);
                }
            }
        }
    }
    Ok(())
}

fn sniff_image(bytes: &[u8]) -> Result<(&'static str, &'static str), String> {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Ok(("png", "image/png"));
    }
    if bytes.starts_with(b"\xff\xd8\xff") {
        return Ok(("jpg", "image/jpeg"));
    }
    if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        return Ok(("gif", "image/gif"));
    }
    if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        return Ok(("webp", "image/webp"));
    }
    Err("markdown_unsupported_media: 仅支持 PNG、JPEG、GIF、WebP".into())
}

#[cfg(test)]
mod tests;
#[cfg(test)]
mod v2_tests;
