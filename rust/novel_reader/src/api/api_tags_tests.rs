use super::*;
use crate::api::test_env::{
    add_single_novel, assert_db_isolated, case_dir, db_row, db_rows, lock_db_test_serial,
    reset_library_state, write_minimal_epub, write_novel_txt,
};
use crate::api::update_novel_tags;

fn reset() {
    reset_library_state();
}

#[test]
fn tag_rule_matches_regex_or_keywords_case_insensitively() {
    let rule = TagRule {
        id: "r1".into(),
        name: "星辰".into(),
        regex: "星.{0,2}辰".into(),
        keywords: vec!["魔法".into(), "Magic".into()],
    };
    let compiled = CompiledTagRule::from_rule(&rule).unwrap();
    assert!(compiled.matches_text("夜空中星辰闪耀"));
    assert!(compiled.matches_text("星河流转，终于看见星辰"));
    assert!(compiled.matches_text("法师吟唱魔法"));
    assert!(compiled.matches_text("MAGIC world"));
    assert!(!compiled.matches_text("只有平凡故事"));

    let keyword_only = CompiledTagRule::from_rule(&TagRule {
        id: "r2".into(),
        name: "武侠".into(),
        regex: "   ".into(),
        keywords: vec![" 武侠 ".into(), "".into(), "武侠".into()],
    })
    .unwrap();
    assert!(keyword_only.matches_text("江湖武侠"));
    assert!(keyword_only.matches_text("武侠"));
    assert!(!keyword_only.matches_text("都市商战"));

    assert!(CompiledTagRule::from_rule(&TagRule {
        id: "bad".into(),
        name: "坏正则".into(),
        regex: "(".into(),
        keywords: vec![],
    })
    .is_err());
    assert!(CompiledTagRule::from_rule(&TagRule {
        id: "empty".into(),
        name: "空规则".into(),
        regex: String::new(),
        keywords: vec!["   ".into()],
    })
    .is_err());
}

#[test]
fn tag_rules_persist_validate_and_mutate_book_tags() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset();

    let dir = case_dir("tag_rules_crud");
    let p = write_novel_txt(&dir, "旧标签书", "第一章正文。", "第二章正文。");
    let novel = add_single_novel(&p);
    update_novel_tags(novel.id.clone(), vec!["旧名".into(), "保留".into()]).unwrap();

    let created = save_tag_rule(TagRule {
        id: String::new(),
        name: "旧名".into(),
        regex: "正文".into(),
        keywords: vec!["故事".into(), " 故事 ".into()],
    })
    .unwrap();
    assert!(!created.id.is_empty());
    assert_eq!(created.keywords, vec!["故事".to_string()]);
    assert_eq!(list_tag_rules().unwrap().len(), 1);
    assert_eq!(db_rows(TAG_RULE_TABLE).len(), 1);

    // 重名 / 空名 / 空匹配条件 / 非法正则 / 不存在 id 都应失败
    let dup = save_tag_rule(TagRule {
        id: String::new(),
        name: "旧名".into(),
        regex: "x".into(),
        keywords: vec![],
    });
    assert!(dup.unwrap_err().contains("已存在"));
    let blank = save_tag_rule(TagRule {
        id: String::new(),
        name: "  ".into(),
        regex: "x".into(),
        keywords: vec![],
    });
    assert!(blank.unwrap_err().contains("不能为空"));
    let no_matcher = save_tag_rule(TagRule {
        id: String::new(),
        name: "空".into(),
        regex: " ".into(),
        keywords: vec![],
    });
    assert!(no_matcher.unwrap_err().contains("至少填写一项"));
    let bad_regex = save_tag_rule(TagRule {
        id: String::new(),
        name: "坏".into(),
        regex: "(".into(),
        keywords: vec![],
    });
    assert!(bad_regex.unwrap_err().contains("正则无效"));
    let ghost = save_tag_rule(TagRule {
        id: "no-such-id".into(),
        name: "幽灵".into(),
        regex: "x".into(),
        keywords: vec![],
    });
    assert!(ghost.unwrap_err().contains("不存在"));

    // 改名同步迁移书籍标签并保留其它标签
    let renamed = save_tag_rule(TagRule {
        id: created.id.clone(),
        name: "新名".into(),
        regex: "正文".into(),
        keywords: vec!["故事".into()],
    })
    .unwrap();
    let stored = crate::api::get_all_novels()
        .unwrap()
        .into_iter()
        .find(|item| item.id == novel.id)
        .unwrap();
    assert!(stored.tags.contains(&"新名".to_string()));
    assert!(!stored.tags.contains(&"旧名".to_string()));
    assert!(stored.tags.contains(&"保留".to_string()));
    assert!(db_row("novels", &novel.id).unwrap().contains("新名"));

    // 删除规则同时移除书籍上的同名标签；幽灵 id 报错
    let removed = delete_tag_rule(&renamed.id).unwrap();
    assert_eq!(removed, 1);
    assert!(list_tag_rules().unwrap().is_empty());
    let stored = crate::api::get_all_novels()
        .unwrap()
        .into_iter()
        .find(|item| item.id == novel.id)
        .unwrap();
    assert!(!stored.tags.contains(&"新名".to_string()));
    assert!(stored.tags.contains(&"保留".to_string()));
    assert!(delete_tag_rule(&renamed.id).unwrap_err().contains("不存在"));
    assert!(delete_tag_rule(" ").unwrap_err().contains("不能为空"));
}

