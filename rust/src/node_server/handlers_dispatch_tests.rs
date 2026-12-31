// ── dispatch_action 分发层测试（仅覆盖不触碰 media_collection / novel 真实 DB 的分支）──
use super::*;

fn test_config() -> NodeServerConfig {
    NodeServerConfig {
        host: "127.0.0.1".to_string(),
        port: 19999,
        name: "单元测试节点".to_string(),
        ..NodeServerConfig::default()
    }
}

/// 同步驱动 async dispatch_action：复用 node_server 的全局共享 runtime
fn call(action: &str, params: Value) -> Result<Value, String> {
    super::super::shared_runtime().block_on(dispatch_action(
        action,
        params,
        &test_config(),
        RequestContext::new("127.0.0.1:51234".parse().unwrap()),
    ))
}

/// 生成本次测试专属临时目录（唯一后缀，避免并发测试互相踩踏）
fn fresh_temp_dir(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "slime_handlers_test_{}_{}",
        tag,
        std::process::id()
    ));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).expect("create temp dir");
    dir
}

// ── 状态查询类（纯内存分支） ────────────────────────────────────────────

#[test]
fn ping_returns_pong() {
    // ping 不依赖任何外部状态，仅验证 success 包装格式
    assert_eq!(call("ping", Value::Null), Ok(json!({"pong": true})));
}

#[test]
fn get_status_echoes_config_name_and_port() {
    // get_status 直接回显传入的 config，验证分发层能把配置透传进包装 JSON
    let result = call("get_status", Value::Null).expect("get_status 应成功");
    assert_eq!(result["name"], json!("单元测试节点"));
    assert_eq!(result["port"], json!(19999));
    assert_eq!(result["version"], json!("1.0"));
}

#[test]
fn get_thumb_progress_returns_string_counters() {
    // 只读全局进度计数器（不落盘不查库）；不断言具体值，
    // 因为同进程其他测试可能并发触碰缩略图计数。
    let result = call("get_thumb_progress", Value::Null).expect("thumb progress 应成功");
    let total = result["total"].as_str().expect("total 应为字符串");
    let completed = result["completed"].as_str().expect("completed 应为字符串");
    assert!(total.parse::<u64>().is_ok());
    assert!(completed.parse::<u64>().is_ok());
}

// ── 未知 action 与参数校验分支 ─────────────────────────────────────────

#[test]
fn ensure_novel_folder_covers_rejects_empty_folder_ids() {
    // 空列表/全空白在触达 novel DB 之前短路报错，避免空请求触发全量扫描
    let err = call("ensure_novel_folder_covers", json!({"folder_ids": []})).unwrap_err();
    assert!(err.contains("folder_ids 不能为空"), "实际错误: {}", err);
    let err = call(
        "ensure_novel_folder_covers",
        json!({"folder_ids": ["  ", ""]}),
    )
    .unwrap_err();
    assert!(err.contains("folder_ids 不能为空"), "实际错误: {}", err);
    let err = call("ensure_novel_folder_covers", json!({})).unwrap_err();
    assert!(err.contains("folder_ids 不能为空"), "实际错误: {}", err);
}

#[test]
fn unknown_action_returns_unsupported_error() {
    // 未知 action 走 match 兜底分支，错误文案含原 action 名
    let err = call("no_such_action", json!({"foo": 1})).unwrap_err();
    assert!(err.contains("不支持的动作"), "实际错误: {}", err);
    assert!(err.contains("no_such_action"));
}

#[test]
fn search_all_novels_with_empty_keyword_short_circuits() {
    // keyword 为空时在触达 novel DB 之前短路返回空数组（可安全断言）
    assert_eq!(
        call("search_all_novels", json!({"keyword": ""})).unwrap(),
        json!([])
    );
    // 缺参数（None as_str → ""）同样短路
    assert_eq!(call("search_all_novels", json!({})).unwrap(), json!([]));
}

