use ime_module::api;
use serde_json::json;
use std::path::PathBuf;

fn temp_ime_dir(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "sw_ime_module_test_{}_{}",
        tag,
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn ev(id: &str, preedit: &str, text: &str, ctx: Option<&str>, ts: i64) -> serde_json::Value {
    json!({
        "event_id": id,
        "schema": "luna_pinyin",
        "preedit": preedit,
        "selected_text": text,
        "context_prev_text": ctx,
        "ts": ts,
        "device_id": "iphone-test",
    })
}

#[test]
fn 个人词频与统一联想闭环() {
    let dir = temp_ime_dir("main");
    api::init_with_ime_dir(&dir.to_string_lossy()).unwrap();
    let now = ime_module::storage::now_unix();

    // 1. 未发布词库清单时接口可用但 ready=false
    let manifest = api::dispatch(
        "ime_dictionary_manifest",
        json!({"platform": "ios", "arch": "arm64", "schema": "luna_pinyin", "client_version": "1.0.0"}),
    )
    .unwrap();
    assert_eq!(manifest["ready"], false);
    assert_eq!(manifest["tier"], "lite");
    assert_eq!(manifest["download_path"], "/node/ime/dict");

    // 2. 非中文选词被拒绝，不进入个人模型
    let rejected = api::dispatch(
        "ime_report_selection",
        json!({"batch_id": "b-0", "events": [ev("e-en", "nh", "nh", None, now)]}),
    )
    .unwrap();
    assert_eq!(rejected["accepted"], 0);
    assert_eq!(rejected["duplicates"], 1);

    // 3. 批量上报 + event_id 幂等 + batch_id 幂等
    let events = json!({"batch_id": "b-1", "events": [
        ev("e-1", "nh", "泥壕", None, now),
        ev("e-2", "nh", "泥壕", None, now),
        ev("e-3", "nh", "泥壕", None, now),
    ]});
    let first = api::dispatch("ime_report_selection", events.clone()).unwrap();
    assert_eq!(first["accepted"], 3);
    let again = api::dispatch("ime_report_selection", events).unwrap();
    assert_eq!(again["accepted"], 0);
    assert_eq!(again["duplicates"], 3);

    // 4. 节点在线联想返回个人模型候选与分数
    let predict = api::dispatch(
        "ime_predict",
        json!({"schema": "luna_pinyin", "preedit": "nh", "context_prev_text": null, "limit": 5, "device_id": "win-test", "client_version": "1.0.0"}),
    )
    .unwrap();
    let candidates = predict["candidates"].as_array().unwrap();
    assert_eq!(candidates.len(), 1);
    assert_eq!(candidates[0]["text"], "泥壕");
    assert_eq!(candidates[0]["user_freq"], 3);
    assert_eq!(candidates[0]["badge_count"], 3);
    assert!(candidates[0]["score"].as_f64().unwrap() > 1.0, "α·ln(1+3) 应产生显著提权");

    // 5. 增加第二个词，确认高频词排在前面
    api::dispatch(
        "ime_report_selection",
        json!({"batch_id": "b-2", "events": [ev("e-4", "nh", "你好", None, now), ev("e-5", "nh", "你好", None, now)]}),
    )
    .unwrap();
    let predict = api::dispatch(
        "ime_predict",
        json!({"preedit": "nh", "limit": 5}),
    )
    .unwrap();
    let list = predict["candidates"].as_array().unwrap();
    assert_eq!(list.len(), 2);
    assert_eq!(list[0]["text"], "泥壕");

    // 6. 上下文联想：上一词「今天」后命中「泥壕」
    api::dispatch(
        "ime_report_selection",
        json!({"batch_id": "b-3", "events": [ev("e-6", "nh", "泥壕", Some("今天"), now)]}),
    )
    .unwrap();
    let ctx_predict = api::dispatch(
        "ime_predict",
        json!({"preedit": "", "context_prev_text": "今天", "limit": 5}),
    )
    .unwrap();
    assert_eq!(ctx_predict["candidates"][0]["text"], "泥壕");

    // 7. 增量同步游标：首次同步返回全部词条，第二次从游标后无增量
    let sync = api::dispatch("ime_sync_user_model", json!({"since_cursor": 0, "device_id": "mac"})).unwrap();
    let cursor = sync["cursor"].as_i64().unwrap();
    assert!(cursor > 0);
    assert!(sync["entries"].as_array().unwrap().iter().any(|e| e["text"] == "泥壕"));
    let sync2 = api::dispatch("ime_sync_user_model", json!({"since_cursor": cursor, "device_id": "mac"})).unwrap();
    assert_eq!(sync2["entries"].as_array().unwrap().len(), 0);
    assert_eq!(sync2["has_more"], false);

    // 8. 设置页管理：列表 / 置顶 / 删除墓碑 / 清空
    let listed = api::dispatch("ime_user_dict_manage", json!({"op": "list", "limit": 20})).unwrap();
    assert_eq!(listed["term_count"], 2);
    let pinned = api::dispatch(
        "ime_user_dict_manage",
        json!({"op": "pin", "key_pinyin": "nh", "text": "你好"}),
    )
    .unwrap();
    assert!(pinned["freq"].as_i64().unwrap() > 3);
    let after_pin = api::dispatch("ime_predict", json!({"preedit": "nh", "limit": 5})).unwrap();
    assert_eq!(after_pin["candidates"][0]["text"], "你好");

    let deleted = api::dispatch(
        "ime_user_dict_manage",
        json!({"op": "delete", "key_pinyin": "nh", "text": "你好"}),
    )
    .unwrap();
    assert_eq!(deleted["deleted"], true);
    let after_delete = api::dispatch("ime_predict", json!({"preedit": "nh", "limit": 5})).unwrap();
    assert_eq!(after_delete["candidates"].as_array().unwrap().len(), 1);
    let tombstone = api::dispatch("ime_sync_user_model", json!({"since_cursor": cursor})).unwrap();
    assert!(tombstone["entries"]
        .as_array()
        .unwrap()
        .iter()
        .any(|e| e["text"] == "你好" && e["deleted"] == true));

    let cleared = api::dispatch("ime_user_dict_manage", json!({"op": "clear"})).unwrap();
    assert_eq!(cleared["cleared"], 1);
    let after_clear = api::dispatch("ime_predict", json!({"preedit": "nh", "limit": 5})).unwrap();
    assert_eq!(after_clear["candidates"].as_array().unwrap().len(), 0);

    // 9. 排序配置下发后可读写
    let cfg = api::dispatch(
        "ime_user_dict_manage",
        json!({"op": "ranking_set", "config": {"alpha": 1.2, "beta": 0.5, "gamma": 0.1, "half_life_days": 15.0}}),
    )
    .unwrap();
    assert_eq!(cfg["config"]["half_life_days"], 15.0);
    assert!(api::dispatch(
        "ime_user_dict_manage",
        json!({"op": "ranking_set", "config": {"alpha": 1.0, "beta": 0.5, "gamma": 0.1, "half_life_days": 0.0}}),
    )
    .is_err());

    // 10. 未知动作可识别（供旧节点能力探测）
    let unknown = api::dispatch("ime_nope", json!({})).unwrap_err();
    assert!(unknown.contains("ime_unknown_action"));
    assert!(!unknown.contains("nh"), "错误信息不得泄露输入内容");

    api::close();
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn 统一排序合并客户端本地与节点候选() {
    let now = 1_000_000;
    let local = vec![
        ime_module::types::CandidateInput {
            text: "你好".into(),
            comment: String::new(),
            source: "local_dict".into(),
            base_score: 0.95,
            user_freq: 0,
            last_used_at: 0,
            badge_count: 0,
            context_match: false,
        },
        ime_module::types::CandidateInput {
            text: "泥壕".into(),
            comment: String::new(),
            source: "local_dict".into(),
            base_score: 0.5,
            user_freq: 0,
            last_used_at: 0,
            badge_count: 0,
            context_match: false,
        },
    ];
    let remote = vec![ime_module::types::CandidateInput {
        text: "泥壕".into(),
        comment: String::new(),
        source: "user_history".into(),
        base_score: 0.0,
        user_freq: 5,
        last_used_at: now - 10,
        badge_count: 5,
        context_match: false,
    }];
    let merged = api::merge_ranking(local, remote, None, now, 5).unwrap();
    assert_eq!(merged.len(), 2, "同 text 去重");
    assert_eq!(merged[0].text, "泥壕", "高频词应排到首位");
    assert_eq!(merged[0].badge_count, 5);
}