#[test]
fn tag_scan_adds_removes_and_reports_chunked_progress() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset();

    let dir = case_dir("tag_scan");
    let p_hit = write_novel_txt(&dir, "星辰书", "他抬头望见漫天星辰。", "星辰之下是故乡。");
    let p_stale = write_novel_txt(&dir, "无关书", "只谈风月。", "不谈别的。");
    let p_new = write_novel_txt(&dir, "魔法书", "法师吟唱魔法咒语。", "魔法消散。");
    let hit = add_single_novel(&p_hit);
    let stale = add_single_novel(&p_stale);
    let new_book = add_single_novel(&p_new);
    update_novel_tags(hit.id.clone(), vec!["其他".into()]).unwrap();
    update_novel_tags(stale.id.clone(), vec!["星辰".into(), "保留".into()]).unwrap();
    update_novel_tags(new_book.id.clone(), vec![]).unwrap();

    let rule = save_tag_rule(TagRule {
        id: String::new(),
        name: "星辰".into(),
        regex: String::new(),
        keywords: vec!["星辰".into()],
    })
    .unwrap();
    let compiled = CompiledTagRule::from_rule(&rule).unwrap();
    let books = snapshot_scan_books().unwrap();
    let mut updates = Vec::new();
    let summary =
        scan_books_with_rule(&books, &rule.name, &compiled, 2, |p| updates.push(p.clone()))
            .unwrap();
    assert_eq!(
        (summary.total, summary.completed, summary.matched),
        (3, 3, 1),
        "命中数应只统计成功解析且符合规则的书"
    );
    assert_eq!((summary.added, summary.removed, summary.failed), (1, 1, 0));
    assert!(updates.len() >= 2, "按块上报进度，至少有两次进度更新");
    assert_eq!(updates.first().unwrap().completed, 2);
    assert_eq!(updates.last().unwrap().completed, 3);
    assert_eq!(updates.last().unwrap().total, 3);
    for pair in updates.windows(2) {
        assert!(pair[1].completed >= pair[0].completed, "进度必须单调递增");
    }
    let library = crate::api::get_all_novels().unwrap();
    let find = |id: &str| library.iter().find(|n| n.id == id).unwrap();
    assert!(find(&hit.id).tags.contains(&"星辰".to_string()));
    assert!(find(&hit.id).tags.contains(&"其他".to_string()));
    assert!(!find(&stale.id).tags.contains(&"星辰".to_string()));
    assert!(find(&stale.id).tags.contains(&"保留".to_string()));
    assert!(!find(&new_book.id).tags.contains(&"星辰".to_string()));

    // 修改规则后重扫：旧命中移除，新命中打上，其它标签保留
    let updated = save_tag_rule(TagRule {
        id: rule.id.clone(),
        name: "星辰".into(),
        regex: "魔法咒语".into(),
        keywords: vec!["不存在的词".into()],
    })
    .unwrap();
    let compiled = CompiledTagRule::from_rule(&updated).unwrap();
    let books = snapshot_scan_books().unwrap();
    let summary = scan_books_with_rule(&books, &updated.name, &compiled, 10, |_| {}).unwrap();
    assert_eq!((summary.matched, summary.added, summary.removed), (1, 1, 1));
    let library = crate::api::get_all_novels().unwrap();
    let find = |id: &str| library.iter().find(|n| n.id == id).unwrap();
    assert!(!find(&hit.id).tags.contains(&"星辰".to_string()));
    assert!(find(&hit.id).tags.contains(&"其他".to_string()));
    assert!(find(&new_book.id).tags.contains(&"星辰".to_string()));
    assert!(!find(&stale.id).tags.contains(&"星辰".to_string()));
    assert!(find(&stale.id).tags.contains(&"保留".to_string()));
    assert!(db_row("novels", &new_book.id).unwrap().contains("星辰"));

    // 幂等：再次扫描无增删
    let summary = scan_books_with_rule(&books, &updated.name, &compiled, 10, |_| {}).unwrap();
    assert_eq!((summary.added, summary.removed), (0, 0));
}

