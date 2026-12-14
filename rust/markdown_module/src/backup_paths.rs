use super::*;
use crate::{vault, Library};
use std::path::Component;
use zeroize::Zeroizing;


pub(super) fn source_estimate(root: &Path) -> Result<u64, String> {
    // 保守统计三个恢复范围的全部实际文件，包括尚未被索引引用的遗留文件；
    // uploads、备份配置和秘密不属于 S，不计入也不会复制进备份包。
    let mut total = file_len(&root.join("library.json"))?;
    for name in ["documents", "assets"] {
        total = total.saturating_add(source_tree_size(&root.join(name))?);
    }
    Ok(total)
}

fn source_tree_size(path: &Path) -> Result<u64, String> {
    match std::fs::symlink_metadata(path) {
        Ok(metadata) if metadata.file_type().is_symlink() => {
            Err("markdown_backup_path_unsafe".into())
        }
        Ok(metadata) if metadata.is_file() => Ok(metadata.len()),
        Ok(metadata) if metadata.is_dir() => {
            let mut total: u64 = 0;
            for entry in std::fs::read_dir(path).map_err(|_| "markdown_backup_io".to_string())? {
                let entry = entry.map_err(|_| "markdown_backup_io".to_string())?;
                total = total.saturating_add(source_tree_size(&entry.path())?);
            }
            Ok(total)
        }
        Ok(_) => Err("markdown_backup_path_unsafe".into()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(0),
        Err(_) => Err("markdown_backup_io".into()),
    }
}

pub(super) fn file_len(path: &Path) -> Result<u64, String> {
    match std::fs::symlink_metadata(path) {
        Ok(metadata) if metadata.file_type().is_symlink() => {
            Err("markdown_backup_path_unsafe".into())
        }
        Ok(metadata) if metadata.is_file() => Ok(metadata.len()),
        Ok(_) => Err("markdown_backup_path_unsafe".into()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            Err("markdown_backup_source_missing".into())
        }
        Err(_) => Err("markdown_backup_io".into()),
    }
}

pub(super) fn space_requirement(source: u64) -> u64 {
    let base = source.saturating_mul(6).saturating_add(64 * 1024 * 1024);
    let with_margin = base
        .saturating_mul(110)
        .saturating_add(99)
        .saturating_div(100);
    with_margin.max(MIN_VOLUME)
}

pub(super) struct Snapshot {
    pub(super) root: PathBuf,
    temporary: PathBuf,
}

impl Snapshot {
    pub(super) fn create(source: &Path, library: &Library) -> Result<Self, String> {
        let parent = source.join(".backup-work");
        ensure_private_dir(&parent)?;
        let temporary = parent.join(format!("slime-markdown-backup-{}", uuid::Uuid::new_v4()));
        create_private_dir(&temporary)?;
        let snapshot = Self {
            root: temporary.clone(),
            temporary,
        };
        copy_regular(&source.join("library.json"), &snapshot.root.join("library.json"))?;
        if !library.documents.is_empty() {
            create_private_dir(&snapshot.root.join("documents"))?;
        }
        for document in &library.documents {
            let name = format!("{}.md", document.id);
            copy_regular(
                &source.join("documents").join(&name),
                &snapshot.root.join("documents").join(&name),
            )?;
        }
        if library.assets.is_empty() {
            return Ok(snapshot);
        }
        // assets 根目录整个快照只能创建一次；每个文档再建自己的子目录。
        create_private_dir(&snapshot.root.join("assets"))?;
        let mut asset_documents = std::collections::BTreeSet::new();
        for asset in &library.assets {
            let reference = safe_reference(&asset.reference)?;
            let source_directory = source.join("assets").join(&asset.document_id);
            let target_directory = snapshot.root.join("assets").join(&asset.document_id);
            if asset_documents.insert(asset.document_id.clone()) {
                create_private_dir(&target_directory)?;
            }
            copy_regular(
                &source_directory.join(reference),
                &target_directory.join(reference),
            )?;
        }
        Ok(snapshot)
    }
}

impl Drop for Snapshot {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.temporary);
    }
}

pub(super) fn ensure_private_dir(path: &Path) -> Result<(), String> {
    if path.is_symlink() {
        return Err("markdown_backup_path_unsafe".into());
    }
    if !path.exists() {
        create_private_dir(path)?;
    }
    if !path.is_dir() {
        return Err("markdown_backup_path_unsafe".into());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o700))
            .map_err(|_| "markdown_backup_io".to_string())?;
    }
    Ok(())
}

pub(super) fn create_private_dir(path: &Path) -> Result<(), String> {
    std::fs::create_dir(path).map_err(|_| "markdown_backup_io".to_string())?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o700))
            .map_err(|_| "markdown_backup_io".to_string())?;
    }
    Ok(())
}

pub(super) fn copy_regular(source: &Path, target: &Path) -> Result<(), String> {
    if source.is_symlink() || !source.is_file() {
        return Err("markdown_backup_path_unsafe".into());
    }
    if target.exists() || target.is_symlink() {
        return Err("markdown_backup_path_unsafe".into());
    }
    let mut input = File::open(source).map_err(|_| "markdown_backup_io".to_string())?;
    let mut output = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode_0600()
        .open(target)
        .map_err(|_| "markdown_backup_io".to_string())?;
    std::io::copy(&mut input, &mut output).map_err(|_| "markdown_backup_io".to_string())?;
    output.flush().map_err(|_| "markdown_backup_io".to_string())
}