#[test]
fn novel_tag_actions_validate_params_before_touching_db() {
    // 标签 action 的空参数校验必须在触达 novel DB 之前短路
    let err = call("delete_novel_tag_rule", json!({})).unwrap_err();
    assert!(err.contains("rule_id 不能为空"), "实际错误: {}", err);
    let err = call("start_novel_tag_scan", json!({"rule_id": " "})).unwrap_err();
    assert!(err.contains("rule_id 不能为空"), "实际错误: {}", err);
    // 状态查询仅读内存注册表，无任务时返回 null
    assert_eq!(call("get_novel_tag_scan_status", json!({})).unwrap(), Value::Null);
    assert_eq!(
        call("get_novel_tag_scan_status", json!({"job_id": "不存在"})).unwrap(),
        Value::Null
    );
}

#[test]
fn update_novel_cover_base64_param_validation_before_any_db_write() {
    // novel_id / image_base64 为空的校验发生在解码与写盘之前
    let err = call(
        "update_novel_cover_base64",
        json!({"novel_id": "", "image_base64": "aGk="}),
    )
    .unwrap_err();
    assert!(
        err.contains("novel_id or image_base64 is empty"),
        "实际: {}",
        err
    );
    let err = call("update_novel_cover_base64", json!({"novel_id": "n1"})).unwrap_err();
    assert!(err.contains("novel_id or image_base64 is empty"));

    // 非法 Base64：解码错误在触达 novel DB 之前返回（不会写入临时文件之后更新库）
    let err = call(
        "update_novel_cover_base64",
        json!({"novel_id": "n1", "image_base64": "!!!不是合法base64!!!"}),
    )
    .unwrap_err();
    assert!(err.contains("Base64 解码失败"), "实际: {}", err);
}

// ── list_directories：纯文件系统分支（不查库） ─────────────────────────


#[test]
fn novel_read_and_waveform_reject_symlink_and_forbidden_paths() {
    // 小说任意文件读取：系统目录/越界路径在触达解析器之前拒绝
    #[cfg(unix)]
    {
        let err = call("get_novel_content", json!({"file_path": "/etc/passwd"}))
            .expect_err("读取系统文件必须拒绝");
        assert!(err.contains("小说文件不存在或路径非法"), "实际: {err}");
    }

    let dir = fresh_temp_dir("reject_link");
    let real_book = dir.join("book.txt");
    fs::write(&real_book, b"hello").unwrap();
    let link = dir.join("link.txt");
    #[cfg(unix)]
    std::os::unix::fs::symlink(&real_book, &link).unwrap();
    #[cfg(windows)]
    {
        let _ = &link;
    }
    #[cfg(unix)]
    {
        let err = call(
            "get_novel_content",
            json!({"file_path": link.to_string_lossy()}),
        )
        .expect_err("符号链接小说必须拒绝");
        assert!(err.contains("拒绝跟随符号链接"), "实际: {err}");
    }

    // 波形：符号链接输入与越界路径在起 ffmpeg 之前拒绝
    let mp4 = dir.join("clip.mp4");
    fs::write(&mp4, b"fake").unwrap();
    let mp4_link = dir.join("escape.mp4");
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(&mp4, &mp4_link).unwrap();
        let err = call(
            "ensure_media_waveform",
            json!({"file_path": mp4_link.to_string_lossy(), "bins": 64}),
        )
        .expect_err("符号链接媒体必须拒绝");
        assert!(err.contains("不在已配置的媒体库根目录内") || err.contains("不存在、为符号链接"), "实际: {err}");

        let err = call(
            "ensure_media_waveform",
            json!({"file_path": "/etc/passwd", "bins": 64}),
        )
        .expect_err("非媒体路径必须拒绝");
        assert!(err.contains("不存在、为符号链接"), "实际: {err}");
    }
    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn list_directories_nonexistent_path_returns_error() {
    // 5a76787 起不再静默返回空数组：路径不存在必须报错，否则前端会把
    // 「路径写错 / 盘没挂上」当成「空文件夹」继续在错误目录里操作。
    let err = call(
        "list_directories",
        json!({"path": "/definitely/not/exist/slime_works_test"}),
    )
    .expect_err("不存在路径应返回错误");
    assert!(err.contains("目录不存在"), "实际: {}", err);
}

