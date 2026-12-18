use serde_json::{json, Value};
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

const SCHEMA_VERSION: u64 = 2;
const MAX_SECTIONS: usize = 30;
const MAX_ITEMS: usize = 200;
const MAX_SECTION_ID_CHARS: usize = 80;
const MAX_TITLE_CHARS: usize = 30;
const MAX_WIDGET_ID_CHARS: usize = 100;
const MAX_CONFIG_BYTES: usize = 8 * 1024;
const MAX_DOCUMENT_BYTES: usize = 256 * 1024;
const LAYOUT_FILE_NAME: &str = "dashboard_layout.json";
const DEFAULT_SECTION_ID: &str = "section_main";

/// 必须与 lib/pages/dashboard/dashboard_widget_catalog.dart 的 DashboardWidgets
/// 常量保持同步；新增 Dart 组件 id 时也要更新这里。
const KNOWN_WIDGET_IDS: &[&str] = &[
    "metric_cpu",
    "metric_memory",
    "metric_rx",
    "metric_tx",
    "metric_node_requests",
    "insight_ledger",
    "insight_power",
    "insight_mijia",
    "library_favorites",
    "library_longest",
    "library_recent",
    "library_continue",
    "library_recent_imports",
    "ambient_clock",
    "ambient_weather",
    "ambient_temperature",
    "feature_capture",
    "feature_ledger",
    "feature_markdown",
    "feature_aliyun",
    "feature_tools",
    "feature_media",
    "feature_lan_transfer",
    "feature_power_stats",
    "feature_mijia",
    "feature_game",
    "feature_manga",
    "feature_music",
    "feature_library",
    "feature_novel",
    "feature_device_wake",
    "feature_sentry_log",
];

const WIDGET_SIZES: &[&str] = &[
    "default", "small", "medium", "large", "long", "wide", "tall",
];

/// 同一进程内串行化“读当前 revision → 校验 → 替换文件”，避免并发保存丢 revision。
static SAVE_LOCK: Mutex<()> = Mutex::new(());
static TEMP_FILE_SEQUENCE: AtomicU64 = AtomicU64::new(0);

fn layout_path() -> PathBuf {
    super::handlers::get_app_data_path("dashboard").join(LAYOUT_FILE_NAME)
}

fn default_document() -> Value {
    json!({
        "schemaVersion": SCHEMA_VERSION,
        "revision": 0,
        "updatedAt": null,
        "sections": [{
            "id": DEFAULT_SECTION_ID,
            "title": "主要",
            "items": []
        }]
    })
}

/// 测试用纯函数入口：校验客户端文档并只保留节点认可的字段。
#[cfg(test)]
fn validate_and_normalize(document: &Value, revision: u64) -> Result<Value, String> {
    normalize_document(document, revision, None)
}

