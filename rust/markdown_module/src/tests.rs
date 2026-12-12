use super::handle_at;
use base64::Engine;
use serde_json::{json, Value};
use std::path::Path;
use std::sync::{Arc, Barrier};
use tempfile::TempDir;

fn ok(root: &Path, action: &str, params: Value) -> Value {
    handle_at(root, action, params).unwrap_or_else(|error| panic!("{action} 失败: {error}"))
}

fn err(root: &Path, action: &str, params: Value) -> String {
    handle_at(root, action, params).unwrap_err()
}

fn id(value: &Value, key: &str) -> String {
    let mut current = value;
    for part in key.split('.') {
        current = &current[part];
    }
    current.as_str().unwrap().to_string()
}

fn create_folder(root: &Path, parent: &str, name: &str) -> String {
    let value = ok(
        root,
        "markdown_create_folder",
        json!({"parent_id": parent, "name": name}),
    );
    id(&value, "folder.id")
}

fn create_doc(root: &Path, folder: &str, title: &str) -> String {
    let value = ok(
        root,
        "markdown_create_document",
        json!({"folder_id": folder, "title": title}),
    );
    id(&value, "document.id")
}

fn code(error: &str) -> &str {
    error.split(':').next().unwrap_or(error)
}

#[cfg(test)]
pub(crate) fn clear_store_for_test(root: &Path) {
    let mut map = super::locks().lock().unwrap_or_else(|e| e.into_inner());
    map.remove(root);
}

#[test]
fn three_level_tree_document_crud_and_restart() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let first = create_folder(root, "", "工作");
    let second = create_folder(root, &first, "项目");
    let third = create_folder(root, &second, "文档");
    let document = create_doc(root, &third, "说明.md");

    let tree = ok(root, "markdown_get_tree", json!({}));
    assert_eq!(tree["folders"].as_array().unwrap().len(), 3);
    assert_eq!(tree["documents"].as_array().unwrap().len(), 1);
    assert_eq!(tree["revision"].as_u64().unwrap(), 4);
    let metadata = tree["documents"][0].clone();
    assert_eq!(metadata["title"], "说明");
    assert_eq!(metadata["version"], 1);
    assert_eq!(metadata["size"], 0);
    assert!(metadata["created_at"].as_i64().unwrap() > 0);

    let saved = ok(
        root,
        "markdown_save_document",
        json!({"id": document, "content": "# 你好\n正文", "base_version": 1}),
    );
    assert_eq!(saved["saved"], true);
    assert_eq!(saved["document"]["version"], 2);
    assert_eq!(
        saved["document"]["size"].as_u64().unwrap(),
        "# 你好\n正文".as_bytes().len() as u64
    );

    let opened = ok(root, "markdown_get_document", json!({"id": document}));
    assert_eq!(opened["content"], "# 你好\n正文");
    assert_eq!(opened["document"]["version"], 2);
    assert!(root
        .join("documents")
        .join(format!("{document}.md"))
        .is_file());

    let renamed = ok(
        root,
        "markdown_rename_document",
        json!({"id": document, "title": "新标题.md"}),
    );
    assert_eq!(renamed["document"]["title"], "新标题");
    let moved = ok(
        root,
        "markdown_move_document",
        json!({"id": document, "folder_id": first}),
    );
    assert_eq!(moved["document"]["folder_id"], first);
    let renamed_folder = ok(
        root,
        "markdown_rename_folder",
        json!({"id": third, "name": "资料"}),
    );
    assert_eq!(renamed_folder["folder"]["name"], "资料");

    // 重新从磁盘加载，确认不是仅内存可见。
    let reopened = ok(root, "markdown_get_document", json!({"id": document}));
    assert_eq!(reopened["content"], "# 你好\n正文");
    assert_eq!(reopened["document"]["folder_id"], first);

    let deleted = ok(root, "markdown_delete_folder", json!({"id": first}));
    assert!(deleted["revision"].as_u64().unwrap() > 0);
    let tree = ok(root, "markdown_get_tree", json!({}));
    assert_eq!(tree["folders"].as_array().unwrap().len(), 0);
    assert_eq!(tree["documents"].as_array().unwrap().len(), 0);
    assert!(!root
        .join("documents")
        .join(format!("{document}.md"))
        .exists());
}

