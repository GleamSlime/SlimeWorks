//! 压测专用 seed 工具：只允许写入带隔离标记的临时 data-dir / 媒体根。
//!
//! 说明：这是独立的 `cargo example`，不会被编进 `slime_node`，也不是生产接口。
//! 它复用现有存储模块的公开 API（db_module / novel_reader / media_collection），
//! 把 Python 生成好的 10 万条书籍元数据与少量媒体集合写入隔离目录。

use std::fs::{self, File};
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};

use db_module::DbRecord;
use novel_reader::types::{NovelFolder, NovelMetadata};
use serde_json::{json, Value};

/// 读取 manifest 中的必填绝对路径字段。
fn required_path(manifest: &Value, key: &str) -> Result<PathBuf, Box<dyn std::error::Error>> {
    let raw = manifest[key]
        .as_str()
        .ok_or_else(|| format!("manifest 缺少字段 {key}"))?;
    if !Path::new(raw).is_absolute() {
        return Err(format!("manifest 字段 {key} 必须是绝对路径: {raw}").into());
    }
    Ok(PathBuf::from(raw))
}

/// 校验目标路径位于隔离根内，防止压测写入生产目录。
fn ensure_within(child: &Path, root: &Path, what: &str) -> Result<(), Box<dyn std::error::Error>> {
    let child_canon = child
        .canonicalize()
        .unwrap_or_else(|_| child.to_path_buf());
    let root_canon = root.canonicalize().unwrap_or_else(|_| root.to_path_buf());
    if !child_canon.starts_with(&root_canon) {
        return Err(format!(
            "{what} 不在隔离根内，拒绝写入: {} (root={})",
            child_canon.display(),
            root_canon.display()
        )
        .into());
    }
    Ok(())
}

