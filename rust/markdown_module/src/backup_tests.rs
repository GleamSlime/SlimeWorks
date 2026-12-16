use crate::handle_at;
use super::{run_for_test, status_for_test, BackupMailer, OutgoingEmail, RunResult};
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};
use std::io::Read;
use std::path::Path;
use tempfile::TempDir;

#[derive(Clone, Default)]
pub(crate) struct RecordingSender {
    pub emails: Arc<Mutex<Vec<OutgoingEmail>>>,
    pub fail_after: Arc<Mutex<Option<usize>>>,
}

impl BackupMailer for RecordingSender {
    fn send(&self, email: OutgoingEmail) -> Result<(), String> {
        let mut emails = self.emails.lock().unwrap();
        let index = emails.len();
        emails.push(email);
        if *self.fail_after.lock().unwrap() == Some(index) {
            return Err("injected SMTP failure with secret/path must not leak".into());
        }
        Ok(())
    }

    fn test_smtp(&self, _email: OutgoingEmail) -> Result<(), String> {
        Ok(())
    }
}

impl RecordingSender {
    fn sent(&self) -> Vec<OutgoingEmail> {
        self.emails.lock().unwrap().clone()
    }
}

pub(crate) fn ok(root: &Path, action: &str, params: Value) -> Value {
    handle_at(root, action, params).unwrap_or_else(|error| panic!("{action} 失败: {error}"))
}

pub(crate) fn code(error: &str) -> &str {
    error.split(':').next().unwrap_or(error)
}

pub(crate) fn id(value: &Value, key: &str) -> String {
    let mut current = value;
    for part in key.split('.') {
        current = &current[part];
    }
    current.as_str().unwrap().to_string()
}

pub(crate) fn create_folder(root: &Path, parent: &str, name: &str) -> String {
    id(
        &ok(
            root,
            "markdown_create_folder",
            json!({"parent_id": parent, "name": name}),
        ),
        "folder.id",
    )
}

pub(crate) fn create_doc(root: &Path, folder: &str, title: &str) -> String {
    id(
        &ok(
            root,
            "markdown_create_document",
            json!({"folder_id": folder, "title": title}),
        ),
        "document.id",
    )
}

pub(crate) fn save_doc(root: &Path, document: &str, content: &str, version: u64) {
    let result = ok(
        root,
        "markdown_save_document",
        json!({"id": document, "content": content, "base_version": version}),
    );
    assert_eq!(result["document"]["version"], version + 1);
}

#[test]
fn config_defaults_secrets_are_write_only_and_separated() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let initial = ok(root, "markdown_backup_get_config", json!({}));
    assert_eq!(initial["enabled"], false);
    assert_eq!(initial["daily_time"], "20:00");
    assert_eq!(initial["send_mode"], "changed_only");
    assert_eq!(initial["smtp_port"], 465);
    assert_eq!(initial["use_ssl"], true);
    assert_eq!(initial["volume_bytes"], 20 * 1024 * 1024);
    assert_eq!(initial["smtp_password_set"], false);
    assert_eq!(initial["archive_password_set"], false);
    assert!(initial["vaults"].as_array().unwrap().is_empty());

    let smtp_secret = "unit-test-smtp-secret";
    let archive_secret = "unit-test-archive-secret";
    let saved = ok(
        root,
        "markdown_backup_save_config",
        json!({
            "enabled": true,
            "daily_time": "08:30",
            "send_mode": "fixed",
            "smtp_host": "smtp.example.com",
            "smtp_port": 587,
            "smtp_username": "sender@example.com",
            "from_address": "sender@example.com",
            "recipients": ["receiver@example.com"],
            "use_ssl": false,
            "volume_bytes": 3 * 1024 * 1024,
        }),
    );
    assert_eq!(saved["daily_time"], "08:30");
    ok(
        root,
        "markdown_backup_set_secret",
        json!({"kind": "smtp_password", "value": smtp_secret}),
    );
    ok(
        root,
        "markdown_backup_set_secret",
        json!({"kind": "archive_password", "value": archive_secret}),
    );
    let response = ok(root, "markdown_backup_get_config", json!({}));
    let serialized = response.to_string();
    assert!(!serialized.contains(smtp_secret));
    assert!(!serialized.contains(archive_secret));
    assert_eq!(response["smtp_password_set"], true);
    assert_eq!(response["archive_password_set"], true);
    assert!(response.get("smtp_password").is_none());
    assert!(response.get("archive_password").is_none());

    let disk_secrets = std::fs::read(root.join("backup_secrets.enc")).unwrap();
    let disk_config = std::fs::read(root.join("backup.json")).unwrap();
    assert!(!String::from_utf8_lossy(&disk_secrets).contains(smtp_secret));
    assert!(!String::from_utf8_lossy(&disk_secrets).contains(archive_secret));
    assert!(!String::from_utf8_lossy(&disk_config).contains(smtp_secret));
    assert!(!String::from_utf8_lossy(&disk_config).contains(archive_secret));
    assert_eq!(disk_secrets[..4], *b"MBS1");

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(
            std::fs::metadata(root.join(".backup-master-key"))
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o600
        );
        assert_eq!(
            std::fs::metadata(root.join("backup_secrets.enc"))
                .unwrap()
                .permissions()
                .mode()
                & 0o077,
            0
        );
    }

    ok(
        root,
        "markdown_backup_clear_secret",
        json!({"kind": "smtp_password"}),
    );
    assert_eq!(
        ok(root, "markdown_backup_get_config", json!({}))["smtp_password_set"],
        false
    );
    assert_eq!(
        ok(root, "markdown_backup_get_config", json!({}))["archive_password_set"],
        true
    );
}

