//! 节点 action 的路径校验与上传落点过滤（从 handlers.rs 拆出以控制单文件规模）。

use super::novel_upload_dir;
use crate::node_server::path_guard;
use novel_reader::api as novel_api;
use std::fs;
use std::path::{Path, PathBuf};

/// 节点媒体导入/扫描的统一收口：转成 path_guard 的显式媒体库根校验。
pub(super) fn validate_node_media_folder(raw: &str, what: &str) -> Result<String, String> {
    let real = path_guard::validate_media_library_folder(raw)
        .map_err(|error| format!("{}: {}", what, error))?;
    Ok(real.to_string_lossy().to_string())
}

/// 上传目标解析结果过滤：只保留仍在允许上传落点内的目录，
/// 候选为空时退回显式配置的媒体库根，避免把集合父目录越界放行。
pub(super) fn filter_upload_target_candidates(
    (target_dir, candidates): (String, Vec<String>),
) -> (String, Vec<String>) {
    let valid_target = if !target_dir.is_empty()
        && path_guard::validate_upload_dest_dir(&target_dir).is_ok()
    {
        target_dir
    } else {
        String::new()
    };
    let mut valid_candidates: Vec<String> = candidates
        .into_iter()
        .filter(|candidate| {
            path_guard::validate_upload_dest_dir(candidate).is_ok()
        })
        .collect();
    if valid_target.is_empty() && valid_candidates.is_empty() {
        for root in path_guard::media_library_roots().iter() {
            let text = root.to_string_lossy().to_string();
            if !valid_candidates.contains(&text) {
                valid_candidates.push(text);
            }
        }
    }
    (valid_target, valid_candidates)
}

/// 校验新建/重命名目录的落点：父级必须已存在且位于允许上传根内，
/// 缺失的尾部组件只能是普通名字（禁止 `..`、分隔符注入与软链逃逸）。
pub(super) fn validate_new_directory_under_upload_roots(raw: &str, what: &str) -> Result<PathBuf, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(format!("{}: 目录路径为空", what));
    }
    if trimmed.contains('\0') {
        return Err(format!("{}: 目录路径含非法字符", what));
    }
    let path = Path::new(trimmed);
    if !path.is_absolute() {
        return Err(format!("{}: 目录路径必须是绝对路径", what));
    }
    let mut missing: Vec<std::ffi::OsString> = Vec::new();
    let mut cursor = path.to_path_buf();
    loop {
        if fs::symlink_metadata(&cursor).is_ok() {
            break;
        }
        let Some(name) = cursor.file_name().map(|name| name.to_os_string()) else {
            return Err(format!("{}: 无法解析目录 {}", what, raw));
        };
        if name == ".." {
            return Err(format!("{}: 目录路径不能包含 ..", what));
        }
        missing.push(name);
        if !cursor.pop() {
            return Err(format!("{}: 无法解析目录 {}", what, raw));
        }
    }
    let existing = path_guard::validate_upload_dest_dir(&cursor.to_string_lossy())
        .map_err(|_| format!("{}: 目录不在已配置的媒体库根目录内", what))?;
    let meta = fs::symlink_metadata(&existing)
        .map_err(|_| format!("{}: 父目录不可访问", what))?;
    if meta.file_type().is_symlink() || !existing.is_dir() {
        return Err(format!("{}: 父路径不是普通目录", what));
    }
    if missing.is_empty() {
        return Ok(existing);
    }
    let mut target = existing;
    for component in missing.into_iter().rev() {
        target.push(component);
    }
    // 目标存在时必须是普通目录，不能是符号链接
    if let Ok(meta) = fs::symlink_metadata(&target) {
        if meta.file_type().is_symlink() || !meta.is_dir() {
            return Err(format!("{}: 目标已存在且不是普通目录", what));
        }
    }
    Ok(target)
}

/// 小说文件允许读写的根：显式媒体库根 + 小说上传中转目录。
/// 与媒体读取不同，这里刻意不收整个应用数据目录（账本库/配置都在里面）。
fn novel_allowed_roots() -> Vec<PathBuf> {
    let mut roots: Vec<PathBuf> = path_guard::media_library_roots()
        .iter()
        .cloned()
        .collect();
    if let Ok(upload) = novel_upload_dir().canonicalize() {
        if !roots.contains(&upload) {
            roots.push(upload);
        }
    }
    roots
}

pub(super) fn is_under_any_root(real: &Path, roots: &[PathBuf]) -> bool {
    roots.iter().any(|root| real.strip_prefix(root).is_ok())
}

pub(super) fn validate_novel_file_path(
    raw: &str,
    what: &str,
    allow_registered: bool,
) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(format!("{}: file_path 不能为空", what));
    }
    // 直接传入的路径若本体是符号链接，一律拒绝跟随
    if let Ok(meta) = fs::symlink_metadata(Path::new(trimmed)) {
        if meta.file_type().is_symlink() {
            return Err(format!("{}: 拒绝跟随符号链接 {}", what, trimmed));
        }
    }
    let real = path_guard::canonical_existing_file(trimmed)
        .map_err(|_| format!("{}: 小说文件不存在或路径非法 {}", what, trimmed))?;
    let ext = real
        .extension()
        .and_then(|value| value.to_str())
        .unwrap_or("");
    if novel_reader::NovelFormat::from_extension(ext).is_none() {
        return Err(format!("{}: 不支持的小说文件类型 {}", what, trimmed));
    }
    if allow_registered {
        let registered = novel_api::get_all_novels()
            .map(|novels| {
                novels.iter().any(|novel| {
                    Path::new(&novel.file_path)
                        .canonicalize()
                        .map(|path| path == real)
                        .unwrap_or(false)
                })
            })
            .unwrap_or(false);
        if registered {
            return Ok(real.to_string_lossy().to_string());
        }
    }
    let roots = novel_allowed_roots();
    if is_under_any_root(&real, &roots) {
        Ok(real.to_string_lossy().to_string())
    } else {
        Err(format!(
            "{}: 小说路径不在允许的媒体库根目录内: {}",
            what,
            real.display()
        ))
    }
}

/// 小说文件夹扫描目录校验：必须是安全目录且在允许的库根/中转目录内。
pub(super) fn validate_novel_folder_path(raw: &str, what: &str) -> Result<String, String> {
    let real = db_module::path_safety::validate_safe_directory(raw)
        .map_err(|error| format!("{}: {}", what, error))?;
    let roots = novel_allowed_roots();
    if is_under_any_root(&real, &roots) {
        Ok(real.to_string_lossy().to_string())
    } else {
        Err(format!(
            "{}: 目录不在已配置的媒体库根目录内: {}",
            what,
            real.display()
        ))
    }
}

