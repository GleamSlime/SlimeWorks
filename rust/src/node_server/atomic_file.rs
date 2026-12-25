//! 原子文件发布：先写同目录唯一临时文件并 fsync，再用 rename 替换目标。
//!
//! 节点配置、布局、搜索历史、章节缓存等关键 JSON 都经这里落盘，避免进程崩溃或
//! 断电留下半截文件；同目录临时文件保证 rename 不会跨挂载点，Unix 上顺带同步
//! 父目录使替换本身落盘。

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

static TEMP_SEQUENCE: AtomicU64 = AtomicU64::new(0);

fn temp_path_for(path: &Path, parent: &Path) -> PathBuf {
    let file_name = path
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or("data");
    let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_nanos())
        .unwrap_or(0);
    parent.join(format!(
        ".{file_name}.{}.{nanos}.{sequence}.tmp",
        std::process::id()
    ))
}

/// 原子写入完整字节内容；失败时清理临时文件并保留原目标文件不变。
pub fn write_bytes(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let parent = path
        .parent()
        .filter(|dir| !dir.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent)
        .map_err(|error| format!("创建目录 {} 失败: {error}", parent.display()))?;
    let temp_path = temp_path_for(path, parent);

    let result = (|| -> std::io::Result<()> {
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options.open(&temp_path)?;
        file.write_all(bytes)?;
        file.flush()?;
        file.sync_all()?;
        drop(file);
        fs::rename(&temp_path, path)?;
        Ok(())
    })();

    if let Err(error) = result {
        let _ = fs::remove_file(&temp_path);
        return Err(format!("原子写入 {} 失败: {error}", path.display()));
    }

    #[cfg(unix)]
    {
        // rename 已成功；父目录 fsync 失败不改变已发布结果，只影响崩溃后的持久性。
        if let Ok(dir) = fs::File::open(parent) {
            let _ = dir.sync_all();
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    fn temp_dir(tag: &str) -> PathBuf {
        let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!(
            "slime_atomic_file_{tag}_{}_{sequence}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        dir
    }

    #[test]
    fn replaces_existing_file_and_leaves_no_temp_files() {
        let dir = temp_dir("replace");
        let target = dir.join("settings.json");
        write_bytes(&target, br#"{"v":1}"#).unwrap();
        write_bytes(&target, br#"{"v":2}"#).unwrap();
        assert_eq!(fs::read_to_string(&target).unwrap(), r#"{"v":2}"#);
        let names: Vec<String> = fs::read_dir(&dir)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().to_string())
            .collect();
        assert_eq!(names, vec!["settings.json".to_string()]);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn creates_missing_parent_directories() {
        let dir = temp_dir("parent");
        let target = dir.join("nested").join("state.json");
        write_bytes(&target, b"ok").unwrap();
        assert_eq!(fs::read(&target).unwrap(), b"ok");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn failed_replace_keeps_original_file() {
        let dir = temp_dir("failed");
        fs::create_dir_all(&dir).unwrap();
        let target = dir.join("layout.json");
        write_bytes(&target, br#"{"revision":1}"#).unwrap();
        // 目标路径变成目录后 rename 必然失败，原目标文件内容在失败分支中应可恢复检查。
        let blocked = dir.join("blocked");
        fs::create_dir_all(&blocked).unwrap();
        let result = write_bytes(&blocked, br#"{"revision":2}"#);
        assert!(result.is_err());
        let value: Value = serde_json::from_str(&fs::read_to_string(&target).unwrap()).unwrap();
        assert_eq!(value, json!({"revision": 1}));
        let _ = fs::remove_dir_all(&dir);
    }
}