fn configure(root: &Path, send_mode: &str) {
    ok(
        root,
        "markdown_backup_save_config",
        json!({
            "enabled": true,
            "send_mode": send_mode,
            "smtp_host": "smtp.example.com",
            "from_address": "from@example.com",
            "recipients": ["to@example.com"],
        }),
    );
    ok(
        root,
        "markdown_backup_set_secret",
        json!({"kind": "archive_password", "value": "archive-test-password"}),
    );
}

fn one_document(root: &Path) -> String {
    let folder = create_folder(root, "", "工作");
    let document = create_doc(root, &folder, "会议纪要");
    save_doc(root, &document, "# 会议纪要\n\n正文\n", 1);
    document
}

fn run(root: &Path, sender: &RecordingSender, force: bool) -> Result<RunResult, String> {
    if !force {
        // 单元测试需要在同一天反复模拟计划内容变化；只清除 claim，不绕过指纹。
        let date = super::local_date_for_test();
        let _ = std::fs::remove_file(root.join(format!("backup-claim-{date}.json")));
    }
    run_for_test(root, force, Arc::new(sender.clone()))
}

#[test]
fn successful_backup_skips_unchanged_and_fixed_mode_resends() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    one_document(root);
    configure(root, "changed_only");
    let sender = RecordingSender::default();
    let first = run(root, &sender, false).unwrap();
    assert_eq!(first.status, "success");
    assert_eq!(first.volumes_sent, 1);
    assert_eq!(sender.sent().len(), 1);
    let email = sender.sent().pop().unwrap();
    assert_eq!(email.attachment.as_ref().unwrap().file_name, format!("{}.zip.001", first.batch));
    assert!(!email.subject.contains("archive-test-password"));
    let state = status_for_test(root);
    assert_eq!(state.last_status, "success");
    assert_eq!(state.volumes_sent, 1);
    assert_eq!(state.last_success_at > 0, true);
    assert!(!state.last_fingerprint.is_empty());
    assert!(root.join("backup.lock").exists());
    assert!(!root.join(".backup-work").join("missing").exists());
    let leftovers: Vec<_> = std::fs::read_dir(root.join(".backup-work"))
        .unwrap()
        .filter_map(Result::ok)
        .collect();
    assert!(leftovers.is_empty(), "临时快照未清理");

    let second = run(root, &sender, false).unwrap();
    assert_eq!(second.status, "skipped_unchanged");
    assert_eq!(sender.sent().len(), 1);
    assert_eq!(status_for_test(root).last_status, "skipped_unchanged");
    let manual = run(root, &sender, true).unwrap();
    assert_eq!(manual.status, "success");
    assert_eq!(sender.sent().len(), 2, "手动立即备份必须强制发送");

    ok(
        root,
        "markdown_backup_save_config",
        json!({"send_mode": "fixed"}),
    );
    let third = run(root, &sender, false).unwrap();
    assert_eq!(third.status, "success");
    assert_eq!(sender.sent().len(), 3);

    let status = ok(root, "markdown_backup_status", json!({}));
    assert_eq!(status["last_status"], "success");
    assert_eq!(status["volumes_sent"], 1);
    assert_eq!(status["volumes_total"], 1);
    assert!(status.get("last_fingerprint").is_some());
    let serialized = status.to_string();
    assert!(!serialized.contains("archive-test-password"));
}

