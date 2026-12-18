//! 书籍与文件夹关联关系的写操作：移动、删除、归档以及文件夹删除。
//!
//! 这些操作会改变文件夹及其父级文件夹的封面内容，统一在此收集受影响的
//! 文件夹并在批量修改结束后一次性刷新合成封面，避免每本书都触发全量重算。

use flutter_rust_bridge::frb;

use super::api_metadata::{create_child_folder, create_folder};
use super::{
    apply_tag_keywords, get_all_folders, get_app_data_dir, get_folder_list, get_library,
    merge_parsed_novel, note_library_structure_mutation,
};
use crate::folder_cover;
use crate::scanner::DirectoryScanner;
use crate::types::NovelMetadata;
use db_module;

/// 添加书籍的核心实现（不触发封面刷新，由调用方统一刷新）。
pub(super) fn add_novel_core(file_paths: Vec<String>) -> Result<Vec<NovelMetadata>, String> {
    let scanner = DirectoryScanner::new("novels".to_string());

    let mut added = Vec::new();
    let mut changed_ids: Vec<String> = Vec::new();
    let mut library = get_library().lock().map_err(|e| e.to_string())?;

    for path in file_paths.iter() {
        match scanner.scan_file(path) {
            Ok(mut novel) => {
                // 根据 tag_keyword.json 自动打标签
                apply_tag_keywords(&mut novel);

                if let Some(existing) = library.iter_mut().find(|n| n.id == novel.id) {
                    let previous = existing.clone();
                    let content_changed = existing.file_path != novel.file_path
                        || existing.file_size != novel.file_size
                        || existing.modified_at != novel.modified_at;
                    let merged = merge_parsed_novel(existing, novel);
                    *existing = merged.clone();
                    let json = serde_json::to_string(&merged).map_err(|e| e.to_string())?;
                    if let Err(e) = db_module::db_set("novels".to_string(), merged.id.clone(), json)
                    {
                        if let Some(slot) = library.iter_mut().find(|n| n.id == merged.id) {
                            *slot = previous;
                        }
                        return Err(format!("保存小说失败({}): {}", merged.id, e));
                    }
                    if content_changed {
                        changed_ids.push(merged.id.clone());
                    }
                    added.push(merged);
                } else {
                    let json = serde_json::to_string(&novel).map_err(|e| e.to_string())?;
                    db_module::db_set("novels".to_string(), novel.id.clone(), json)
                        .map_err(|e| format!("保存小说失败({}): {}", novel.id, e))?;
                    library.push(novel.clone());
                    changed_ids.push(novel.id.clone());
                    added.push(novel);
                }
            }
            Err(e) => {
                println!("[Novel] Failed to add {}: {}", path, e);
                continue;
            }
        }
    }

    if !added.is_empty() {
        note_library_structure_mutation();
    }
    drop(library);
    crate::search_index::notify_books_changed(changed_ids);

    Ok(added)
}

/// 删除书籍核心实现：清理记录、封面与关联缓存，返回（是否删除，旧文件夹 ID）。
pub(super) fn remove_novel_core(novel_id: &str) -> Result<(bool, Option<String>), String> {
    let (removed, cover_path, folder_id) = {
        let mut library = get_library().lock().map_err(|e| e.to_string())?;
        if !library.iter().any(|n| n.id == novel_id) {
            return Ok((false, None));
        }
        let cover = library
            .iter()
            .find(|n| n.id == novel_id)
            .and_then(|n| n.cover_path.clone());
        let folder_id = library
            .iter()
            .find(|n| n.id == novel_id)
            .and_then(|n| n.folder_id.clone());
        // 与批注 upsert 共用书籍库锁：先清批注再删书，杜绝并发写入孤儿。
        super::api_annotations::delete_annotations_for_novel(novel_id)?;
        db_module::db_delete("novels".to_string(), novel_id.to_string())
            .map_err(|e| format!("删除小说记录失败: {}", e))?;
        library.retain(|n| n.id != novel_id);
        note_library_structure_mutation();
        (true, cover, folder_id)
    };
    if removed {
        // 从侧车全文索引中移除（后台增量同步删除对应行）
        crate::search_index::notify_books_removed(vec![novel_id.to_string()]);
        if let Some(path) = cover_path {
            let _ = std::fs::remove_file(&path);
        }
        // 清理相关文件（使用应用数据目录）
        let app_dir = get_app_data_dir();
        let epub_images_dir = app_dir.join("epub_images").join(novel_id);
        let _ = std::fs::remove_dir_all(&epub_images_dir);
        let covers_dir = app_dir.join("covers");
        for ext in &["jpg", "jpeg", "png", "webp", "gif"] {
            let p = covers_dir.join(format!("{}.{}", novel_id, ext));
            if p.exists() {
                let _ = std::fs::remove_file(&p);
            }
        }
        // 清理该书全部封面缩略图缓存（本地分片目录 + 失败负缓存）
        crate::cover_cache::remove_novel_cover_cache(novel_id);
    }
    Ok((removed, folder_id))
}

