use super::*;
use crate::{v2, vault, AssetRecord, Document, Folder, Library};
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use super::backup_paths::*;

pub(super) struct ExportedFile {
    pub(super) archive_path: String,
    pub(super) absolute_path: PathBuf,
    sha256: String,
    size: u64,
}

pub(super) struct ExportResult {
    pub(super) fingerprint: String,
    pub(super) files: Vec<ExportedFile>,
}

pub(super) fn export_plaintext(
    snapshot: &Snapshot,
    library: &Library,
    keys: &HashMap<String, Zeroizing<[u8; KEY_LEN]>>,
) -> Result<ExportResult, String> {
    let plaintext = snapshot.root.join("plaintext");
    create_private_dir(&plaintext)?;
    let mut path_allocator = PathAllocator::default();
    let mut folder_paths = HashMap::new();
    let mut sorted_folders: Vec<&Folder> = library.folders.iter().collect();
    sorted_folders.sort_by(|a, b| a.id.cmp(&b.id));
    let mut pending = sorted_folders.len();
    while pending > 0 {
        let mut progressed = false;
        for folder in &sorted_folders {
            if folder_paths.contains_key(&folder.id) {
                continue;
            }
            if !folder.parent_id.is_empty() && !folder_paths.contains_key(&folder.parent_id) {
                continue;
            }
            let parent = folder_paths
                .get(&folder.parent_id)
                .cloned()
                .unwrap_or_else(|| plaintext.clone());
            let target = path_allocator.allocate(&parent, &folder.name, EntryKind::Folder)?;
            create_private_dir(&target)?;
            folder_paths.insert(folder.id.clone(), target);
            progressed = true;
            pending -= 1;
        }
        if !progressed {
            return Err("markdown_corrupt_metadata".into());
        }
    }

    let mut documents: Vec<&Document> = library.documents.iter().collect();
    documents.sort_by(|a, b| a.id.cmp(&b.id));
    let mut files = Vec::new();
    let mut fingerprint = Fingerprint::default();
    let mut fingerprint_folders: Vec<&Folder> = library.folders.iter().collect();
    fingerprint_folders.sort_by(|a, b| a.id.cmp(&b.id));
    for folder in fingerprint_folders {
        fingerprint.folder(folder);
    }
    for document in &documents {
        fingerprint.document(document);
        let source = snapshot
            .root
            .join("documents")
            .join(format!("{}.md", document.id));
        let bytes = read_document_snapshot(&source, document, keys)?;
        let content = String::from_utf8(bytes)
            .map_err(|_| "markdown_corrupt_metadata".to_string())?;
        fingerprint.content(&content);
        let parent = if document.folder_id.is_empty() {
            plaintext.clone()
        } else {
            folder_paths
                .get(&document.folder_id)
                .cloned()
                .ok_or_else(|| "markdown_corrupt_metadata".to_string())?
        };
        let relative_doc = path_allocator.allocate(&parent, &document.title, EntryKind::Document)?;
        let assets_target = relative_doc.parent().unwrap_or(&parent).join(format!(
            "{}.assets",
            relative_doc
                .file_stem()
                .and_then(|name| name.to_str())
                .unwrap_or("document")
        ));
        // 每个文档使用独立附件目录，避免不同文档的同名原始附件互相覆盖。
        let assets_dir = if document_has_assets(library, &document.id) {
            let unique_assets = path_allocator.allocate(&parent, &format!("{}.assets", document.title), EntryKind::Folder)?;
            create_private_dir(&unique_assets)?;
            Some(unique_assets)
        } else {
            None
        };
        let _ = assets_target;
        let mut asset_links = HashMap::new();
        let mut assets: Vec<&AssetRecord> = library
            .assets
            .iter()
            .filter(|asset| asset.document_id == document.id)
            .collect();
        assets.sort_by(|a, b| a.reference.cmp(&b.reference));
        if let Some(assets_dir) = assets_dir {
            for asset in assets {
                let source = snapshot
                    .root
                    .join("assets")
                    .join(&document.id)
                    .join(safe_reference(&asset.reference)?);
                let target = path_allocator.allocate(&assets_dir, &asset.file_name, EntryKind::Asset)?;
                let (size, hash) = export_asset_snapshot(&source, &target, document, asset, keys)?;
                if size != asset.size || hash != asset.sha256 {
                    return Err("markdown_backup_asset_hash_mismatch".into());
                }
                fingerprint.asset(asset, &document.folder_id, &hash);
                let from_doc = pathdiff(&relative_doc, &target)?;
                asset_links.insert(asset.reference.clone(), from_doc);
                files.push(exported_file(&plaintext, &target, size, hash));
            }
        }
        let rewritten = rewrite_links(&content, &asset_links)?;
        let final_content = rewritten.as_bytes();
        write_new_private(&relative_doc, final_content)?;
        files.push(exported_file(
            &plaintext,
            &relative_doc,
            final_content.len() as u64,
            hex_sha256(final_content),
        ));
    }
    write_manifest_and_readme(&plaintext, &mut files)?;
    Ok(ExportResult {
        fingerprint: fingerprint.finish(),
        files,
    })
}