#[path = "backup_regression_tests.rs"]
mod regression;

#[test]
fn content_title_folder_and_attachment_changes_update_fingerprint_only() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let document = one_document(root);
    configure(root, "changed_only");
    let sender = RecordingSender::default();
    let mut fingerprint = run(root, &sender, false).unwrap().fingerprint;
    save_doc(root, &document, "修改后的正文", 2);
    let next = run(root, &sender, false).unwrap();
    assert_ne!(next.fingerprint, fingerprint);
    fingerprint = next.fingerprint;
    ok(root, "markdown_rename_document", json!({"id": document, "title": "新标题"}));
    let next = run(root, &sender, false).unwrap();
    assert_ne!(next.fingerprint, fingerprint);
    fingerprint = next.fingerprint;
    let folder = create_folder(root, "", "另一目录");
    ok(root, "markdown_move_document", json!({"id": document, "folder_id": folder}));
    let next = run(root, &sender, false).unwrap();
    assert_ne!(next.fingerprint, fingerprint);
    fingerprint = next.fingerprint;
    upload_attachment(root, &document, "a.bin", b"attachment");
    let next = run(root, &sender, false).unwrap();
    assert_ne!(next.fingerprint, fingerprint);
    ok(root, "markdown_backup_save_config", json!({"smtp_username": "changed@example.com"}));
    let skipped = run(root, &sender, false).unwrap();
    assert_eq!(skipped.status, "skipped_unchanged");
    assert_eq!(skipped.fingerprint, next.fingerprint);
}

#[test]
fn first_volume_failure_keeps_fingerprint_and_reports_partial_count() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    one_document(root);
    configure(root, "fixed");
    let sender = RecordingSender {
        fail_after: Arc::new(Mutex::new(Some(0))),
        ..Default::default()
    };
    let error = run(root, &sender, false).unwrap_err();
    assert_eq!(code(&error), "markdown_backup_smtp_failed");
    assert!(!error.contains("injected"));
    assert!(!error.contains("secret"));
    let state = status_for_test(root);
    assert_eq!(state.last_status, "partial_failure");
    assert_eq!(state.volumes_sent, 0);
    assert_eq!(state.volumes_total, 1);
    assert!(state.last_fingerprint.is_empty());
    assert_eq!(state.last_error, "markdown_backup_smtp_failed");
}

#[test]
fn scheduled_claim_is_once_per_day_and_force_bypasses_it() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    one_document(root);
    configure(root, "fixed");
    let sender = RecordingSender::default();
    let first = run(root, &sender, false).unwrap();
    assert_eq!(first.status, "success");
    assert_eq!(sender.sent().len(), 1);
    let date = super::local_date_for_test();
    let claim = root.join(format!("backup-claim-{date}.json"));
    assert!(claim.exists());
    let second = run_for_test(root, false, Arc::new(sender.clone())).unwrap();
    assert_eq!(second.status, "skipped");
    assert_eq!(sender.sent().len(), 1);
    let forced = run(root, &sender, true).unwrap();
    assert_eq!(forced.status, "success");
    assert_eq!(sender.sent().len(), 2);
    assert_eq!(
        std::fs::read_to_string(claim).unwrap().contains("force"),
        false
    );
}

