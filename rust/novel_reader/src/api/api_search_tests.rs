use super::super::test_env::*;
use super::*;
use crate::api::get_all_novels;

/// 统计某个章节索引上的命中条数
fn count_by_chapter(matches: &[SearchMatch], chapter_index: usize) -> usize {
    matches.iter().filter(|m| m.chapter_index == chapter_index).count()
}

#[test]
fn search_in_novel_txt_collects_every_occurrence() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_txt");
    // 第 0 章 2 处「剑」，第 1 章 1 处
    let p = write_novel_txt(&dir, "剑search", "他提起长剑，剑光如霜。", "剑归鞘中。");

    let matches = search_in_novel(p.to_string_lossy().into_owned(), "剑".to_string()).unwrap();
    assert_eq!(matches.len(), 3, "应找出全部 3 处命中");
    assert_eq!(count_by_chapter(&matches, 0), 2);
    assert_eq!(count_by_chapter(&matches, 1), 1);
    assert_eq!(matches[0].chapter_title, "第一章 开端");
    assert_eq!(matches[2].chapter_title, "第二章 结局");
    for m in &matches {
        assert!(m.snippet.contains('剑'), "片段必须包含命中词");
    }
    // 位置以「字符」为单位且在同一章节内递增
    let first = matches[0].position;
    let second = matches[1].position;
    assert!(second > first, "第二个命中位置应更靠后");
    // 中文多字节：位置必须落在「剑」这个字符上，而不是字节偏移
    let cleaned_first_body = "第一章 开端\n他提起长剑，剑光如霜。".to_string();
    let expect = cleaned_first_body.chars().position(|c| c == '剑').unwrap();
    assert_eq!(first, expect, "命中位置应为字符下标");
}

#[test]
fn search_is_case_insensitive_and_strips_html_tags() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_case");
    // 大小写混排 + 关键词被 HTML 标签打断
    let body = "Shadow of the hill.\n<p>星</p>辰大海，<b>星辰</b>之力。";
    let p = dir.join("混合大小写.txt");
    write_text(&p, body);

    let upper = search_in_novel(p.to_string_lossy().into_owned(), "SHADOW".to_string()).unwrap();
    assert_eq!(upper.len(), 1, "大小写不敏感应命中");

    let cn = search_in_novel(p.to_string_lossy().into_owned(), "星辰".to_string()).unwrap();
    assert_eq!(cn.len(), 2, "去掉 HTML 标签后被打断的「星辰」也应命中");
    assert!(cn.iter().all(|m| m.chapter_index == 0), "无章节标记的 txt 应全在第 0 章");

    // 空关键词 → 直接零命中（不报错）
    assert!(search_in_novel(p.to_string_lossy().into_owned(), String::new())
        .unwrap()
        .is_empty());
    // 未命中 → 空列表
    assert!(search_in_novel(p.to_string_lossy().into_owned(), "绝不存在词".to_string())
        .unwrap()
        .is_empty());
}

#[test]
fn search_in_novel_error_branches() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_err");
    // 文件不存在
    assert!(search_in_novel(
        dir.join("查无此书.txt").to_string_lossy().into_owned(),
        "任意".to_string()
    )
    .is_err());
    // 无扩展名
    let noext = dir.join("无扩展名");
    write_text(&noext, "一些文字");
    assert_eq!(
        search_in_novel(noext.to_string_lossy().into_owned(), "词".to_string()).unwrap_err(),
        "Invalid file extension"
    );
    // 不支持的扩展名（内容读取阶段就会失败）
    let chm = dir.join("假书.chm");
    write_text(&chm, "ITSF 伪装文件");
    assert!(search_in_novel(chm.to_string_lossy().into_owned(), "词".to_string()).is_err());
}

#[test]
fn search_in_novel_epub_matches_right_chapter() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_epub");
    let p = write_minimal_epub(&dir, "epub检索", "风起于青萍之末。", "青萍之末风止。");
    // epub 走「按需加载 + 去标签」分支
    let hits = search_in_novel(p.to_string_lossy().into_owned(), "青萍".to_string()).unwrap();
    assert_eq!(hits.len(), 2, "两章各命中一次");
    assert_eq!(hits[0].chapter_index, 0);
    assert_eq!(hits[1].chapter_index, 1);
    assert!(!hits[0].snippet.contains("<p>"), "片段里的 HTML 标签应已被剥掉");
    assert!(hits[0].snippet.contains("青萍"));
}

