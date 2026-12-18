//! 跨平台回收站：macOS 废纸篓、Windows 回收站、Linux FreeDesktop Trash 规范。
//!
//! 失败时必须原样报错，**绝不降级为永久删除**（PRD §3.2 / §4.7）。

use std::path::{Path, PathBuf};
#[cfg(not(windows))]
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone)]
pub struct TrashSupport {
    pub supported: bool,
    pub reason: String,
}

/// 当前平台是否支持把文件移入回收站。
pub fn support() -> TrashSupport {
    #[cfg(target_os = "macos")]
    {
        TrashSupport {
            supported: true,
            reason: String::new(),
        }
    }
    #[cfg(windows)]
    {
        TrashSupport {
            supported: true,
            reason: String::new(),
        }
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        if home_dir().is_some() {
            TrashSupport {
                supported: true,
                reason: String::new(),
            }
        } else {
            TrashSupport {
                supported: false,
                reason: "无法确定 HOME 目录".to_string(),
            }
        }
    }
    #[cfg(not(any(unix, windows)))]
    {
        TrashSupport {
            supported: false,
            reason: "当前平台没有回收站实现".to_string(),
        }
    }
}

/// 把源文件移入回收站；成功返回可展示的描述。
pub fn move_to_trash(path: &Path) -> Result<String, String> {
    if crate::fault::error_requested(crate::fault::FaultPoint::TrashFail) {
        return Err("测试注入：回收站不可用".to_string());
    }
    if !path.exists() {
        return Err(format!("源文件不存在: {}", path.display()));
    }
    #[cfg(target_os = "macos")]
    {
        return macos::move_to_trash(path);
    }
    #[cfg(windows)]
    {
        return windows_impl::move_to_trash(path);
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        return freedesktop::move_to_trash(path);
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = path;
        Err("当前平台不支持回收站".to_string())
    }
}

// Windows 回收站由 SHFileOperationW 处理同名冲突，不使用本地唯一化。
#[cfg(not(windows))]
fn unique_name(name: &str, taken: impl Fn(&str) -> bool) -> String {
    if !taken(name) {
        return name.to_string();
    }
    let (stem, ext) = match name.rsplit_once('.') {
        Some((stem, ext)) if !stem.is_empty() => (stem.to_string(), format!(".{ext}")),
        _ => (name.to_string(), String::new()),
    };
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    for index in 0..1000 {
        let candidate = if index == 0 {
            format!("{stem}.{stamp}{ext}")
        } else {
            format!("{stem}.{stamp}-{index}{ext}")
        };
        if !taken(&candidate) {
            return candidate;
        }
    }
    format!("{stem}.{stamp}-fallback{ext}")
}

pub fn home_dir() -> Option<PathBuf> {
    std::env::var("HOME")
        .ok()
        .filter(|value| !value.trim().is_empty())
        .map(PathBuf::from)
        .or_else(|| {
            std::env::var("USERPROFILE")
                .ok()
                .filter(|value| !value.trim().is_empty())
                .map(PathBuf::from)
        })
}

#[cfg(target_os = "macos")]
mod macos {
    use super::*;

    /// macOS 没有跨平台 trash crate 时，按 Finder 的落点实现：
    /// 同一卷进 `~/.Trash`，外置卷进 `/<卷>/.Trashes/<uid>`。
    pub fn move_to_trash(path: &Path) -> Result<String, String> {
        use std::os::unix::fs::MetadataExt;
        let meta = std::fs::metadata(path)
            .map_err(|e| format!("读取源文件信息失败 {}: {}", path.display(), e))?;
        let device = meta.dev();
        let home = home_dir().ok_or_else(|| "无法确定 HOME 目录".to_string())?;
        let home_device = std::fs::metadata(&home).map(|m| m.dev()).unwrap_or(device);
        let trash_dir = if device == home_device {
            home.join(".Trash")
        } else {
            // /Volumes/<卷名>/...
            let mut components = path.components();
            let _ = components.next();
            let volume = components
                .next()
                .map(|component| PathBuf::from("/").join(component.as_os_str()))
                .ok_or_else(|| "无法确定外置卷挂载点".to_string())?;
            let uid = unsafe { libc::getuid() };
            let dir = volume.join(".Trashes").join(uid.to_string());
            std::fs::create_dir_all(&dir)
                .map_err(|e| format!("创建卷回收站目录失败 {}: {}", dir.display(), e))?;
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                let _ = std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700));
            }
            dir
        };
        std::fs::create_dir_all(&trash_dir)
            .map_err(|e| format!("创建废纸篓目录失败 {}: {}", trash_dir.display(), e))?;
        let name = path
            .file_name()
            .and_then(|name| name.to_str())
            .unwrap_or("file")
            .to_string();
        let target_name = unique_name(&name, |candidate| trash_dir.join(candidate).exists());
        let target = trash_dir.join(&target_name);
        std::fs::rename(path, &target).map_err(|e| {
            format!(
                "移入废纸篓失败 {} -> {}: {}",
                path.display(),
                target.display(),
                e
            )
        })?;
        Ok(format!("已移入废纸篓: {}", target.display()))
    }
}

#[cfg(windows)]
mod windows_impl {
    use super::*;
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use winapi::um::shellapi::{
        SHFileOperationW, SHFILEOPSTRUCTW, FO_DELETE, FOF_ALLOWUNDO, FOF_NOCONFIRMATION,
        FOF_NOERRORUI, FOF_SILENT,
    };