#[test]
fn list_directories_returns_sorted_dirs_only() {
    // 真实临时目录：只列子目录、按字符串升序
    let root = fresh_temp_dir("list_dirs");
    let beta = root.join("beta");
    let alpha = root.join("Alpha");
    fs::create_dir_all(&beta).unwrap();
    fs::create_dir_all(&alpha).unwrap();
    fs::write(root.join("a_file.txt"), b"x").unwrap();

    let result = call("list_directories", json!({"path": root.to_string_lossy()}))
        .expect("list_directories 应成功");
    let list = result.as_array().expect("应返回数组");
    assert_eq!(
        list,
        &vec![
            json!(alpha.to_string_lossy()),
            json!(beta.to_string_lossy()),
        ]
    );

    fs::remove_dir_all(&root).ok();
}

#[test]
fn import_rejects_filesystem_root_home_and_system_dirs() {
    #[cfg(unix)]
    {
        let err = call("import_media_folder", json!({"folder_path": "/"}))
            .expect_err("导入 / 必须拒绝");
        assert!(err.contains("拒绝导入根目录、家目录或系统目录"), "实际: {err}");
        let err = call("import_media_folder", json!({"folder_path": "/etc"}))
            .expect_err("导入系统目录必须拒绝");
        assert!(err.contains("拒绝导入"), "实际: {err}");
    }
    for key in ["HOME", "USERPROFILE"] {
        if let Some(home) = std::env::var_os(key) {
            let home = home.to_string_lossy().to_string();
            if !home.trim().is_empty() {
                let err = call("import_media_folder", json!({"folder_path": home}))
                    .expect_err("导入家目录必须拒绝");
                assert!(
                    err.contains("拒绝导入根目录、家目录或系统目录"),
                    "实际: {err}"
                );
            }
        }
    }
    let err = call("import_media_folder", json!({"folder_path": "relative/folder"}))
        .expect_err("相对路径必须拒绝");
    assert!(err.contains("绝对路径"), "实际: {err}");
}

#[test]
fn media_library_roots_config_rejects_dangerous_roots() {
    #[cfg(unix)]
    {
        let err = call("set_media_library_roots", json!({"roots": ["/"]}))
            .expect_err("拒绝把 / 配成媒体库根");
        assert!(err.contains("拒绝加入") || err.contains("拒绝"), "实际: {err}");
        let err = call("set_media_library_roots", json!({"roots": ["/etc"]}))
            .expect_err("拒绝把系统目录配成媒体库根");
        assert!(err.contains("拒绝"), "实际: {err}");
    }
    let err = call("set_media_library_roots", json!({"roots": "not-array"}))
        .expect_err("roots 类型错误应拒绝");
    assert!(err.contains("字符串数组"), "实际: {err}");
}

#[test]
fn list_directories_missing_path_defaults_to_root() {
    // 缺 path 参数时默认 "/"：目录存在，应返回数组（内容不做断言，跨平台不稳定）
    let result = call("list_directories", json!({})).expect("默认路径应成功");
    assert!(result.is_array());
}

#[test]
fn check_media_paths_exist_maps_missing_and_relative_to_false() {
    // 测试期把系统临时目录登记为允许根；用例只验证批量顺序与不存在语义，
    // 越界判定本身由 path_guard 的单测覆盖。
    super::super::path_guard::allow_temp_dir_for_test();
    let root = fresh_temp_dir("check_paths_exist");
    let existing = root.join("a.mp4");
    fs::write(&existing, b"x").unwrap();
    let missing = root.join("gone.mp4");

    let result = call(
        "check_media_paths_exist",
        json!({"paths": [
            existing.to_string_lossy(),
            missing.to_string_lossy(),
            "relative/path.mp4"
        ]}),
    )
    .expect("存在性检查应成功");
    assert_eq!(result, json!([true, false, false]));

    // 上限保护：一次请求不能无限放大成逐路径 stat 攻击
    let too_many = vec![existing.to_string_lossy().to_string(); 2001];
    let err = call("check_media_paths_exist", json!({"paths": too_many}))
        .expect_err("超过 2000 条应拒绝");
    assert!(err.contains("上限"), "实际: {}", err);

    fs::remove_dir_all(&root).ok();
}

