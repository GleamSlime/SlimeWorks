use base64::Engine;
use clipboard_module::api;
use clipboard_module::crypto;
use clipboard_module::types::{MAX_TEXT_BYTES, NONCE_LEN};
use serde_json::json;
use std::path::PathBuf;

fn temp_dir(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "sw_clipboard_test_{}_{}",
        tag,
        std::process::id()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn push_item(_item_dir: &str, event_id: &str, item_id: &str, kind: &str, plaintext: &[u8]) -> serde_json::Value {
    let key = crypto::derive_key("node-secret-abc");
    let (nonce, ct) = crypto::encrypt(&key, item_id, kind, plaintext).unwrap();
    let sha = crypto::sha256_hex(plaintext);
    api::dispatch(
        "clipboard_push",
        json!({
            "event_id": event_id,
            "item": {
                "item_id": item_id,
                "kind": kind,
                "mime": if kind == "text" { "text/plain; charset=utf-8" } else { "image/png" },
                "size": plaintext.len(),
                "sha256": sha,
                "nonce": base64::engine::general_purpose::STANDARD.encode(nonce),
                "created_at": clipboard_module::storage::now_unix(),
                "device_id": "iphone-test",
                "ciphertext_base64": base64::engine::general_purpose::STANDARD.encode(&ct),
            }
        }),
    )
    .unwrap_or_else(|e| panic!("push failed: {e}"))
}

#[test]
fn 加密剪切板完整链路() {
    let dir = temp_dir("main");
    api::init_with_clipboard_dir(&dir.to_string_lossy()).unwrap();
    let key = crypto::derive_key("node-secret-abc");

    // 1. 首次配置与读取
    let cfg = api::dispatch("clipboard_get_config", json!({})).unwrap();
    assert_eq!(cfg["config"]["max_items"], 100);
    assert_eq!(cfg["config"]["retention_days"], 7);
    let cfg = api::dispatch("clipboard_set_config", json!({"max_items": 50, "retention_days": 30})).unwrap();
    assert_eq!(cfg["config"]["retention_days"], 30);
    assert!(api::dispatch("clipboard_set_config", json!({"retention_days": 0})).is_err());

    // 2. 推送文本与图片；事件与条目幂等去重
    let text = "这是一段剪切板文本".as_bytes();
    let first = push_item(&dir.to_string_lossy(), "ev-1", "item-0001", "text", text);
    assert_eq!(first["accepted"], true);
    assert_eq!(first["duplicate"], false);
    let dup = push_item(&dir.to_string_lossy(), "ev-1", "item-0001", "text", text);
    assert_eq!(dup["duplicate"], true);
    let dup_item = push_item(&dir.to_string_lossy(), "ev-2", "item-0001", "text", text);
    assert_eq!(dup_item["duplicate"], true);

    let image = vec![0x89u8, 0x50, 0x4e, 0x47, 1, 2, 3, 4];
    let pushed_image = push_item(&dir.to_string_lossy(), "ev-3", "item-0002", "image", &image);
    assert_eq!(pushed_image["accepted"], true);

    // 3. 列表元数据只含密文相关字段，不含明文
    let listed = api::dispatch("clipboard_list", json!({"since_cursor": 0, "limit": 10})).unwrap();
    let entries = listed["entries"].as_array().unwrap();
    assert_eq!(entries.len(), 2);
    assert_eq!(entries[0]["item_id"], "item-0001");
    assert_eq!(entries[0]["blob_path"], "/node/clipboard/blob?item_id=item-0001");
    let serialized = listed.to_string();
    assert!(!serialized.contains("这是一段剪切板文本"), "列表不得泄露明文");

    // 4. 密文 blob 读取后可解密；节点磁盘无明文
    let (blob, meta) = api::read_blob("item-0001").unwrap();
    assert_eq!(meta.size as usize, text.len());
    let nonce_b64 = meta.nonce.clone();
    let nonce_vec = base64::engine::general_purpose::STANDARD.decode(nonce_b64).unwrap();
    let mut nonce = [0u8; NONCE_LEN];
    nonce.copy_from_slice(&nonce_vec);
    let plain = crypto::decrypt(&key, &nonce, "item-0001", "text", &blob).unwrap();
    assert_eq!(plain, text);
    let raw_db = std::fs::read(dir.join("clipboard.db")).unwrap();
    assert!(!raw_db.windows(text.len()).any(|w| w == text), "节点数据库不得出现明文");

    // 5. 错误密钥无法解密
    let wrong = crypto::derive_key("another-secret");
    assert!(crypto::decrypt(&wrong, &nonce, "item-0001", "text", &blob).is_err());

    // 6. 路径穿越与非法条目被拒绝
    let bad_id = api::dispatch("clipboard_delete", json!({"item_id": "../clipboard.db"}));
    assert!(bad_id.is_err());
    assert!(api::read_blob("../clipboard.db").is_err());
    let mut too_big = json!({
        "event_id": "ev-big",
        "item": {
            "item_id": "item-big1",
            "kind": "text",
            "mime": "text/plain",
            "size": MAX_TEXT_BYTES + 1,
            "sha256": "0".repeat(64),
            "nonce": base64::engine::general_purpose::STANDARD.encode([0u8; 12]),
            "created_at": 1,
            "device_id": "x",
            "ciphertext_base64": base64::engine::general_purpose::STANDARD.encode(vec![0u8; MAX_TEXT_BYTES + 1 + 16]),
        }
    });
    assert!(api::dispatch("clipboard_push", too_big.clone()).is_err());
    too_big["item"]["size"] = json!(4u64);
    too_big["item"]["ciphertext_base64"] = json!(base64::engine::general_purpose::STANDARD.encode(vec![0u8; 5]));
    assert!(api::dispatch("clipboard_push", too_big).is_err(), "密文长度必须等于明文+16 字节 tag");

    // 7. 删除与墓碑跨端同步
    let listed = api::dispatch("clipboard_list", json!({"since_cursor": 0, "limit": 10})).unwrap();
    let cursor_before = listed["cursor"].as_i64().unwrap();
    let deleted = api::dispatch("clipboard_delete", json!({"item_id": "item-0001"})).unwrap();
    assert_eq!(deleted["deleted"], true);
    let delta = api::dispatch("clipboard_list", json!({"since_cursor": cursor_before, "limit": 10})).unwrap();
    let delta_entries = delta["entries"].as_array().unwrap();
    assert_eq!(delta_entries.len(), 1);
    assert_eq!(delta_entries[0]["item_id"], "item-0001");
    assert_eq!(delta_entries[0]["deleted"], true);
    assert!(api::read_blob("item-0001").is_err(), "删除后不可下载");

    // 8. 清空历史
    let cleared = api::dispatch("clipboard_clear", json!({})).unwrap();
    assert_eq!(cleared["cleared"], 1);
    let listed = api::dispatch("clipboard_list", json!({"since_cursor": 0, "limit": 10})).unwrap();
    let remaining = listed["entries"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|e| e["deleted"] == false)
        .count();
    assert_eq!(remaining, 0);

    // 9. 超量保留策略自动清理最旧条目
    api::dispatch("clipboard_set_config", json!({"max_items": 2, "retention_days": 7})).unwrap();
    for (idx, id) in ["item-keep01", "item-keep02", "item-keep03"].iter().enumerate() {
        let event_id = format!("ev-keep-{idx}");
        let text = format!("保留策略文本{idx}");
        let key = crypto::derive_key("node-secret-abc");
        let (nonce, ct) = crypto::encrypt(&key, id, "text", text.as_bytes()).unwrap();
        api::dispatch(
            "clipboard_push",
            json!({
                "event_id": event_id,
                "item": {
                    "item_id": id,
                    "kind": "text",
                    "mime": "text/plain",
                    "size": text.as_bytes().len(),
                    "sha256": crypto::sha256_hex(text.as_bytes()),
                    "nonce": base64::engine::general_purpose::STANDARD.encode(nonce),
                    "created_at": clipboard_module::storage::now_unix(),
                    "device_id": "macos-test",
                    "ciphertext_base64": base64::engine::general_purpose::STANDARD.encode(&ct),
                }
            }),
        )
        .unwrap();
    }
    let listed = api::dispatch("clipboard_list", json!({"since_cursor": 0, "limit": 100})).unwrap();
    let alive: Vec<&serde_json::Value> = listed["entries"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|e| e["deleted"] == false)
        .collect();
    assert_eq!(alive.len(), 2, "超量旧条目应被写入墓碑清理");

    let unknown = api::dispatch("clipboard_nope", json!({})).unwrap_err();
    assert!(unknown.contains("clipboard_unknown_action"));

    api::close();
    let _ = std::fs::remove_dir_all(&dir);
}
