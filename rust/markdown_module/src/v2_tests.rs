use super::handle_at;
use base64::Engine;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::io::Write;
use std::path::Path;
use tempfile::TempDir;

const CHUNK: usize = 1024 * 1024;
const PASSWORD: &str = "correct horse battery staple";

fn ok(root: &Path, action: &str, params: Value) -> Value {
    handle_at(root, action, params).unwrap_or_else(|error| panic!("{action} 失败: {error}"))
}

fn err(root: &Path, action: &str, params: Value) -> String {
    handle_at(root, action, params).unwrap_err()
}

fn code(error: &str) -> &str {
    error.split(':').next().unwrap_or(error)
}

fn id(value: &Value, key: &str) -> String {
    let mut current = value;
    for part in key.split('.') {
        current = &current[part];
    }
    current.as_str().unwrap().to_string()
}

fn folder(root: &Path, parent: &str, name: &str) -> String {
    id(
        &ok(
            root,
            "markdown_create_folder",
            json!({"parent_id": parent, "name": name}),
        ),
        "folder.id",
    )
}

fn doc(root: &Path, folder_id: &str, title: &str) -> String {
    id(
        &ok(
            root,
            "markdown_create_document",
            json!({"folder_id": folder_id, "title": title}),
        ),
        "document.id",
    )
}

fn save(root: &Path, document: &str, content: &str, version: u64) {
    let result = ok(
        root,
        "markdown_save_document",
        json!({"id": document, "content": content, "base_version": version}),
    );
    assert_eq!(result["saved"], true);
}

fn upload(root: &Path, document: &str, name: &str, bytes: &[u8]) -> Value {
    let started = ok(
        root,
        "markdown_upload_start",
        json!({"document_id": document, "file_name": name, "size": bytes.len()}),
    );
    let upload_id = id(&started, "upload_id");
    for (index, part) in bytes.chunks(CHUNK).enumerate() {
        ok(
            root,
            "markdown_upload_chunk",
            json!({
                "upload_id": upload_id,
                "offset": index * CHUNK,
                "content_base64": base64::engine::general_purpose::STANDARD.encode(part),
            }),
        );
    }
    ok(
        root,
        "markdown_upload_complete",
        json!({"upload_id": upload_id}),
    )
}

fn download(root: &Path, document: &str, reference: &str) -> Vec<u8> {
    let mut output = Vec::new();
    let mut offset = 0u64;
    loop {
        let chunk = ok(
            root,
            "markdown_download_chunk",
            json!({"document_id": document, "ref": reference, "offset": offset, "length": CHUNK}),
        );
        let bytes = base64::engine::general_purpose::STANDARD
            .decode(chunk["content_base64"].as_str().unwrap())
            .unwrap();
        offset = chunk["next_offset"].as_u64().unwrap();
        output.extend_from_slice(&bytes);
        if chunk["eof"].as_bool().unwrap() {
            assert_eq!(offset, chunk["size"].as_u64().unwrap());
            assert_eq!(
                chunk["offset"].as_u64().unwrap() + bytes.len() as u64,
                offset
            );
            break;
        }
        assert!(!bytes.is_empty());
    }
    output
}

fn encrypt(root: &Path, folder_id: &str, password: &str) -> Value {
    ok(
        root,
        "markdown_encrypt_folder",
        json!({"id": folder_id, "password": password}),
    )
}

fn unlock(root: &Path, folder_id: &str, password: &str) -> Value {
    ok(
        root,
        "markdown_unlock_folder",
        json!({"id": folder_id, "password": password}),
    )
}

fn decrypt(root: &Path, folder_id: &str, password: &str) -> Value {
    ok(
        root,
        "markdown_decrypt_folder",
        json!({"id": folder_id, "password": password}),
    )
}

fn scan_files(root: &Path, relative: &str) -> Vec<(String, Vec<u8>)> {
    let mut files = Vec::new();
    let directory = root.join(relative);
    for entry in walkdir(&directory) {
        let bytes = std::fs::read(&entry).unwrap();
        files.push((
            entry.strip_prefix(root).unwrap().display().to_string(),
            bytes,
        ));
    }
    files
}