// ── list_novels with_cover 兼容性（纯内存组装，不触 novel DB） ──────────

/// 构造一本带真实封面文件的测试书元数据
fn novel_with_cover(dir: &Path) -> novel_reader::types::NovelMetadata {
    let cover = dir.join("cover.png");
    fs::write(&cover, b"fake-png-bytes").unwrap();
    novel_reader::types::NovelMetadata {
        id: "n1".to_string(),
        title: "带封面书".to_string(),
        author: None,
        file_path: dir.join("book.txt").to_string_lossy().into_owned(),
        format: novel_reader::types::NovelFormat::Txt,
        file_size: 10,
        modified_at: chrono::Utc::now(),
        is_favorite: false,
        tags: vec![],
        added_at: chrono::Utc::now(),
        progress: 0.0,
        current_chapter_id: None,
        last_read_at: None,
        cover_path: Some(cover.to_string_lossy().into_owned()),
        folder_id: None,
        custom_order: None,
        notes: None,
    }
}

#[test]
fn novels_with_cover_defaults_true_for_legacy_clients() {
    // 旧客户端不带参数：必须保持 true（行为不变的关键约定）
    assert!(novels_with_cover(&json!({})));
    assert!(novels_with_cover(&Value::Null));
    assert!(novels_with_cover(&json!({"with_cover": null})));
    // 显式 true / false
    assert!(novels_with_cover(&json!({"with_cover": true})));
    assert!(!novels_with_cover(&json!({"with_cover": false})));
    // 字符串形式（不同客户端 JSON 习惯）
    assert!(!novels_with_cover(&json!({"with_cover": "false"})));
    assert!(novels_with_cover(&json!({"with_cover": "true"})));
}

#[test]
fn list_novels_exposes_last_read_at_as_epoch_seconds() {
    // 客户端按 epoch 秒解析 last_read_at（与本机 FRB 口径一致）；
    // 回 RFC 文本会导致远程书籍的「上次阅读」与阅读历史永久为空。
    let dir = fresh_temp_dir("list_novels_last_read");
    let mut novel = novel_with_cover(&dir);
    let read_at = "2026-11-20T10:30:00Z"
        .parse::<chrono::DateTime<chrono::Utc>>()
        .unwrap();
    novel.last_read_at = Some(read_at);
    let folders = std::collections::HashMap::new();
    let counts = std::collections::HashMap::new();

    let json = build_novel_list_json(vec![novel], &folders, &counts, &json!({}));
    assert_eq!(
        json[0]["last_read_at"].as_i64(),
        Some(read_at.timestamp()),
        "last_read_at 必须是 epoch 秒: {}",
        json[0]
    );
    fs::remove_dir_all(&dir).ok();
}

#[test]
fn list_novels_without_param_keeps_cover_base64() {
    // 兼容性硬约束：不带 with_cover 时列表必须仍内嵌封面 base64（旧客户端唯一来源）
    let dir = fresh_temp_dir("list_novels_legacy");
    let novels = vec![novel_with_cover(&dir)];
    let folders = std::collections::HashMap::new();
    let counts = std::collections::HashMap::new();

    let legacy = build_novel_list_json(novels.clone(), &folders, &counts, &json!({}));
    assert_eq!(legacy.len(), 1);
    assert!(
        legacy[0]["cover_base64"].is_string(),
        "旧口径必须内嵌封面 base64: {}",
        legacy[0]
    );
    assert!(legacy[0]["cover_path"].is_string());

    // 显式 true 与缺省逐字段一致
    let explicit = build_novel_list_json(novels, &folders, &counts, &json!({"with_cover": true}));
    // modified_at/added_at 用同一元数据实例生成，值应一致
    assert_eq!(legacy[0]["cover_base64"], explicit[0]["cover_base64"]);
    assert_eq!(legacy[0]["id"], explicit[0]["id"]);
    fs::remove_dir_all(&dir).ok();
}

