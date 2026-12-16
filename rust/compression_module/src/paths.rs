//! 路径与文件命名规则：根目录校验、重叠检测、`.compressed` 命名、临时文件、磁盘余量。
//!
//! 所有产物都写在源文件同目录（保证与源文件同卷，`rename` 才能原子生效），
//! 临时文件用 `.slime-part-` 标记，扫描时与已有 `.compressed` 输出都能被识别出来。

use std::collections::HashSet;
use std::io;
use std::path::{Component, Path, PathBuf};

/// 视频候选扩展名：只用于减少 ffprobe 调用，最终以流信息为准。
pub const VIDEO_EXTENSIONS: &[&str] = &[
    "mp4", "m4v", "mkv", "mov", "avi", "ts", "m2ts", "mts", "webm", "flv", "wmv", "mpg", "mpeg",
    "3gp", "ogv",
];

/// 音频候选扩展名。
pub const AUDIO_EXTENSIONS: &[&str] = &[
    "mp3", "m4a", "flac", "wav", "aac", "ogg", "oga", "opus", "wma", "mka", "aif", "aiff", "ape",
    "alac",
];

/// 临时文件名标记：扫描时排除。
pub const PART_MARKER: &str = ".slime-part-";
/// 成品文件名标记。
pub const COMPRESSED_MARKER: &str = ".compressed";

/// 系统关键目录：既不能做压缩根，也不能作为输出落点。
const FORBIDDEN_ROOTS: &[&str] = &[
    "/etc",
    "/usr",
    "/bin",
    "/sbin",
    "/boot",
    "/dev",
    "/proc",
    "/sys",
    "/run",
    "/var/lib",
    "/System",
    "/Library",
    "/private/etc",
];

#[cfg(windows)]
const FORBIDDEN_ROOTS_WINDOWS: &[&str] = &[
    r"C:\Windows",
    r"C:\Program Files",
    r"C:\Program Files (x86)",
    r"C:\ProgramData",
];

/// 小写扩展名（不带点）。
pub fn extension_lower(path: &Path) -> String {
    path.extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| ext.to_ascii_lowercase())
        .unwrap_or_default()
}

pub fn is_video_extension(ext: &str) -> bool {
    VIDEO_EXTENSIONS.contains(&ext)
}

pub fn is_audio_extension(ext: &str) -> bool {
    AUDIO_EXTENSIONS.contains(&ext)
}

pub fn is_media_extension(ext: &str) -> bool {
    is_video_extension(ext) || is_audio_extension(ext)
}

/// 是否为本模块写出的临时文件。
pub fn is_part_file(path: &Path) -> bool {
    path.file_name()
        .and_then(|name| name.to_str())
        .map(|name| name.contains(PART_MARKER))
        .unwrap_or(false)
}

/// 是否为 `.compressed` 成品（不区分大小写）。
pub fn is_compressed_name(path: &Path) -> bool {
    path.file_name()
        .and_then(|name| name.to_str())
        .map(|name| name.to_ascii_lowercase().contains(COMPRESSED_MARKER))
        .unwrap_or(false)
}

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

/// 是否是文件系统根（`/`、`C:\`）。
pub fn is_filesystem_root(path: &Path) -> bool {
    let mut components = path.components();
    match components.next() {
        Some(Component::RootDir) => components.next().is_none(),
        Some(Component::Prefix(_)) => components.next().is_none(),
        _ => false,
    }
}

/// 展开用户目录并做纯文本清理（不做 canonicalize，用于「目录可能暂时离线」的场景）。
pub fn normalize_input(raw: &str) -> Option<PathBuf> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let expanded = if trimmed == "~" || trimmed.starts_with("~/") || trimmed.starts_with("~\\") {
        let home = std::env::var("HOME")
            .or_else(|_| std::env::var("USERPROFILE"))
            .unwrap_or_default();
        if home.is_empty() {
            return None;
        }
        PathBuf::from(home).join(
            trimmed
                .trim_start_matches('~')
                .trim_start_matches(|c| c == '/' || c == '\\'),
        )
    } else {
        PathBuf::from(trimmed)
    };
    Some(expand_relative(expanded))
}