fn walkdir(directory: &Path) -> Vec<std::path::PathBuf> {
    let mut result = Vec::new();
    if !directory.exists() {
        return result;
    }
    for entry in std::fs::read_dir(directory).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            result.extend(walkdir(&path));
        } else {
            result.push(path);
        }
    }
    result
}

#[test]
fn arbitrary_large_attachment_chunk_roundtrip_and_bad_chunks() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let document = doc(root, "", "大附件");
    let mut bytes = vec![0u8; 5 * 1024 * 1024 + 37];
    let mut state = 19u32;
    for byte in &mut bytes {
        state = state.wrapping_mul(1664525).wrapping_add(1013904223);
        *byte = (state >> 24) as u8;
    }
    let uploaded = upload(root, &document, "资料.bin", &bytes);
    let reference = id(&uploaded, "ref");
    assert_eq!(uploaded["asset"]["size"], bytes.len() as u64);
    assert_eq!(uploaded["asset"]["mime_type"], "application/octet-stream");
    assert_eq!(download(root, &document, &reference), bytes);
    assert_eq!(uploaded["asset"]["sha256"], hex_hash(&bytes));

    let started = ok(
        root,
        "markdown_upload_start",
        json!({"document_id": document, "file_name": "bad.bin", "size": 20}),
    );
    let upload_id = id(&started, "upload_id");
    let part = base64::engine::general_purpose::STANDARD.encode([0u8; 4]);
    assert_eq!(
        code(&err(
            root,
            "markdown_upload_chunk",
            json!({"upload_id": upload_id, "offset": 1, "content_base64": part}),
        )),
        "markdown_invalid_offset"
    );
    let huge = base64::engine::general_purpose::STANDARD.encode(vec![0u8; CHUNK + 1]);
    assert_eq!(
        code(&err(
            root,
            "markdown_upload_chunk",
            json!({"upload_id": upload_id, "offset": 0, "content_base64": huge}),
        )),
        "markdown_payload_too_large"
    );
    ok(
        root,
        "markdown_upload_chunk",
        json!({"upload_id": upload_id, "offset": 0, "content_base64": part}),
    );
    assert_eq!(
        code(&err(
            root,
            "markdown_upload_chunk",
            json!({"upload_id": upload_id, "offset": 0, "content_base64": part}),
        )),
        "markdown_invalid_offset"
    );
    assert_eq!(
        code(&err(
            root,
            "markdown_upload_complete",
            json!({"upload_id": upload_id}),
        )),
        "markdown_invalid_size"
    );
    ok(
        root,
        "markdown_upload_abort",
        json!({"upload_id": upload_id}),
    );
    assert_eq!(
        code(&err(
            root,
            "markdown_upload_chunk",
            json!({"upload_id": upload_id, "offset": 4, "content_base64": part}),
        )),
        "markdown_upload_session_not_found"
    );
    assert_eq!(
        code(&err(
            root,
            "markdown_upload_start",
            json!({"document_id": uuid::Uuid::new_v4(), "file_name": "x", "size": 1}),
        )),
        "markdown_not_found"
    );
}

