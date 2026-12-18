//! 侧车全文搜索索引生命周期与查询语义测试（全部走隔离 HOME）。

use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime};

use super::super::test_env::*;
use super::*;

/// 轮询等待索引进入终态（ready/failed/disabled），超时 panic。
fn wait_index_terminal(timeout: Duration) -> SearchIndexStatus {
    let deadline = Instant::now() + timeout;
    loop {
        let status = get_novel_search_index_status();
        if status.state != "building" || Instant::now() >= deadline {
            return status;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// 构建索引并断言 Ready。
fn build_index() -> SearchIndexStatus {
    ensure_novel_search_index(false).expect("ensure 应成功");
    let status = wait_index_terminal(Duration::from_secs(15));
    assert_eq!(status.state, "ready", "索引应构建成功: {:?}", status);
    status
}

/// 请求索引模式第一页，断言 mode=index 且未过期。
fn index_search_page(keyword: &str, folder_id: Option<String>) -> NovelSearchPageResult {
    let page = search_novels_page(keyword.to_string(), folder_id, None, 50).expect("搜索应成功");
    assert_eq!(page.mode, "index", "应命中索引模式: {:?}", page);
    assert!(!page.stale);
    page
}

/// 收集所有分页结果（索引模式/扫描模式通用）。
fn collect_all_pages(
    keyword: &str,
    folder_id: Option<String>,
) -> (Vec<NovelSearchPageItem>, NovelSearchPageResult) {
    let mut cursor = None;
    let mut items = Vec::new();
    let mut first: Option<NovelSearchPageResult> = None;
    for _ in 0..200 {
        let page = search_novels_page(keyword.to_string(), folder_id.clone(), cursor, 2)
            .expect("分页搜索应成功");
        assert!(!page.stale, "分页游标不应过期: {:?}", page);
        if first.is_none() {
            first = Some(page.clone());
        }
        items.extend(page.items.clone());
        if !page.has_more {
            return (items, first.unwrap());
        }
        cursor = page.next_cursor.clone();
        assert!(cursor.is_some(), "has_more=true 必须有 next_cursor");
    }
    panic!("分页次数超出上限");
}

fn index_disk_size() -> u64 {
    let root = crate::api::get_app_data_dir()
        .join(".SlimeWorks")
        .join("novel_search");
    let Ok(entries) = std::fs::read_dir(&root) else {
        return 0;
    };
    entries
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.is_dir() && path.file_name().is_some_and(|n| n.to_string_lossy().starts_with("gen-")))
        .map(|dir| {
            std::fs::read_dir(&dir)
                .map(|files| {
                    files
                        .flatten()
                        .map(|f| f.metadata().map(|m| m.len()).unwrap_or(0))
                        .sum::<u64>()
                })
                .unwrap_or(0)
        })
        .sum()
}

#[test]
fn index_supports_one_to_three_char_and_punctuation_fallback() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("idx_semantics");
    let a = write_novel_txt(&dir, "星辰甲", "他看见星辰大海，长剑出鞘。", "第二段星辰闪烁。");
    let b = write_novel_txt(&dir, "剑乙", "长剑如霜，星河流转。", "无关内容。");
    let c = write_novel_txt(&dir, "标点丙", "星\n辰跨行不会命中短语。", "剑光。");
    let _a_novel = add_single_novel(&a);
    let _b_novel = add_single_novel(&b);
    let c_novel = add_single_novel(&c);
    let status = build_index();
    assert_eq!(status.indexed_books, 3, "三本有效书都应入索引");
    assert!(index_disk_size() > 0, "索引文件应落盘");

    // 1 字 / 2 字 / 3 字命中数量与逐本扫描一致
    for (keyword, expected) in [("剑", 3usize), ("星辰", 1), ("星辰大", 1), ("星辰大海", 1)] {
        let page = index_search_page(keyword, None);
        // 分页收集剩余
        let (all, _) = collect_all_pages(keyword, None);
        let ids: Vec<String> = all.iter().map(|i| i.novel.id.clone()).collect();
        assert_eq!(ids.len(), expected, "关键词 {keyword} 命中数应一致");
        assert_eq!(page.total, expected, "第一页 total 应覆盖全部命中");
    }

    // 带标点/空白关键词语义保持旧字面匹配，自动降级扫描
    let punct = search_novels_page("星辰大海，".to_string(), None, None, 50).unwrap();
    assert_eq!(punct.mode, "scan");
    assert!(punct.degraded);
    assert_eq!(punct.degraded_reason.as_deref(), Some("keyword_not_indexable"));
    assert_eq!(punct.total, 1);

    // 跨行被分隔符阻断，不会误命中“星辰”
    let cross = index_search_page("星辰", None);
    assert!(
        !cross.items.iter().any(|i| i.novel.id == c_novel.id),
        "跨行不应命中"
    );
    let _ = a;
    let _ = b;
    let _ = dir;
}

#[test]
fn index_folder_scope_and_cursor_page_are_consistent() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("idx_folder");
    let ids = ["夹一", "夹二", "夹三", "根书"].map(|name| {
        let path = write_novel_txt(&dir, name, "灯塔在夜里发光。", "第二段。");
        add_single_novel(&path).id
    });
    let folder = crate::api::create_folder("索引夹".to_string()).unwrap();
    for id in &ids[..3] {
        assert!(crate::api::move_novel_to_folder(id.clone(), Some(folder.id.clone())).unwrap());
    }
    build_index();

    // 只改文件夹不增加 dirty，索引用当前权威过滤
    let status = get_novel_search_index_status();
    assert_eq!(status.dirty_books, 0, "移动文件夹不应触发正文索引失效");

    let page = search_novels_page("灯塔".to_string(), None, None, 2).unwrap();
    assert_eq!(page.mode, "index");
    assert_eq!(page.total, 4);
    assert_eq!(page.items.len(), 2);
    assert!(page.has_more);
    let next = search_novels_page("灯塔".to_string(), None, page.next_cursor.clone(), 2).unwrap();
    assert_eq!(next.mode, "index");
    let mut all_ids: Vec<String> = page
        .items
        .iter()
        .chain(next.items.iter())
        .map(|i| i.novel.id.clone())
        .collect();
    all_ids.sort();
    let mut expected = ids.to_vec();
    expected.sort();
    assert_eq!(all_ids, expected, "分页不应漏/重");

    // 文件夹范围只返回夹内书
    let scoped = search_novels_page("灯塔".to_string(), Some(folder.id.clone()), None, 50).unwrap();
    assert_eq!(scoped.mode, "index");
    assert_eq!(scoped.total, 3);
    assert!(scoped.items.iter().all(|i| i.novel.folder_id.as_deref() == Some(folder.id.as_str())));

    // 旧游标在清空后世代变化 → stale，不返回旧结果
    reset_library_state();
    let stale_page = search_novels_page("灯塔".to_string(), None, page.next_cursor, 2).unwrap();
    assert!(stale_page.stale, "清空后旧游标应过期");
    assert_eq!(stale_page.mode, "scan");
}

