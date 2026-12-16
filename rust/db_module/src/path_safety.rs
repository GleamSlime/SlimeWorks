//! 跨业务模块共用的目录安全判定。
//!
//! 节点白名单、媒体导入与压缩目录都必须拒绝同一批高危位置（文件系统根、
//! 家目录及其祖先、系统关键目录），集中在这里避免各模块各写一份并逐渐漂移。

use std::path::{Component, Path, PathBuf};

/// 路径比较用的规范化字符串：Windows 大小写不敏感。
pub fn path_key(path: &Path) -> String {
    let text = path.to_string_lossy().replace('\\', "/");
    #[cfg(windows)]
    {
        text.to_ascii_lowercase()
    }
    #[cfg(not(windows))]
    {
        text
    }
}

/// `child` 是否位于 `parent` 之内（含相等），按路径分隔符边界比较。
pub fn is_within_key(parent: &str, child: &str) -> bool {
    if parent == child {
        return true;
    }
    let mut prefix = parent.to_string();
    if !prefix.ends_with('/') {
        prefix.push('/');
    }
    child.starts_with(&prefix)
}

/// 是否是文件系统根（`/`、`C:\`）。
pub fn is_filesystem_root(path: &Path) -> bool {
    let mut components = path.components();
    match components.next() {
        Some(Component::RootDir) => components.next().is_none(),
        Some(Component::Prefix(_)) => components.next().is_none(),
        _ => false,
    }
}

fn system_roots() -> Vec<PathBuf> {
    #[allow(unused_mut)]
    let mut roots: Vec<PathBuf> = [
        "/etc",
        "/usr",
        "/bin",
        "/sbin",
        "/boot",
        "/dev",
        "/proc",
        "/sys",
        "/run",
        "/var/db",
        "/var/lib",
        "/var/log",
        "/System",
        "/Library",
        "/Applications",
        "/private/etc",
        "/private/var/db",
        "/private/var/lib",
        "/private/var/log",
    ]
    .iter()
    .map(PathBuf::from)
    .collect();
    #[cfg(windows)]
    {
        roots.extend(
            [
                r"C:\Windows",
                r"C:\Program Files",
                r"C:\Program Files (x86)",
                r"C:\ProgramData",
            ]
            .iter()
            .map(PathBuf::from),
        );
    }
    roots
}

/// 仅拒绝目录本身、不放宽为整棵子树的“用户容器”目录。
/// 用户家目录下的合法媒体库（如 ~/Pictures）必须允许，只有 /home、/Users、
/// /root 这类容器本身不能整棵导入。
fn user_container_roots() -> Vec<PathBuf> {
    #[allow(unused_mut)]
    let mut roots: Vec<PathBuf> = [ "/home", "/Users", "/root" ]
        .iter()
        .map(PathBuf::from)
        .collect();
    #[cfg(windows)]
    {
        roots.push(PathBuf::from(r"C:\Users"));
    }
    roots
}

/// 禁止作为媒体库根/压缩根/导入目录的位置：文件系统根、家目录及其祖先、
/// 系统关键目录（含其子目录）。`real` 应为 canonical 路径。
pub fn is_forbidden_root(real: &Path) -> bool {
    if real.parent().is_none() || is_filesystem_root(real) {
        return true;
    }
    if let Some(home) = std::env::var_os("HOME").or_else(|| std::env::var_os("USERPROFILE")) {
        let home = PathBuf::from(home);
        let home = home.canonicalize().unwrap_or(home);
        // 只拒绝家目录本身；家目录上层的 /home、/Users 等容器已由
        // user_container_roots 精确列出，不能泛化拒绝任意祖先——无头节点会把
        // HOME 指向 data-dir，此时 data-dir 的上层媒体目录仍应允许配置。
        if home == real || path_key(&home) == path_key(real) {
            return true;
        }
    }
    let key = path_key(real);
    for forbidden in user_container_roots() {
        let canonical = forbidden.canonicalize().unwrap_or(forbidden);
        if key == path_key(&canonical) {
            return true;
        }
    }
    for forbidden in system_roots() {
        let canonical = forbidden.canonicalize().unwrap_or(forbidden);
        let forbidden_key = path_key(&canonical);
        if key == forbidden_key || is_within_key(&forbidden_key, &key) {
            return true;
        }
    }
    false
}

/// 校验用户指定的目录路径（已存在且为目录、非高危位置），返回 canonical 路径。
pub fn validate_safe_directory(raw: &str) -> Result<PathBuf, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("目录路径不能为空".to_string());
    }
    if trimmed.contains('\0') {
        return Err("目录路径包含非法 NUL 字符".to_string());
    }
    let path = Path::new(trimmed);
    if !path.is_absolute() {
        return Err(format!("目录路径必须是绝对路径: {}", raw));
    }
    let real = path
        .canonicalize()
        .map_err(|_| format!("目录不存在或不可访问: {}", raw))?;
    if !real.is_dir() {
        return Err(format!("不是目录: {}", raw));
    }
    if is_forbidden_root(&real) {
        return Err(format!(
            "拒绝使用根目录、家目录或系统目录: {}",
            real.display()
        ));
    }
    Ok(real)
}