pub(super) fn copy_tree_no_symlinks(source: &Path, target: &Path) -> Result<(), String> {
    if source.is_symlink() || !source.is_dir() {
        return Err("markdown_backup_path_unsafe".into());
    }
    create_private_dir(target)?;
    for entry in std::fs::read_dir(source).map_err(|_| "markdown_backup_io".to_string())? {
        let entry = entry.map_err(|_| "markdown_backup_io".to_string())?;
        let file_type = entry.file_type().map_err(|_| "markdown_backup_io".to_string())?;
        let source_path = entry.path();
        let target_path = target.join(entry.file_name());
        if file_type.is_symlink() {
            return Err("markdown_backup_path_unsafe".into());
        }
        if file_type.is_dir() {
            copy_tree_no_symlinks(&source_path, &target_path)?;
        } else if file_type.is_file() {
            copy_regular(&source_path, &target_path)?;
        }
        // 其他类型（FIFO/设备文件）不复制也不跟随；索引引用时会在预检/导出失败。
    }
    Ok(())
}

pub(super) fn read_library_strict(root: &Path) -> Result<Library, String> {
    let path = safe_file(root, "library.json")?;
    if !path.is_file() {
        return Err("markdown_corrupt_metadata".into());
    }
    let bytes = fs_read(&path)?;
    let library: Library = serde_json::from_slice(&bytes)
        .map_err(|_| "markdown_corrupt_metadata".to_string())?;
    validate_library_strict(library)
}

pub(super) fn validate_library_strict(library: Library) -> Result<Library, String> {
    if library.schema_version != 1 && library.schema_version != 2 {
        return Err("markdown_corrupt_metadata".into());
    }
    let mut ids = HashSet::new();
    let mut folder_ids = HashSet::new();
    for folder in &library.folders {
        uuid::Uuid::parse_str(&folder.id).map_err(|_| "markdown_corrupt_metadata".to_string())?;
        if !ids.insert(folder.id.clone()) || !folder_ids.insert(folder.id.clone()) {
            return Err("markdown_corrupt_metadata".into());
        }
        if !folder.parent_id.is_empty() {
            uuid::Uuid::parse_str(&folder.parent_id)
                .map_err(|_| "markdown_corrupt_metadata".to_string())?;
        }
        safe_component(&folder.name)?;
    }
    for document in &library.documents {
        uuid::Uuid::parse_str(&document.id).map_err(|_| "markdown_corrupt_metadata".to_string())?;
        if !ids.insert(document.id.clone()) {
            return Err("markdown_corrupt_metadata".into());
        }
        if !document.folder_id.is_empty() {
            uuid::Uuid::parse_str(&document.folder_id)
                .map_err(|_| "markdown_corrupt_metadata".to_string())?;
            if !folder_ids.contains(&document.folder_id) {
                return Err("markdown_corrupt_metadata".into());
            }
        }
        safe_component(&document.title)?;
    }
    for asset in &library.assets {
        uuid::Uuid::parse_str(&asset.document_id)
            .map_err(|_| "markdown_corrupt_metadata".to_string())?;
        if !library.documents.iter().any(|document| document.id == asset.document_id) {
            return Err("markdown_corrupt_metadata".into());
        }
        safe_reference(&asset.reference)?;
        safe_component(&asset.file_name)?;
    }
    for vault in &library.vaults {
        uuid::Uuid::parse_str(&vault.id).map_err(|_| "markdown_corrupt_metadata".to_string())?;
    }
    Ok(library)
}

pub(super) fn safe_component(raw: &str) -> Result<String, String> {
    let value = raw.trim();
    if value.is_empty()
        || value.len() > 240
        || value == "."
        || value == ".."
        || value.contains(['/', '\\', '\0'])
        || value.chars().any(char::is_control)
    {
        return Err("markdown_backup_path_unsafe".into());
    }
    Ok(value.to_string())
}

pub(super) fn safe_reference(raw: &str) -> Result<&str, String> {
    if raw.is_empty()
        || raw.len() > 240
        || raw.contains(['/', '\\', '\0'])
        || raw.contains("..")
        || raw.chars().any(char::is_control)
    {
        return Err("markdown_backup_path_unsafe".into());
    }
    let path = Path::new(raw);
    let mut components = path.components();
    if !matches!(components.next(), Some(Component::Normal(_))) || components.next().is_some() {
        return Err("markdown_backup_path_unsafe".into());
    }
    Ok(raw)
}

pub(super) fn unlock_snapshot_vaults(
    snapshot_root: &Path,
    library: &Library,
    secrets: &SecretStore,
) -> Result<HashMap<String, Zeroizing<[u8; KEY_LEN]>>, String> {
    let snapshot_library = read_library_strict(snapshot_root)?;
    if snapshot_library.revision != library.revision {
        return Err("markdown_backup_snapshot_changed".into());
    }
    let mut keys = HashMap::new();
    for record in &snapshot_library.vaults {
        let password = secrets
            .vaults
            .get(&record.id)
            .ok_or_else(|| "markdown_backup_vault_password_missing".to_string())?;
        let key = vault::unlock_vault(record, password)
            .map_err(|_| "markdown_backup_vault_password_wrong".to_string())?;
        keys.insert(record.id.clone(), key);
    }
    Ok(keys)
}