#[test]
fn recursive_encryption_lock_restart_and_wrong_password() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let outer = folder(root, "", "机密");
    let child = folder(root, &outer, "子目录");
    let document = doc(root, &child, "正文标题");
    let secret = "绝对不应出现在磁盘上的正文 MARKDOWN_SECRET_9f31";
    save(root, &document, secret, 1);
    let attachment = b"ATTACHMENT_SECRET_71bc\x00binary";
    let reference = id(&upload(root, &document, "secret.pdf", attachment), "ref");

    let before_tree = ok(root, "markdown_get_tree", json!({}));
    let wrong = err(
        root,
        "markdown_encrypt_folder",
        json!({"id": outer, "password": ""}),
    );
    assert_eq!(code(&wrong), "markdown_invalid_password");
    let encrypted = encrypt(root, &outer, PASSWORD);
    assert_eq!(encrypted["documents"], 1);
    assert_eq!(encrypted["assets"], 1);
    assert_eq!(encrypted["vault_id"].as_str().unwrap().is_empty(), false);

    let after_tree = ok(root, "markdown_get_tree", json!({}));
    for (before, after) in before_tree["folders"]
        .as_array()
        .unwrap()
        .iter()
        .zip(after_tree["folders"].as_array().unwrap())
    {
        for field in ["id", "parent_id", "name", "created_at"] {
            assert_eq!(before[field], after[field], "目录字段 {field} 不应变化");
        }
    }
    assert_eq!(after_tree["documents"][0]["title"], "正文标题");
    let index = std::fs::read_to_string(root.join("library.json")).unwrap();
    assert!(!index.contains(PASSWORD));
    assert!(!index.contains(secret));
    for (name, bytes) in scan_files(root, "documents") {
        assert!(!contains_bytes(&bytes, secret.as_bytes()), "{name}");
        assert!(!bytes.starts_with(secret.as_bytes()), "{name}");
    }
    for (name, bytes) in scan_files(root, "assets") {
        assert!(!contains_bytes(&bytes, attachment), "{name}");
    }

    ok(root, "markdown_lock_folder", json!({"id": outer}));
    assert_eq!(
        code(&err(root, "markdown_get_document", json!({"id": document}))),
        "markdown_vault_locked"
    );
    assert_eq!(
        code(&err(
            root,
            "markdown_download_chunk",
            json!({"document_id": document, "ref": reference, "offset": 0, "length": CHUNK}),
        )),
        "markdown_vault_locked"
    );
    let wrong = err(
        root,
        "markdown_unlock_folder",
        json!({"id": outer, "password": "wrong"}),
    );
    assert_eq!(code(&wrong), "markdown_wrong_password");
    assert!(!wrong.contains(PASSWORD));
    unlock(root, &outer, PASSWORD);
    let opened = ok(root, "markdown_get_document", json!({"id": document}));
    assert_eq!(opened["content"], secret);
    assert_eq!(download(root, &document, &reference), attachment);

    // 新 Store 模拟进程重启：索引保留，内存 DEK 丢失。
    super::tests::clear_store_for_test(root);
    assert_eq!(
        code(&err(root, "markdown_get_document", json!({"id": document}))),
        "markdown_vault_locked"
    );
    unlock(root, &outer, PASSWORD);

    // 子文件夹继承；保存和上传均无需再次提供密码。
    let inherited = doc(root, &child, "新建继承");
    save(root, &inherited, "INHERITED_SECRET_52aa", 1);
    let inherited_ref = id(
        &upload(root, &inherited, "new.txt", b"NEW_ASSET_SECRET_18ef"),
        "ref",
    );
    ok(root, "markdown_lock_folder", json!({"id": outer}));
    unlock(root, &outer, PASSWORD);
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": inherited}))["content"],
        "INHERITED_SECRET_52aa"
    );
    assert_eq!(
        download(root, &inherited, &inherited_ref),
        b"NEW_ASSET_SECRET_18ef"
    );

    let decrypted = decrypt(root, &outer, PASSWORD);
    assert!(decrypted["documents"].as_u64().unwrap() >= 2);
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": document}))["content"],
        secret
    );
    assert_eq!(download(root, &document, &reference), attachment);
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": inherited}))["content"],
        "INHERITED_SECRET_52aa"
    );
    assert_eq!(
        download(root, &inherited, &inherited_ref),
        b"NEW_ASSET_SECRET_18ef"
    );
    let new_plain = doc(root, &child, "解密后明文");
    save(root, &new_plain, "plain", 1);
    assert_eq!(
        std::fs::read_to_string(root.join("documents").join(format!("{new_plain}.md"))).unwrap(),
        "plain"
    );
}

#[test]
fn active_upload_sessions_are_bounded_and_abort_releases_slot() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let folder = folder(root, "", "附件");
    let document = doc(root, &folder, "会话上限");
    let mut ids = Vec::new();
    for index in 0..8 {
        let started = ok(
            root,
            "markdown_upload_start",
            json!({
                "document_id": document,
                "file_name": format!("{index}.bin"),
                "size": 1,
            }),
        );
        ids.push(id(&started, "upload_id"));
    }
    let error = err(
        root,
        "markdown_upload_start",
        json!({"document_id": document, "file_name": "9.bin", "size": 1}),
    );
    assert_eq!(code(&error), "markdown_upload_busy");
    ok(
        root,
        "markdown_upload_abort",
        json!({"upload_id": ids.remove(0)}),
    );
    let started = ok(
        root,
        "markdown_upload_start",
        json!({"document_id": document, "file_name": "after.bin", "size": 1}),
    );
    assert!(!id(&started, "upload_id").is_empty());
}

