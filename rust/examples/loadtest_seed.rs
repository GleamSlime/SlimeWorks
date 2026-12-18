//! 压测 seed 工具（独立 example，不编进 slime_node）。
//!
//! 只在带隔离标记的临时目录内写入数据：10 万条书籍 + 媒体库 + 各业务模块的
//! 代表性只读数据（压缩任务、Markdown、账本、音乐、AI 任务、Sentry、设置等）。
//! 复用各模块公开 API / 存储接口，不给生产节点增加任何后门。

use std::fs::{self, File};
use std::io::{BufRead, BufReader};
use std::path::PathBuf;

use db_module::DbRecord;
use novel_reader::types::{NovelFolder, NovelMetadata};
use serde_json::{json, Value};

#[path = "loadtest_seed/support.rs"]
mod seed_support;
use seed_support::{
    ensure_within, required_path, seed_automation, seed_compression, seed_debug_logs,
    seed_game_library, seed_ledger, seed_markdown, seed_music, seed_sentry,
};

/// 按 manifest 把书籍、文件夹、章节数缓存、媒体与各模块数据写入隔离目录。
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
    let audio_path = required_path(&manifest, "audio_path")?;
    let music_dir = required_path(&manifest, "music_dir")?;
    let cue_path = required_path(&manifest, "cue_path")?;
    let compression_dir = required_path(&manifest, "compression_dir")?;
    let markdown_image = required_path(&manifest, "markdown_image")?;

    let marker = isolation_root.join(".slime-loadtest-isolation");
    if !marker.is_file() {
        return Err(format!("缺少隔离标记，拒绝 seed: {}", marker.display()).into());
    }
    ensure_within(&data_dir, &isolation_root, "data_dir")?;
    ensure_within(&media_root, &isolation_root, "media_root")?;
    ensure_within(&media_scan_root, &isolation_root, "media_scan_root")?;
    ensure_within(&state_path, &isolation_root, "state_path")?;
    ensure_within(&music_dir, &isolation_root, "music_dir")?;
    ensure_within(&cue_path, &isolation_root, "cue_path")?;
    ensure_within(&compression_dir, &isolation_root, "compression_dir")?;
    ensure_within(&markdown_image, &isolation_root, "markdown_image")?;
    ensure_within(&audio_path, &isolation_root, "audio_path")?;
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
    let mut sample_books: Vec<NovelMetadata> = Vec::new();
    for line in BufReader::new(File::open(&books_jsonl)?).lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let metadata: NovelMetadata = serde_json::from_str(&line)?;
        if sample_books.len() < 40 {
            sample_books.push(metadata.clone());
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
    let child_a1 =
        media_collection::api::create_child_media_folder("子收藏夹A1".to_string(), top_a.id.clone())?;
    let child_a2 =
        media_collection::api::create_child_media_folder("子收藏夹A2".to_string(), top_a.id.clone())?;
    let child_b1 =
        media_collection::api::create_child_media_folder("子收藏夹B1".to_string(), top_b.id.clone())?;
    let child_c1 =
        media_collection::api::create_child_media_folder("子收藏夹C1".to_string(), top_c.id.clone())?;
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
    let sample_item = items.first().ok_or("示例媒体集合没有条目")?.clone();
    let _ = media_collection::api::set_media_item_tags(
        sample_item.file_path.clone(),
        vec!["压测".to_string(), "风景".to_string()],
    );
    let smart_folder = media_collection::api::create_smart_folder(
        "压测智能夹".to_string(),
        ".*".to_string(),
        vec!["压测".to_string()],
        "collectionName".to_string(),
        "all".to_string(),
        vec![],
    )?;

    let first_book = sample_books.first().cloned().ok_or("没有生成任何书籍")?;
    let sample_folder_id = first_book
        .folder_id
        .clone()
        .ok_or("示例书籍缺少 folder_id")?;

    // 阅读统计、批注与 AI 任务样本：seed 进程内的书库缓存为空，直接写入公开的
    // db_module 表（与节点读取路径一致），避免依赖进程内缓存。
    for (offset, book) in sample_books.iter().enumerate().take(40) {
        db_module::db_set(
            "novel_reading_stats".to_string(),
            book.id.clone(),
            (600 + offset as u64 * 30).to_string(),
        )?;
    }
    let annotation_ts = "2026-01-02T03:04:05Z";
    for (offset, (kind, quote, note)) in [
        ("bookmark", "", None),
        ("highlight", "第1章正文片段", None),
        ("thought", "第1章正文片段", Some("压测批注")),
    ]
    .iter()
    .enumerate()
    {
        let annotation_id = format!("lt-annotation-{offset}");
        let annotation = json!({
            "id": annotation_id,
            "novel_id": first_book.id,
            "chapter_id": format!("{}_chapter_0", first_book.id),
            "chapter_index": 0,
            "start": 0,
            "end": quote.chars().count(),
            "quote": quote,
            "kind": kind,
            "color": 4294956800u32,
            "note": note,
            "created_at": annotation_ts,
            "updated_at": annotation_ts,
        });
        db_module::db_set(
            "novel_annotations".to_string(),
            annotation_id,
            annotation.to_string(),
        )?;
    }
    let task_id = "lt-ai-task-succeeded";
    let paused_task_id = "lt-ai-task-paused";
    let succeeded_task = json!({
        "id": task_id,
        "status": "succeeded",
        "created_at": 1767225600000i64,
        "updated_at": 1767225660000i64,
        "model": {
            "server_url": "http://127.0.0.1:9",
            "model_name": "loadtest-model",
            "api_key": null
        },
        "ignore_cache": false,
        "items": sample_books.iter().take(8).map(|book| json!({
            "novel_id": book.id,
            "title": book.title,
            "file_path": book.file_path,
            "author": book.author,
            "status": "succeeded",
            "total_chapters": 5,
            "total_samples": 2,
            "samples": [],
            "classification_results": [],
            "summary": {"genres": ["都市"], "explicit_content": false},
            "error": null
        })).collect::<Vec<Value>>()
    });
    let paused_task = json!({
        "id": paused_task_id,
        "status": "paused",
        "created_at": 1767225600000i64,
        "updated_at": 1767225660000i64,
        "model": {
            "server_url": "http://127.0.0.1:9",
            "model_name": "loadtest-model",
            "api_key": null
        },
        "ignore_cache": false,
        "items": [{
            "novel_id": first_book.id,
            "title": first_book.title,
            "file_path": first_book.file_path,
            "author": first_book.author,
            "status": "pending",
            "total_chapters": 5,
            "total_samples": 2,
            "samples": [],
            "classification_results": [],
            "summary": null,
            "error": null
        }]
    });
    db_module::db_set("novel_ai_tasks".to_string(), task_id.to_string(), succeeded_task.to_string())?;
    db_module::db_set("novel_ai_tasks".to_string(), paused_task_id.to_string(), paused_task.to_string())?;

    // 各业务模块代表性数据。
    let (compression_directory_id, compression_job_id) =
        seed_compression(&data_dir, &compression_dir)?;
    let markdown = seed_markdown(&data_dir, &markdown_image)?;
    let ledger = seed_ledger(&data_dir)?;
    let music = seed_music(&data_dir, &music_dir, &cue_path)?;
    let sentry = seed_sentry(&data_dir)?;
    let automation = seed_automation(&data_dir, &media_root, &data_dir)?;
    let game_library = seed_game_library(&data_dir, &markdown_image)?;
    let debug_logs = seed_debug_logs(&data_dir)?;

    let state = json!({
        "schema": 2,
        "isolation_root": isolation_root.to_string_lossy(),
        "data_dir": data_dir.to_string_lossy(),
        "media_root": media_root.to_string_lossy(),
        "counts": {
            "novels": book_count,
            "novel_folders": folder_ids.len(),
            "chapter_counts": book_count,
            "media_collections": collections.len(),
            "media_folders": 7,
            "compression_jobs": 36,
            "markdown_documents": markdown["document_count"],
            "ledger_transactions": 181,
            "music_local_tracks": 10,
            "sentry_events": 160,
            "debug_log_events": 120,
            "game_library_games": 12,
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
            "smart_folder_id": smart_folder.id.clone(),
            "waveform_file": audio_path.to_string_lossy(),
        },
        "compression": {
            "directory_id": compression_directory_id,
            "job_id": compression_job_id,
        },
        "markdown": markdown,
        "ledger": ledger,
        "music": music,
        "sentry": sentry,
        "automation": automation,
        "game_library": game_library,
        "debug_logs": debug_logs,
        "novel_extras": {
            "ai_task_id": task_id,
            "ai_task_paused_id": paused_task_id,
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