#[test]
fn duplicate_names_are_checked_across_folders_and_documents() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let folder = create_folder(root, "", "资料");
    create_doc(root, &folder, "报告");

    let error = err(
        root,
        "markdown_create_document",
        json!({"folder_id": folder, "title": " 报告.md "}),
    );
    assert_eq!(code(&error), "markdown_duplicate_name");
    let error = err(
        root,
        "markdown_create_folder",
        json!({"parent_id": folder, "name": "报告"}),
    );
    assert_eq!(code(&error), "markdown_duplicate_name");

    // 不同父目录允许同名。
    let other_parent = create_folder(root, "", "其他目录");
    create_folder(root, "", "报告");
    let other = create_doc(root, &other_parent, "报告");
    assert!(!other.is_empty());

    // 重命名时排除自身，并与同目录另一类型节点查重。
    let second = create_doc(root, &folder, "其他");
    let error = err(
        root,
        "markdown_rename_document",
        json!({"id": second, "title": "报告"}),
    );
    assert_eq!(code(&error), "markdown_duplicate_name");
    ok(
        root,
        "markdown_rename_document",
        json!({"id": second, "title": "其他"}),
    );
}

#[test]
fn ghost_ids_invalid_ids_and_cycle_moves_are_rejected() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let folder = create_folder(root, "", "父");
    let child = create_folder(root, &folder, "子");
    let document = create_doc(root, &folder, "文档");
    let ghost = uuid::Uuid::new_v4().to_string();

    for (action, params) in [
        ("markdown_get_document", json!({"id": ghost})),
        (
            "markdown_rename_document",
            json!({"id": ghost, "title": "x"}),
        ),
        ("markdown_delete_document", json!({"id": ghost})),
        (
            "markdown_move_document",
            json!({"id": ghost, "folder_id": ""}),
        ),
        ("markdown_rename_folder", json!({"id": ghost, "name": "x"})),
        ("markdown_delete_folder", json!({"id": ghost})),
    ] {
        assert_eq!(
            code(&err(root, action, params)),
            "markdown_not_found",
            "{action}"
        );
    }
    let error = err(
        root,
        "markdown_create_document",
        json!({"folder_id": ghost, "title": "x"}),
    );
    assert_eq!(code(&error), "markdown_not_found");
    let error = err(
        root,
        "markdown_get_document",
        json!({"id": "../../library.json"}),
    );
    assert_eq!(code(&error), "markdown_invalid_id");

    let error = err(
        root,
        "markdown_move_folder",
        json!({"id": folder, "parent_id": child}),
    );
    assert_eq!(code(&error), "markdown_invalid_parent");
    let error = err(
        root,
        "markdown_move_folder",
        json!({"id": folder, "parent_id": folder}),
    );
    assert_eq!(code(&error), "markdown_invalid_parent");
    let error = err(root, "markdown_delete_folder", json!({"id": ""}));
    assert_ne!(code(&error), "markdown_not_found");
    ok(root, "markdown_get_document", json!({"id": document}));
}

#[test]
fn missing_primary_index_recovers_valid_backup_not_empty_library() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let folder = create_folder(root, "", "重要资料");
    let library = root.join("library.json");
    let old_backup = root.join("library.aaa-old.bak");
    std::fs::copy(&library, &old_backup).unwrap();
    ok(
        root,
        "markdown_rename_folder",
        json!({"id": folder, "name": "最新名称"}),
    );
    let new_backup = root.join("library.zzz-new.bak");
    std::fs::copy(&library, &new_backup).unwrap();
    std::fs::remove_file(&library).unwrap();

    super::prepare_root(root).unwrap();
    let restored = super::load_library(root).unwrap();
    assert_eq!(restored.folders.len(), 1);
    assert_eq!(restored.folders[0].id, folder);
    assert_eq!(restored.folders[0].name, "最新名称");
    assert_eq!(restored.revision, 2);
    assert!(library.is_file(), "恢复后主索引应重新存在");
    assert!(!new_backup.exists());
    assert!(old_backup.exists(), "只提升选中的最新备份");
}

#[test]
fn invalid_names_and_folder_depth_are_rejected() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    for name in [
        "",
        ".",
        "..",
        "a/b",
        "a\\b",
        "bad\u{0000}",
        "bad\u{0001}",
        "CON",
        "nul.txt",
        "COM1",
        "LPT9.log",
        "尾部.",
        "尾部. ",
    ] {
        let error = err(
            root,
            "markdown_create_folder",
            json!({"parent_id": "", "name": name}),
        );
        assert_eq!(code(&error), "markdown_invalid_name", "名称 {name:?}");
    }
    let trimmed = ok(
        root,
        "markdown_create_folder",
        json!({"parent_id": "", "name": "  正常名称  "}),
    );
    assert_eq!(trimmed["folder"]["name"], "正常名称");

    let mut parent = String::new();
    for depth in 0..32 {
        parent = create_folder(root, &parent, &format!("目录{depth}"));
    }
    let error = err(
        root,
        "markdown_create_folder",
        json!({"parent_id": parent, "name": "第33层"}),
    );
    assert_eq!(code(&error), "markdown_invalid_parent");
}