pub(super) fn document_has_assets(library: &Library, document_id: &str) -> bool {
    library.assets.iter().any(|asset| asset.document_id == document_id)
}

pub(super) fn read_document_snapshot(
    path: &Path,
    document: &Document,
    keys: &HashMap<String, Zeroizing<[u8; KEY_LEN]>>,
) -> Result<Vec<u8>, String> {
    let bytes = fs_read(path)?;
    if document.vault_id.is_empty() {
        if vault::is_encrypted_bytes(&bytes) {
            return Err("markdown_conversion_pending".into());
        }
        if bytes.len() as u64 != document.size {
            return Err("markdown_corrupt_metadata".into());
        }
        return Ok(bytes);
    }
    let key = keys
        .get(&document.vault_id)
        .ok_or_else(|| "markdown_backup_vault_password_missing".to_string())?;
    let plain = vault::decrypt_bytes(
        key,
        &document.vault_id,
        "document",
        &document.id,
        &bytes,
    )
    .map_err(|_| "markdown_backup_source_decrypt_failed".to_string())?;
    if plain.len() as u64 != document.size {
        return Err("markdown_corrupt_metadata".into());
    }
    Ok(plain)
}

pub(super) fn export_asset_snapshot(
    source: &Path,
    target: &Path,
    document: &Document,
    asset: &AssetRecord,
    keys: &HashMap<String, Zeroizing<[u8; KEY_LEN]>>,
) -> Result<(u64, String), String> {
    use sha2::Digest;
    let mut input = File::open(source).map_err(|_| "markdown_backup_io".to_string())?;
    let mut output = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode_0600()
        .open(target)
        .map_err(|_| "markdown_backup_io".to_string())?;
    let mut hasher = Sha256::new();
    let mut writer = HashingWriter {
        inner: &mut output,
        hasher: &mut hasher,
    };
    let size = if document.vault_id.is_empty() {
        std::io::copy(&mut input, &mut writer).map_err(|_| "markdown_backup_io".to_string())?
    } else {
        let key = keys
            .get(&document.vault_id)
            .ok_or_else(|| "markdown_backup_vault_password_missing".to_string())?;
        vault::decrypt_stream(
            key,
            &document.vault_id,
            "asset",
            &v2::asset_object_for(&document.id, &asset.reference),
            &mut input,
            &mut writer,
        )
        .map_err(|_| "markdown_backup_source_decrypt_failed".to_string())?
    };
    output.flush().map_err(|_| "markdown_backup_io".to_string())?;
    Ok((size, format!("{:x}", hasher.finalize())))
}

struct HashingWriter<'a, W: Write> {
    inner: &'a mut W,
    hasher: &'a mut Sha256,
}

impl<W: Write> Write for HashingWriter<'_, W> {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        let written = self.inner.write(bytes)?;
        self.hasher.update(&bytes[..written]);
        Ok(written)
    }

    fn flush(&mut self) -> std::io::Result<()> {
        self.inner.flush()
    }
}

pub(super) fn write_new_private(path: &Path, bytes: &[u8]) -> Result<(), String> {
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode_0600()
        .open(path)
        .and_then(|mut file| file.write_all(bytes))
        .map_err(|_| "markdown_backup_io".to_string())
}

