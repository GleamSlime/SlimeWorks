//! 独立审查发现问题的回归用例，复用父测试模块的真实 Markdown fixture。

use super::{
    configure, create_doc, ok, one_document, run, save_doc, status_for_test, upload_attachment,
    RecordingSender,
};
use crate::backup::{local_date_for_test, run_for_test};
use serde_json::json;
use std::sync::Arc;
use tempfile::TempDir;

#[test]
fn two_documents_with_attachments_snapshot_without_directory_collision() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let first = one_document(root);
    let second = create_doc(root, "", "第二篇");
    save_doc(root, &second, "# 第二篇\n", 1);
    upload_attachment(root, &first, "first.bin", b"first attachment");
    upload_attachment(root, &second, "second.bin", b"second attachment");
    configure(root, "fixed");

    let sender = RecordingSender::default();
    let result = run(root, &sender, false).unwrap();
    assert_eq!(result.status, "success");
    assert_eq!(sender.sent().len(), 1);
}

#[test]
fn manual_force_does_not_consume_scheduled_date() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    one_document(root);
    configure(root, "changed_only");
    let sender = RecordingSender::default();

    let manual = run(root, &sender, true).unwrap();
    assert_eq!(manual.status, "success");
    assert_eq!(status_for_test(root).last_scheduled_date, "");

    // 随后的计划运行仍可取得当天 claim；若手动运行吞掉日期，这里会被当作重复。
    let scheduled = run_for_test(root, false, Arc::new(sender)).unwrap();
    assert_eq!(scheduled.status, "skipped_unchanged");
    assert_eq!(
        status_for_test(root).last_scheduled_date,
        local_date_for_test()
    );
}

#[test]
fn concurrent_secret_updates_do_not_lose_each_other() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    one_document(root);
    let threads: Vec<_> = (0..8)
        .map(|index| {
            let root = root.to_path_buf();
            std::thread::spawn(move || {
                let kind = if index % 2 == 0 {
                    "smtp_password"
                } else {
                    "archive_password"
                };
                let value = format!("unit-secret-{index}");
                ok(
                    &root,
                    "markdown_backup_set_secret",
                    json!({"kind": kind, "value": value}),
                );
            })
        })
        .collect();
    for thread in threads {
        thread.join().unwrap();
    }
    let config = ok(root, "markdown_backup_get_config", json!({}));
    assert_eq!(config["smtp_password_set"], true);
    assert_eq!(config["archive_password_set"], true);
}