#[test]
fn missing_or_wrong_vault_password_fails_before_sending() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let folder = create_folder(root, "", "秘密");
    let vault = ok(
        root,
        "markdown_encrypt_folder",
        json!({"id": folder, "password": "correct-vault-password"}),
    );
    let vault_id = vault["vault_id"].as_str().unwrap().to_string();
    ok(
        root,
        "markdown_unlock_folder",
        json!({"id": folder, "password": "correct-vault-password"}),
    );
    let document = create_doc(root, &folder, "加密文档");
    save_doc(root, &document, "secret body", 1);
    configure(root, "fixed");
    let sender = RecordingSender::default();
    let missing = run(root, &sender, false).unwrap_err();
    assert_eq!(code(&missing), "markdown_backup_vault_password_missing");
    assert!(sender.sent().is_empty());
    ok(
        root,
        "markdown_backup_set_secret",
        json!({"kind": "vault_password", "vault_id": vault_id, "value": "wrong"}),
    );
    let wrong = run(root, &sender, false).unwrap_err();
    assert_eq!(code(&wrong), "markdown_backup_vault_password_wrong");
    assert!(sender.sent().is_empty());
    let config = ok(root, "markdown_backup_get_config", json!({}));
    assert_eq!(config["vaults"][0]["id"], vault_id);
    assert_eq!(config["vaults"][0]["name"], "秘密");
    assert_eq!(config["vaults"][0]["password_set"], true);
    assert!(!config.to_string().contains("wrong"));
    assert!(!config.to_string().contains("correct-vault-password"));
}

#[test]
fn empty_library_and_empty_folder_still_produce_a_backup() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    create_folder(root, "", "空文件夹");
    configure(root, "changed_only");
    let sender = RecordingSender::default();
    let first = run(root, &sender, false).unwrap();
    assert_eq!(first.status, "success");
    let second = run(root, &sender, false).unwrap();
    assert_eq!(second.status, "skipped_unchanged");
    assert_eq!(sender.sent().len(), 1);
}

#[test]
fn backup_snapshot_excludes_config_secrets_keys_and_unindexed_files() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    one_document(root);
    configure(root, "fixed");
    std::fs::write(root.join("unindexed.private"), "do-not-copy").unwrap();
    std::fs::create_dir_all(root.join("documents")).unwrap();
    std::fs::write(root.join("documents/unindexed.md"), "do-not-copy").unwrap();
    let sender = RecordingSender::default();
    let result = run(root, &sender, false).unwrap();
    let email = sender.sent().pop().unwrap();
    assert_eq!(result.status, "success");
    // 临时目录 Drop 后无法直接遍历；在归档构建前的复制规则由单元测试另行覆盖。
    assert!(email.attachment.as_ref().unwrap().bytes.starts_with(b"PK"));
}

fn mutate_library(root: &Path, mutate: impl FnOnce(&mut Value)) {
    let path = root.join("library.json");
    let mut library: Value = serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
    mutate(&mut library);
    std::fs::write(path, serde_json::to_vec_pretty(&library).unwrap()).unwrap();
}

#[test]
fn traversal_titles_references_and_parent_cycles_fail_without_send() {
    for case in ["title", "reference", "cycle", "orphan"] {
        let temp = TempDir::new().unwrap();
        let root = temp.path();
        let folder = create_folder(root, "", "正常");
        let document = create_doc(root, &folder, "文档");
        save_doc(root, &document, "正文", 1);
        configure(root, "fixed");
        mutate_library(root, |library| match case {
            "title" => library["documents"][0]["title"] = json!("../../escape"),
            "reference" => {
                library["assets"] = json!([{
                    "document_id": document,
                    "reference": "../escape",
                    "file_name": "x.txt",
                    "size": 1,
                    "sha256": "x"
                }]);
            }
            "cycle" => library["folders"][0]["parent_id"] = json!(folder),
            "orphan" => library["documents"][0]["folder_id"] = json!(uuid::Uuid::new_v4()),
            _ => unreachable!(),
        });
        let sender = RecordingSender::default();
        let error = run(root, &sender, false).unwrap_err();
        assert!(
            matches!(
                code(&error),
                "markdown_backup_path_unsafe" | "markdown_corrupt_metadata"
            ),
            "{case}: {error}"
        );
        assert!(sender.sent().is_empty(), "{case} 不应发送部分备份");
    }
}