fn normalize_document(
    document: &Value,
    revision: u64,
    updated_at: Option<&str>,
) -> Result<Value, String> {
    if !document.is_object() {
        return Err("布局文档必须是 JSON 对象".to_string());
    }
    if document.get("schemaVersion").and_then(Value::as_u64) != Some(SCHEMA_VERSION) {
        return Err("仅支持整数 schemaVersion=2".to_string());
    }

    // 先按客户端提交的紧凑 JSON 计量，避免靠未知字段绕过整文档大小限制。
    let request_bytes =
        serde_json::to_vec(document).map_err(|error| format!("序列化布局文档失败: {error}"))?;
    if request_bytes.len() > MAX_DOCUMENT_BYTES {
        return Err("整个布局文档不能超过 256KB".to_string());
    }

    let raw_sections = document
        .get("sections")
        .and_then(Value::as_array)
        .ok_or_else(|| "sections 必须是数组".to_string())?;
    if raw_sections.is_empty() || raw_sections.len() > MAX_SECTIONS {
        return Err("sections 数量必须为 1..=30".to_string());
    }

    let mut section_ids = HashSet::new();
    let mut widget_ids = HashSet::new();
    let mut total_items = 0usize;
    let mut sections = Vec::with_capacity(raw_sections.len());

    for (section_index, raw_section) in raw_sections.iter().enumerate() {
        let section = raw_section
            .as_object()
            .ok_or_else(|| format!("第 {section_index} 个分区必须是 JSON 对象"))?;
        let section_id = section
            .get("id")
            .and_then(Value::as_str)
            .ok_or_else(|| format!("第 {section_index} 个分区 id 必须是字符串"))?;
        if section_id.trim().is_empty() {
            return Err("分区 id 不能为空".to_string());
        }
        if section_id.chars().count() > MAX_SECTION_ID_CHARS {
            return Err("分区 id 不能超过 80 个字符".to_string());
        }
        if !section_ids.insert(section_id.to_string()) {
            return Err(format!("分区 id 重复: {section_id}"));
        }

        let raw_title = section
            .get("title")
            .and_then(Value::as_str)
            .ok_or_else(|| format!("分区 {section_id} 的 title 必须是字符串"))?;
        let title = raw_title.trim();
        let title_chars = title.chars().count();
        if !(1..=MAX_TITLE_CHARS).contains(&title_chars) {
            return Err(format!(
                "分区 {section_id} 的 title trim 后必须为 1..=30 个字符"
            ));
        }

        let raw_items = section
            .get("items")
            .and_then(Value::as_array)
            .ok_or_else(|| format!("分区 {section_id} 的 items 必须是数组"))?;
        let mut items = Vec::with_capacity(raw_items.len());

        for (item_index, raw_item) in raw_items.iter().enumerate() {
            total_items += 1;
            if total_items > MAX_ITEMS {
                return Err("组件 items 总数不能超过 200".to_string());
            }

            let item = raw_item.as_object().ok_or_else(|| {
                format!("分区 {section_id} 第 {item_index} 个组件必须是 JSON 对象")
            })?;
            let widget_id = item
                .get("widgetId")
                .and_then(Value::as_str)
                .ok_or_else(|| {
                    format!("分区 {section_id} 第 {item_index} 个组件 widgetId 必须是字符串")
                })?;
            if widget_id.trim().is_empty() {
                return Err("组件 widgetId 不能为空".to_string());
            }
            if widget_id.chars().count() > MAX_WIDGET_ID_CHARS {
                return Err("组件 widgetId 不能超过 100 个字符".to_string());
            }
            if !KNOWN_WIDGET_IDS.contains(&widget_id) {
                return Err(format!("未知组件: {widget_id}"));
            }
            if !widget_ids.insert(widget_id.to_string()) {
                return Err(format!("组件 widgetId 全局重复: {widget_id}"));
            }

            let size = item
                .get("size")
                .and_then(Value::as_str)
                .ok_or_else(|| format!("组件 {widget_id} 的 size 必须是字符串"))?;
            if !WIDGET_SIZES.contains(&size) {
                return Err(format!("组件 {widget_id} 的 size 非法: {size}"));
            }

            let config = item
                .get("config")
                .and_then(Value::as_object)
                .ok_or_else(|| format!("组件 {widget_id} 的 config 必须是 JSON 对象"))?;
            let config_bytes = serde_json::to_vec(config)
                .map_err(|error| format!("序列化组件 {widget_id} 的 config 失败: {error}"))?;
            if config_bytes.len() > MAX_CONFIG_BYTES {
                return Err(format!("组件 {widget_id} 的 config 序列化后不能超过 8KB"));
            }

            items.push(json!({
                "widgetId": widget_id,
                "size": size,
                "config": config,
            }));
        }

        sections.push(json!({
            "id": section_id,
            "title": title,
            "items": items,
        }));
    }

    let normalized = json!({
        "schemaVersion": SCHEMA_VERSION,
        "revision": revision,
        "updatedAt": updated_at,
        "sections": sections,
    });
    let stored_bytes = serde_json::to_vec(&normalized)
        .map_err(|error| format!("序列化规整后的布局文档失败: {error}"))?;
    if stored_bytes.len() > MAX_DOCUMENT_BYTES {
        return Err("规整后的整个布局文档不能超过 256KB".to_string());
    }
    Ok(normalized)
}

/// 读取并完整校验现有文件。None 仅表示文件不存在；损坏、超长或字段非法均报错，
/// 调用方不得把这些情况当成“无布局”，否则下一次保存会覆盖用户数据。
fn read_layout_file(path: &Path) -> Result<Option<Value>, String> {
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(format!("读取概览布局 {} 失败: {error}", path.display())),
    };
    if bytes.len() > MAX_DOCUMENT_BYTES {
        return Err(format!(
            "概览布局文件 {} 超过 256KB，拒绝覆盖",
            path.display()
        ));
    }
    let document: Value = serde_json::from_slice(&bytes)
        .map_err(|error| format!("解析概览布局 {} 失败: {error}", path.display()))?;
    let revision = match document.get("revision") {
        None | Some(Value::Null) => 0,
        Some(value) => value
            .as_u64()
            .ok_or_else(|| "概览布局 revision 必须是非负整数".to_string())?,
    };
    let updated_at = match document.get("updatedAt") {
        None | Some(Value::Null) => None,
        Some(value) => Some(
            value
                .as_str()
                .ok_or_else(|| "概览布局 updatedAt 必须是字符串或 null".to_string())?
                .to_string(),
        ),
    };
    normalize_document(&document, revision, updated_at.as_deref())
        .map(Some)
        .map_err(|error| format!("概览布局 {} 校验失败: {error}", path.display()))
}