#[derive(Default)]
pub(super) struct PathAllocator {
    used: HashSet<(PathBuf, String)>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum EntryKind {
    Folder,
    Document,
    Asset,
}

impl PathAllocator {
    pub(super) fn allocate(&mut self, parent: &Path, raw_name: &str, kind: EntryKind) -> Result<PathBuf, String> {
        let mut name = safe_component(raw_name)?;
        if kind == EntryKind::Document && !name.to_ascii_lowercase().ends_with(".md") {
            name.push_str(".md");
        }
        let path = Path::new(&name);
        let stem = path
            .file_stem()
            .and_then(|value| value.to_str())
            .unwrap_or(&name)
            .to_string();
        let extension = path
            .extension()
            .and_then(|value| value.to_str())
            .map(|value| format!(".{value}"))
            .unwrap_or_default();
        let mut candidate = name.clone();
        let mut number = 2u32;
        loop {
            let key = (parent.to_path_buf(), candidate.to_lowercase());
            if !self.used.contains(&key) && !parent.join(&candidate).exists() {
                self.used.insert(key);
                return Ok(parent.join(candidate));
            }
            candidate = format!("{stem} ({number}){extension}");
            number = number.saturating_add(1);
            if number > 10_000 {
                return Err("markdown_backup_name_collision".into());
            }
        }
    }
}

pub(super) fn pathdiff(from_document: &Path, to_asset: &Path) -> Result<String, String> {
    let Some(parent) = from_document.parent() else {
        return Err("markdown_backup_path_unsafe".into());
    };
    let mut from_components: Vec<&std::ffi::OsStr> = parent.iter().collect();
    let mut to_components: Vec<&std::ffi::OsStr> = to_asset.iter().collect();
    while !from_components.is_empty()
        && !to_components.is_empty()
        && from_components[0] == to_components[0]
    {
        from_components.remove(0);
        to_components.remove(0);
    }
    let mut output = String::new();
    for _ in from_components {
        output.push_str("../");
    }
    for component in to_components {
        let value = component
            .to_str()
            .ok_or_else(|| "markdown_backup_path_unsafe".to_string())?;
        if !output.is_empty() && !output.ends_with('/') {
            output.push('/');
        }
        output.push_str(&url_encode_path(value));
    }
    if output.is_empty() {
        output.push_str(to_asset.file_name().unwrap().to_str().unwrap());
    }
    Ok(output)
}

pub(super) fn url_encode_path(value: &str) -> String {
    let mut output = String::new();
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b'.' | b'~') {
            output.push(byte as char);
        } else {
            output.push_str(&format!("%{byte:02X}"));
        }
    }
    output
}

pub(super) fn rewrite_links(content: &str, links: &HashMap<String, String>) -> Result<String, String> {
    // 只替换标准 Markdown 图片/链接目标中的 assets/<reference>，不执行 HTML 或脚本。
    let mut output = String::with_capacity(content.len());
    let bytes = content.as_bytes();
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'(' {
            if let Some((replacement, consumed)) = link_target_at(&content[index..], links)? {
                output.push('(');
                output.push_str(&replacement);
                output.push(')');
                index += consumed;
                continue;
            }
        }
        let character = content[index..].chars().next().unwrap();
        output.push(character);
        index += character.len_utf8();
    }
    Ok(output)
}

pub(super) fn link_target_at(
    tail: &str,
    links: &HashMap<String, String>,
) -> Result<Option<(String, usize)>, String> {
    let bytes = tail.as_bytes();
    if bytes.first() != Some(&b'(') {
        return Ok(None);
    }
    let close = bytes.iter().position(|byte| *byte == b')');
    let Some(close) = close else { return Ok(None) };
    let raw = &tail[1..close];
    let trimmed = raw.trim();
    let target = trimmed
        .split_whitespace()
        .next()
        .unwrap_or("")
        .trim_matches(['<', '>']);
    let reference = target
        .strip_prefix("assets/")
        .or_else(|| target.strip_prefix("./assets/"));
    let Some(reference) = reference else { return Ok(None) };
    let reference = reference.split(['#', '?']).next().unwrap_or(reference);
    let Some(replacement) = links.get(reference) else {
        return Ok(None);
    };
    let leading = raw.len() - raw.trim_start().len();
    let target_start = leading + trimmed.find(target).unwrap_or(0);
    let suffix = &raw[target_start + target.len()..];
    Ok(Some((
        format!("{replacement}{suffix}"),
        close + 1,
    )))
}

pub(super) fn exported_file(root: &Path, path: &Path, size: u64, sha256: String) -> ExportedFile {
    ExportedFile {
        archive_path: path
            .strip_prefix(root)
            .unwrap_or(path)
            .components()
            .map(|component| component.as_os_str().to_string_lossy())
            .collect::<Vec<_>>()
            .join("/"),
        absolute_path: path.to_path_buf(),
        sha256,
        size,
    }
}