/// 在已持有书库锁的前提下移动书籍，并把受影响的旧/新文件夹加入列表。
fn move_novel_to_folder_locked(
    library: &mut [NovelMetadata],
    novel_id: &str,
    folder_id: Option<String>,
    affected: &mut Vec<String>,
) -> Result<bool, String> {
    let Some(novel) = library.iter_mut().find(|n| n.id == novel_id) else {
        return Ok(false);
    };
    let previous = novel.folder_id.take();
    if let Some(previous) = previous.as_ref().filter(|id| !id.is_empty()) {
        affected.push(previous.clone());
    }
    if let Some(target) = folder_id.as_ref().filter(|id| !id.is_empty()) {
        affected.push(target.clone());
    }
    novel.folder_id = folder_id;
    let json = serde_json::to_string(&novel).map_err(|e| e.to_string())?;
    if let Err(e) = db_module::db_set("novels".to_string(), novel.id.clone(), json) {
        novel.folder_id = previous;
        return Err(format!("移动书籍失败: {}", e));
    }
    note_library_structure_mutation();
    Ok(true)
}

/// 移动书籍到文件夹
#[frb(sync)]
pub fn move_novel_to_folder(novel_id: String, folder_id: Option<String>) -> Result<bool, String> {
    let mut affected = Vec::new();
    let moved = {
        let mut library = get_library().lock().map_err(|e| e.to_string())?;
        move_novel_to_folder_locked(&mut library, &novel_id, folder_id, &mut affected)?
    };
    if moved {
        folder_cover::refresh_folder_covers(&affected);
    }
    Ok(moved)
}

/// 批量移动书籍到同一文件夹（节点导入等批量场景，只刷新一次受影响文件夹）。
pub fn move_novels_to_folder_batch(
    novel_ids: Vec<String>,
    folder_id: Option<String>,
) -> Result<Vec<bool>, String> {
    let mut affected = Vec::new();
    let results = {
        let mut library = get_library().lock().map_err(|e| e.to_string())?;
        let mut results = Vec::with_capacity(novel_ids.len());
        for novel_id in &novel_ids {
            results.push(move_novel_to_folder_locked(
                &mut library,
                novel_id,
                folder_id.clone(),
                &mut affected,
            )?);
        }
        results
    };
    if results.iter().any(|moved| *moved) {
        folder_cover::refresh_folder_covers(&affected);
    }
    Ok(results)
}

/// 删除文件夹
#[frb(sync)]
pub fn delete_folder(folder_id: String) -> Result<bool, String> {
    let (removed, parent_id) = {
        let mut folders = get_folder_list().lock().map_err(|e| e.to_string())?;
        let parent_id = folders
            .iter()
            .find(|f| f.id == folder_id)
            .and_then(|f| f.parent_id.clone());
        let initial_len = folders.len();
        folders.retain(|f| f.id != folder_id);
        let removed = folders.len() < initial_len;
        if removed {
            db_module::db_delete("novel_folders".to_string(), folder_id.clone())
                .map_err(|e| format!("删除文件夹失败: {}", e))?;
        }
        (removed, parent_id)
    };

    if removed {
        // 将该文件夹下的书籍移到根目录
        {
            let mut library = get_library().lock().map_err(|e| e.to_string())?;
            for novel in library.iter_mut() {
                if novel.folder_id.as_ref() == Some(&folder_id) {
                    novel.folder_id = None;
                    let json = serde_json::to_string(&novel).map_err(|e| e.to_string())?;
                    db_module::db_set("novels".to_string(), novel.id.clone(), json)
                        .map_err(|e| format!("更新书籍文件夹失败({}): {}", novel.id, e))?;
                }
            }
            note_library_structure_mutation();
        }
        folder_cover::remove_folder_cover_cache(&folder_id);
        if let Some(parent_id) = parent_id.filter(|id| !id.is_empty()) {
            folder_cover::refresh_folder_covers(&[parent_id]);
        }
    }

    Ok(removed)
}

/// 删除文件夹及其内所有书籍
#[frb(sync)]
pub fn delete_folder_with_novels(folder_id: String) -> Result<(), String> {
    let (parent_id, novel_ids) = {
        let folders = get_folder_list().lock().map_err(|e| e.to_string())?;
        let parent_id = folders
            .iter()
            .find(|f| f.id == folder_id)
            .and_then(|f| f.parent_id.clone());
        let library = get_library().lock().map_err(|e| e.to_string())?;
        let novel_ids: Vec<String> = library
            .iter()
            .filter(|n| n.folder_id.as_ref() == Some(&folder_id))
            .map(|n| n.id.clone())
            .collect();
        (parent_id, novel_ids)
    };
    for novel_id in novel_ids {
        remove_novel_core(&novel_id)?;
    }
    // 再删除文件夹本身（此处不把书移回根目录，因为已经删了）
    {
        let mut folders = get_folder_list().lock().map_err(|e| e.to_string())?;
        folders.retain(|f| f.id != folder_id);
        db_module::db_delete("novel_folders".to_string(), folder_id.clone())
            .map_err(|e| format!("删除文件夹失败: {}", e))?;
    }
    folder_cover::remove_folder_cover_cache(&folder_id);
    if let Some(parent_id) = parent_id.filter(|id| !id.is_empty()) {
        folder_cover::refresh_folder_covers(&[parent_id]);
    }
    Ok(())
}

