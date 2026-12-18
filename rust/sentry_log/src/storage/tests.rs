    use super::*;

    /// 用例临时库守卫：持有存储并连带其专属子目录，用例结束（含 panic）时
    /// 随 Drop 删除本子目录，实现「写入后删除、跑完归零」
    struct TempStorage {
        case_dir: std::path::PathBuf,
        storage: SentryLogStorage,
    }
    impl std::ops::Deref for TempStorage {
        type Target = SentryLogStorage;
        fn deref(&self) -> &SentryLogStorage {
            &self.storage
        }
    }
    impl Drop for TempStorage {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.case_dir);
            // 根目录仅在已空（所有用例都归零）时删除，绝不误伤并发用例
            if let Some(root) = self.case_dir.parent() {
                let _ = std::fs::remove_dir(root);
            }
        }
    }

    fn create_temp_storage() -> TempStorage {
        // 每个用例独占一个 uuid 子目录（并发用例互不干扰），结束即删
        let case_dir = std::env::temp_dir().join(format!(
            "sentry_log_test/{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&case_dir).ok();
        let db_path = case_dir.join("test.db");
        TempStorage {
            storage: SentryLogStorage::new(&db_path).unwrap(),
            case_dir,
        }
    }

    fn create_test_event(event_id: &str, level: SentryLevel, message: &str) -> SentryEvent {
        SentryEvent {
            event_id: event_id.to_string(),
            message: Some(message.to_string()),
            level: Some(level),
            timestamp: Some("2024-01-01T00:00:00Z".to_string()),
            platform: Some("javascript".to_string()),
            environment: Some("production".to_string()),
            ..Default::default()
        }
    }

    #[test]
    fn test_store_and_query_event() {
        let storage = create_temp_storage();
        let event = create_test_event("test123", SentryLevel::error, "测试事件");
        storage.store_event("1", &event).unwrap();

        let filter = SentryLogFilter {
            project_id: Some("1".to_string()),
            ..Default::default()
        };
        let result = storage.query_events(&filter).unwrap();
        assert_eq!(result.total, 1);
        assert_eq!(result.events[0].event_id, "test123");
        assert_eq!(result.events[0].message.as_deref(), Some("测试事件"));
    }

    #[test]
    fn test_query_filter_by_level() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("e1", SentryLevel::error, "错误消息"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e2", SentryLevel::warning, "警告消息"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e3", SentryLevel::info, "信息消息"),
            )
            .unwrap();

        let filter_error = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            level: Some(SentryLevel::error),
            ..Default::default()
        };
        let result_error = storage.query_events(&filter_error).unwrap();
        assert_eq!(result_error.total, 1);
        assert_eq!(result_error.events[0].event_id, "e1");

        let filter_warning = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            level: Some(SentryLevel::warning),
            ..Default::default()
        };
        let result_warning = storage.query_events(&filter_warning).unwrap();
        assert_eq!(result_warning.total, 1);
        assert_eq!(result_warning.events[0].event_id, "e2");
    }

    #[test]
    fn test_query_filter_by_environment() {
        let storage = create_temp_storage();
        let mut event_prod = create_test_event("e1", SentryLevel::error, "生产环境错误");
        event_prod.environment = Some("production".to_string());
        storage.store_event("proj1", &event_prod).unwrap();

        let mut event_dev = create_test_event("e2", SentryLevel::error, "开发环境错误");
        event_dev.environment = Some("development".to_string());
        storage.store_event("proj1", &event_dev).unwrap();

        let filter_prod = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            environment: Some("production".to_string()),
            ..Default::default()
        };
        let result_prod = storage.query_events(&filter_prod).unwrap();
        assert_eq!(result_prod.total, 1);
        assert_eq!(
            result_prod.events[0].environment.as_deref(),
            Some("production")
        );

        let filter_dev = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            environment: Some("development".to_string()),
            ..Default::default()
        };
        let result_dev = storage.query_events(&filter_dev).unwrap();
        assert_eq!(result_dev.total, 1);
        assert_eq!(
            result_dev.events[0].environment.as_deref(),
            Some("development")
        );
    }

    #[test]
    fn test_query_filter_by_query_string() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("e1", SentryLevel::error, "数据库连接失败"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e2", SentryLevel::error, "用户认证成功"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e3", SentryLevel::warning, "网络延迟较高"),
            )
            .unwrap();

        let filter_db = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            query: Some("数据库".to_string()),
            ..Default::default()
        };
        let result_db = storage.query_events(&filter_db).unwrap();
        assert_eq!(result_db.total, 1);
        assert_eq!(result_db.events[0].event_id, "e1");

        let filter_user = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            query: Some("用户".to_string()),
            ..Default::default()
        };
        let result_user = storage.query_events(&filter_user).unwrap();
        assert_eq!(result_user.total, 1);
        assert_eq!(result_user.events[0].event_id, "e2");
    }

    #[test]
    fn test_delete_event() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("e1", SentryLevel::error, "待删除事件"),
            )
            .unwrap();

        let filter = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            ..Default::default()
        };
        assert_eq!(storage.query_events(&filter).unwrap().total, 1);

        let deleted = storage.delete_event("e1").unwrap();
        assert!(deleted);
        assert_eq!(storage.query_events(&filter).unwrap().total, 0);

        let not_found = storage.delete_event("nonexistent").unwrap();
        assert!(!not_found);
    }

    #[test]
    fn test_batch_delete_events() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("e1", SentryLevel::error, "事件1"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e2", SentryLevel::warning, "事件2"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e3", SentryLevel::info, "事件3"),
            )
            .unwrap();

        let count = storage
            .delete_events(&["e1".to_string(), "e3".to_string()])
            .unwrap();
        assert_eq!(count, 2);

        let filter = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            ..Default::default()
        };
        assert_eq!(storage.query_events(&filter).unwrap().total, 1);
        assert_eq!(
            storage.query_events(&filter).unwrap().events[0].event_id,
            "e2"
        );
    }

    #[test]
    fn test_get_projects() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "project-a",
                &create_test_event("e1", SentryLevel::error, "A项目事件"),
            )
            .unwrap();
        storage
            .store_event(
                "project-b",
                &create_test_event("e2", SentryLevel::warning, "B项目事件"),
            )
            .unwrap();

        let projects = storage.get_projects().unwrap();
        assert_eq!(projects.len(), 2);

        let project_ids: Vec<&str> = projects.iter().map(|p| p.id.as_str()).collect();
        assert!(project_ids.contains(&"project-a"));
        assert!(project_ids.contains(&"project-b"));
    }

    #[test]
    fn test_update_project_name() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("e1", SentryLevel::error, "初始事件"),
            )
            .unwrap();

        let projects_before = storage.get_projects().unwrap();
        let project_before = projects_before.iter().find(|p| p.id == "proj1").unwrap();
        assert_eq!(project_before.name, "项目 proj1");

        storage
            .update_project_name("proj1", "生产环境项目")
            .unwrap();

        let projects_after = storage.get_projects().unwrap();
        let project_after = projects_after.iter().find(|p| p.id == "proj1").unwrap();
        assert_eq!(project_after.name, "生产环境项目");
    }

    #[test]
    fn test_get_stats() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("e1", SentryLevel::error, "错误1"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e2", SentryLevel::error, "错误2"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e3", SentryLevel::warning, "警告1"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e4", SentryLevel::info, "信息1"),
            )
            .unwrap();

        let stats = storage.get_stats().unwrap();
        assert_eq!(stats.total_events, 4);
        assert_eq!(stats.level_counts.len(), 3);

        let error_count = stats
            .level_counts
            .iter()
            .find(|lc| lc.level == "error")
            .map(|lc| lc.count)
            .unwrap_or(0);
        assert_eq!(error_count, 2);
    }

    #[test]
    fn test_export_events_json() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("e1", SentryLevel::error, "导出测试事件"),
            )
            .unwrap();

        let filter = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            ..Default::default()
        };
        let json = storage.export_events_json(&filter).unwrap();
        assert!(json.contains("导出测试事件"));
        assert!(json.contains("e1"));

        let parsed: Vec<SentryEvent> = serde_json::from_str(&json).unwrap();
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].event_id, "e1");
    }

    #[test]
    fn test_clear_project_events() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("e1", SentryLevel::error, "事件1"),
            )
            .unwrap();
        storage
            .store_event(
                "proj1",
                &create_test_event("e2", SentryLevel::warning, "事件2"),
            )
            .unwrap();
        storage
            .store_event(
                "proj2",
                &create_test_event("e3", SentryLevel::info, "其他项目事件"),
            )
            .unwrap();

        let cleared = storage.clear_project_events("proj1").unwrap();
        assert_eq!(cleared, 2);

        let proj1_filter = SentryLogFilter {
            project_id: Some("proj1".to_string()),
            ..Default::default()
        };
        assert_eq!(storage.query_events(&proj1_filter).unwrap().total, 0);

        let proj2_filter = SentryLogFilter {
            project_id: Some("proj2".to_string()),
            ..Default::default()
        };
        assert_eq!(storage.query_events(&proj2_filter).unwrap().total, 1);
    }

    #[test]
    fn test_get_event() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj1",
                &create_test_event("found-event", SentryLevel::fatal, "致命错误"),
            )
            .unwrap();

        let found = storage.get_event("found-event").unwrap();
        assert!(found.is_some());
        assert_eq!(found.unwrap().event_id, "found-event");

        let not_found = storage.get_event("nonexistent").unwrap();
        assert!(not_found.is_none());
    }

    #[test]
    fn test_multi_project_isolation() {
        let storage = create_temp_storage();
        storage
            .store_event(
                "proj-a",
                &create_test_event("a1", SentryLevel::error, "A项目错误"),
            )
            .unwrap();
        storage
            .store_event(
                "proj-b",
                &create_test_event("b1", SentryLevel::warning, "B项目警告"),
            )
            .unwrap();

        let filter_a = SentryLogFilter {
            project_id: Some("proj-a".to_string()),
            ..Default::default()
        };
        let filter_b = SentryLogFilter {
            project_id: Some("proj-b".to_string()),
            ..Default::default()
        };

        assert_eq!(storage.query_events(&filter_a).unwrap().total, 1);
        assert_eq!(storage.query_events(&filter_b).unwrap().total, 1);

        let stats = storage.get_stats().unwrap();
        assert_eq!(stats.total_events, 2);
        assert_eq!(stats.projects.len(), 2);
    }

    // ==== 性能审计 #2 新增验收用例 ====

    /// 生成带互异时间戳的事件（id 与时间戳一一对应，便于断言排序）
    fn timed_event(seq: usize) -> SentryEvent {
        SentryEvent {
            event_id: format!("evt{seq:04}"),
            message: Some(format!("事件 {seq}")),
            level: Some(SentryLevel::error),
            timestamp: Some(format!("2024-06-01T00:00:{seq:02}Z")),
            ..Default::default()
        }
    }

    /// 真分页探针：把「不在请求页内」的事件正文直接写坏成非法 JSON。
    /// 旧实现每页都全表反序列化，坏行会被静默跳过导致 total 缩水；
    /// 新实现 total 数索引行、只反序列化页内事件，坏行根本不会被读到。
    #[test]
    fn test_true_pagination_does_not_deserialize_offpage_events() {
        let storage = create_temp_storage();
        // 60 条互异时间戳：evt0059 最新
        for seq in 0..60 {
            storage.store_event("proj1", &timed_event(seq)).unwrap();
        }
        // 直接改底层事件表：把最旧 55 条正文写坏（索引/元数据不动）
        {
            let write_txn = storage.db.begin_write().unwrap();
            {
                let mut events = write_txn.open_table(EVENTS_TABLE).unwrap();
                for seq in 0..55 {
                    events
                        .insert(format!("evt{seq:04}").as_str(), "这不是JSON{{{")
                        .unwrap();
                }
            }
            write_txn.commit().unwrap();
        }

        let result = storage
            .query_events(&SentryLogFilter {
                project_id: Some("proj1".to_string()),
                offset: 0,
                limit: 5,
                ..Default::default()
            })
            .unwrap();
        // total 必须仍是 60（旧实现会只剩 5），且只取到最新 5 条完整事件
        assert_eq!(result.total, 60, "total 应由索引计数，不依赖页外事件正文");
        let ids: Vec<&str> = result.events.iter().map(|e| e.event_id.as_str()).collect();
        assert_eq!(ids, vec!["evt0059", "evt0058", "evt0057", "evt0056", "evt0055"]);
    }

    /// 翻页遍历：offset/limit 语义与旧版一致（时间倒序、total 恒定、无重无漏）
    #[test]
    fn test_pagination_walk_matches_legacy_semantics() {
        let storage = create_temp_storage();
        for seq in 0..60 {
            storage.store_event("proj1", &timed_event(seq)).unwrap();
        }
        // 另一项目混入，验证项目过滤分页不受干扰
        storage
            .store_event("proj2", &timed_event(999))
            .unwrap();

        let mut seen: Vec<String> = Vec::new();
        for offset in [0u64, 25, 50] {
            let result = storage
                .query_events(&SentryLogFilter {
                    project_id: Some("proj1".to_string()),
                    offset,
                    limit: 25,
                    ..Default::default()
                })
                .unwrap();
            assert_eq!(result.total, 60, "每页 total 都应为过滤后总数");
            assert_eq!(result.events.len(), if offset == 50 { 10 } else { 25 });
            seen.extend(result.events.iter().map(|e| e.event_id.clone()));
        }
        assert_eq!(seen.len(), 60);
        // 严格时间倒序且无重复
        let mut expected: Vec<String> = (0..60).rev().map(|s| format!("evt{s:04}")).collect();
        assert_eq!(seen, expected);
        expected.clear();

        // 全局（无项目过滤）分页 total 含另一项目的事件
        let all = storage
            .query_events(&SentryLogFilter {
                offset: 0,
                limit: 10,
                ..Default::default()
            })
            .unwrap();
        assert_eq!(all.total, 61);
        assert_eq!(all.events.len(), 10);
    }

    /// 时间区间过滤：边界含等号，与旧版字符串比较口径一致
    #[test]
    fn test_query_time_range_inclusive() {
        let storage = create_temp_storage();
        for seq in 0..10 {
            storage.store_event("proj1", &timed_event(seq)).unwrap();
        }
        let result = storage
            .query_events(&SentryLogFilter {
                project_id: Some("proj1".to_string()),
                start_time: Some("2024-06-01T00:00:03Z".to_string()),
                end_time: Some("2024-06-01T00:00:06Z".to_string()),
                ..Default::default()
            })
            .unwrap();
        assert_eq!(result.total, 4);
        let ids: Vec<&str> = result.events.iter().map(|e| e.event_id.as_str()).collect();
        assert_eq!(ids, vec!["evt0006", "evt0005", "evt0004", "evt0003"]);
    }

    /// 聚合小表口径：写入/替换/删除/清空后计数与真实存量一致；
    /// 并把全部事件正文写坏后 get_stats 仍正确（证明不再读事件表）。
    #[test]
    fn test_stats_incremental_and_probe() {
        let storage = create_temp_storage();
        storage
            .store_event("p1", &create_test_event("e1", SentryLevel::error, "x"))
            .unwrap();
        storage
            .store_event("p1", &create_test_event("e2", SentryLevel::warning, "x"))
            .unwrap();
        // level 缺省按 info 计（旧 get_stats 口径）
        let mut no_level = create_test_event("e3", SentryLevel::info, "x");
        no_level.level = None;
        storage.store_event("p2", &no_level).unwrap();

        let stats = storage.get_stats().unwrap();
        assert_eq!(stats.total_events, 3);
        let info = stats.level_counts.iter().find(|l| l.level == "info").unwrap();
        assert_eq!(info.count, 1);

        // 同 id 重传（替换）：total 不虚增，级别计数跟随新值
        storage
            .store_event("p1", &create_test_event("e1", SentryLevel::fatal, "x"))
            .unwrap();
        let stats = storage.get_stats().unwrap();
        assert_eq!(stats.total_events, 3);
        assert!(stats.level_counts.iter().all(|l| l.level != "error" || l.count == 0));
        assert_eq!(
            stats.level_counts.iter().find(|l| l.level == "fatal").unwrap().count,
            1
        );

        // 删除 + 清空项目后计数归位
        storage.delete_event("e2").unwrap();
        storage.clear_project_events("p2").unwrap();
        let stats = storage.get_stats().unwrap();
        assert_eq!(stats.total_events, 1);
        assert_eq!(stats.level_counts.iter().map(|l| l.count).sum::<u64>(), 1);

        // 探针：写坏仅存事件的正文，get_stats 必须不受影响
        {
            let write_txn = storage.db.begin_write().unwrap();
            {
                let mut events = write_txn.open_table(EVENTS_TABLE).unwrap();
                events.insert("e1", "坏掉的大JSON").unwrap();
            }
            write_txn.commit().unwrap();
        }
        let stats = storage.get_stats().unwrap();
        assert_eq!(stats.total_events, 1, "get_stats 不得依赖事件正文反序列化");
    }

    /// 保留期清理：超龄事件删除、新事件保留、聚合回退；条数上限裁最旧
    #[test]
    fn test_retention_cleanup_age_and_cap() {
        let storage = create_temp_storage();
        // 两条超龄（2020 年）+ 三条新鲜（当前时间）
        for (id, ts) in [
            ("old1", "2020-01-01T00:00:00Z"),
            ("old2", "2020-06-01T00:00:00Z"),
        ] {
            let mut e = create_test_event(id, SentryLevel::error, "超龄");
            e.timestamp = Some(ts.to_string());
            storage.store_event("p1", &e).unwrap();
        }
        let now = chrono::Utc::now();
        for i in 0..3 {
            let mut e = create_test_event(&format!("new{i}"), SentryLevel::info, "新鲜");
            e.timestamp = Some((now - chrono::Duration::minutes(i)).to_rfc3339());
            storage.store_event("p1", &e).unwrap();
        }

        let removed = storage.run_retention_cleanup().unwrap();
        assert_eq!(removed, 2, "应删两条超龄事件");
        let result = storage.query_events(&SentryLogFilter::default()).unwrap();
        assert_eq!(result.total, 3);
        assert!(result.events.iter().all(|e| e.event_id.starts_with("new")));
        assert_eq!(storage.get_stats().unwrap().total_events, 3);
        // 索引/元数据同步清除：单条读取应为 None
        assert!(storage.get_event("old1").unwrap().is_none());

        // 条数上限：用可配置参数把上限压到 2，应再删最旧 1 条
        let removed = retention_cleanup_tx(&storage.db, RETENTION_DAYS, 2).unwrap();
        assert_eq!(removed, 1);
        let result = storage.query_events(&SentryLogFilter::default()).unwrap();
        assert_eq!(result.total, 2);
        assert_eq!(storage.get_stats().unwrap().total_events, 2);
        // 留下的应是最新的两条（new0 最新、new1 次新）
        let ids: Vec<&str> = result.events.iter().map(|e| e.event_id.as_str()).collect();
        assert_eq!(ids, vec!["new0", "new1"]);
    }

    /// 存量旧库懒回填：只有旧三表数据的库首次访问时回填索引/聚合，
    /// 幂等标记保证重开/并发不重复计数；回填后新写入正常增量。
    #[test]
    fn test_legacy_backfill_idempotent() {
        let case_dir = std::env::temp_dir().join(format!(
            "sentry_log_test/{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&case_dir).unwrap();
        let db_path = case_dir.join("legacy.db");

        // 手工构造旧格式库：只写 events / projects / project_events 三表
        {
            let db = Database::create(&db_path).unwrap();
            let write_txn = db.begin_write().unwrap();
            {
                let mut events = write_txn.open_table(EVENTS_TABLE).unwrap();
                let mut pe = write_txn.open_table(PROJECT_EVENTS_TABLE).unwrap();
                let mut projects = write_txn.open_table(PROJECTS_TABLE).unwrap();
                for seq in 0..5 {
                    let e = timed_event(seq);
                    let json = serde_json::to_string(&e).unwrap();
                    events.insert(e.event_id.as_str(), json.as_str()).unwrap();
                    let pe_key = format!("legacy-proj:{}", e.event_id);
                    pe.insert(pe_key.as_str(), e.timestamp.as_deref().unwrap()).unwrap();
                }
                // 一条损坏 JSON：回填口径与旧查询一致，跳过不计数
                events.insert("broken", "不是JSON").unwrap();
                pe.insert("legacy-proj:broken", "2024-06-01T00:00:00Z").unwrap();
                let proj = SentryProject {
                    id: "legacy-proj".to_string(),
                    name: "旧项目".to_string(),
                    slug: None,
                    platform: None,
                    event_count: 5,
                    last_event_at: Some("2024-06-01T00:00:04Z".to_string()),
                    created_at: "2024-01-01T00:00:00Z".to_string(),
                };
                let pj = serde_json::to_string(&proj).unwrap();
                projects.insert("legacy-proj", pj.as_str()).unwrap();
            }
            write_txn.commit().unwrap();
            drop(db);
        }

        // 首次打开 + 查询触发懒回填
        {
            let storage = SentryLogStorage::new(&db_path).unwrap();
            let result = storage
                .query_events(&SentryLogFilter {
                    project_id: Some("legacy-proj".to_string()),
                    ..Default::default()
                })
                .unwrap();
            assert_eq!(result.total, 5, "损坏行不计数，与旧查询口径一致");
            assert_eq!(result.events[0].event_id, "evt0004");
            let stats = storage.get_stats().unwrap();
            assert_eq!(stats.total_events, 5);
            // 幂等标记已落盘（内层作用域：先释放读事务对 storage.db 的借用再 drop）
            {
                let read_txn = storage.db.begin_read().unwrap();
                let meta = read_txn.open_table(META_TABLE).unwrap();
                assert!(meta.get(INDEX_READY_KEY).unwrap().is_some());
            }
            drop(storage);
        }

        // 重开：不得重复回填/重复计数；新写入走增量
        {
            let storage = SentryLogStorage::new(&db_path).unwrap();
            let stats = storage.get_stats().unwrap();
            assert_eq!(stats.total_events, 5, "重开后计数不得翻倍");
            storage
                .store_event("legacy-proj", &timed_event(100))
                .unwrap();
            assert_eq!(storage.get_stats().unwrap().total_events, 6);
            let result = storage
                .query_events(&SentryLogFilter {
                    project_id: Some("legacy-proj".to_string()),
                    ..Default::default()
                })
                .unwrap();
            assert_eq!(result.total, 6);
            assert_eq!(result.events[0].event_id, "evt0100");
            // 删除旧事件也要能 O(1) 命中回填出来的索引行
            assert!(storage.delete_event("evt0000").unwrap());
            assert_eq!(storage.get_stats().unwrap().total_events, 5);
            drop(storage);
        }

        let _ = std::fs::remove_dir_all(&case_dir);
        if let Some(root) = case_dir.parent() {
            let _ = std::fs::remove_dir(root);
        }
    }
