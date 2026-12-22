//! 书库分页与轻量元数据查询（节点远程列表/章节数补齐用，避免每次克隆整库）。

use super::get_library;
use crate::types::NovelMetadata;
use std::path::Path;

/// 当前书库条目总数（不克隆元数据）。
pub fn get_novel_count() -> Result<usize, String> {
    let library = get_library().lock().map_err(|e| e.to_string())?;
    Ok(library.len())
}

/// 按现有书库顺序取一页书籍元数据。
///
/// `limit == 0` 或 `offset` 越界返回空数组；兼容旧客户端“不传 limit 即全量”的路径
/// 仍由 `get_all_novels` 承担。
pub fn get_novels_page(offset: usize, limit: usize) -> Result<Vec<NovelMetadata>, String> {
    get_novels_page_filtered(offset, limit, None)
}

/// 按文件夹范围分页取书籍：`folder_id` 为 `Some("")` 时只取根目录直属书籍，
/// `Some(id)` 只取该文件夹直属书籍；`None` 维持历史全库分页语义。
pub fn get_novels_page_filtered(
    offset: usize,
    limit: usize,
    folder_id: Option<&str>,
) -> Result<Vec<NovelMetadata>, String> {
    if limit == 0 {
        return Ok(Vec::new());
    }
    let library = get_library().lock().map_err(|e| e.to_string())?;
    if folder_id.is_none() {
        if offset >= library.len() {
            return Ok(Vec::new());
        }
        let end = offset.saturating_add(limit).min(library.len());
        return Ok(library[offset..end].to_vec());
    }
    let wanted = folder_id.unwrap_or("");
    let mut skipped = 0usize;
    let mut picked = Vec::new();
    for novel in library.iter() {
        let current = novel.folder_id.as_deref().unwrap_or("");
        if current != wanted {
            continue;
        }
        if skipped < offset {
            skipped += 1;
            continue;
        }
        picked.push(novel.clone());
        if picked.len() >= limit {
            break;
        }
    }
    Ok(picked)
}

/// 取当前未命中 `is_known` 的前 `limit` 本，并返回未命中总数。
///
/// 章节数补齐全量命中时只需扫一遍 id 判断，不克隆整库元数据、不构造章节正文。
pub fn get_novels_not_matching<F>(
    is_known: F,
    limit: usize,
) -> Result<(Vec<NovelMetadata>, usize), String>
where
    F: Fn(&str) -> bool,
{
    let library = get_library().lock().map_err(|e| e.to_string())?;
    let mut total_missing = 0usize;
    let mut picked: Vec<NovelMetadata> = Vec::new();
    for novel in library.iter() {
        if is_known(novel.id.as_str()) {
            continue;
        }
        total_missing += 1;
        if picked.len() < limit {
            picked.push(novel.clone());
        }
    }
    Ok((picked, total_missing))
}


/// 判断已规整的真实路径是否在已登记书库中（供节点详情/路径白名单校验）。
///
/// 先按字符串精确匹配，避免旧实现为了校验一本书而 canonicalize 全库 10 万条路径；
/// 仅对同名候选做一次 canonicalize 兜底，保持对旧记录（含软链路径）的兼容语义。
pub fn has_registered_file_path(real: &Path) -> Result<bool, String> {
    let real_text = real.to_string_lossy();
    let library = get_library().lock().map_err(|e| e.to_string())?;
    if library
        .iter()
        .any(|novel| novel.file_path == real_text.as_ref())
    {
        return Ok(true);
    }
    let real_name = real.file_name();
    for novel in library.iter() {
        let candidate = Path::new(&novel.file_path);
        if candidate.file_name() != real_name {
            continue;
        }
        if candidate
            .canonicalize()
            .map(|path| path == real)
            .unwrap_or(false)
        {
            return Ok(true);
        }
    }
    Ok(false)
}

#[cfg(test)]
mod tests {
    use super::super::test_env::*;
    use super::*;

    #[test]
    fn paging_and_missing_scan_only_touch_requested_rows() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let dir = case_dir("novel_paging");
        let first = write_novel_txt(&dir, "paging_a", "第一章正文", "第二章正文");
        let second = write_novel_txt(&dir, "paging_b", "另一本正文", "结尾");
        let book_a = add_single_novel(&first);
        let book_b = add_single_novel(&second);

        assert_eq!(get_novel_count().unwrap(), 2);
        assert_eq!(get_novels_page(0, 10).unwrap().len(), 2);
        assert_eq!(get_novels_page(0, 0).unwrap().len(), 0);
        let page = get_novels_page(1, 1).unwrap();
        assert_eq!(page.len(), 1);
        assert_eq!(page[0].id, book_b.id);
        assert!(get_novels_page(2, 1).unwrap().is_empty());

        let (picked, total_missing) =
            get_novels_not_matching(|id| id == book_a.id, 10).unwrap();
        assert_eq!(total_missing, 1);
        assert_eq!(picked.len(), 1);
        assert_eq!(picked[0].id, book_b.id);

        let (limited, total_missing) = get_novels_not_matching(|_| false, 1).unwrap();
        assert_eq!(total_missing, 2);
        assert_eq!(limited.len(), 1);

        let (none, total_missing) =
            get_novels_not_matching(|_| true, 10).unwrap();
        assert_eq!(total_missing, 0);
        assert!(none.is_empty());

        let real_a = std::path::Path::new(&book_a.file_path)
            .canonicalize()
            .unwrap();
        assert!(has_registered_file_path(&real_a).unwrap());
        let missing = dir.join("never_registered.txt");
        assert!(!has_registered_file_path(&missing).unwrap());
    }
}