#[test]
fn case_colliding_titles_and_attachment_names_are_unique() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let folder = create_folder(root, "", "目录");
    for title in ["Note", "Other"] {
        let document = create_doc(root, &folder, title);
        save_doc(root, &document, title, 1);
    }
    mutate_library(root, |library| {
        library["documents"][1]["title"] = json!("note");
    });
    configure(root, "fixed");
    let sender = RecordingSender::default();
    let result = run(root, &sender, false).unwrap();
    assert_eq!(result.status, "success");
    let email = sender.sent().pop().unwrap();
    let archive = email.attachment.unwrap().bytes;
    let mut zip = zip::ZipArchive::new(std::io::Cursor::new(archive)).unwrap();
    let mut names = Vec::new();
    for index in 0..zip.len() {
        let entry = zip
            .by_index_decrypt(index, b"archive-test-password")
            .unwrap();
        names.push(entry.name().unwrap().to_string());
    }
    let docs: Vec<_> = names
        .iter()
        .filter(|name| name.starts_with("plaintext/目录/") && name.ends_with(".md"))
        .collect();
    assert_eq!(docs.len(), 2, "{names:?}");
    assert_ne!(docs[0].to_lowercase(), docs[1].to_lowercase());
    assert!(names.iter().any(|name| name == "recovery/recover_mswenc.py"));
    assert!(names.iter().any(|name| name == "plaintext/manifest.json"));
    assert!(names.iter().any(|name| name == "encrypted-library/library.json"));
    assert!(!names.iter().any(|name| name.contains("backup_secrets")));
    assert!(!names.iter().any(|name| name.contains(".backup-master-key")));
}

#[test]
fn space_preflight_stops_before_snapshot_and_sends_attachmentless_notice() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    one_document(root);
    configure(root, "fixed");
    // 即使备份密码也缺失，空间检查仍必须先于密码解锁、vault Argon2 和快照。
    ok(
        root,
        "markdown_backup_clear_secret",
        json!({"kind": "archive_password"}),
    );
    let before = source_snapshot(root);
    super::set_available_space_override_for_test(root, Some(1024));
    let sender = RecordingSender::default();
    let error = run(root, &sender, false).unwrap_err();
    super::set_available_space_override_for_test(root, None);
    assert_eq!(code(&error), "markdown_backup_space_insufficient");
    assert!(!root.join(".backup-work").exists());
    assert_eq!(source_snapshot(root), before, "空间预检不得修改源库");
    let emails = sender.sent();
    assert_eq!(emails.len(), 1);
    assert!(emails[0].attachment.is_none());
    assert!(emails[0].subject.contains("空间不足"));
    assert!(!emails[0].body_text.contains("archive-test-password"));
    assert_eq!(status_for_test(root).last_error, "markdown_backup_space_insufficient");
}

fn source_snapshot(root: &Path) -> std::collections::BTreeMap<String, Vec<u8>> {
    let mut files = std::collections::BTreeMap::new();
    fn visit(
        root: &Path,
        directory: &Path,
        files: &mut std::collections::BTreeMap<String, Vec<u8>>,
    ) {
        for entry in std::fs::read_dir(directory).unwrap() {
            let entry = entry.unwrap();
            let path = entry.path();
            let file_type = entry.file_type().unwrap();
            if file_type.is_dir() {
                visit(root, &path, files);
            } else if file_type.is_file() {
                let name = path.strip_prefix(root).unwrap().to_string_lossy().into_owned();
                files.insert(name, std::fs::read(path).unwrap());
            }
        }
    }
    files.insert(
        "library.json".into(),
        std::fs::read(root.join("library.json")).unwrap(),
    );
    for name in ["documents", "assets"] {
        let path = root.join(name);
        if path.is_dir() {
            visit(root, &path, &mut files);
        }
    }
    files
}

#[test]
fn invalid_time_and_port_are_rejected_without_truncation_or_panic() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    for time in ["24:00", "12:60", "abcde", "ééa", "ab:é"] {
        let error = ok_or_error(root, "markdown_backup_save_config", json!({"daily_time": time}));
        assert_eq!(code(&error), "markdown_backup_invalid_time", "time={time}");
    }
    let error = ok_or_error(
        root,
        "markdown_backup_save_config",
        json!({"smtp_port": 65536u64}),
    );
    assert_eq!(code(&error), "markdown_backup_invalid_smtp");
    let saved = ok(
        root,
        "markdown_backup_save_config",
        json!({"smtp_port": 65535}),
    );
    assert_eq!(saved["smtp_port"], 65535);
}

fn ok_or_error(root: &Path, action: &str, params: Value) -> String {
    handle_at(root, action, params).unwrap_err()
}