#[test]
fn encrypted_upload_temp_never_contains_plaintext_and_restart_clears_it() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let vault = folder(root, "", "上传临时文件");
    let document = doc(root, &vault, "机密上传");
    encrypt(root, &vault, PASSWORD);
    unlock(root, &vault, PASSWORD);
    let secret = b"UPLOAD_TEMP_PLAINTEXT_SECRET_62ef";
    let started = ok(
        root,
        "markdown_upload_start",
        json!({"document_id": document, "file_name": "secret.bin", "size": secret.len()}),
    );
    let upload_id = id(&started, "upload_id");
    ok(
        root,
        "markdown_upload_chunk",
        json!({
            "upload_id": upload_id,
            "index": 0,
            "offset": 0,
            "content_base64": base64::engine::general_purpose::STANDARD.encode(secret),
        }),
    );
    let part = root.join("uploads").join(format!("{upload_id}.part"));
    let stored = std::fs::read(&part).unwrap();
    assert!(!contains_bytes(&stored, secret), "临时分片不得保留明文");
    super::tests::clear_store_for_test(root);
    ok(root, "markdown_get_tree", json!({}));
    assert!(!part.exists(), "新 Store 必须清理无法恢复的旧会话");
    assert_eq!(std::fs::read_dir(root.join("uploads")).unwrap().count(), 0);
}

#[test]
fn missing_document_with_conversion_backup_is_recovered_not_empty() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let vault = folder(root, "", "崩溃恢复");
    let document = doc(root, &vault, "备份恢复");
    save(root, &document, "BACKUP_RECOVERY_PLAINTEXT", 1);
    encrypt(root, &vault, PASSWORD);
    unlock(root, &vault, PASSWORD);
    let path = root.join("documents").join(format!("{document}.md"));
    let backup = super::v2::conversion_backup_path(&path);
    std::fs::rename(&path, &backup).unwrap();
    let opened = ok(root, "markdown_get_document", json!({"id": document}));
    assert_eq!(opened["content"], "BACKUP_RECOVERY_PLAINTEXT");
    assert!(path.exists());

    std::fs::remove_file(&path).unwrap();
    let error = err(root, "markdown_get_document", json!({"id": document}));
    assert_eq!(code(&error), "markdown_conversion_pending");
    let saved = err(
        root,
        "markdown_save_document",
        json!({"id": document, "content": "", "base_version": 2}),
    );
    assert!(
        saved.starts_with("markdown_conversion_pending")
            || saved.starts_with("markdown_storage_io"),
        "{saved}"
    );
    assert!(!path.exists(), "失败保存不得创建空正文");
}

#[test]
fn legacy_v1_index_is_read_and_upgraded_to_v2_on_write() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    std::fs::create_dir_all(root).unwrap();
    std::fs::write(
        root.join("library.json"),
        serde_json::to_vec(&json!({
            "schema_version": 1,
            "revision": 7,
            "folders": [],
            "documents": []
        }))
        .unwrap(),
    )
    .unwrap();
    let tree = ok(root, "markdown_get_tree", json!({}));
    assert_eq!(tree["revision"], 7);
    ok(
        root,
        "markdown_create_folder",
        json!({"parent_id": "", "name": "迁移"}),
    );
    let index: Value =
        serde_json::from_slice(&std::fs::read(root.join("library.json")).unwrap()).unwrap();
    assert_eq!(index["schema_version"], 2);
    assert!(index["assets"].is_array());
    assert!(index["vaults"].is_array());
    assert_eq!(index["folders"][0]["vault_id"], "");
}