pub(super) fn write_manifest_and_readme(root: &Path, files: &mut Vec<ExportedFile>) -> Result<(), String> {
    let mut manifest_files: Vec<Value> = files
        .iter()
        .map(|file| {
            json!({
                "path": file.archive_path,
                "size": file.size,
                "sha256": file.sha256,
            })
        })
        .collect();
    manifest_files.sort_by(|a, b| a["path"].as_str().cmp(&b["path"].as_str()));
    let manifest = json!({
        "format": "slime-markdown-backup",
        "version": 2,
        "files": manifest_files,
    });
    let manifest_bytes = serde_json::to_vec_pretty(&manifest)
        .map_err(|_| "markdown_backup_manifest_failed".to_string())?;
    let manifest_path = root.join("manifest.json");
    write_new_private(&manifest_path, &manifest_bytes)?;
    files.push(exported_file(
        root,
        &manifest_path,
        manifest_bytes.len() as u64,
        hex_sha256(&manifest_bytes),
    ));
    let readme = recovery_readme();
    let readme_path = root.join("恢复说明.md");
    write_new_private(&readme_path, readme.as_bytes())?;
    files.push(exported_file(
        root,
        &readme_path,
        readme.len() as u64,
        hex_sha256(readme.as_bytes()),
    ));
    Ok(())
}

pub(super) fn recovery_readme() -> &'static str {
    "# 备忘录备份恢复说明\n\n\
本压缩包由 SlimeWorks 备忘录生成，ZIP 条目名不加密，文件内容由独立备份密码保护。\n\n\
## 恢复可读副本\n\n\
1. 使用可信的 7-Zip 或支持 ZIP AES-256 的解压工具打开全部卷合并后得到的 ZIP。\n\
2. 输入用户自行保管的备份密码。密码不包含在备份包中，应用也无法找回。\n\
3. `plaintext/` 中按文件夹存放 Markdown 文档和原始附件；文档旁的 `*.assets/` 与相对链接可直接使用。\n\
4. `manifest.json` 列出了每个导出文件的大小和 SHA-256，可用于核对完整性。\n\
5. `encrypted-library/` 是原始密文快照，包含 `library.json`、`documents/` 与 `assets/`，不包含备份配置、秘密文件或主密钥。\n\n\
## 恢复原始 MSWENC01 加密库\n\n\
`recover_mswenc.py` 依赖 Python 3 与 `cryptography>=44`（旧版可另装 `argon2-cffi`）。在脱离 SlimeWorks 的目录运行：\n\n\
```sh\n\
python3 recover_mswenc.py --library encrypted-library \\\n\
  --vault-id <vault UUID> --password '<文件夹密码>' --output recovered\n\
```\n\n\
脚本读取 `library.json` 中的 Argon2id 参数、盐和包装 DEK，使用 AES-256-GCM 解包；\n\
正文 AAD 对象 ID 是文档 ID，附件 AAD 对象 ID 是 `文档ID:附件reference`。\n\
文件头为 `MSWENC01`，每帧包含长度、密文和 16 字节 GCM 标签。\n\
恢复后的正文与附件按原文档 ID 和 reference 存放，并生成哈希清单。\n\
请自行保管每个 vault 的文件夹密码；本说明和脚本不包含任何密码、DEK 或主密钥。\n"
}

#[derive(Default)]
pub(super) struct Fingerprint {
    value: Vec<u8>,
}

impl Fingerprint {
    fn field(&mut self, value: &str) {
        self.value.extend_from_slice(&(value.as_bytes().len() as u64).to_be_bytes());
        self.value.extend_from_slice(value.as_bytes());
    }

    fn folder(&mut self, folder: &Folder) {
        self.field("folder");
        self.field(&folder.id);
        self.field(&folder.parent_id);
        self.field(&folder.name);
    }

    fn document(&mut self, document: &Document) {
        self.field("document");
        self.field(&document.id);
        self.field(&document.folder_id);
        self.field(&document.title);
    }

    fn content(&mut self, content: &str) {
        self.field("content");
        self.field(&hex_sha256(content.as_bytes()));
    }

    fn asset(&mut self, asset: &AssetRecord, folder_id: &str, hash: &str) {
        self.field("asset");
        self.field(&asset.id_for_fingerprint());
        self.field(&asset.document_id);
        self.field(&asset.file_name);
        self.field(folder_id);
        self.field(&asset.reference);
        self.field("source_path");
        self.field(&format!("assets/{}/{}", asset.document_id, asset.reference));
        self.field(hash);
    }

    fn finish(self) -> String {
        let mut hasher = Sha256::new();
        hasher.update(b"markdown-fingerprint-v2\n");
        hasher.update(&self.value);
        format!("v2:{:x}", hasher.finalize())
    }
}

pub(super) trait AssetFingerprintId {
    fn id_for_fingerprint(&self) -> String;
}

impl AssetFingerprintId for AssetRecord {
    fn id_for_fingerprint(&self) -> String {
        // 当前索引以 document_id + reference 唯一标识附件；没有独立上传 ID。
        format!("{}:{}", self.document_id, self.reference)
    }
}

pub(super) fn hex_sha256(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}