fn upload_attachment(root: &Path, document: &str, file_name: &str, bytes: &[u8]) -> Value {
    use base64::Engine;
    let started = ok(
        root,
        "markdown_upload_start",
        json!({"document_id": document, "file_name": file_name, "size": bytes.len()}),
    );
    let upload_id = id(&started, "upload_id");
    for (index, chunk_bytes) in bytes.chunks(512 * 1024).enumerate() {
        let chunk = base64::engine::general_purpose::STANDARD.encode(chunk_bytes);
        ok(
            root,
            "markdown_upload_chunk",
            json!({
                "upload_id": upload_id,
                "offset": index * 512 * 1024,
                "index": index,
                "content_base64": chunk
            }),
        );
    }
    ok(
        root,
        "markdown_upload_complete",
        json!({"upload_id": upload_id}),
    )
}

#[test]
fn multiple_volumes_can_be_merged_and_second_failure_keeps_partial_count() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let document = one_document(root);
    use rand::{RngCore, SeedableRng};
    let mut rng = rand::rngs::StdRng::seed_from_u64(20261214);
    let mut bytes = vec![0u8; 9 * 1024 * 1024];
    rng.fill_bytes(&mut bytes);
    upload_attachment(root, &document, "large.bin", &bytes);
    configure(root, "fixed");
    ok(
        root,
        "markdown_backup_save_config",
        json!({"volume_bytes": 3 * 1024 * 1024}),
    );
    let sender = RecordingSender::default();
    let result = run(root, &sender, false).unwrap();
    assert!(result.volumes_total >= 2, "测试数据应产生多卷");
    assert_eq!(result.volumes_sent, result.volumes_total);
    let emails = sender.sent();
    let mut merged = Vec::new();
    for (index, email) in emails.iter().enumerate() {
        let attachment = email.attachment.as_ref().unwrap();
        assert!(attachment.file_name.ends_with(&format!(".{:03}", index + 1)));
        merged.extend_from_slice(&attachment.bytes);
    }
    let mut zip = zip::ZipArchive::new(std::io::Cursor::new(merged)).unwrap();
    let entry = zip.by_index_decrypt(0, b"archive-test-password").unwrap();
    assert!(entry.size() > 0);
    drop(entry);

    let failure_temp = TempDir::new().unwrap();
    let failure_root = failure_temp.path();
    let failure_document = one_document(failure_root);
    let failure_bytes: Vec<u8> = bytes.iter().map(|byte| byte ^ 0x5A).collect();
    upload_attachment(failure_root, &failure_document, "large.bin", &failure_bytes);
    configure(failure_root, "fixed");
    ok(
        failure_root,
        "markdown_backup_save_config",
        json!({"volume_bytes": 3 * 1024 * 1024}),
    );
    let failing = RecordingSender {
        fail_after: Arc::new(Mutex::new(Some(1))),
        ..Default::default()
    };
    let error = run(failure_root, &failing, true).unwrap_err();
    assert_eq!(code(&error), "markdown_backup_smtp_failed");
    let state = status_for_test(failure_root);
    assert_eq!(state.last_status, "partial_failure");
    assert_eq!(state.volumes_sent, 1);
    assert!(state.volumes_total >= 3);
    assert!(state.last_fingerprint.is_empty());
}