fn expand_relative(path: PathBuf) -> PathBuf {
    if path.is_absolute() {
        path
    } else {
        std::env::current_dir()
            .unwrap_or_else(|_| PathBuf::from("."))
            .join(path)
    }
}

/// 只在目录存在时 canonicalize，否则返回字面量路径（恢复期目录离线要能保留记录）。
pub fn canonical_or_literal(raw: &str) -> Option<PathBuf> {
    let path = normalize_input(raw)?;
    Some(std::fs::canonicalize(&path).unwrap_or(path))
}

/// 校验压缩根目录：必须存在、是目录、不是系统关键目录/应用数据目录/临时目录。
pub fn validate_root(raw: &str, protected: &[PathBuf]) -> Result<PathBuf, String> {
    let path = normalize_input(raw).ok_or_else(|| "目录路径为空".to_string())?;
    if !path.exists() {
        return Err(format!("目录不存在: {}", path.display()));
    }
    let canonical = std::fs::canonicalize(&path)
        .map_err(|e| format!("目录不可访问 {}: {}", path.display(), e))?;
    if !canonical.is_dir() {
        return Err(format!("不是目录: {}", canonical.display()));
    }
    if is_filesystem_root(&canonical) {
        return Err("不能把文件系统根目录作为压缩目录".to_string());
    }
    if db_module::path_safety::is_forbidden_root(&canonical) {
        return Err(format!(
            "{} 是根目录、家目录或系统关键目录，不能作为压缩目录",
            canonical.display()
        ));
    }
    let key = path_key(&canonical);
    for forbidden in forbidden_roots() {
        let forbidden_key = path_key(&forbidden);
        if key == forbidden_key || is_within_key(&forbidden_key, &key) {
            return Err(format!(
                "{} 是系统关键目录，不能作为压缩目录",
                canonical.display()
            ));
        }
    }
    for dir in protected {
        // 临时目录在 macOS 上可能是 /var -> /private/var 的符号链接，
        // 必须与待校验根使用同一种规范化形式，否则保护范围会被路径别名绕过。
        let protected = std::fs::canonicalize(dir).unwrap_or_else(|_| dir.clone());
        let dir_key = path_key(&protected);
        if key == dir_key || is_within_key(&dir_key, &key) || is_within_key(&key, &dir_key) {
            return Err(format!(
                "{} 与应用数据/临时目录重叠，不能作为压缩目录",
                canonical.display()
            ));
        }
    }
    Ok(canonical)
}

fn forbidden_roots() -> Vec<PathBuf> {
    #[allow(unused_mut)]
    let mut roots: Vec<PathBuf> = FORBIDDEN_ROOTS.iter().map(PathBuf::from).collect();
    #[cfg(windows)]
    {
        roots.extend(FORBIDDEN_ROOTS_WINDOWS.iter().map(PathBuf::from));
    }
    roots
}

/// `child` 是否位于 `parent` 之内（含相等）。
pub fn is_within(parent: &Path, child: &Path) -> bool {
    is_within_key(&path_key(parent), &path_key(child))
}

fn is_within_key(parent: &str, child: &str) -> bool {
    if parent == child {
        return true;
    }
    let mut prefix = parent.to_string();
    if !prefix.ends_with('/') {
        prefix.push('/');
    }
    child.starts_with(&prefix)
}

/// 两个目录是否重复或嵌套（任一方向）。
pub fn dirs_overlap(a: &Path, b: &Path) -> bool {
    is_within(a, b) || is_within(b, a)
}

/// `.compressed` 成品文件名：`你好.世界.mp4` → `你好.世界.compressed.mp4`。
/// 扩展名按实际输出容器给，不能把不兼容码流硬塞进原扩展名。
pub fn compressed_file_name(source: &Path, output_ext: &str) -> String {
    let stem = source
        .file_stem()
        .and_then(|stem| stem.to_str())
        .filter(|stem| !stem.is_empty())
        .unwrap_or("output");
    format!("{stem}{COMPRESSED_MARKER}.{output_ext}")
}