    pub fn move_to_trash(path: &Path) -> Result<String, String> {
        // SHFileOperationW 要求双 NUL 结尾
        let mut wide: Vec<u16> = OsStr::new(path).encode_wide().collect();
        wide.extend([0u16, 0u16]);
        let mut operation = SHFILEOPSTRUCTW {
            hwnd: std::ptr::null_mut(),
            wFunc: FO_DELETE as u32,
            pFrom: wide.as_ptr(),
            pTo: std::ptr::null(),
            fFlags: (FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI) as u16,
            fAnyOperationsAborted: 0,
            hNameMappings: std::ptr::null_mut(),
            lpszProgressTitle: std::ptr::null(),
        };
        let code = unsafe { SHFileOperationW(&mut operation) };
        if code != 0 {
            return Err(format!("回收站操作失败（错误码 {}）", code));
        }
        if operation.fAnyOperationsAborted != 0 {
            return Err("回收站操作被系统取消".to_string());
        }
        Ok("已移入回收站".to_string())
    }
}

#[cfg(all(unix, not(target_os = "macos")))]
mod freedesktop {
    use super::*;
    use std::os::unix::fs::MetadataExt;

    pub fn move_to_trash(path: &Path) -> Result<String, String> {
        let meta = std::fs::metadata(path)
            .map_err(|e| format!("读取源文件信息失败 {}: {}", path.display(), e))?;
        let device = meta.dev();
        let data_home = std::env::var("XDG_DATA_HOME")
            .ok()
            .filter(|value| !value.trim().is_empty())
            .map(PathBuf::from)
            .or_else(|| home_dir().map(|home| home.join(".local/share")))
            .ok_or_else(|| "无法确定 XDG_DATA_HOME".to_string())?;
        let data_device = std::fs::metadata(&data_home)
            .map(|m| m.dev())
            .unwrap_or(device);
        let trash_root = if device == data_device {
            data_home.join("Trash")
        } else {
            // 外置卷：优先 .Trash/<uid>（需 sticky 位），否则 .Trash-<uid>
            let raw = path.to_string_lossy().to_string();
            let trimmed = raw.trim_start_matches('/');
            let mount = {
                let mut parts = trimmed.split('/');
                let first = parts.next().unwrap_or("");
                PathBuf::from("/").join(first)
            };
            let uid = unsafe { libc::getuid() };
            let shared = mount.join(".Trash").join(uid.to_string());
            if mount.join(".Trash").exists() {
                shared
            } else {
                mount.join(format!(".Trash-{uid}"))
            }
        };
        let files_dir = trash_root.join("files");
        let info_dir = trash_root.join("info");
        std::fs::create_dir_all(&files_dir)
            .map_err(|e| format!("创建回收站目录失败 {}: {}", files_dir.display(), e))?;
        std::fs::create_dir_all(&info_dir)
            .map_err(|e| format!("创建回收站信息目录失败 {}: {}", info_dir.display(), e))?;
        let name = path
            .file_name()
            .and_then(|name| name.to_str())
            .unwrap_or("file")
            .to_string();
        let target_name = unique_name(&name, |candidate| {
            files_dir.join(candidate).exists() || info_dir.join(format!("{candidate}.trashinfo")).exists()
        });
        let info_path = info_dir.join(format!("{target_name}.trashinfo"));
        let absolute = std::fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
        let deleted_at = chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string();
        let info = format!(
            "[Trash Info]\nPath={}\nDeletionDate={}\n",
            percent_encode(&absolute.to_string_lossy()),
            deleted_at
        );
        std::fs::write(&info_path, info)
            .map_err(|e| format!("写入回收站信息失败 {}: {}", info_path.display(), e))?;
        let target = files_dir.join(&target_name);
        if let Err(err) = std::fs::rename(path, &target) {
            let _ = std::fs::remove_file(&info_path);
            return Err(format!(
                "移入回收站失败 {} -> {}: {}",
                path.display(),
                target.display(),
                err
            ));
        }
        Ok(format!("已移入回收站: {}", target.display()))
    }

    /// 按 FreeDesktop 规范对路径做百分号编码（保留 `/` 以外的非保留字符）。
    fn percent_encode(path: &str) -> String {
        let mut out = String::with_capacity(path.len());
        for byte in path.bytes() {
            let keep = matches!(byte,
                b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' | b'/');
            if keep {
                out.push(byte as char);
            } else {
                out.push_str(&format!("%{:02X}", byte));
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn support_is_consistent_with_platform() {
        let support = support();
        #[cfg(target_os = "macos")]
        assert!(support.supported);
        #[cfg(all(unix, not(target_os = "macos")))]
        assert_eq!(support.supported, home_dir().is_some());
    }

    #[test]
    fn unique_name_appends_suffix_on_conflict() {
        let name = unique_name("a.mp4", |candidate| candidate == "a.mp4");
        assert_ne!(name, "a.mp4");
        assert!(name.starts_with("a."));
        assert!(name.ends_with(".mp4"));
        assert_eq!(unique_name("b.mp4", |_| false), "b.mp4");
    }

    #[test]
    fn moving_missing_file_is_an_error_not_silent_success() {
        assert!(move_to_trash(Path::new("/definitely/not/here.mp4")).is_err());
    }
}