#[test]
fn list_novels_with_cover_false_skips_base64_keeps_metadata() {
    let dir = fresh_temp_dir("list_novels_nocover");
    let novels = vec![novel_with_cover(&dir)];
    let folders = std::collections::HashMap::new();
    let counts = std::collections::HashMap::new();

    let lite = build_novel_list_json(
        novels.clone(),
        &folders,
        &counts,
        &json!({"with_cover": false}),
    );
    assert_eq!(lite.len(), 1);
    assert!(lite[0]["cover_base64"].is_null(), "false 时不得内嵌 base64");
    // 其余元数据字段保留：客户端靠 cover_path 判有无封面
    assert!(lite[0]["cover_path"].is_string());
    assert_eq!(lite[0]["title"], json!("带封面书"));
    assert_eq!(lite[0]["format"], json!("txt"));

    // 除封面 base64 外，两种模式的字段集合与取值一致
    let full = build_novel_list_json(novels, &folders, &counts, &json!({}));
    let mut lite_map = lite[0].as_object().unwrap().clone();
    let mut full_map = full[0].as_object().unwrap().clone();
    lite_map.remove("cover_base64");
    full_map.remove("cover_base64");
    assert_eq!(lite_map, full_map);
    fs::remove_dir_all(&dir).ok();
}

#[test]
fn list_novels_returns_cover_version_matching_cover_file_identity() {
    let dir = fresh_temp_dir("list_novels_cover_version");
    let novel = novel_with_cover(&dir);
    let cover_path = novel.cover_path.clone().unwrap();
    let expected = novel_reader::cover_cache::cover_version(Some(&cover_path));
    assert!(expected.is_some(), "带封面书应有版本");
    let folders = std::collections::HashMap::new();
    let counts = std::collections::HashMap::new();
    for params in [json!({}), json!({"with_cover": false})] {
        let list = build_novel_list_json(vec![novel.clone()], &folders, &counts, &params);
        assert_eq!(
            list[0]["cover_version"].as_str(),
            expected.as_deref(),
            "cover_version 应等于封面文件 mtime_ns+size，且不受 with_cover 影响: {}",
            list[0]
        );
    }
    // with_cover=false 时仍然读 cover_version（客户端远程缩略图缓存 key 需要）
    // 无封面为 null
    let mut no_cover = novel_with_cover(&dir);
    no_cover.id = "n2".to_string();
    no_cover.cover_path = None;
    let list = build_novel_list_json(vec![no_cover], &folders, &counts, &json!({}));
    assert!(list[0]["cover_version"].is_null(), "无封面 cover_version 必须为 null");
    fs::remove_dir_all(&dir).ok();
}

// ── 输入法 / 跨端剪切板动作委托 ─────────────────────────────────────────────

#[test]
fn ime_and_clipboard_actions_delegate_to_pure_rust_modules() {
    // 无头节点不做 Flutter 初始化：首次调用由分发层兜底建库（测试目录见 test_data_root）
    let predicted = call("ime_predict", json!({"preedit": "nihao", "limit": 5}))
        .expect("ime_predict 应成功");
    assert!(predicted["candidates"].is_array(), "实际: {predicted}");
    let listed = call("clipboard_list", json!({"since_cursor": 0, "limit": 5}))
        .expect("clipboard_list 应成功");
    assert!(listed["entries"].is_array(), "实际: {listed}");

    // 未知前缀动作由模块返回可识别错误标记，而不是落到通用「不支持的动作」
    let err = call("ime_no_such_action", json!({})).unwrap_err();
    assert!(err.contains("ime_unknown_action"), "实际错误: {err}");
    let err = call("clipboard_no_such_action", json!({})).unwrap_err();
    assert!(err.contains("clipboard_unknown_action"), "实际错误: {err}");
}
