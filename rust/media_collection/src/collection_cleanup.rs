//! 集合目录清理辅助（从 api.rs 拆出）：仅清理集合根内的 .SlimeWorks 缓存与空目录。

use slime_logger::{sw_info, sw_warn};
use std::path::Path;

/// 收集 `root` 目录树内**所有** `.SlimeWorks` 缓存目录（广度优先，限深限条目）。
///
/// 与 [find_collection_config_dir] 只取首个命中不同：缓存是按媒体文件的父目录就近
/// 懒创建的，一个集合树内可能存在多个，清理时必须收全。
pub(crate) fn collect_collection_config_dirs(root: &Path) -> Vec<std::path::PathBuf> {
    const MAX_DEPTH: usize = 8;
    const MAX_ENTRIES: usize = 20000;
    let mut found = Vec::new();
    let mut queue = std::collections::VecDeque::new();
    queue.push_back((root.to_path_buf(), 0usize));
    let mut visited_entries = 0usize;
    while let Some((dir, depth)) = queue.pop_front() {
        if depth >= MAX_DEPTH {
            continue;
        }
        let entries = match std::fs::read_dir(&dir) {
            Ok(entries) => entries,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            visited_entries += 1;
            if visited_entries > MAX_ENTRIES {
                sw_warn!("[delete_collection_local_files] 目录树过大，缓存目录搜索提前结束");
                return found;
            }
            let path = entry.path();
            if !entry
                .file_type()
                .map(|file_type| file_type.is_dir())
                .unwrap_or(false)
            {
                continue;
            }
            let name = entry.file_name();
            if name == ".SlimeWorks" {
                found.push(path);
                continue;
            }
            // 隐藏目录不递归（缓存目录自身已单独处理），命中概率极低且省扫描开销
            if name.to_string_lossy().starts_with('.') {
                continue;
            }
            queue.push_back((path, depth + 1));
        }
    }
    found
}

///
/// 三重保险，宁可留着也不误删：
/// 1. 只删确实为空的目录（`remove_dir` 本身对非空目录也会失败）
/// 2. 该目录仍被其他集合的 `folder_path` 覆盖（等于或在其下）→ 保留
/// 3. 该目录里还有任何 `.SlimeWorks` 之外的残留（如隐藏文件）→ 由第 1 条自然挡住
///
/// 另外永远不碰这些有特殊意义的目录：磁盘根、当前工作目录、家目录，
/// 以及它们的直接子级（macOS 的 ~/Desktop 之类）。
pub(crate) fn prune_empty_ancestors(removed: &Path, sibling_paths: &[std::path::PathBuf]) {
    let protected: Vec<std::path::PathBuf> = {
        let mut list = Vec::new();
        if let Ok(cwd) = std::env::current_dir() {
            list.push(cwd);
        }
        if let Some(home) = std::env::var_os("HOME").map(std::path::PathBuf::from) {
            list.push(home);
        }
        #[cfg(target_os = "windows")]
        if let Some(profile) = std::env::var_os("USERPROFILE").map(std::path::PathBuf::from) {
            list.push(profile);
        }
        list
    };
    let Some(mut current) = removed.parent().map(Path::to_path_buf) else {
        return;
    };
    // 防御异常深的目录链，同时保证不会一路删到卷根
    for _ in 0..64 {
        // 盘根（/ 或 C:\）永远不动
        if current.parent().is_none() {
            return;
        }
        // 受保护目录本身及其一级子目录（~/Desktop、~/Downloads…）一律不动
        if protected
            .iter()
            .any(|p| p == &current || current.parent() == Some(p.as_path()))
        {
            return;
        }
        // 还有别的集合住在这个目录（或它的子目录）里 → 停
        if sibling_paths
            .iter()
            .any(|sibling| sibling == &current || sibling.starts_with(&current))
        {
            return;
        }
        if !current.is_dir() {
            return;
        }
        // 目录非空时 remove_dir 会失败，正是我们要的保守行为
        if std::fs::remove_dir(&current).is_err() {
            return;
        }
        sw_info!(
            "[delete_collection_local_files] 空父目录一并删除: {}",
            current.display()
        );
        let Some(parent) = current.parent().map(Path::to_path_buf) else {
            return;
        };
        current = parent;
    }
}