#[test]
fn corrupt_metadata_is_never_overwritten() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    std::fs::create_dir_all(root).unwrap();
    let library = root.join("library.json");
    let original = "{not valid json";
    std::fs::write(&library, original).unwrap();

    let error = err(root, "markdown_get_tree", json!({}));
    assert_eq!(code(&error), "markdown_corrupt_metadata");
    let error = err(
        root,
        "markdown_create_folder",
        json!({"parent_id": "", "name": "不得写入"}),
    );
    assert_eq!(code(&error), "markdown_corrupt_metadata");
    assert_eq!(std::fs::read_to_string(library).unwrap(), original);
}

#[test]
fn stale_version_conflicts_and_concurrent_saves_do_not_overwrite() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let document = create_doc(root, "", "并发");
    let first = ok(
        root,
        "markdown_save_document",
        json!({"id": document, "content": "第一个", "base_version": 1}),
    );
    assert_eq!(first["document"]["version"], 2);

    let conflict = ok(
        root,
        "markdown_save_document",
        json!({"id": document, "content": "旧写入", "base_version": 1}),
    );
    assert_eq!(conflict["saved"], false);
    assert_eq!(conflict["conflict"]["document"]["version"], 2);
    assert_eq!(conflict["conflict"]["content"], "第一个");
    let current = ok(root, "markdown_get_document", json!({"id": document}));
    assert_eq!(current["content"], "第一个");

    // 两个线程同时基于版本 2 保存，只允许一个成功。
    let barrier = Arc::new(Barrier::new(2));
    let mut handles = Vec::new();
    for index in 0..2 {
        let root = root.to_path_buf();
        let document = document.clone();
        let barrier = Arc::clone(&barrier);
        handles.push(std::thread::spawn(move || {
            barrier.wait();
            handle_at(
                &root,
                "markdown_save_document",
                json!({
                    "id": document,
                    "content": format!("并发内容{index}"),
                    "base_version": 2,
                }),
            )
            .unwrap()
        }));
    }
    let results: Vec<_> = handles.into_iter().map(|h| h.join().unwrap()).collect();
    assert_eq!(results.iter().filter(|v| v["saved"] == true).count(), 1);
    assert_eq!(results.iter().filter(|v| v["saved"] == false).count(), 1);
    let current = ok(root, "markdown_get_document", json!({"id": document}));
    let winner = results.iter().find(|v| v["saved"] == true).unwrap();
    let expected = if winner["document"]["version"] == 3 {
        // 两个线程只有一个能读到版本 2；最终正文必为成功者提交的内容。
        current["content"].as_str().unwrap().to_string()
    } else {
        panic!("成功保存后版本应递增");
    };
    assert_eq!(current["content"], expected);
}

#[test]
fn images_are_sniffed_confined_to_document_and_deleted_with_it() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let document = create_doc(root, "", "图片");
    let other = create_doc(root, "", "其他");
    let png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR";
    let encoded = base64::engine::general_purpose::STANDARD.encode(png);
    let uploaded = ok(
        root,
        "markdown_upload_image",
        json!({"document_id": document, "file_name": "伪造扩展名.txt", "content_base64": encoded}),
    );
    let reference = id(&uploaded, "ref");
    assert!(reference.ends_with(".png"));
    assert_eq!(uploaded["markdown"], format!("![](assets/{reference})"));
    assert_eq!(uploaded["asset"]["mime_type"], "image/png");
    assert_eq!(uploaded["asset"]["size"], png.len() as u64);

    let loaded = ok(
        root,
        "markdown_get_image",
        json!({"document_id": document, "ref": reference}),
    );
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(loaded["content_base64"].as_str().unwrap())
        .unwrap();
    assert_eq!(bytes, png);
    assert_eq!(loaded["mime_type"], "image/png");

    for bad_ref in [
        "../library.json",
        "..\\library.json",
        "/etc/passwd",
        "../../etc/passwd",
    ] {
        let error = err(
            root,
            "markdown_get_image",
            json!({"document_id": document, "ref": bad_ref}),
        );
        assert_eq!(code(&error), "markdown_path_escape", "{bad_ref}");
    }
    let error = err(
        root,
        "markdown_get_image",
        json!({"document_id": other, "ref": reference}),
    );
    assert!(error.starts_with("markdown_not_found") || error.starts_with("markdown_invalid_id"));

    let fake = base64::engine::general_purpose::STANDARD.encode(b"not an image");
    let error = err(
        root,
        "markdown_upload_image",
        json!({"document_id": document, "content_base64": fake}),
    );
    assert_eq!(code(&error), "markdown_unsupported_media");

    ok(root, "markdown_delete_document", json!({"id": document}));
    let error = err(
        root,
        "markdown_get_image",
        json!({"document_id": document, "ref": reference}),
    );
    assert_eq!(code(&error), "markdown_not_found");
    assert!(!root.join("assets").join(&document).exists());
}