/// 成品路径；`taken` 里已存在同内容成品时由调用方复用，否则追加 `-2`、`-3`。
pub fn compressed_path_with_index(source: &Path, output_ext: &str, index: u32) -> PathBuf {
    let parent = source.parent().unwrap_or_else(|| Path::new("."));
    if index <= 1 {
        return parent.join(compressed_file_name(source, output_ext));
    }
    let stem = source
        .file_stem()
        .and_then(|stem| stem.to_str())
        .filter(|stem| !stem.is_empty())
        .unwrap_or("output");
    parent.join(format!("{stem}{COMPRESSED_MARKER}-{index}.{output_ext}"))
}

/// 找一个不覆盖无关旧成品的路径。
pub fn unique_compressed_path(
    source: &Path,
    output_ext: &str,
    taken: &HashSet<String>,
) -> PathBuf {
    for index in 1..=999u32 {
        let candidate = compressed_path_with_index(source, output_ext, index);
        if !candidate.exists() && !taken.contains(&path_key(&candidate)) {
            return candidate;
        }
    }
    compressed_path_with_index(source, output_ext, 1000)
}

/// 本次运行的临时文件：与成品同目录，保证最终 `rename` 是同卷原子操作。
pub fn temp_output_path(source: &Path, output_ext: &str, job_id: &str) -> PathBuf {
    let parent = source.parent().unwrap_or_else(|| Path::new("."));
    let stem = source
        .file_stem()
        .and_then(|stem| stem.to_str())
        .filter(|stem| !stem.is_empty())
        .unwrap_or("output");
    let short: String = job_id.chars().filter(|c| c.is_ascii_alphanumeric()).take(8).collect();
    parent.join(format!("{stem}{PART_MARKER}{short}.{output_ext}"))
}

/// 文件身份字符串：Unix 用 dev+ino，Windows 退化到「体积 + mtime」。
pub fn file_identity(metadata: &std::fs::Metadata, path: &Path) -> String {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        let _ = path;
        format!("{}:{}", metadata.dev(), metadata.ino())
    }
    #[cfg(not(unix))]
    {
        let _ = path;
        let mtime = metadata
            .modified()
            .ok()
            .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|d| d.as_millis())
            .unwrap_or(0);
        format!("size:{}:mtime:{}", metadata.len(), mtime)
    }
}

/// 目录剩余可用字节。取不到时返回 `None`（调用方按「未知」处理，不阻止启动）。
pub fn available_bytes(dir: &Path) -> Option<u64> {
    #[cfg(unix)]
    {
        use std::ffi::CString;
        use std::os::unix::ffi::OsStrExt;
        let cpath = CString::new(dir.as_os_str().as_bytes()).ok()?;
        unsafe {
            let mut stat: libc::statvfs = std::mem::zeroed();
            if libc::statvfs(cpath.as_ptr(), &mut stat) != 0 {
                return None;
            }
            Some(stat.f_bavail as u64 * stat.f_frsize as u64)
        }
    }
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        use winapi::shared::ntdef::ULARGE_INTEGER;
        use winapi::um::fileapi::GetDiskFreeSpaceExW;
        let wide: Vec<u16> = dir
            .as_os_str()
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let mut free = unsafe { std::mem::zeroed::<ULARGE_INTEGER>() };
        unsafe {
            if GetDiskFreeSpaceExW(
                wide.as_ptr(),
                &mut free,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            ) == 0
            {
                return None;
            }
            // winapi 的 ULARGE_INTEGER 是 union；通过 quad_part 读取完整 64 位值。
            Some(*free.QuadPart())
        }
    }
}

/// 卷标识：并发任务预留空间时按卷累加，避免不同卷互相挤占。
pub fn volume_key(path: &Path) -> String {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if let Ok(meta) = std::fs::metadata(path) {
            return format!("dev:{}", meta.dev());
        }
        if let Some(parent) = path.parent() {
            if let Ok(meta) = std::fs::metadata(parent) {
                return format!("dev:{}", meta.dev());
            }
        }
        path_key(path)
    }
    #[cfg(windows)]
    {
        path.components()
            .next()
            .map(|component| component.as_os_str().to_string_lossy().to_ascii_lowercase())
            .unwrap_or_else(|| path_key(path))
    }
}