#[test]
fn interrupted_decrypt_survives_restart_and_can_resume() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let vault = folder(root, "", "中断恢复");
    let first = doc(root, &vault, "第一份");
    let second = doc(root, &vault, "第二份");
    save(root, &first, "FIRST_RECOVERY_SECRET", 1);
    save(root, &second, "SECOND_RECOVERY_SECRET", 1);
    let attachment = upload(root, &first, "a.bin", b"RECOVERY_ASSET").clone();
    let reference = id(&attachment, "ref");
    encrypt(root, &vault, PASSWORD);

    let second_path = root.join("documents").join(format!("{second}.md"));
    let second_cipher = std::fs::read(&second_path).unwrap();
    let mut corrupt = second_cipher.clone();
    let last = corrupt.len() - 1;
    corrupt[last] ^= 1;
    std::fs::write(&second_path, corrupt).unwrap();
    let failed = err(
        root,
        "markdown_decrypt_folder",
        json!({"id": vault, "password": PASSWORD}),
    );
    assert!(
        failed.starts_with("markdown_conversion_incomplete"),
        "{failed}"
    );
    assert_eq!(
        std::fs::read_to_string(root.join("documents").join(format!("{first}.md"))).unwrap(),
        "FIRST_RECOVERY_SECRET"
    );

    // 模拟进程重启：上传会话和 DEK 均消失，但 pending 状态保留在索引。
    super::tests::clear_store_for_test(root);
    std::fs::write(&second_path, &second_cipher).unwrap();
    let resumed = decrypt(root, &vault, PASSWORD);
    assert_eq!(resumed["decrypted"], true);
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": first}))["content"],
        "FIRST_RECOVERY_SECRET"
    );
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": second}))["content"],
        "SECOND_RECOVERY_SECRET"
    );
    assert_eq!(download(root, &first, &reference), b"RECOVERY_ASSET");
}

#[test]
fn exact_chunk_boundary_and_invalid_download_offset() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let document = doc(root, "", "整块");
    let bytes = vec![0x5au8; CHUNK];
    let reference = id(&upload(root, &document, "exact.bin", &bytes), "ref");
    assert_eq!(download(root, &document, &reference), bytes);
    let error = err(
        root,
        "markdown_download_chunk",
        json!({"document_id": document, "ref": reference, "offset": CHUNK + 1, "length": CHUNK}),
    );
    assert_eq!(code(&error), "markdown_invalid_offset");
    let error = err(
        root,
        "markdown_download_chunk",
        json!({"document_id": document, "ref": reference, "offset": 0, "length": CHUNK + 1}),
    );
    assert_eq!(code(&error), "markdown_payload_too_large");
}

#[test]
fn tamper_truncate_and_block_reorder_are_rejected() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let folder_id = folder(root, "", "加密");
    let document = doc(root, &folder_id, "篡改");
    let content = "A".repeat(40_000);
    save(root, &document, &content, 1);
    let asset = vec![7u8; 3 * CHUNK + 19];
    let reference = id(&upload(root, &document, "big.bin", &asset), "ref");
    encrypt(root, &folder_id, PASSWORD);
    unlock(root, &folder_id, PASSWORD);

    let document_path = root.join("documents").join(format!("{document}.md"));
    let original = std::fs::read(&document_path).unwrap();
    let mut tampered = original.clone();
    let last = tampered.len() - 1;
    tampered[last] ^= 1;
    std::fs::write(&document_path, &tampered).unwrap();
    assert_eq!(
        code(&err(root, "markdown_get_document", json!({"id": document}))),
        "markdown_cipher_authentication"
    );
    std::fs::write(&document_path, &original).unwrap();

    std::fs::write(&document_path, &original[..original.len() - 3]).unwrap();
    assert!(
        err(root, "markdown_get_document", json!({"id": document})).starts_with("markdown_cipher_")
    );
    std::fs::write(&document_path, &original).unwrap();

    let asset_path = root.join("assets").join(&document).join(&reference);
    let asset_original = std::fs::read(&asset_path).unwrap();
    let mut truncated = asset_original.clone();
    truncated.truncate(truncated.len() - 20);
    std::fs::write(&asset_path, truncated).unwrap();
    assert!(err(
        root,
        "markdown_download_chunk",
        json!({"document_id": document, "ref": reference, "offset": 0, "length": CHUNK}),
    )
    .starts_with("markdown_cipher_"));
    std::fs::write(&asset_path, &asset_original).unwrap();

    // 交换两个完整密文块，序号/AAD 认证必须失败。
    let frame = super::vault::file_frame_size(CHUNK);
    if asset_original.len() >= 2 * frame as usize {
        let mut reordered = asset_original.clone();
        let header = super::vault::FILE_HEADER_LEN;
        let first_start = header;
        let second_start = header + frame as usize;
        for offset in 0..frame as usize {
            reordered.swap(first_start + offset, second_start + offset);
        }
        std::fs::write(&asset_path, reordered).unwrap();
        assert!(err(
            root,
            "markdown_download_chunk",
            json!({"document_id": document, "ref": reference, "offset": 0, "length": CHUNK}),
        )
        .starts_with("markdown_cipher_"));
    }
}

