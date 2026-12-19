//! 设备调试日志模块的单元测试（从 debug_logs.rs 拆出以控制单文件规模）。
    use super::*;
    use std::sync::atomic::AtomicU16;

    struct TestRoot(PathBuf);
    impl TestRoot {
        fn new() -> Self {
            static SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let unique = format!(
                "slime_debug_log_test_{}_{}_{}",
                std::process::id(),
                now_ms(),
                SEQ.fetch_add(1, AtomicOrdering::SeqCst)
            );
            let path = std::env::temp_dir().join(unique);
            fs::create_dir_all(&path).unwrap();
            Self(path)
        }
        fn path(&self) -> &Path {
            &self.0
        }
    }
    impl Drop for TestRoot {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn device(id: &str) -> Value {
        json!({"id": id, "name": "测试手机", "platform": "ios", "app_version": "1.0"})
    }

    fn event(level: &str, message: impl AsRef<str>) -> Value {
        let message = message.as_ref();
        json!({
            "timestamp_ms": now_ms(),
            "level": level,
            "category": "click",
            "message": message,
            "extra": {"keyword": "凡人修仙传", "password": "secret"}
        })
    }

    #[test]
    fn rejects_path_traversal_and_bad_dates() {
        assert!(!valid_device_id("../evil"));
        assert!(!valid_device_id("a/b"));
        assert!(!valid_device_id("/etc/passwd"));
        assert!(!valid_date("2026-12-04x"));
        assert!(valid_date("2026-12-04"));
        let root = Path::new("/tmp/root");
        assert!(device_dir(root, "../../etc").is_err());
    }

    #[test]
    fn redacts_nested_and_url_secrets() {
        let safe = redact_value(
            "params",
            json!({
                "authCode": "123456",
                "search": "保留我",
                "nested": {"token": "abc", "x": "sw_auth=deadbeef&q=1"}
            }),
            0,
        )
        .to_string();
        assert!(!safe.contains("123456"));
        assert!(!safe.contains("deadbeef"));
        assert!(!safe.contains("abc"));
        assert!(safe.contains("保留我"));
        // 后缀/包含命名的敏感键与字符串值都必须脱敏
        let extended = redact_value(
            "params",
            json!({
                "dbPassword": "db-pw-secret",
                "accessToken": "token-leaf",
                "client_secret": "secret-leaf",
                "apiKey": "api-leaf",
                "privateKey": "pk-leaf",
                "credentialData": "cred-leaf",
                "note": "password=note-secret",
                "keyword": "凡人修仙传"
            }),
            0,
        )
        .to_string();
        for secret in [
            "db-pw-secret",
            "token-leaf",
            "secret-leaf",
            "api-leaf",
            "pk-leaf",
            "cred-leaf",
            "note-secret",
        ] {
            assert!(!extended.contains(secret), "敏感值泄漏 {secret}: {extended}");
        }
        assert!(extended.contains("凡人修仙传"));

        let text = redact_text(
            "password: hunter2, \"token\":\"json-secret\", {sw_auth: header-secret}",
            2000,
        );
        assert!(!text.contains("hunter2"));
        assert!(!text.contains("json-secret"));
        assert!(!text.contains("header-secret"));
        let spaced = redact_text("password: \"correct horse battery staple\"", 2000);
        assert!(!spaced.contains("correct horse"));
        let auth = redact_text("\"Authorization\":\"Basic dXNlcjpwYXNz\"", 2000);
        assert!(!auth.contains("dXNlcjpwYXNz"));
        let escaped = redact_text(
            r#"config_json={\"password\":\"escaped-secret\",\"keyword\":\"保留\"}"#,
            2000,
        );
        assert!(!escaped.contains("escaped-secret"));
        assert!(escaped.contains("保留"));
    }

    #[test]
    fn archives_multiple_devices_and_queries_with_filters() {
        let test = TestRoot::new();
        let root = test.path();
        let d1 = device("dev_first_device");
        let d2 = device("dev_second_device");
        append_at(
            root,
            &d1,
            "session",
            &[
                event("info", "点击设置"),
                event("error", "失败 sw_auth=secret"),
            ],
            &Limits::default(),
        )
        .unwrap();
        append_at(
            root,
            &d2,
            "session",
            &[event("debug", "另一台设备")],
            &Limits::default(),
        )
        .unwrap();

        let devices = list_devices_at(root);
        assert_eq!(devices["devices"].as_array().unwrap().len(), 2);
        let query = Query::from_value(
            &json!({"device_id": "dev_first_device", "levels": ["error"], "query": "失败"}),
            false,
        )
        .unwrap();
        let result = query_at(root, query).unwrap();
        let events = result["events"].as_array().unwrap();
        assert_eq!(events.len(), 1);
        assert!(!events[0].to_string().contains("secret"));
        assert_eq!(events[0]["device_id"], "dev_first_device");
    }

    #[test]
    fn quota_and_bad_rows_are_isolated() {
        let test = TestRoot::new();
        let root = test.path();
        let limits = Limits {
            daily_bytes: 1,
            ..Limits::default()
        };
        assert!(append_at(
            root,
            &device("dev_quota_test"),
            "s",
            &[event("info", "x")],
            &limits
        )
        .is_err());

        append_at(
            root,
            &device("dev_bad_rows"),
            "s",
            &[event("info", "good")],
            &Limits::default(),
        )
        .unwrap();
        let files: Vec<_> = fs::read_dir(root.join("dev_bad_rows"))
            .unwrap()
            .map(|e| e.unwrap().path())
            .filter(|p| p.extension().is_some_and(|e| e == "log"))
            .collect();
        let mut file = OpenOptions::new().append(true).open(&files[0]).unwrap();
        writeln!(file, "这不是 JSON").unwrap();
        let result = query_at(root, Query::from_value(&json!({}), false).unwrap()).unwrap();
        assert_eq!(result["events"].as_array().unwrap().len(), 1);
    }

    #[cfg(unix)]
    #[test]
    fn symlink_log_files_are_never_read() {
        let test = TestRoot::new();
        let root = test.path();
        append_at(
            root,
            &device("dev_symlink_test"),
            "s",
            &[event("info", "good")],
            &Limits::default(),
        )
        .unwrap();
        let dir = root.join("dev_symlink_test");
        let date = today();
        let link = dir.join(format!("debug_dev_symlink_test_{date}.log"));
        fs::remove_file(&link).unwrap();
        let outside = root.join("outside.txt");
        fs::write(&outside, "{\"message\":\"must-not-read\"}\n").unwrap();
        std::os::unix::fs::symlink(&outside, &link).unwrap();
        let result = query_at(root, Query::from_value(&json!({}), false).unwrap()).unwrap();
        assert!(result["events"].as_array().unwrap().is_empty());
        let devices = list_devices_at(root);
        assert!(devices["devices"].as_array().unwrap().is_empty());
    }

    #[test]
    fn global_quota_cannot_be_bypassed_with_new_device_ids() {
        let test = TestRoot::new();
        let root = test.path();
        let limits = Limits {
            global_daily_bytes: 1000,
            max_devices: 1,
            ..Limits::default()
        };
        append_at(
            root,
            &device("dev_global_first"),
            "s",
            &[event("info", "first")],
            &limits,
        )
        .unwrap();
        let rejected = append_at(
            root,
            &device("dev_global_second"),
            "s",
            &[event("info", "second")],
            &limits,
        );
        assert!(rejected.is_err(), "第二个设备必须受全局设备数限制");

        let limits = Limits {
            global_daily_bytes: 1,
            ..Limits::default()
        };
        assert!(append_at(
            root,
            &device("dev_global_bytes"),
            "s",
            &[event("info", "x")],
            &limits
        )
        .is_err());
    }

    #[cfg(unix)]
    #[test]
    fn device_metadata_symlink_is_not_followed() {
        let test = TestRoot::new();
        let root = test.path();
        let id = "dev_meta_symlink";
        append_at(
            root,
            &device(id),
            "s",
            &[event("info", "good")],
            &Limits::default(),
        )
        .unwrap();
        let dir = root.join(id);
        let outside = root.join("outside-meta.json");
        fs::write(&outside, r#"{"name":"leaked-meta"}"#).unwrap();
        fs::remove_file(dir.join("device.json")).unwrap();
        std::os::unix::fs::symlink(&outside, dir.join("device.json")).unwrap();
        let meta = read_device_meta(&dir, id);
        assert_eq!(meta["name"], id);
    }

    #[test]
    fn extreme_time_range_is_rejected_without_overflow() {
        let error = Query::from_value(&json!({ "start_ms": i64::MIN, "end_ms": i64::MAX }), false)
            .unwrap_err();
        assert!(error.contains("31 天"));
        let error = Query::from_value(&json!({ "limit": -1 }), false).unwrap_err();
        assert!(error.contains("limit"));
    }

    #[test]
    fn settings_default_off_and_persist() {
        let test = TestRoot::new();
        let root = test.path();
        assert!(!read_http_enabled_at(root));
        atomic_write_json(&settings_path(root), &json!({"http_enabled": true})).unwrap();
        assert!(read_http_enabled_at(root));
    }

    #[test]
    fn cursor_is_bound_to_filters_and_paginates() {
        let test = TestRoot::new();
        let root = test.path();
        let events = (0..5)
            .map(|i| event("info", format!("事件 {i}")))
            .collect::<Vec<_>>();
        append_at(
            root,
            &device("dev_page_test"),
            "s",
            &events,
            &Limits::default(),
        )
        .unwrap();
        let mut query = Query::from_value(&json!({"limit": 2, "order": "asc"}), false).unwrap();
        let first = query_at(root, query.clone()).unwrap();
        assert_eq!(first["events"].as_array().unwrap().len(), 2);
        assert_eq!(first["has_more"], true);
        query.cursor = first["next_cursor"].as_str().map(str::to_string);
        let second = query_at(root, query.clone()).unwrap();
        assert_eq!(second["events"].as_array().unwrap().len(), 2);
        assert_ne!(
            first["events"][0]["message"],
            second["events"][0]["message"]
        );
        let mut changed = query.clone();
        changed.query = "不存在的筛选".to_string();
        assert!(query_at(root, changed).is_err());
    }

    #[test]
    fn http_handler_requires_access_for_data_but_not_shell() {
        let test = TestRoot::new();
        TEST_HTTP_ROOT.set(test.path().to_path_buf()).ok();
        let config = NodeServerConfig {
            host: "127.0.0.1".into(),
            port: 1,
            ..NodeServerConfig::default()
        };
        HTTP_ACCESS_ENABLED.store(false, AtomicOrdering::SeqCst);
        let shell = handle_http("GET", "/logs", &config, false).unwrap();
        assert_eq!(shell.status, 200);
        assert!(String::from_utf8_lossy(&shell.body).contains("<!doctype html>"));
        let denied = handle_http("GET", "/logs/api/devices?sw_auth=x", &config, false).unwrap();
        assert_eq!(denied.status, 401);
        let forbidden = handle_http("GET", "/logs/api/devices", &config, true).unwrap();
        assert_eq!(forbidden.status, 403);
        HTTP_ACCESS_ENABLED.store(true, AtomicOrdering::SeqCst);
        let ok = handle_http("GET", "/logs/api/devices", &config, true).unwrap();
        assert_eq!(ok.status, 200);
        let bad_number = handle_http(
            "GET",
            "/logs/api/events?start_ms=not-a-number",
            &config,
            true,
        )
        .unwrap();
        assert_eq!(bad_number.status, 400);
    }

    #[test]
    fn signed_read_token_is_other_action_and_expiry_bound() {
        let secret = [7u8; 32];
        let now = 1_800_000_000_000i64;
        let token = issue_read_token_at(&secret, now, 30 * 60_000);
        let claims = verify_read_token_at(&secret, &token, now + 60_000).unwrap();
        assert!(claims.expires_at_ms > now);
        assert!(verify_read_token_at(&secret, &token, claims.expires_at_ms + 1).is_err());
        assert!(verify_read_token_at(&[8u8; 32], &token, now + 60_000).is_err());
        assert!(verify_read_token_at(&secret, &format!("{token}x"), now + 60_000).is_err());
        assert!(verify_read_token_at(&secret, "not-a-token", now + 60_000).is_err());
    }

    #[test]
    fn level_counts_ignore_level_filter_but_keep_other_filters() {
        let test = TestRoot::new();
        let root = test.path();
        append_at(
            root,
            &device("dev_count_test"),
            "s",
            &[
                event("error", "同一关键词 失败"),
                event("error", "其它错误"),
                event("warn", "同一关键词 警告"),
                event("info", "同一关键词 信息"),
            ],
            &Limits::default(),
        )
        .unwrap();
        let data = query_at(
            root,
            Query::from_value(
                &json!({
                    "device_id": "dev_count_test",
                    "query": "同一关键词",
                    "levels": ["error"]
                }),
                false,
            )
            .unwrap(),
        )
        .unwrap();
        assert_eq!(data["events"].as_array().unwrap().len(), 1);
        assert_eq!(data["counts"]["error"], 1);
        assert_eq!(data["counts"]["warn"], 1);
        assert_eq!(data["counts"]["info"], 1);
        assert_eq!(data["counts"]["debug"], 0);
        assert_eq!(data["counts"]["total"], 3);
    }

    #[test]
    fn export_keeps_level_filter_without_computing_counts() {
        let test = TestRoot::new();
        let root = test.path();
        append_at(
            root,
            &device("dev_export_levels"),
            "s",
            &[
                event("error", "上传失败"),
                event("warn", "上传失败重试"),
                event("info", "上传失败"),
            ],
            &Limits::default(),
        )
        .unwrap();
        let params = json!({
            "device_id": "dev_export_levels",
            "levels": ["error"],
            "query": "失败"
        });
        let query = Query::from_value(&params, true).unwrap();
        let page = query_at(root, query).unwrap();
        let events = page["events"].as_array().unwrap();
        assert_eq!(events.len(), 1);
        assert_eq!(events[0]["level"], "error");
    }

    #[test]
    fn recent_events_are_found_beyond_scan_cap_in_desc_order() {
        let test = TestRoot::new();
        let root = test.path();
        let id = "dev_mobile_heavy";
        let dir = root.join(id);
        fs::create_dir_all(&dir).unwrap();
        let date = today();
        let path = dir.join(format!("debug_{id}_{date}.log"));
        let now = now_ms();
        let mut file = File::create(&path).unwrap();
        let old_base = now - 2 * 86_400_000;
        for i in 0..(MAX_SCAN_LINES + 10) {
            let line = json!({
                "timestamp_ms": old_base + i as i64,
                "received_at_ms": old_base + i as i64,
                "level": "info",
                "category": "click",
                "message": format!("旧事件 {i}"),
                "device_id": id,
            });
            writeln!(file, "{}", line).unwrap();
        }
        drop(file);
        append_at(
            root,
            &device(id),
            "s",
            &[json!({
                "timestamp_ms": now,
                "level": "info",
                "category": "click",
                "message": "最近事件",
            })],
            &Limits::default(),
        )
        .unwrap();

        let recent = Query::from_value(
            &json!({
                "device_id": id,
                "start_ms": now - 3_600_000,
                "end_ms": now + 60_000,
            }),
            false,
        )
        .unwrap();
        let result = query_at(root, recent).unwrap();
        let events = result["events"].as_array().unwrap();
        assert_eq!(events.len(), 1, "超过扫描上限后仍必须返回最近一小时的事件");
        assert_eq!(events[0]["message"], "最近事件");

        let oldest = Query::from_value(
            &json!({"device_id": id, "order": "asc", "limit": 3}),
            false,
        )
        .unwrap();
        let asc = query_at(root, oldest).unwrap();
        assert_eq!(asc["events"][0]["message"], "旧事件 0");
    }

    #[test]
    fn reverse_line_visitor_handles_chunks_crlf_and_blank_lines() {
        let test = TestRoot::new();
        let path = test.path().join("reverse.log");
        let long = "长".repeat(40_000);
        let content = format!("first\r\n\n{long}\r\nlast");
        fs::write(&path, content).unwrap();
        let mut lines = Vec::new();
        visit_lines_reverse(&path, &mut |offset, line| {
            lines.push((offset, line));
            true
        })
        .unwrap();
        assert_eq!(lines.len(), 4);
        assert_eq!(lines[0].1, "last");
        assert_eq!(lines[1].1, long);
        assert_eq!(lines[2].1, "");
        assert_eq!(lines[3].1, "first");
        assert!(lines.windows(2).all(|pair| pair[0].0 > pair[1].0));
    }

    #[test]
    fn token_authorizes_only_log_reads_not_node_actions() {
        let test = TestRoot::new();
        TEST_HTTP_ROOT.set(test.path().to_path_buf()).ok();
        let config = NodeServerConfig {
            host: "127.0.0.1".into(),
            port: 1,
            auth_code_hash: Some("expected-digest".into()),
            ..NodeServerConfig::default()
        };
        HTTP_ACCESS_ENABLED.store(true, AtomicOrdering::SeqCst);
        let now = now_ms();
        let token = issue_read_token_at(read_token_secret().unwrap(), now, 30 * 60_000);
        let path = "/logs/api/devices";
        assert!(super::super::is_authorized(
            &config,
            Some(&token),
            "GET",
            path
        ));
        assert!(!super::super::is_authorized(
            &config,
            Some(&token),
            "POST",
            "/node/call"
        ));
        let response = handle_http("GET", path, &config, true).unwrap();
        assert_eq!(response.status, 200);
        assert!(!String::from_utf8_lossy(&response.body).contains(&token));
    }

    #[allow(dead_code)]
    fn _assert_send_sync(_: AtomicU16) {}