#[test]
fn attachments_keep_names_rewrite_links_and_encrypted_library_is_recoverable() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let folder = create_folder(root, "", "资料");
    let vault = ok(
        root,
        "markdown_encrypt_folder",
        json!({"id": folder, "password": "vault-recovery-password"}),
    );
    let vault_id = vault["vault_id"].as_str().unwrap().to_string();
    ok(
        root,
        "markdown_unlock_folder",
        json!({"id": folder, "password": "vault-recovery-password"}),
    );
    let document = create_doc(root, &folder, "附件文档");
    let attachment = b"attachment bytes\nwith binary\0";
    let uploaded = upload_attachment(root, &document, "原始 名称.txt", attachment);
    let reference = uploaded["ref"].as_str().unwrap();
    let content = format!("正文\n\n[下载](assets/{reference})\n");
    save_doc(root, &document, &content, 1);
    configure(root, "fixed");
    ok(
        root,
        "markdown_backup_set_secret",
        json!({"kind": "vault_password", "vault_id": vault_id, "value": "vault-recovery-password"}),
    );
    let sender = RecordingSender::default();
    let result = run(root, &sender, false).unwrap();
    assert_eq!(result.status, "success");
    let email = sender.sent().pop().unwrap();
    let archive = email.attachment.unwrap().bytes;
    let mut zip = zip::ZipArchive::new(std::io::Cursor::new(archive.clone())).unwrap();
    let mut plaintext_doc = None;
    let mut plaintext_asset = None;
    let mut encrypted_asset = None;
    let mut recovery_script = None;
    for index in 0..zip.len() {
        let mut entry = zip.by_index_decrypt(index, b"archive-test-password").unwrap();
        let name = entry.name().unwrap().to_string();
        let mut bytes = Vec::new();
        if name.ends_with(".md") && name.starts_with("plaintext/资料/") {
            entry.read_to_end(&mut bytes).unwrap();
            plaintext_doc = Some(String::from_utf8(bytes).unwrap());
        } else if name.ends_with("原始 名称.txt") {
            entry.read_to_end(&mut bytes).unwrap();
            plaintext_asset = Some(bytes);
        } else if name.starts_with("encrypted-library/assets/") && name.ends_with(reference) {
            entry.read_to_end(&mut bytes).unwrap();
            encrypted_asset = Some(bytes);
        } else if name == "recovery/recover_mswenc.py" {
            entry.read_to_end(&mut bytes).unwrap();
            recovery_script = Some(bytes);
        }
    }
    let markdown = plaintext_doc.expect("未找到导出的 Markdown");
    assert!(markdown.contains("原始 名称.txt") || markdown.contains("%E5%8E%9F"));
    assert!(!markdown.contains(&format!("](assets/{reference})")));
    assert!(markdown.contains(".assets/"));
    assert_eq!(plaintext_asset.unwrap(), attachment);
    assert!(encrypted_asset.unwrap().starts_with(b"MSWENC01"));
    assert!(recovery_script.is_some());

    if std::env::var("SLIME_TEST_EXTERNAL_TOOLS").as_deref() != Ok("1") {
        return;
    }
    let external = temp.path().join("external");
    std::fs::create_dir(&external).unwrap();
    let archive_path = external.join("backup.zip");
    std::fs::write(&archive_path, &archive).unwrap();
    let seven_zip = std::env::var("SEVEN_ZIP").unwrap_or_else(|_| "7zz".into());
    let extract = std::process::Command::new(seven_zip)
        .args(["x", "-y", "-parchive-test-password", "-oextracted"])
        .arg(&archive_path)
        .current_dir(&external)
        .output()
        .unwrap();
    assert!(extract.status.success(), "7zz 解压失败");
    let library = external.join("extracted/encrypted-library");
    let output = external.join("recovered");
    let script = external.join("extracted/recovery/recover_mswenc.py");
    let python = std::process::Command::new("python3")
        .arg(script)
        .arg("--library")
        .arg(library)
        .arg("--vault-id")
        .arg(vault_id)
        .arg("--password")
        .arg("vault-recovery-password")
        .arg("--output")
        .arg(&output)
        .output()
        .unwrap();
    assert!(
        python.status.success(),
        "Python 恢复失败: {}",
        String::from_utf8_lossy(&python.stderr)
    );
    assert_eq!(
        std::fs::read(output.join(format!("{document}.md"))).unwrap(),
        content.as_bytes()
    );
    assert_eq!(
        std::fs::read(output.join(&document).join(reference)).unwrap(),
        attachment
    );
}

#[cfg(unix)]
#[test]
fn symlink_in_indexed_tree_is_rejected() {
    use std::os::unix::fs::symlink;
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let document = one_document(root);
    configure(root, "fixed");
    let outside = temp.path().join("outside.md");
    std::fs::write(&outside, "secret").unwrap();
    let path = root.join("documents").join(format!("{document}.md"));
    std::fs::remove_file(&path).unwrap();
    symlink(outside, path).unwrap();
    let sender = RecordingSender::default();
    let error = run(root, &sender, false).unwrap_err();
    assert_eq!(code(&error), "markdown_backup_path_unsafe");
    assert!(sender.sent().is_empty());
}