#[test]
fn tag_scan_strips_epub_html_and_ignores_style_script() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset();

    let dir = case_dir("tag_scan_epub");
    // 行内标签拆开的文字去掉标签后应连续；style/script 内容不得误命中
    let epub = write_minimal_epub(
        &dir,
        "去标签测试",
        r#"<span>星</span>辰<span>Magic</span>"#,
        r#"<style>.hidden{color:red}.secret{}</style><script>var hidden='魔法词';</script><p>正文结束</p>"#,
    );
    let novel = add_single_novel(&epub);

    let hit_rule = save_tag_rule(TagRule {
        id: String::new(),
        name: "测试星辰".into(),
        regex: String::new(),
        keywords: vec!["星辰magic".into()],
    })
    .unwrap();
    let compiled = CompiledTagRule::from_rule(&hit_rule).unwrap();
    let books = snapshot_scan_books().unwrap();
    let summary = scan_books_with_rule(&books, &hit_rule.name, &compiled, 10, |_| {}).unwrap();
    assert_eq!((summary.matched, summary.added), (1, 1));
    let stored = crate::api::get_all_novels()
        .unwrap()
        .into_iter()
        .find(|item| item.id == novel.id)
        .unwrap();
    assert!(stored.tags.contains(&"测试星辰".to_string()));
    assert!(
        db_row("novels", &novel.id).unwrap().contains("测试星辰"),
        "标签变更必须落库"
    );

    // 标签名/样式表段内容不应出现在匹配文本里
    for keyword in ["span", "style", "hidden", "secret", "魔法词", "script"] {
        let miss_rule = save_tag_rule(TagRule {
            id: String::new(),
            name: format!("不应命中-{keyword}"),
            regex: String::new(),
            keywords: vec![keyword.to_string()],
        })
        .unwrap();
        let compiled = CompiledTagRule::from_rule(&miss_rule).unwrap();
        let books = snapshot_scan_books().unwrap();
        let summary =
            scan_books_with_rule(&books, &miss_rule.name, &compiled, 10, |_| {}).unwrap();
        assert_eq!(
            summary.matched, 0,
            "HTML 标签/样式/脚本内容不应匹配关键词 {keyword}"
        );
    }

    // 解析失败的书籍保留原标签并计入 failed
    std::fs::remove_file(&epub).unwrap();
    let summary = scan_books_with_rule(&books, &hit_rule.name, &compiled, 10, |_| {}).unwrap();
    assert_eq!((summary.failed, summary.removed), (1, 0));
    let stored = crate::api::get_all_novels()
        .unwrap()
        .into_iter()
        .find(|item| item.id == novel.id)
        .unwrap();
    assert!(stored.tags.contains(&"测试星辰".to_string()));
}