fn get_layout_from(path: &Path) -> Result<Value, String> {
    Ok(read_layout_file(path)?.unwrap_or_else(default_document))
}

fn now_millis_string() -> Result<String, String> {
    let millis = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|error| format!("生成布局 updatedAt 失败: {error}"))?
        .as_millis();
    Ok(millis.to_string())
}

fn atomic_write_layout(path: &Path, document: &Value) -> Result<(), String> {
    let parent = path
        .parent()
        .filter(|parent| !parent.as_os_str().is_empty())
        .ok_or_else(|| format!("概览布局路径 {} 缺少父目录", path.display()))?;
    fs::create_dir_all(parent)
        .map_err(|error| format!("创建概览布局目录 {} 失败: {error}", parent.display()))?;

    let bytes =
        serde_json::to_vec(document).map_err(|error| format!("序列化概览布局失败: {error}"))?;
    let sequence = TEMP_FILE_SEQUENCE.fetch_add(1, Ordering::Relaxed);
    let temp_path = path.with_file_name(format!(
        ".{}.tmp.{}.{}.{}",
        path.file_name()
            .and_then(|name| name.to_str())
            .unwrap_or("dashboard_layout.json"),
        std::process::id(),
        sequence,
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|duration| duration.as_nanos())
            .unwrap_or(0)
    ));
    fs::write(&temp_path, bytes)
        .map_err(|error| format!("写入临时概览布局 {} 失败: {error}", temp_path.display()))?;

    // Unix 直接原子替换；Rust 在 Windows 的 rename 也使用 MOVEFILE_REPLACE_EXISTING。
    if let Err(error) = fs::rename(&temp_path, path) {
        let _ = fs::remove_file(&temp_path);
        return Err(format!("替换概览布局 {} 失败: {error}", path.display()));
    }
    Ok(())
}

fn save_layout_to(path: &Path, document: &Value) -> Result<Value, String> {
    let _guard = SAVE_LOCK
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());

    // 先确认旧文件可解析、可校验，再接受新文档；损坏文件必须保留给用户排查。
    let current = read_layout_file(path)?;
    let current_revision = current
        .as_ref()
        .and_then(|value| value.get("revision"))
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let revision = current_revision
        .checked_add(1)
        .ok_or_else(|| "概览布局 revision 已达上限，无法继续递增".to_string())?;
    let updated_at = now_millis_string()?;

    // 客户端传入的 revision/updatedAt 全部忽略，以节点磁盘当前值和时钟为准。
    let normalized = normalize_document(document, revision, Some(&updated_at))?;
    atomic_write_layout(path, &normalized)?;
    Ok(normalized)
}

/// 读取节点数据目录中的概览布局；从未保存时返回默认单分区但不落盘。
pub fn get_layout() -> Result<Value, String> {
    get_layout_from(&layout_path())
}

/// 完整替换概览布局，revision 以节点磁盘为准递增。
pub fn save_layout(document: &Value) -> Result<Value, String> {
    save_layout_to(&layout_path(), document)
}

#[cfg(test)]
mod tests {
    use super::{get_layout_from, save_layout_to, validate_and_normalize, DEFAULT_SECTION_ID};
    use serde_json::{json, Value};
    use std::fs;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    static TEMP_SEQUENCE: AtomicU64 = AtomicU64::new(0);

    fn item(widget_id: &str, size: &str, config: Value) -> Value {
        json!({
            "widgetId": widget_id,
            "size": size,
            "config": config,
            "unknownItemField": "应被丢弃"
        })
    }

    fn section(id: &str, title: &str, items: Vec<Value>) -> Value {
        json!({ "id": id, "title": title, "items": items, "unknownSectionField": true })
    }

    fn document(sections: Value) -> Value {
        json!({
            "schemaVersion": 2,
            "revision": 999,
            "updatedAt": "客户端时间应被忽略",
            "sections": sections,
            "unknownTopLevelField": "应被丢弃"
        })
    }

    fn valid_document() -> Value {
        document(json!([section(
            "section_main",
            "  主要  ",
            vec![item(
                "ambient_weather",
                "medium",
                json!({
                    "mode": "manual",
                    "city": "杭州",
                    "lat": 30.29,
                    "lon": 120.16,
                    "region": "浙江省",
                    "country": "中国"
                }),
            )],
        )]))
    }

    fn normalize(document: &Value) -> Result<Value, String> {
        validate_and_normalize(document, 7)
    }

    fn assert_invalid(document: Value) {
        assert!(
            normalize(&document).is_err(),
            "非法布局应被拒绝: {document}"
        );
    }