#[test]
fn search_in_all_novels_ranks_by_hits_and_skips_broken_entries() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_all");
    let many = write_novel_txt(&dir, "多命中", "潮水 潮水 潮水。", "退潮。");
    let one = write_novel_txt(&dir, "单命中", "一次潮水。", "别的字。");
    let broken = write_novel_txt(&dir, "文件丢失", "潮水。", "退潮。");
    let nm = add_single_novel(&many);
    let no = add_single_novel(&one);
    let nb = add_single_novel(&broken);
    std::fs::remove_file(&broken).unwrap();

    let results = search_in_all_novels("潮水".to_string(), None).unwrap();
    assert_eq!(results.len(), 2, "解析失败的条目应被跳过而不是中断搜索");
    assert_eq!(results[0].novel.id, nm.id, "命中数多的必须排在前");
    assert!(results[0].match_count > results[1].match_count);
    assert_eq!(results[1].novel.id, no.id);
    assert_eq!(results[0].novel.file_path, many.to_string_lossy());
    assert!(!results.iter().any(|r| r.novel.id == nb.id));
    // 整库搜索也必须落盘去标签文本缓存，否则下次搜索/展开概览仍要逐本重新解析
    for path in [&many, &one] {
        let cache_dir = crate::book_disk_cache::cache_dir_for_path(path)
            .expect("应创建单本书缓存目录");
        assert!(
            cache_dir.join(crate::book_disk_cache::SEARCH_TEXT_FILE).is_file(),
            "整库搜索后应生成 search_text.json: {}",
            cache_dir.display()
        );
    }

    // 空关键词 / 全库无命中 → 空结果
    assert!(search_in_all_novels(String::new(), None).unwrap().is_empty());
    assert!(search_in_all_novels("全库都不会有的词".to_string(), None)
        .unwrap()
        .is_empty());
    assert_eq!(get_all_novels().unwrap().len(), 3, "搜索不应改变库内容");
}

#[test]
fn search_in_all_novels_batched_reports_progress() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_batch");
    let a = write_novel_txt(&dir, "批次甲", "灯塔 灯塔。", "无。");
    let b = write_novel_txt(&dir, "批次乙", "一座灯塔。", "无。");
    add_single_novel(&a);
    add_single_novel(&b);

    let batches = search_in_all_novels_batched("灯塔".to_string(), 1, None).unwrap();
    assert_eq!(batches.len(), 2, "两本书按批大小 1 应分两批");
    assert_eq!(batches[0].total, 2);
    assert_eq!(batches[0].completed, 1);
    assert!(!batches[0].is_finished);
    assert_eq!(batches[0].results.len(), 1);
    assert_eq!(batches[0].results[0].match_count, 2);
    assert_eq!(batches[1].completed, 2);
    assert!(batches[1].is_finished);
    assert_eq!(batches[1].results[0].match_count, 1);

    // 批大小大于总数 → 单批完成
    let single = search_in_all_novels_batched("灯塔".to_string(), 50, None).unwrap();
    assert_eq!(single.len(), 1);
    assert!(single[0].is_finished);
    assert_eq!(single[0].completed, 2);

    // 空关键词 → 不产生任何批次
    assert!(search_in_all_novels_batched(String::new(), 1, None)
        .unwrap()
        .is_empty());

    // 未命中的关键词 → 有批次但结果为空
    let none =
        search_in_all_novels_batched("不可能存在的词".to_string(), 50, None).unwrap();
    assert_eq!(none.len(), 1);
    assert!(none[0].results.is_empty());
    assert!(none[0].is_finished);
}

#[test]
fn search_by_folder_only_scans_folder_and_root_searches_all() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_folder");
    let in_folder = write_novel_txt(&dir, "夹内", "灯塔在夹内。", "无。");
    let root = write_novel_txt(&dir, "根目录", "灯塔在根目录。", "无。");
    let n_in = add_single_novel(&in_folder);
    let n_root = add_single_novel(&root);
    let folder = crate::api::create_folder("专题".to_string()).unwrap();
    assert!(crate::api::move_novel_to_folder(n_in.id.clone(), Some(folder.id.clone())).unwrap());

    let root_results = search_in_all_novels("灯塔".to_string(), None).unwrap();
    assert_eq!(root_results.len(), 2, "根目录搜索应覆盖全书库");

    let scoped = search_in_all_novels("灯塔".to_string(), Some(folder.id.clone())).unwrap();
    assert_eq!(scoped.len(), 1, "按文件夹搜索只返回夹内书籍");
    assert_eq!(scoped[0].novel.id, n_in.id);

    let scoped_batches =
        search_in_all_novels_batched("灯塔".to_string(), 1, Some(folder.id.clone())).unwrap();
    assert_eq!(scoped_batches.len(), 1);
    assert_eq!(scoped_batches[0].total, 1);
    assert!(scoped_batches[0].is_finished);
    assert_eq!(scoped_batches[0].results.len(), 1);
    assert_eq!(scoped_batches[0].results[0].novel.id, n_in.id);
    assert_ne!(scoped_batches[0].results[0].novel.id, n_root.id);

    // 不存在的文件夹 → 空结果，不退化成全库搜索
    let missing = search_in_all_novels("灯塔".to_string(), Some("folder_missing".to_string()))
        .unwrap();
    assert!(missing.is_empty());
    assert!(search_in_all_novels_batched("灯塔".to_string(), 1, Some("folder_missing".to_string()))
        .unwrap()
        .is_empty());
}