/// 按 manifest 把书籍、文件夹、章节数缓存与媒体数据写入隔离数据目录。
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().collect();
    let mut manifest_path: Option<PathBuf> = None;
    let mut index = 1;
    while index < args.len() {
        if args[index] == "--manifest" && index + 1 < args.len() {
            manifest_path = Some(PathBuf::from(&args[index + 1]));
            index += 2;
        } else {
            return Err(format!("未知参数: {}", args[index]).into());
        }
    }
    let manifest_path = manifest_path.ok_or("用法: loadtest_seed --manifest <path>")?;
    let manifest: Value = serde_json::from_str(&fs::read_to_string(&manifest_path)?)?;

    let isolation_root = required_path(&manifest, "isolation_root")?;
    let data_dir = required_path(&manifest, "data_dir")?;
    let media_root = required_path(&manifest, "media_root")?;
    let books_jsonl = required_path(&manifest, "books_jsonl")?;
    let folders_jsonl = required_path(&manifest, "folders_jsonl")?;
    let chapter_counts_source = required_path(&manifest, "chapter_counts_json")?;
    let media_scan_root = required_path(&manifest, "media_scan_root")?;
    let state_path = required_path(&manifest, "state_path")?;

    let marker = isolation_root.join(".slime-loadtest-isolation");
    if !marker.is_file() {
        return Err(format!("缺少隔离标记，拒绝 seed: {}", marker.display()).into());
    }
    ensure_within(&data_dir, &isolation_root, "data_dir")?;
    ensure_within(&media_root, &isolation_root, "media_root")?;
    ensure_within(&media_scan_root, &isolation_root, "media_scan_root")?;
    ensure_within(&state_path, &isolation_root, "state_path")?;
    fs::create_dir_all(&data_dir)?;

    // 与 slime_node --data-dir 一致：将 HOME / XDG_DATA_HOME / Windows APPDATA 指向隔离目录，
    // 让各存储模块只落到隔离目录内。
    std::env::set_var("HOME", &data_dir);
    std::env::set_var("XDG_DATA_HOME", &data_dir);
    #[cfg(windows)]
    {
        std::env::set_var("APPDATA", &data_dir);
        std::env::set_var("LOCALAPPDATA", &data_dir);
    }

    // 先初始化小说库表绑定，再批量写入元数据。
    let _ = novel_reader::api::get_all_novels()?;
    let novel_app_dir = novel_reader::api::get_app_data_dir();
    ensure_within(&novel_app_dir, &data_dir, "小说应用数据目录")?;

    // 文件夹
    let mut folder_records: Vec<DbRecord> = Vec::new();
    let mut folder_ids: Vec<String> = Vec::new();
    for line in BufReader::new(File::open(&folders_jsonl)?).lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let folder: NovelFolder = serde_json::from_str(&line)?;
        folder_ids.push(folder.id.clone());
        folder_records.push(DbRecord {
            key: folder.id.clone(),
            value: line,
        });
    }
    for chunk in folder_records.chunks(1000) {
        db_module::db_batch_set("novel_folders".to_string(), chunk.to_vec())?;
    }

    // 书籍（逐行解析校验后原样入库，避免重复序列化 10 万条）
    let mut batch: Vec<DbRecord> = Vec::with_capacity(2000);
    let mut book_count = 0usize;
    let mut first_book: Option<NovelMetadata> = None;
    for line in BufReader::new(File::open(&books_jsonl)?).lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let metadata: NovelMetadata = serde_json::from_str(&line)?;
        if first_book.is_none() {
            first_book = Some(metadata.clone());
        }
        batch.push(DbRecord {
            key: metadata.id.clone(),
            value: line,
        });
        book_count += 1;
        if batch.len() >= 2000 {
            db_module::db_batch_set("novels".to_string(), std::mem::take(&mut batch))?;
        }
    }
    if !batch.is_empty() {
        db_module::db_batch_set("novels".to_string(), batch)?;
    }

    // chapter_counts.json：写到节点读取的同一路径，保证 compute_chapter_counts 无需重扫。
    let chapter_target =
        rust_lib_slime_works::node_server::get_app_data_path("chapter_counts.json");
    ensure_within(&chapter_target, &data_dir, "chapter_counts.json")?;
    if let Some(parent) = chapter_target.parent() {
        fs::create_dir_all(parent)?;
    }
    fs::copy(&chapter_counts_source, &chapter_target)?;

    // 媒体库：复用现有扫描/文件夹公开 API 建立少量集合、条目与文件夹层级。
    media_collection::api::initialize_db()?;
    let media_db = db_module::paths::app_data_dir("SlimeWorks").join("media.db");
    ensure_within(&media_db, &data_dir, "媒体数据库")?;
    let collections =
        media_collection::api::scan_media_folders(media_scan_root.to_string_lossy().into_owned())?;
    if collections.is_empty() {
        return Err("媒体扫描没有生成任何集合，请检查 seed 输入".into());
    }

    let top_a = media_collection::api::create_media_folder("压测收藏夹A".to_string())?;
    let top_b = media_collection::api::create_media_folder("压测收藏夹B".to_string())?;
    let top_c = media_collection::api::create_media_folder("压测收藏夹C".to_string())?;
    let child_a1 = media_collection::api::create_child_media_folder(
        "子收藏夹A1".to_string(),
        top_a.id.clone(),
    )?;
    let child_a2 = media_collection::api::create_child_media_folder(
        "子收藏夹A2".to_string(),
        top_a.id.clone(),
    )?;
    let child_b1 = media_collection::api::create_child_media_folder(
        "子收藏夹B1".to_string(),
        top_b.id.clone(),
    )?;
    let child_c1 = media_collection::api::create_child_media_folder(
        "子收藏夹C1".to_string(),
        top_c.id.clone(),
    )?;
    let target_folders = [
        child_a1.id.clone(),
        child_a2.id.clone(),
        child_b1.id.clone(),
        child_c1.id.clone(),
    ];
    for (idx, collection) in collections.iter().enumerate() {
        let folder_id = target_folders[idx % target_folders.len()].clone();
        media_collection::api::move_media_collection_to_folder(
            collection.id.clone(),
            Some(folder_id),
        )?;
    }

    let sample_collection = &collections[0];
    let items =
        media_collection::api::get_media_collection_items(sample_collection.id.clone())?;
    let sample_item = items
        .first()
        .ok_or("示例媒体集合没有条目")?
        .clone();

    let first_book = first_book.ok_or("没有生成任何书籍")?;
    let sample_folder_id = first_book
        .folder_id
        .clone()
        .ok_or("示例书籍缺少 folder_id")?;
    let state = json!({
        "schema": 1,
        "isolation_root": isolation_root.to_string_lossy(),
        "data_dir": data_dir.to_string_lossy(),
        "media_root": media_root.to_string_lossy(),
        "counts": {
            "novels": book_count,
            "novel_folders": folder_ids.len(),
            "chapter_counts": book_count,
            "media_collections": collections.len(),
            "media_folders": 7,
        },
        "first_book": {
            "id": first_book.id,
            "title": first_book.title,
            "file_path": first_book.file_path,
            "folder_id": sample_folder_id,
        },
        "search_keyword": "压测关键词",
        "media": {
            "collection_id": sample_collection.id.clone(),
            "collection_title": sample_collection.title.clone(),
            "item_id": sample_item.id.clone(),
            "item_path": sample_item.file_path.clone(),
            "item_count": items.len(),
            "folder_id": child_a1.id.clone(),
        },
    });
    fs::write(&state_path, serde_json::to_string_pretty(&state)? + "\n")?;
    println!(
        "seed 完成：books={} folders={} collections={} state={}",
        book_count,
        folder_ids.len(),
        collections.len(),
        state_path.display()
    );
    Ok(())
}