/// 添加书籍并立即关联到指定文件夹
#[frb(sync)]
pub fn add_novel_to_folder(
    file_paths: Vec<String>,
    folder_id: String,
) -> Result<Vec<NovelMetadata>, String> {
    let added = add_novel_core(file_paths)?;
    if added.is_empty() {
        return Ok(added);
    }
    let mut affected = Vec::new();
    let result = {
        let mut library = get_library().lock().map_err(|e| e.to_string())?;
        for novel in &added {
            move_novel_to_folder_locked(
                &mut library,
                &novel.id,
                Some(folder_id.clone()),
                &mut affected,
            )?;
        }
        // 重新获取最新元数据（含 folder_id）
        added
            .iter()
            .filter_map(|n| library.iter().find(|m| m.id == n.id).cloned())
            .collect()
    };
    folder_cover::refresh_folder_covers(&affected);
    Ok(result)
}

/// 按源目录结构归档书籍：所选根目录本身作为第一级，子目录逐级映射。
#[frb(sync)]
pub fn organize_novels_by_source_path(
    file_paths: Vec<String>,
    scan_root: String,
    target_folder_id: Option<String>,
) -> Result<Vec<String>, String> {
    use std::collections::HashMap;
    use std::path::{Component, Path};

    if let Some(folder_id) = target_folder_id.as_deref() {
        if get_all_folders()?
            .iter()
            .all(|folder| folder.id != folder_id)
        {
            return Err(format!("目标文件夹不存在 {}", folder_id));
        }
    }
    let root = Path::new(&scan_root)
        .canonicalize()
        .map_err(|error| format!("扫描目录无效: {}", error))?;
    let root_name = root
        .file_name()
        .and_then(|name| name.to_str())
        .map(str::trim)
        .filter(|name| !name.is_empty())
        .ok_or_else(|| "扫描目录没有有效名称".to_string())?
        .to_string();
    let folders = get_all_folders()?;
    let mut cache: HashMap<(Option<String>, String), String> = HashMap::new();
    for folder in &folders {
        cache.insert(
            (folder.parent_id.clone(), folder.name.clone()),
            folder.id.clone(),
        );
    }
    let novel_ids: HashMap<String, String> = super::get_all_novels()?
        .into_iter()
        .map(|novel| (novel.file_path.clone(), novel.id))
        .collect();
    let mut moves = Vec::with_capacity(file_paths.len());
    for file_path in file_paths {
        let path = Path::new(&file_path)
            .canonicalize()
            .map_err(|error| format!("书籍路径无效 {}: {}", file_path, error))?;
        let relative = path
            .strip_prefix(&root)
            .map_err(|_| format!("书籍不在扫描目录内: {}", file_path))?;
        let mut segments = vec![root_name.clone()];
        if let Some(parent) = relative.parent() {
            for component in parent.components() {
                let Component::Normal(name) = component else {
                    return Err(format!("书籍目录层级无效: {}", file_path));
                };
                let name = name
                    .to_str()
                    .map(str::trim)
                    .filter(|name| !name.is_empty() && !name.starts_with('.'))
                    .ok_or_else(|| format!("书籍目录名称无效: {}", file_path))?;
                segments.push(name.to_string());
            }
        }
        let mut parent_id = target_folder_id.clone();
        for name in segments {
            let key = (parent_id.clone(), name);
            let folder_id = if let Some(folder_id) = cache.get(&key) {
                folder_id.clone()
            } else {
                let folder = match parent_id.as_deref() {
                    Some(parent_id) => create_child_folder(key.1.clone(), parent_id.to_string())?,
                    None => create_folder(key.1.clone())?,
                };
                cache.insert(key, folder.id.clone());
                folder.id
            };
            parent_id = Some(folder_id);
        }
        let novel_id = novel_ids
            .get(&file_path)
            .cloned()
            .ok_or_else(|| format!("书籍未导入: {}", file_path))?;
        moves.push((novel_id, parent_id));
    }

    // 所有文件夹已创建完毕，统一持锁移动并只刷新一次受影响文件夹封面。
    let mut affected = Vec::new();
    let mut moved_ids = Vec::with_capacity(moves.len());
    {
        let mut library = get_library().lock().map_err(|e| e.to_string())?;
        for (novel_id, parent_id) in moves {
            let moved =
                move_novel_to_folder_locked(&mut library, &novel_id, parent_id, &mut affected)?;
            if !moved {
                return Err(format!("小说不存在 {}", novel_id));
            }
            moved_ids.push(novel_id);
        }
    }
    folder_cover::refresh_folder_covers(&affected);
    Ok(moved_ids)
}