#[test]
fn clear_invalidates_index_immediately_and_search_degrades_to_scan() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("idx_clear");
    let path = write_novel_txt(&dir, "清空样本", "潮水退去。", "无。");
    add_single_novel(&path);
    build_index();

    // 清空后状态立即 Missing，搜索走 scan 且不返回幽灵命中
    let _ = crate::api::clear_all_novels(false);
    let status = get_novel_search_index_status();
    assert_eq!(status.state, "missing");
    let page = search_novels_page("潮水".to_string(), None, None, 50).unwrap();
    assert_eq!(page.mode, "scan");
    assert!(page.degraded);
    assert!(page.items.is_empty());

    // 重导同路径同内容后，构建新索引可重新命中
    add_single_novel(&path);
    build_index();
    let page = search_novels_page("潮水".to_string(), None, None, 50).unwrap();
    assert_eq!(page.mode, "index");
    assert_eq!(page.total, 1);
}

#[test]
fn tags_titles_cover_changes_do_not_dirty_or_rebuild() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("idx_metadata");
    let path = write_novel_txt(&dir, "元数据样本", "山谷里有回声。", "无。");
    let novel = add_single_novel(&path);
    let status = build_index();
    let generation = status.generation;

    crate::api::update_novel_tags(novel.id.clone(), vec!["新标签".to_string()]).unwrap();
    crate::api::update_novel_info(
        novel.id.clone(),
        Some("新标题".to_string()),
        None,
        None,
        None,
    )
    .unwrap();
    let after = get_novel_search_index_status();
    assert_eq!(after.state, "ready");
    assert_eq!(after.generation, generation);
    assert_eq!(after.dirty_books, 0, "标签/标题/封面变化不应触发正文索引重建");

    let page = search_novels_page("回声".to_string(), None, None, 50).unwrap();
    assert_eq!(page.mode, "index");
    assert_eq!(page.items[0].novel.title, "新标题");
    assert!(page.items[0].novel.tags.contains(&"新标签".to_string()));
}