/// 删除 `root` 目录树内所有 `.SlimeWorks` 缓存目录，并在 `root` 因此变空时删掉它。
///
/// 刻意只判断 `root` 自身、只删这一层，绝不向上传播删除父目录——上层的扫描根目录
/// 可能还挂着其他集合，删错不可恢复。
pub(crate) fn cleanup_empty_collection_dir(root: &Path) {
    let Ok(root_meta) = std::fs::symlink_metadata(root) else {
        return;
    };
    if root_meta.file_type().is_symlink() || !root_meta.is_dir() {
        return;
    }
    let Ok(root_real) = root.canonicalize() else {
        return;
    };

    for config_dir in collect_collection_config_dirs(root) {
        // 删除缓存目录前再次 canonical 校验，确保没有借软链越出集合根
        let Ok(config_real) = config_dir.canonicalize() else {
            continue;
        };
        if config_real.strip_prefix(&root_real).is_err()
            || std::fs::symlink_metadata(&config_dir)
                .map(|meta| meta.file_type().is_symlink())
                .unwrap_or(true)
        {
            sw_warn!(
                "[delete_collection_local_files] 跳过越界缓存目录: {}",
                config_dir.display()
            );
            continue;
        }
        match std::fs::remove_dir_all(&config_real) {
            Ok(_) => sw_info!(
                "[delete_collection_local_files] 已删除缓存目录: {}",
                config_dir.display()
            ),
            Err(e) => sw_warn!(
                "[delete_collection_local_files] 缓存目录删除失败: {} err={}",
                config_dir.display(),
                e
            ),
        }
    }

    // 媒体文件是按子目录分布的，缓存清完后集合内会剩一串空壳目录，
    // 不先收掉它们集合根永远判不为空。
    let root_now_empty = prune_empty_dirs_inside(root, 0);
    if !root_now_empty {
        return;
    }
    match std::fs::remove_dir(root) {
        Ok(_) => sw_info!(
            "[delete_collection_local_files] 集合目录已空，一并删除: {}",
            root.display()
        ),
        Err(e) => sw_warn!(
            "[delete_collection_local_files] 空集合目录删除失败: {} err={}",
            root.display(),
            e
        ),
    }
}

/// 自底向上删除 `dir` 内部已变空的子目录，返回处理完后 `dir` 自身是否为空。
///
/// 递归严格以 `dir` 为界，不会删除 `dir` 本身，也就永远不会波及集合目录的上级。
/// 限深只为防御异常深的目录树导致递归过深；超限的分支直接按"非空"处理，宁可不删。
pub(crate) fn prune_empty_dirs_inside(dir: &Path, depth: usize) -> bool {
    const MAX_DEPTH: usize = 32;
    if depth >= MAX_DEPTH {
        return false;
    }
    let Ok(entries) = std::fs::read_dir(dir) else {
        return false;
    };
    let sub_dirs: Vec<std::path::PathBuf> = entries
        .flatten()
        .filter(|entry| {
            entry
                .file_type()
                .map(|file_type| file_type.is_dir())
                .unwrap_or(false)
        })
        .map(|entry| entry.path())
        .collect();
    for sub_dir in sub_dirs {
        if prune_empty_dirs_inside(&sub_dir, depth + 1) {
            // 符号链接指向的目录 remove_dir 会失败，失败即保留，保守不误删
            let _ = std::fs::remove_dir(&sub_dir);
        }
    }
    std::fs::read_dir(dir)
        .map(|mut entries| entries.next().is_none())
        .unwrap_or(false)
}