/// 判断两个路径是否同一卷（临时文件与成品必须同卷）。
pub fn same_volume(a: &Path, b: &Path) -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        match (std::fs::metadata(a), std::fs::metadata(b)) {
            (Ok(ma), Ok(mb)) => ma.dev() == mb.dev(),
            _ => false,
        }
    }
    #[cfg(windows)]
    {
        let key = |path: &Path| -> String {
            path.components()
                .next()
                .map(|c| c.as_os_str().to_string_lossy().to_ascii_lowercase())
                .unwrap_or_default()
        };
        key(a) == key(b)
    }
}

/// 递归删除一个目录下的所有内容（测试与隔离目录清理用）。
pub fn remove_dir_contents(dir: &Path) -> io::Result<()> {
    if !dir.exists() {
        return Ok(());
    }
    for entry in std::fs::read_dir(dir)? {
        let entry = entry?;
        let path = entry.path();
        if path.is_dir() {
            std::fs::remove_dir_all(&path)?;
        } else {
            std::fs::remove_file(&path)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn compressed_name_keeps_dots_in_stem() {
        let path = Path::new("/media/你好.世界.mp4");
        assert_eq!(
            compressed_file_name(path, "mp4"),
            "你好.世界.compressed.mp4"
        );
        assert_eq!(
            compressed_path_with_index(path, "mkv", 2),
            PathBuf::from("/media/你好.世界.compressed-2.mkv")
        );
    }

    #[test]
    fn unique_name_skips_existing_files() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("a.mp4");
        fs::write(&source, b"x").unwrap();
        fs::write(dir.path().join("a.compressed.mp4"), b"x").unwrap();
        fs::write(dir.path().join("a.compressed-2.mp4"), b"x").unwrap();
        let picked = unique_compressed_path(&source, "mp4", &HashSet::new());
        assert_eq!(picked.file_name().unwrap(), "a.compressed-3.mp4");
    }

    #[test]
    fn temp_name_contains_marker_and_short_id() {
        let path = temp_output_path(Path::new("/media/b.mkv"), "mkv", "abc12345-rest");
        let name = path.file_name().unwrap().to_string_lossy().to_string();
        assert!(name.contains(PART_MARKER));
        assert!(name.starts_with("b"));
        assert!(name.ends_with(".mkv"));
        assert!(is_part_file(&path));
    }

    #[test]
    fn extensions_classification() {
        assert!(is_video_extension("ts"));
        assert!(is_audio_extension("flac"));
        assert!(!is_media_extension("txt"));
        assert!(is_compressed_name(Path::new("a.COMPRESSED.mp4")));
    }

    #[test]
    fn overlap_detection() {
        assert!(dirs_overlap(Path::new("/a/b"), Path::new("/a/b/c")));
        assert!(dirs_overlap(Path::new("/a/b"), Path::new("/a/b")));
        assert!(!dirs_overlap(Path::new("/a/b"), Path::new("/a/bc")));
    }

    #[test]
    fn validate_root_rejects_files_and_system_dirs() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("x.mp4");
        fs::write(&file, b"x").unwrap();
        assert!(validate_root(file.to_string_lossy().as_ref(), &[]).is_err());
        assert!(validate_root("/etc", &[]).is_err());
        assert!(validate_root("", &[]).is_err());
        // 受保护目录（应用数据目录）自身与其子目录都拒绝
        let guarded = dir.path().join("appdata");
        fs::create_dir_all(guarded.join("compression")).unwrap();
        assert!(validate_root(
            guarded.to_string_lossy().as_ref(),
            std::slice::from_ref(&guarded)
        )
        .is_err());
        assert!(validate_root(
            guarded.join("compression").to_string_lossy().as_ref(),
            std::slice::from_ref(&guarded)
        )
        .is_err());
    }

    #[test]
    fn available_bytes_reports_something_for_existing_dir() {
        let dir = tempfile::tempdir().unwrap();
        assert!(available_bytes(dir.path()).unwrap_or(0) > 0);
    }

    #[test]
    fn same_volume_within_tempdir() {
        let dir = tempfile::tempdir().unwrap();
        let a = dir.path().join("a");
        let b = dir.path().join("b");
        fs::write(&a, b"1").unwrap();
        fs::write(&b, b"1").unwrap();
        assert!(same_volume(&a, &b));
    }
}