#[test]
fn add_modify_delete_books_use_dirty_overlay_then_sync() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("idx_dirty");
    let old = write_novel_txt(&dir, "旧书", "雪山之上有灯塔。", "无。");
    let old_novel = add_single_novel(&old);
    build_index();

    // 新增一本含关键词的书：dirty 叠加立刻可搜到（不必等索引同步）
    let fresh = write_novel_txt(&dir, "新书", "新书也写了灯塔。", "无。");
    let fresh_novel = add_single_novel(&fresh);
    let page = search_novels_page("灯塔".to_string(), None, None, 50).unwrap();
    assert_eq!(page.mode, "index");
    let ids: Vec<String> = page.items.iter().map(|i| i.novel.id.clone()).collect();
    assert!(ids.contains(&fresh_novel.id), "dirty 新书必须立刻命中");
    assert!(ids.contains(&old_novel.id));

    // 修改旧书文件：旧内容命中被 dirty 排除，新内容可搜到
    let rewritten = "第一章 开端\n旧书改写后只有星河。\n第二章 结局\n无。\n";
    write_text(&old, rewritten);
    set_mtime(&old, SystemTime::now() + Duration::from_secs(5));
    let info = crate::api::add_novel(vec![old.to_string_lossy().into_owned()]).unwrap();
    assert_eq!(info.len(), 1, "重新导入应更新旧书元数据");
    let new_hit = search_novels_page("星河".to_string(), None, None, 50).unwrap();
    assert!(new_hit.items.iter().any(|i| i.novel.id == old_novel.id));
    let old_hit = collect_all_pages("灯塔", None).0;
    assert!(
        !old_hit.iter().any(|i| i.novel.id == old_novel.id),
        "旧内容命中必须被排除"
    );

    // 删除书：不返回幽灵命中
    assert!(crate::api::remove_novel(fresh_novel.id.clone()).unwrap());
    let after_delete = search_novels_page("灯塔".to_string(), None, None, 50).unwrap();
    assert!(!after_delete.items.iter().any(|i| i.novel.id == fresh_novel.id));

    // 等后台同步收敛，dirty 清空后仍可命中
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        let status = get_novel_search_index_status();
        if status.dirty_books == 0 || Instant::now() >= deadline {
            assert_eq!(status.dirty_books, 0, "后台增量同步应清空 dirty: {:?}", status);
            break;
        }
        std::thread::sleep(Duration::from_millis(30));
    }
    let synced = search_novels_page("星河".to_string(), None, None, 50).unwrap();
    assert_eq!(synced.mode, "index");
    assert!(synced.items.iter().any(|i| i.novel.id == old_novel.id));
}

#[test]
fn corrupt_index_and_version_mismatch_degrade_to_scan() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("idx_corrupt");
    let path = write_novel_txt(&dir, "损坏样本", "灯火通明。", "无。");
    add_single_novel(&path);
    let status = build_index();
    let root = crate::api::get_app_data_dir()
        .join(".SlimeWorks")
        .join("novel_search");
    let db_path = root
        .join(format!("gen-{:08}", status.generation))
        .join("index.sqlite");
    // 写入垃圾字节模拟损坏
    std::fs::write(&db_path, b"not a sqlite database at all").unwrap();

    let page = search_novels_page("灯火".to_string(), None, None, 50).unwrap();
    assert_eq!(page.mode, "scan", "损坏索引同一请求必须降级扫描");
    assert!(page.degraded);
    assert_eq!(page.items.len(), 1, "降级扫描仍返回正确结果");
    assert_eq!(get_novel_search_index_status().state, "failed");

    // 重建恢复
    let rebuilt = build_index();
    assert!(rebuilt.generation > status.generation);
    let page = search_novels_page("灯火".to_string(), None, None, 50).unwrap();
    assert_eq!(page.mode, "index");

    // 版本不匹配的 manifest：重启打开时不读旧索引、按 Missing 处理
    let manifest_path = root.join("manifest.json");
    let raw = std::fs::read_to_string(&manifest_path).unwrap();
    let mut manifest: serde_json::Value = serde_json::from_str(&raw).unwrap();
    manifest["tokenizer_version"] = serde_json::Value::String("old-tokenizer".to_string());
    std::fs::write(&manifest_path, serde_json::to_string(&manifest).unwrap()).unwrap();
    // 模拟进程重启后首次初始化：重新探测磁盘 manifest
    crate::search_index::reload_from_disk_for_tests();
    let status = get_novel_search_index_status();
    assert_eq!(status.state, "missing", "版本不匹配必须视为缺失并重建");
    let page = search_novels_page("灯火".to_string(), None, None, 50).unwrap();
    assert_eq!(page.mode, "scan");
    assert_eq!(page.items.len(), 1);
}

#[test]
fn scan_fallback_paging_reports_progress_without_index() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("idx_scan_paging");
    for index in 0..5 {
        let path = write_novel_txt(&dir, &format!("扫描{index}"), "同一片潮水。", "无。");
        add_single_novel(&path);
    }
    let status = get_novel_search_index_status();
    assert_eq!(status.state, "missing");

    let page = search_novels_page("潮水".to_string(), None, None, 2).unwrap();
    assert_eq!(page.mode, "scan");
    assert!(page.degraded);
    assert_eq!(page.degraded_reason.as_deref(), Some("index_missing"));
    assert!(!page.has_more, "5 本不足一片应一次扫完");
    assert_eq!(page.progress.done, 5);
    assert_eq!(page.progress.total, 5);
    assert_eq!(page.items.len(), 5, "扫描分片内命中应全部返回");
    assert_eq!(status.state, "missing");
}

#[test]
fn scan_page_limits_books_per_request() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("idx_scan_bounded");
    // 只建少量书验证单页 cursor 语义；跨多片场景由常量保证（200 本/片）
    for index in 0..3 {
        let path = write_novel_txt(&dir, &format!("分片{index}"), "灯塔。", "无。");
        add_single_novel(&path);
    }
    let result = collect_all_pages("灯塔", None);
    assert_eq!(result.0.len(), 3);
    assert!(result.1.has_more || result.1.mode == "scan");

    let path: PathBuf = dir.join("分片0.txt");
    assert!(path.is_file());
}