#[test]
fn tag_scan_status_tracks_start_to_completion() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset();

    let dir = case_dir("tag_scan_status");
    let p = write_novel_txt(&dir, "状态书", "这里有魔法。", "第二章。");
    add_single_novel(&p);
    let rule = save_tag_rule(TagRule {
        id: String::new(),
        name: "状态标签".into(),
        regex: String::new(),
        keywords: vec!["魔法".into()],
    })
    .unwrap();

    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .unwrap();
    rt.block_on(async {
        let initial = start_tag_scan(rule.id.clone()).await.unwrap();
        assert_eq!(initial.state, TagScanState::Running);
        assert_eq!((initial.completed, initial.total), (0, 1));
        let started_job = initial.job_id.clone();

        // 同一时间只允许一个扫描任务
        let busy = start_tag_scan(rule.id.clone()).await.unwrap_err();
        assert!(busy.contains("已有标签扫描任务进行中"), "实际: {busy}");

        let mut final_status = None;
        for _ in 0..200 {
            let status = get_tag_scan_status(Some(started_job.clone()))
                .unwrap()
                .unwrap();
            if status.state != TagScanState::Running {
                final_status = Some(status);
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
        let final_status = final_status.expect("扫描应在超时前结束");
        assert_eq!(final_status.state, TagScanState::Completed);
        assert_eq!((final_status.completed, final_status.total), (1, 1));
        assert_eq!((final_status.matched, final_status.added), (1, 1));
        assert!(final_status.finished_at.is_some());
        // 不存在的 job_id 返回 None；不传 job_id 返回当前/最近任务
        assert!(get_tag_scan_status(Some("missing".into()))
            .unwrap()
            .is_none());
        assert!(get_tag_scan_status(None).unwrap().is_some());
    });
    assert!(crate::api::get_all_novels()
        .unwrap()
        .iter()
        .any(|n| n.tags.contains(&"状态标签".to_string())));
}

#[test]
#[ignore = "性能探针：手动运行 cargo test -p novel_reader --lib tag_scan_perf_probe -- --ignored --nocapture"]
fn tag_scan_perf_probe() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset();
    let count: usize = std::env::var("TAG_SCAN_PERF_BOOKS")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(500);
    let dir = case_dir("tag_scan_perf");
    let paragraph = "他抬头望见漫天星辰，星河在夜空中缓缓流转。".repeat(80);
    for index in 0..count {
        let path = write_novel_txt(&dir, &format!("性能书{index}"), &paragraph, &paragraph);
        add_single_novel(&path);
    }
    let rule = save_tag_rule(TagRule {
        id: String::new(),
        name: "性能星辰".into(),
        regex: String::new(),
        keywords: vec!["星辰".into()],
    })
    .unwrap();
    let compiled = CompiledTagRule::from_rule(&rule).unwrap();
    let books = snapshot_scan_books().unwrap();

    let start = std::time::Instant::now();
    let mut updates = 0usize;
    let first = scan_books_with_rule(&books, &rule.name, &compiled, SCAN_CHUNK_SIZE, |_| {
        updates += 1;
    })
    .unwrap();
    let elapsed = start.elapsed();

    let start_warm = std::time::Instant::now();
    let warm = scan_books_with_rule(&books, &rule.name, &compiled, SCAN_CHUNK_SIZE, |_| {})
        .unwrap();
    let elapsed_warm = start_warm.elapsed();

    assert_eq!(first.matched, count);
    assert_eq!(warm.matched, count);
    println!(
        "[tag_scan_perf] books={} first={:?} books_per_sec={:.1} warm={:?} progress_updates={} chunk={}",
        count,
        elapsed,
        count as f64 / elapsed.as_secs_f64(),
        elapsed_warm,
        updates,
        SCAN_CHUNK_SIZE,
    );
}