#[test]
fn moves_enforce_vault_boundaries_and_plaintext_ingress() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let encrypted_folder = folder(root, "", "加密域");
    let other_vault = folder(root, "", "另一域");
    let plain_folder = folder(root, "", "明文");
    let same_child = folder(root, &encrypted_folder, "同域子目录");
    let document = doc(root, "", "待移动");
    save(root, &document, "MOVE_SECRET_88ab", 1);
    encrypt(root, &encrypted_folder, PASSWORD);
    unlock(root, &encrypted_folder, PASSWORD);

    ok(
        root,
        "markdown_move_document",
        json!({"id": document, "folder_id": encrypted_folder}),
    );
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": document}))["content"],
        "MOVE_SECRET_88ab"
    );
    let disk = std::fs::read(root.join("documents").join(format!("{document}.md"))).unwrap();
    assert!(!contains_bytes(&disk, b"MOVE_SECRET_88ab"));

    ok(
        root,
        "markdown_move_document",
        json!({"id": document, "folder_id": same_child}),
    );
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": document}))["content"],
        "MOVE_SECRET_88ab"
    );

    // 加密条目移到明文目录外仍保留原 vault，不会意外解密。
    ok(
        root,
        "markdown_move_document",
        json!({"id": document, "folder_id": plain_folder}),
    );
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": document}))["content"],
        "MOVE_SECRET_88ab"
    );

    encrypt(root, &other_vault, "other password");
    unlock(root, &other_vault, "other password");
    let second_doc = doc(root, &other_vault, "跨域");
    save(root, &second_doc, "CROSS_SECRET", 1);
    let error = err(
        root,
        "markdown_move_document",
        json!({"id": second_doc, "folder_id": encrypted_folder}),
    );
    assert_eq!(code(&error), "markdown_cross_vault_move");
    let tree = ok(root, "markdown_get_tree", json!({}));
    let metadata = tree["documents"]
        .as_array()
        .unwrap()
        .iter()
        .find(|item| item["id"] == second_doc)
        .unwrap();
    assert_eq!(metadata["folder_id"], other_vault);

    // 文件夹整体移入已解锁域时，子树正文与附件一起重加密。
    let plain_subtree = folder(root, "", "明文子树");
    let plain_doc = doc(root, &plain_subtree, "子树文档");
    save(root, &plain_doc, "SUBTREE_SECRET_33cd", 1);
    ok(
        root,
        "markdown_move_folder",
        json!({"id": plain_subtree, "parent_id": encrypted_folder}),
    );
    assert_eq!(
        ok(root, "markdown_get_document", json!({"id": plain_doc}))["content"],
        "SUBTREE_SECRET_33cd"
    );
    let disk = std::fs::read(root.join("documents").join(format!("{plain_doc}.md"))).unwrap();
    assert!(!contains_bytes(&disk, b"SUBTREE_SECRET_33cd"));
}

fn hex_hash(bytes: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    format!("{:x}", hasher.finalize())
}

fn contains_bytes(haystack: &[u8], needle: &[u8]) -> bool {
    needle
        .windows(needle.len())
        .any(|window| window == haystack)
        || haystack
            .windows(needle.len())
            .any(|window| window == needle)
}

#[allow(dead_code)]
fn write_file(path: &Path, bytes: &[u8]) {
    let mut file = std::fs::File::create(path).unwrap();
    file.write_all(bytes).unwrap();
}
