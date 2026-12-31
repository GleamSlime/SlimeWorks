//! `clipboard_*` 动作的 JSON 分发入口：节点与客户端复用同一实现。

use crate::storage;
use crate::types::ItemInput;
use serde_json::{json, Value};

static INIT_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

/// 初始化：`data_dir` 为数据根目录，在其下创建 `clipboard/`（blobs + clipboard.db）。
/// 节点与主应用都使用同一目录约定；重复初始化同一目录幂等。
pub fn init(data_dir: &str) -> Result<(), String> {
    let _guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = std::path::Path::new(data_dir).join("clipboard");
    storage::init(&dir.to_string_lossy())
}

/// 直接以 `clipboard/` 目录初始化（单元测试/节点惰性初始化用）。
pub fn init_with_clipboard_dir(clipboard_dir: &str) -> Result<(), String> {
    let _guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    storage::init(clipboard_dir)
}

pub fn is_ready() -> bool {
    storage::is_ready()
}

pub fn close() {
    storage::close();
}

fn str_field(params: &Value, key: &str) -> String {
    params
        .get(key)
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string()
}

fn item_to_json(meta: &crate::types::ItemMeta) -> Value {
    let mut value = json!({
        "item_id": meta.item_id,
        "kind": meta.kind,
        "mime": meta.mime,
        "size": meta.size,
        "sha256": meta.sha256,
        "nonce": meta.nonce,
        "created_at": meta.created_at,
        "device_id": meta.device_id,
        "deleted": meta.deleted,
    });
    if !meta.deleted {
        value["blob_path"] = json!(format!(
            "/node/clipboard/blob?item_id={}",
            meta.item_id
        ));
    }
    value
}

/// 分发 `clipboard_*` action；未知动作返回 `clipboard_unknown_action`。
pub fn dispatch(action: &str, params: Value) -> Result<Value, String> {
    match action {
        "clipboard_push" => {
            let event_id = str_field(&params, "event_id");
            let raw_item = params
                .get("item")
                .cloned()
                .ok_or_else(|| "缺少 item 对象".to_string())?;
            let item: ItemInput =
                serde_json::from_value(raw_item).map_err(|e| format!("剪切板条目字段无效: {e}"))?;
            let (accepted, duplicate, cursor) = storage::push(&event_id, &item)?;
            Ok(json!({
                "accepted": accepted,
                "duplicate": duplicate,
                "cursor": cursor,
            }))
        }
        "clipboard_list" => {
            let since_cursor = params
                .get("since_cursor")
                .and_then(|v| v.as_i64())
                .unwrap_or(0);
            let limit = params.get("limit").and_then(|v| v.as_i64());
            let (cursor, entries, has_more) = storage::list(since_cursor, limit)?;
            let list: Vec<Value> = entries.iter().map(item_to_json).collect();
            Ok(json!({
                "cursor": cursor,
                "entries": list,
                "has_more": has_more,
            }))
        }
        "clipboard_delete" => {
            let item_id = str_field(&params, "item_id");
            let (deleted, cursor) = storage::delete_item(&item_id)?;
            Ok(json!({ "deleted": deleted, "cursor": cursor }))
        }
        "clipboard_clear" => {
            let (cleared, cursor) = storage::clear()?;
            Ok(json!({ "cleared": cleared, "cursor": cursor }))
        }
        "clipboard_get_config" => {
            let cfg = storage::get_config()?;
            Ok(json!({ "config": cfg }))
        }
        "clipboard_set_config" => {
            let max_items = params.get("max_items").and_then(|v| v.as_i64());
            let retention_days = params.get("retention_days").and_then(|v| v.as_i64());
            let cfg = storage::set_config(max_items, retention_days)?;
            Ok(json!({ "config": cfg }))
        }
        other => Err(format!("clipboard_unknown_action: 未知剪切板动作 {other}")),
    }
}

/// 供下载路由读取密文 blob 与元数据。
pub fn read_blob(item_id: &str) -> Result<(Vec<u8>, crate::types::ItemMeta), String> {
    storage::read_blob(item_id)
}
