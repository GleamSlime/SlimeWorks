    use super::super::test_env::*;
    use super::*;
    use crate::api::{
        create_folder, move_novel_to_folder, update_novel_author, update_novel_tags,
        update_reading_progress,
    };
    use crate::types::NovelFormat;
    use chrono::{TimeZone, Utc};

    /// 构造 UTC 时间戳。
    fn ts(secs: i64) -> chrono::DateTime<Utc> {
        Utc.timestamp_opt(secs, 0).single().expect("合法时间戳")
    }

    /// 构造推荐测试用书籍元数据。
    fn book(
        id: &str,
        title: &str,
        author: Option<&str>,
        tags: &[&str],
        folder_id: Option<&str>,
        progress: f32,
        last_read_at: Option<chrono::DateTime<Utc>>,
    ) -> NovelMetadata {
        NovelMetadata {
            id: id.to_string(),
            title: title.to_string(),
            author: author.map(str::to_string),
            file_path: format!("/books/{}.txt", id),
            format: NovelFormat::Txt,
            file_size: 1024,
            modified_at: ts(0),
            is_favorite: false,
            tags: tags.iter().map(|tag| tag.to_string()).collect(),
            added_at: ts(0),
            progress,
            current_chapter_id: None,
            last_read_at,
            cover_path: None,
            folder_id: folder_id.map(str::to_string),
            custom_order: None,
            notes: None,
        }
    }

    /// 提取分页结果中的书籍 id 列表。
    fn titles(page: &RecommendationPage) -> Vec<String> {
        page.items.iter().map(|item| item.novel_id.clone()).collect()
    }

    #[test]
    fn empty_library_no_seeds_and_sparse_features_return_empty() {
        let mut state = RecommendationState::default();
        let empty: Vec<NovelMetadata> = Vec::new();
        let page = recommend_page_with_state(&empty, 0, 10, &mut state, 1, 1);
        assert!(page.items.is_empty());
        assert_eq!(page.total, 0);
        assert!(!page.has_more);

        // 有书但没有阅读历史：不能凭空推荐。
        let library = vec![book("a", "星落之城", Some("迟野"), &["科幻"], None, 0.0, None)];
        let page = recommend_page_with_state(&library, 0, 10, &mut state, 2, 2);
        assert!(page.items.is_empty());

        // 有种子但全书没有任何可用特征：返回空而不是随机推荐。
        let library = vec![
            book("seed", "", None, &[], None, 0.3, Some(ts(100))),
            book("other", "", None, &[], None, 0.1, None),
        ];
        let page = recommend_page_with_state(&library, 0, 10, &mut state, 3, 3);
        assert!(page.items.is_empty());
    }

    #[test]
    fn tag_author_folder_and_title_signals_work_and_candidate_is_deduped() {
        let mut state = RecommendationState::default();
        let library = vec![
            book(
                "seed",
                "星落之城",
                Some("迟野"),
                &["科幻", "奇幻"],
                Some("folder-a"),
                0.4,
                Some(ts(1000)),
            ),
            book(
                "tag-match",
                "无关名字",
                None,
                &["科幻"],
                None,
                0.1,
                None,
            ),
            book(
                "author-match",
                "另一本书",
                Some(" 迟野 "),
                &[],
                None,
                0.1,
                None,
            ),
            book(
                "folder-match",
                "同夹书",
                None,
                &[],
                Some("folder-a"),
                0.1,
                None,
            ),
            book(
                "title-match",
                "星落之城外传",
                None,
                &[],
                None,
                0.1,
                None,
            ),
            book(
                "unrelated",
                "完全无关",
                Some("别人"),
                &["历史"],
                Some("folder-b"),
                0.1,
                None,
            ),
        ];
        let page = recommend_page_with_state(&library, 0, 20, &mut state, 10, 10);
        let ids = titles(&page);
        assert!(!ids.contains(&"seed".to_string()), "种子书必须排除");
        assert!(!ids.contains(&"unrelated".to_string()));
        assert_eq!(ids.len(), 4, "每本候选只出现一次: {:?}", ids);
        assert_eq!(
            ids.iter().filter(|id| id.as_str() == "tag-match").count(),
            1
        );

        let reason_of = |id: &str| {
            page.items
                .iter()
                .find(|item| item.novel_id == id)
                .map(|item| item.reason.clone())
                .unwrap_or_default()
        };
        assert!(reason_of("tag-match").starts_with("相似标签"));
        assert_eq!(reason_of("author-match"), "同作者");
        assert_eq!(reason_of("folder-match"), "同文件夹");
        assert_eq!(reason_of("title-match"), "标题相似");
        for item in &page.items {
            assert!(item.score > 0.0);
        }
    }

    #[test]
    fn finished_books_are_downweighted_but_still_present() {
        let mut state = RecommendationState::default();
        let library = vec![
            book("seed", "星际远航", Some("甲"), &["科幻"], None, 0.2, Some(ts(1000))),
            book("unfinished", "星际远航 上", None, &["科幻"], None, 0.5, None),
            book("finished", "星际远航 下", None, &["科幻"], None, 1.0, None),
        ];
        let page = recommend_page_with_state(&library, 0, 20, &mut state, 20, 20);
        let unfinished = page
            .items
            .iter()
            .find(|item| item.novel_id == "unfinished")
            .expect("未读完候选应存在");
        let finished = page
            .items
            .iter()
            .find(|item| item.novel_id == "finished")
            .expect("已读完候选降权后仍应保留");
        assert!(finished.score < unfinished.score);
        assert_eq!(titles(&page)[0], "unfinished");
    }

    #[test]
    fn pagination_is_stable_complete_and_has_no_duplicates() {
        let mut library = vec![book(
            "seed",
            "种子书",
            Some("作者"),
            &["科幻"],
            Some("f"),
            0.3,
            Some(ts(1000)),
        )];
        for i in 0..23 {
            library.push(book(
                &format!("cand-{:02}", i),
                "候选书",
                None,
                &["科幻"],
                None,
                0.1,
                None,
            ));
        }
        let mut state = RecommendationState::default();
        let all = recommend_page_with_state(&library, 0, 50, &mut state, 30, 30);
        assert_eq!(all.total, 23);
        assert!(!all.has_more);

        let mut collected: Vec<String> = Vec::new();
        let mut offset = 0usize;
        loop {
            let page = recommend_page_with_state(&library, offset, 7, &mut state, 30, 30);
            assert_eq!(page.total, 23);
            collected.extend(titles(&page));
            if !page.has_more {
                break;
            }
            offset += page.limit;
        }
        assert_eq!(collected, titles(&all), "分页拼接必须与完整排序一致");
        let mut unique = collected.clone();
        unique.sort();
        unique.dedup();
        assert_eq!(unique.len(), collected.len(), "翻页不得重复");
        assert_eq!(unique.len(), 23, "翻页不得遗漏");

        // 越界 offset 返回空页且没有更多。
        let beyond = recommend_page_with_state(&library, 999, 10, &mut state, 30, 30);
        assert!(beyond.items.is_empty());
        assert!(!beyond.has_more);
        assert_eq!(beyond.total, 23);
    }

    #[test]
    fn duplicate_book_ids_are_deduped_keeping_stable_order() {
        let mut state = RecommendationState::default();
        let library = vec![
            book("seed", "种子书", Some("作者"), &["科幻"], None, 0.3, Some(ts(1000))),
            book("dup", "重复候选一", Some("作者"), &["科幻"], None, 0.1, None),
            book("dup", "重复候选二", Some("作者"), &["科幻"], None, 0.1, None),
            book("other", "其他候选", None, &["科幻"], None, 0.1, None),
        ];
        let page = recommend_page_with_state(&library, 0, 10, &mut state, 40, 40);
        let ids = titles(&page);
        assert_eq!(
            ids.iter().filter(|id| id.as_str() == "dup").count(),
            1,
            "相同书籍 ID 只能出现一次"
        );
        assert!(ids.contains(&"other".to_string()), "去重不得丢掉其他候选");
        assert_eq!(page.total, ids.len());
    }

    #[test]
    fn cache_key_tracks_revision_and_seed_signature() {
        let mut state = RecommendationState::default();
        let library_a = vec![
            book("seed", "种子", None, &["甲"], None, 0.2, Some(ts(1000))),
            book("cand-a", "甲书", None, &["甲"], None, 0.1, None),
            book("cand-b", "乙书", None, &["乙"], None, 0.1, None),
        ];
        let first = recommend_page_with_state(&library_a, 0, 10, &mut state, 1, 1);
        assert_eq!(titles(&first), vec!["cand-a".to_string()]);

        // 相同 revision 下即便底层内容变了也复用缓存（真实写入必须 bump revision）。
        let library_b = vec![
            book("seed", "种子", None, &["乙"], None, 0.2, Some(ts(1000))),
            book("cand-a", "甲书", None, &["甲"], None, 0.1, None),
            book("cand-b", "乙书", None, &["乙"], None, 0.1, None),
        ];
        let cached = recommend_page_with_state(&library_b, 0, 10, &mut state, 1, 1);
        assert_eq!(titles(&cached), vec!["cand-a".to_string()]);

        // 库 revision 变化 + 结构 revision 变化后应重建索引并重新排序。
        let rebuilt = recommend_page_with_state(&library_b, 0, 10, &mut state, 2, 2);
        assert_eq!(titles(&rebuilt), vec!["cand-b".to_string()]);

        // 同一库、同一 revision 下改种子签名（最近阅读顺序变化）也要重新排序。
        let library_d = vec![
            book("seed-a", "甲种", None, &["甲"], None, 0.1, Some(ts(2000))),
            book("seed-b", "乙种", None, &["乙"], None, 0.1, Some(ts(1000))),
            book("cand-a", "甲选", None, &["甲"], None, 0.1, None),
            book("cand-b", "乙选", None, &["乙"], None, 0.1, None),
        ];
        let before_swap = recommend_page_with_state(&library_d, 0, 10, &mut state, 3, 3);
        assert_eq!(titles(&before_swap)[0], "cand-a");
        let mut library_e = library_d.clone();
        library_e[1].last_read_at = Some(ts(3000));
        let after_swap = recommend_page_with_state(&library_e, 0, 10, &mut state, 3, 3);
        assert_eq!(titles(&after_swap)[0], "cand-b");
    }

    #[test]
    fn mutations_invalidate_ranking_and_index_on_real_library() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();
        reset_recommendation_cache();

        let dir = case_dir("recommend_invalidation");
        let seed_path = write_novel_txt(&dir, "推荐种子", "甲。", "乙。");
        let tag_path = write_novel_txt(&dir, "标签候选", "甲。", "乙。");
        let author_path = write_novel_txt(&dir, "作者候选", "甲。", "乙。");
        let folder_path = write_novel_txt(&dir, "同夹候选", "甲。", "乙。");
        let seed = add_single_novel(&seed_path);
        let tag_cand = add_single_novel(&tag_path);
        let author_cand = add_single_novel(&author_path);
        let folder_cand = add_single_novel(&folder_path);

        update_novel_tags(seed.id.clone(), vec!["科幻".to_string()]).unwrap();
        update_novel_tags(tag_cand.id.clone(), vec!["科幻".to_string()]).unwrap();
        update_reading_progress(seed.id.clone(), 0.2).unwrap();
        let first = get_novel_recommendations_page(0, 10).unwrap();
        assert_eq!(titles(&first), vec![tag_cand.id.clone()]);

        // 改标签：必须让旧索引失效，不再推荐 tag_cand。
        update_novel_tags(tag_cand.id.clone(), vec!["历史".to_string()]).unwrap();
        let after_tag_change = get_novel_recommendations_page(0, 10).unwrap();
        assert!(titles(&after_tag_change).is_empty());

        // 改作者：作者相同进入推荐。
        update_novel_author(seed.id.clone(), "同一作者".to_string()).unwrap();
        update_novel_author(author_cand.id.clone(), "同一作者".to_string()).unwrap();
        let after_author = get_novel_recommendations_page(0, 10).unwrap();
        assert_eq!(titles(&after_author), vec![author_cand.id.clone()]);

        // 移动文件夹：同文件夹进入推荐。
        let folder = create_folder("同夹".to_string()).unwrap();
        move_novel_to_folder(seed.id.clone(), Some(folder.id.clone())).unwrap();
        move_novel_to_folder(folder_cand.id.clone(), Some(folder.id.clone())).unwrap();
        let after_folder = get_novel_recommendations_page(0, 10).unwrap();
        let ids = titles(&after_folder);
        assert!(ids.contains(&author_cand.id));
        assert!(ids.contains(&folder_cand.id));

        // 读新书改变最近阅读种子：原种子被挤到后面，新书本身不能出现在推荐里。
        update_reading_progress(folder_cand.id.clone(), 0.1).unwrap();
        let after_read = get_novel_recommendations_page(0, 10).unwrap();
        assert!(!titles(&after_read).contains(&folder_cand.id));

        // 库清空后推荐为空。
        reset_library_state();
        let cleared = get_novel_recommendations_page(0, 10).unwrap();
        assert!(cleared.items.is_empty());
        assert_eq!(cleared.total, 0);
    }

    #[test]
    fn cached_seeds_match_uncached_recommendation() {
        let library = vec![
            book("seed_a", "种子甲", Some("作者"), &["科幻"], None, 0.2, Some(ts(100))),
            book("cand_b", "候选乙", Some("作者"), &["科幻"], None, 0.0, None),
            book("cand_c", "候选丙", Some("作者"), &["科幻"], None, 0.0, None),
        ];
        let revision = 5;
        let indices = collect_seed_indices(&library);
        let signature = seed_signature(&library, &indices);
        let cached = CachedSeeds {
            library_revision: revision,
            indices,
            signature,
        };
        let mut cached_state = RecommendationState::default();
        let cached_page = recommend_page_with_state_seeded(
            &library,
            0,
            10,
            &mut cached_state,
            revision,
            revision,
            Some(&cached),
        );
        let mut plain_state = RecommendationState::default();
        let plain_page =
            recommend_page_with_state(&library, 0, 10, &mut plain_state, revision, revision);
        assert_eq!(
            serde_json::to_string(&cached_page).unwrap(),
            serde_json::to_string(&plain_page).unwrap()
        );
        assert!(!cached_page.items.is_empty());
    }

    #[test]
    fn page_limits_are_clamped_and_json_matches_struct() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();
        reset_recommendation_cache();

        let dir = case_dir("recommend_json");
        let seed_path = write_novel_txt(&dir, "JSON 种子", "甲。", "乙。");
        let seed = add_single_novel(&seed_path);
        update_novel_tags(seed.id.clone(), vec!["科幻".to_string()]).unwrap();
        update_reading_progress(seed.id.clone(), 0.2).unwrap();

        let page = get_novel_recommendations_page(0, 0).unwrap();
        assert_eq!(page.limit, 1, "limit=0 应被夹紧到 1，避免无效查询");
        let page = get_novel_recommendations_page(0, 999).unwrap();
        assert_eq!(page.limit, MAX_RECOMMEND_LIMIT);

        let json = get_novel_recommendations_json(0, 10).unwrap();
        let parsed: RecommendationPage = serde_json::from_str(&json).unwrap();
        assert_eq!(parsed.offset, 0);
        assert_eq!(parsed.limit, 10);
    }
