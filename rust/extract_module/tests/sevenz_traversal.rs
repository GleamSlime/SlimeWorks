use extract_module::extractor::extract_archive;
use std::fs;
use std::io::Cursor;
use std::path::{Path, PathBuf};

fn case_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("sw_7z_traversal_{name}_{}", std::process::id()));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).expect("创建用例临时目录失败");
    dir
}

fn write_7z_with_entry(path: &Path, entry_name: &str) {
    let mut writer = sevenz_rust2::ArchiveWriter::create(path).expect("创建 7z 失败");
    let entry = sevenz_rust2::ArchiveEntry::new_file(entry_name);
    writer
        .push_archive_entry(entry, Some(Cursor::new(b"escape".to_vec())))
        .expect("写入 7z 条目失败");
    writer.finish().expect("完成 7z 写入失败");
}

/// sevenz-rust2 升级后必须继续拒绝 `../`（含反斜杠等价形式）写出输出目录。
#[test]
fn sevenz_rejects_parent_dir_entry_traversal() {
    for (index, entry_name) in ["../escape.txt", "sub/../../escape.txt", "..\\escape.txt"]
        .iter()
        .enumerate()
    {
        let base = case_dir(&format!("case_{index}"));
        let src = base.join("src");
        fs::create_dir_all(&src).unwrap();
        let archive = src.join("evil.7z");
        write_7z_with_entry(&archive, entry_name);

        let out = base.join("out");
        let result = extract_archive(
            archive.to_str().unwrap(),
            out.to_str().unwrap(),
            None,
            &|_| {},
        );
        assert!(
            result.is_err(),
            "7z 条目 {entry_name:?} 含 ../ 时必须拒绝解压"
        );
        assert!(
            !base.join("escape.txt").exists(),
            "7z 条目 {entry_name:?} 不得写出输出目录之外"
        );
        assert!(!out.join("escape.txt").exists());
        assert!(!out.join("../escape.txt").exists());
        let _ = fs::remove_dir_all(&base);
    }
}
