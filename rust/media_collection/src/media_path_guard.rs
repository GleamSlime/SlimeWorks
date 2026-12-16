//! 媒体库路径安全校验（从 api.rs 拆出）：危险目录拒绝与删除前复核。

use std::path::Path;

/// 导入/扫描入口的安全目录校验：拒绝根目录、家目录和系统目录，
/// 并要求路径存在且是目录；返回 canonical 路径统一使用。
pub(crate) fn validate_media_folder_input(folder_path: &str, what: &str) -> Result<std::path::PathBuf, String> {
    db_module::path_safety::validate_safe_directory(folder_path)
        .map_err(|error| format!("{}: {}", what, error))
}

/// 删除/清理前对已有目录做非侵入式安全校验（目录不存在时交由后续流程报错）。
pub(crate) fn reject_forbidden_existing_folder(path: &Path, what: &str) -> Result<(), String> {
    if let Ok(real) = path.canonicalize() {
        if db_module::path_safety::is_forbidden_root(&real) {
            return Err(format!(
                "{}: 拒绝操作根目录、家目录或系统目录 {}",
                what,
                real.display()
            ));
        }
    }
    Ok(())
}

/// 删除前的目标复核：拒绝符号链接本身，canonicalize 后必须仍位于集合根目录内。
pub(crate) fn validate_delete_target(collection_root: &str, target: &Path) -> Result<std::path::PathBuf, String> {
    let root = Path::new(collection_root)
        .canonicalize()
        .map_err(|error| format!("集合根目录不可访问: {}", error))?;
    let meta = std::fs::symlink_metadata(target)
        .map_err(|error| format!("删除目标不可访问 {}: {}", target.display(), error))?;
    if meta.file_type().is_symlink() {
        return Err(format!("拒绝删除符号链接: {}", target.display()));
    }
    if !meta.is_file() {
        return Err(format!("删除目标不是普通文件: {}", target.display()));
    }
    let real = target
        .canonicalize()
        .map_err(|error| format!("解析删除目标失败 {}: {}", target.display(), error))?;
    if real.strip_prefix(&root).is_err() {
        return Err(format!(
            "拒绝删除集合目录之外的文件: {}",
            real.display()
        ));
    }
    Ok(real)
}

#[cfg(test)]
mod path_safety_tests {
    use super::*;
    use std::path::PathBuf;

    fn fresh_temp(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "sw_media_safety_{}_{}_{}",
            tag,
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).expect("创建测试目录");
        dir
    }

    #[test]
    fn import_rejects_filesystem_root_home_and_system_dirs() {
        #[cfg(unix)]
        {
            assert!(validate_media_folder_input("/", "导入失败").is_err());
            assert!(validate_media_folder_input("/etc", "导入失败").is_err());
        }
        for key in ["HOME", "USERPROFILE"] {
            if let Some(home) = std::env::var_os(key) {
                let home = home.to_string_lossy().to_string();
                if !home.trim().is_empty() {
                    assert!(
                        validate_media_folder_input(&home, "导入失败").is_err(),
                        "家目录必须拒绝: {home}"
                    );
                }
            }
        }
        let ok = fresh_temp("valid");
        assert!(validate_media_folder_input(&ok.to_string_lossy(), "导入失败").is_ok());
        let _ = std::fs::remove_dir_all(&ok);
    }

    #[test]
    fn delete_target_rejects_symlink_and_dotdot_escape() {
        let root = fresh_temp("delete_root");
        let outside = fresh_temp("delete_outside");
        let secret = outside.join("secret.jpg");
        std::fs::write(&secret, b"secret").unwrap();
        let root_str = root.to_string_lossy().to_string();

        // 正常集合内文件可通过
        let inside = root.join("a.jpg");
        std::fs::write(&inside, b"a").unwrap();
        assert!(validate_delete_target(&root_str, &inside).is_ok());

        // `../` 指向集合外必须拒绝
        let escape_dotdot = root.join("..").join(outside.file_name().unwrap()).join("secret.jpg");
        assert!(validate_delete_target(&root_str, &escape_dotdot).is_err());

        // 符号链接（即使指向界内）一律拒绝
        let link = root.join("link.jpg");
        #[cfg(unix)]
        std::os::unix::fs::symlink(&secret, &link).expect("建符号链接");
        #[cfg(windows)]
        std::os::windows::fs::symlink_file(&secret, &link).expect("建符号链接");
        assert!(validate_delete_target(&root_str, &link).is_err());

        let _ = std::fs::remove_dir_all(&root);
        let _ = std::fs::remove_dir_all(&outside);
    }
}