#[test]
fn search_novels_by_title_fuzzy_ranks_and_respects_folder_scope() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_title");
    // 标题由文件名推导：覆盖精确/前缀/包含/按序子序列与归一化忽略标点
    let exact = write_novel_txt(&dir, "斗罗大陆", "一", "二");
    let prefix = write_novel_txt(&dir, "斗罗大陆外传", "一", "二");
    let contains = write_novel_txt(&dir, "续·斗罗大陆", "一", "二");
    let fuzzy = write_novel_txt(&dir, "我在综漫世界混迹乐园1-837", "一", "二");
    let other = write_novel_txt(&dir, "无关之书", "一", "二");
    let n_exact = add_single_novel(&exact);
    let n_prefix = add_single_novel(&prefix);
    let n_contains = add_single_novel(&contains);
    let n_fuzzy = add_single_novel(&fuzzy);
    add_single_novel(&other);

    let hits = search_novels_by_title("斗罗大陆".to_string(), None).unwrap();
    let ids: Vec<&str> = hits.iter().map(|n| n.id.as_str()).collect();
    assert_eq!(ids[0], n_exact.id, "完全相等应排最前");
    assert_eq!(ids[1], n_prefix.id, "前缀匹配次之");
    assert_eq!(ids[2], n_contains.id, "连续包含排第三");
    assert_eq!(hits.len(), 3, "无关书名不应命中");

    let fuzzy_hits =
        search_novels_by_title("综漫乐园".to_string(), None).unwrap();
    assert_eq!(fuzzy_hits.len(), 1, "按序子序列应命中长书名");
    assert_eq!(fuzzy_hits[0].id, n_fuzzy.id);

    let normalized =
        search_novels_by_title(" 续·斗罗大陆 ".to_string(), None).unwrap();
    assert_eq!(normalized.len(), 1, "空白/标点应被归一化忽略");
    assert_eq!(normalized[0].id, n_contains.id);

    // 单字不走宽松子序列：'斗罗' 的任一字只在对应书名里连续出现
    assert!(search_novels_by_title("乐".to_string(), None)
        .unwrap()
        .iter()
        .any(|n| n.id == n_fuzzy.id));

    // 文件夹范围：仅命中夹内子树；不存在的文件夹返回空
    let folder = crate::api::create_folder("专题".to_string()).unwrap();
    assert!(crate::api::move_novel_to_folder(
        n_fuzzy.id.clone(),
        Some(folder.id.clone())
    )
    .unwrap());
    let scoped = search_novels_by_title(
        "综漫乐园".to_string(),
        Some(folder.id.clone()),
    )
    .unwrap();
    assert_eq!(scoped.len(), 1);
    assert_eq!(scoped[0].id, n_fuzzy.id);
    assert!(search_novels_by_title(
        "斗罗大陆".to_string(),
        Some(folder.id.clone())
    )
    .unwrap()
    .is_empty(), "夹内搜索不应返回夹外书籍");
    assert!(search_novels_by_title(
        "斗罗大陆".to_string(),
        Some("folder_missing".to_string())
    )
    .unwrap()
    .is_empty());
    assert!(search_novels_by_title("   ".to_string(), None)
        .unwrap()
        .is_empty());
}

#[test]
fn search_in_novel_returns_all_matches_without_total_or_chapter_cap() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_no_cap");
    // 单章 TXT 超过旧上限 2000 处命中，仍应全部返回
    let body = "剑".repeat(2100);
    let p = write_plain_txt(&dir, "无上限", &body);

    let matches = search_in_novel(p.to_string_lossy().into_owned(), "剑".to_string()).unwrap();
    assert_eq!(matches.len(), 2100, "不应再限制单章 200 或总数 2000 条命中");
    assert_eq!(matches.first().unwrap().position, 0);
    assert_eq!(matches.last().unwrap().position, 2099);
}

#[test]
fn cancel_search_sets_flag_and_next_run_resets_it() {
    let _serial = lock_db_test_serial();
    assert_db_isolated();
    reset_library_state();

    let dir = case_dir("search_cancel");
    let a = write_novel_txt(&dir, "可取消", "灯塔在夜里。", "无。");
    add_single_novel(&a);

    // 取消 → 置位全局标志
    cancel_search().unwrap();
    assert!(*get_search_cancelled().lock().unwrap(), "cancel_search 应置位取消标志");

    // 批量搜索入口会先复位标志，因此仍能完整跑完
    let batches = search_in_all_novels_batched("灯塔".to_string(), 1, None).unwrap();
    assert_eq!(batches.len(), 1);
    assert!(batches[0].is_finished);
    assert_eq!(batches[0].results.len(), 1);
    assert!(
        !*get_search_cancelled().lock().unwrap(),
        "入口复位后标志应为 false（否则后续搜索会被永久取消）"
    );

    // 置位后立刻再取消一次也应保持幂等成功
    cancel_search().unwrap();
    cancel_search().unwrap();
    assert!(*get_search_cancelled().lock().unwrap());
    // 收尾：清掉标志，避免影响其它用例
    cancel_search_reset_for_tests();
}

/// 用例收尾：把取消标志复位，防止污染同进程后续用例
fn cancel_search_reset_for_tests() {
    let mut flag = get_search_cancelled().lock().unwrap();
    *flag = false;
}