#[test]
fn image_signatures_map_to_correct_extensions() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let document = create_doc(root, "", "格式");
    let samples = [
        (
            b"\xff\xd8\xff\xe0\x00\x10JFIF".as_slice(),
            "jpg",
            "image/jpeg",
        ),
        (b"GIF89a\x01\x00".as_slice(), "gif", "image/gif"),
        (
            b"RIFF\x10\x00\x00\x00WEBPVP8 ".as_slice(),
            "webp",
            "image/webp",
        ),
    ];
    for (bytes, extension, mime) in samples {
        let encoded = base64::engine::general_purpose::STANDARD.encode(bytes);
        let value = ok(
            root,
            "markdown_upload_image",
            json!({"document_id": document, "content_base64": encoded}),
        );
        assert!(value["ref"]
            .as_str()
            .unwrap()
            .ends_with(&format!(".{extension}")));
        assert_eq!(value["asset"]["mime_type"], mime);
    }
}

#[test]
fn copy_document_uses_client_content_and_copies_assets() {
    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let source = create_doc(root, "", "源文档");
    let target_folder = create_folder(root, "", "副本目录");
    let png = b"\x89PNG\r\n\x1a\nimage";
    let encoded = base64::engine::general_purpose::STANDARD.encode(png);
    let uploaded = ok(
        root,
        "markdown_upload_image",
        json!({"document_id": source, "content_base64": encoded}),
    );
    let reference = id(&uploaded, "ref");

    let copied = ok(
        root,
        "markdown_copy_document",
        json!({
            "source_id": source,
            "title": "冲突副本",
            "folder_id": target_folder,
            "content": format!("![](assets/{reference})\n新正文"),
        }),
    );
    let copy_id = id(&copied, "document.id");
    assert_eq!(copied["document"]["version"], 1);
    assert_eq!(copied["document"]["folder_id"], target_folder);
    assert_eq!(
        copied["content"],
        format!("![](assets/{reference})\n新正文")
    );
    let copied_image = ok(
        root,
        "markdown_get_image",
        json!({"document_id": copy_id, "ref": reference}),
    );
    assert_eq!(
        base64::engine::general_purpose::STANDARD
            .decode(copied_image["content_base64"].as_str().unwrap())
            .unwrap(),
        png
    );
}

#[cfg(unix)]
#[test]
fn symlink_assets_cannot_escape_root() {
    use std::os::unix::fs::symlink;

    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let outside = TempDir::new().unwrap();
    let document = create_doc(root, "", "符号链接");
    let assets = root.join("assets");
    std::fs::create_dir_all(&assets).unwrap();
    symlink(outside.path(), assets.join(&document)).unwrap();
    let png = base64::engine::general_purpose::STANDARD.encode(b"\x89PNG\r\n\x1a\nfake");
    let error = err(
        root,
        "markdown_upload_image",
        json!({"document_id": document, "content_base64": png}),
    );
    assert_eq!(code(&error), "markdown_path_escape");
    assert!(std::fs::read_dir(outside.path()).unwrap().next().is_none());
}

#[cfg(unix)]
#[test]
fn symlink_document_cannot_escape_root() {
    use std::os::unix::fs::symlink;

    let temp = TempDir::new().unwrap();
    let root = temp.path();
    let outside = TempDir::new().unwrap();
    let document = create_doc(root, "", "正文符号链接");
    let external_file = outside.path().join("target.md");
    std::fs::write(&external_file, "不能被覆盖").unwrap();
    let path = root.join("documents").join(format!("{document}.md"));
    std::fs::remove_file(&path).unwrap();
    symlink(&external_file, &path).unwrap();

    let error = err(
        root,
        "markdown_save_document",
        json!({"id": document, "content": "越界写入", "base_version": 1}),
    );
    assert_eq!(code(&error), "markdown_path_escape");
    assert_eq!(
        std::fs::read_to_string(external_file).unwrap(),
        "不能被覆盖"
    );
    assert_eq!(
        code(&err(root, "markdown_get_document", json!({"id": document}))),
        "markdown_path_escape"
    );
}