    fn temp_path(tag: &str) -> PathBuf {
        let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
        let dir = std::env::temp_dir().join(format!(
            "slime_dashboard_layout_{tag}_{}_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos(),
            sequence
        ));
        fs::create_dir_all(&dir).expect("创建布局测试目录");
        dir.join("dashboard_layout.json")
    }

    #[test]
    fn rejects_empty_sections() {
        assert_invalid(document(json!([])));
    }

    #[test]
    fn rejects_duplicate_section_ids() {
        assert_invalid(document(json!([
            section("same", "一", vec![]),
            section("same", "二", vec![]),
        ])));
    }

    #[test]
    fn rejects_blank_and_too_long_titles() {
        assert_invalid(document(json!([section("s1", "   ", vec![])])));
        assert_invalid(document(json!([section("s1", &"字".repeat(31), vec![])])));
    }

    #[test]
    fn rejects_invalid_size_and_unknown_widget() {
        assert_invalid(document(json!([section(
            "s1",
            "主要",
            vec![item("metric_cpu", "huge", json!({}))],
        )])));
        assert_invalid(document(json!([section(
            "s1",
            "主要",
            vec![item("widget_not_in_dart_catalog", "default", json!({}))],
        )])));
    }

    #[test]
    fn rejects_duplicate_widget_ids_across_sections() {
        assert_invalid(document(json!([
            section("s1", "一", vec![item("metric_cpu", "default", json!({}))]),
            section("s2", "二", vec![item("metric_cpu", "default", json!({}))]),
        ])));
    }

    #[test]
    fn rejects_config_larger_than_8kb_and_non_object_config() {
        assert_invalid(document(json!([section(
            "s1",
            "主要",
            vec![item(
                "metric_cpu",
                "default",
                json!({"blob": "x".repeat(8192)})
            )],
        )])));
        assert_invalid(document(json!([section(
            "s1",
            "主要",
            vec![item("metric_cpu", "default", json!([]))],
        )])));
    }

    #[test]
    fn normalizes_titles_and_drops_unknown_fields() {
        let normalized = normalize(&valid_document()).expect("合法布局应通过");
        assert_eq!(normalized["schemaVersion"], 2);
        assert_eq!(normalized["revision"], 7);
        assert_eq!(normalized["updatedAt"], Value::Null);
        assert_eq!(normalized["sections"][0]["title"], "主要");
        let config = &normalized["sections"][0]["items"][0]["config"];
        assert_eq!(config["city"], "杭州");
        assert_eq!(config["mode"], "manual");
        assert_eq!(config["lat"], 30.29);
        assert_eq!(config["lon"], 120.16);
        assert_eq!(config["region"], "浙江省");
        assert!(normalized.get("unknownTopLevelField").is_none());
        assert!(normalized["sections"][0]
            .get("unknownSectionField")
            .is_none());
        assert!(normalized["sections"][0]["items"][0]
            .get("unknownItemField")
            .is_none());
    }

    #[test]
    fn missing_file_returns_default_without_creating_it() {
        let path = temp_path("missing");
        let loaded = get_layout_from(&path).expect("无文件应返回默认文档");
        assert_eq!(loaded["schemaVersion"], 2);
        assert_eq!(loaded["revision"], 0);
        assert_eq!(loaded["updatedAt"], Value::Null);
        assert_eq!(loaded["sections"][0]["id"], DEFAULT_SECTION_ID);
        assert_eq!(loaded["sections"][0]["title"], "主要");
        assert_eq!(loaded["sections"][0]["items"], json!([]));
        assert!(!path.exists(), "默认文档不能静默落盘");
    }

    #[test]
    fn save_replaces_document_and_increments_disk_revision() {
        let path = temp_path("revision");
        let first = save_layout_to(&path, &valid_document()).expect("首次保存应成功");
        assert_eq!(first["revision"], 1);
        assert!(first["updatedAt"].as_str().is_some());

        let second = save_layout_to(&path, &valid_document()).expect("再次保存应成功");
        assert_eq!(second["revision"], 2, "必须忽略客户端 revision=999");

        let loaded = get_layout_from(&path).expect("保存后应可读取");
        assert_eq!(loaded["revision"], 2);
        assert_eq!(loaded["sections"][0]["title"], "主要");
        assert!(path.is_file());
    }

    #[test]
    fn corrupted_file_blocks_read_and_overwrite() {
        let path = temp_path("corrupt");
        fs::write(&path, b"{not json").expect("写入损坏文件");
        assert!(get_layout_from(&path).is_err());

        let error = save_layout_to(&path, &valid_document()).expect_err("损坏文件不得被覆盖");
        assert!(!error.is_empty());
        assert_eq!(fs::read(&path).unwrap(), b"{not json");
    }
}
