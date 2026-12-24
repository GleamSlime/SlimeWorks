//! 书库搜索历史的节点持久化。
//!
//! 历史保存在节点数据目录，使用同一远程节点的设备读取同一份记录；
//! 节点无头运行，不依赖 Flutter SharedPreferences。

use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;

/// 节点 action 名称（与客户端 `NodeActions` 保持一致）。
const ACTION_GET: &str = "get_novel_search_history";
const ACTION_ADD: &str = "add_novel_search_history";
const ACTION_CLEAR: &str = "clear_novel_search_history";

const HISTORY_LIMIT: usize = 20;
const KEYWORD_MAX_CHARS: usize = 200;
const HISTORY_DIR_NAME: &str = "library";
const HISTORY_FILE_NAME: &str = "search_history.json";

static HISTORY_LOCK: Mutex<()> = Mutex::new(());
static TEMP_SEQUENCE: AtomicU64 = AtomicU64::new(0);

/// 分发书库搜索历史 action，未命中返回 None。
pub async fn try_handle(action: &str, params: &Value) -> Option<Result<Value, String>> {
    match action {
        ACTION_GET => Some(handle_get().await),
        ACTION_ADD => Some(handle_add(params).await),
        ACTION_CLEAR => Some(handle_clear().await),
        _ => None,
    }
}

fn history_path() -> PathBuf {
    super::handlers::get_app_data_path(HISTORY_DIR_NAME).join(HISTORY_FILE_NAME)
}

async fn handle_get() -> Result<Value, String> {
    let items = tokio::task::spawn_blocking(|| read_history(&history_path()))
        .await
        .map_err(|e| format!("读取搜索历史后台任务失败: {e}"))??;
    Ok(json!({"items": items}))
}

async fn handle_add(params: &Value) -> Result<Value, String> {
    let keyword = normalize_keyword(params["keyword"].as_str().unwrap_or(""))?;
    let items = tokio::task::spawn_blocking(move || add_history(&history_path(), &keyword))
        .await
        .map_err(|e| format!("保存搜索历史后台任务失败: {e}"))??;
    Ok(json!({"items": items}))
}

async fn handle_clear() -> Result<Value, String> {
    tokio::task::spawn_blocking(|| clear_history(&history_path()))
        .await
        .map_err(|e| format!("清空搜索历史后台任务失败: {e}"))??;
    Ok(json!({"items": []}))
}

fn normalize_keyword(raw: &str) -> Result<String, String> {
    let keyword = raw.trim();
    if keyword.is_empty() {
        return Err("保存搜索历史失败: keyword 不能为空".to_string());
    }
    if keyword.chars().count() > KEYWORD_MAX_CHARS {
        return Err(format!(
            "保存搜索历史失败: keyword 不能超过 {KEYWORD_MAX_CHARS} 个字符"
        ));
    }
    Ok(keyword.to_string())
}

fn normalize_keywords<'a>(keywords: impl IntoIterator<Item = &'a str>) -> Vec<String> {
    let mut items = Vec::with_capacity(HISTORY_LIMIT);
    for raw in keywords {
        let keyword = raw.trim();
        if keyword.is_empty() || keyword.chars().count() > KEYWORD_MAX_CHARS {
            continue;
        }
        if items.iter().any(|existing| existing == keyword) {
            continue;
        }
        items.push(keyword.to_string());
        if items.len() >= HISTORY_LIMIT {
            break;
        }
    }
    items
}

fn read_history(path: &Path) -> Result<Vec<String>, String> {
    let raw = match fs::read_to_string(path) {
        Ok(raw) => raw,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => {
            return Err(format!("读取书库搜索历史 {} 失败: {error}", path.display()));
        }
    };
    let document: Value = serde_json::from_str(&raw)
        .map_err(|error| format!("解析书库搜索历史 {} 失败: {error}", path.display()))?;
    let list = document
        .get("items")
        .and_then(Value::as_array)
        .ok_or_else(|| "书库搜索历史格式错误: items 必须是数组".to_string())?;
    Ok(normalize_keywords(list.iter().filter_map(Value::as_str)))
}

fn write_history(path: &Path, items: &[String]) -> Result<(), String> {
    let parent = path
        .parent()
        .filter(|dir| !dir.as_os_str().is_empty())
        .ok_or_else(|| format!("书库搜索历史路径无效: {}", path.display()))?;
    fs::create_dir_all(parent)
        .map_err(|error| format!("创建书库搜索历史目录 {} 失败: {error}", parent.display()))?;
    let bytes = serde_json::to_vec(&json!({"items": items}))
        .map_err(|error| format!("序列化书库搜索历史失败: {error}"))?;
    let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
    let temp_path = path.with_file_name(format!(
        ".{}.tmp.{}.{sequence}",
        path.file_name()
            .and_then(|name| name.to_str())
            .unwrap_or(HISTORY_FILE_NAME),
        std::process::id(),
    ));
    fs::write(&temp_path, &bytes)
        .map_err(|error| format!("写入书库搜索历史临时文件失败: {error}"))?;
    fs::rename(&temp_path, path).map_err(|error| {
        let _ = fs::remove_file(&temp_path);
        format!("保存书库搜索历史 {} 失败: {error}", path.display())
    })
}

fn add_history(path: &Path, keyword: &str) -> Result<Vec<String>, String> {
    let _guard = HISTORY_LOCK
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let current = read_history(path)?;
    let mut items = Vec::with_capacity(HISTORY_LIMIT);
    items.push(keyword.to_string());
    for item in current {
        if item != keyword && items.len() < HISTORY_LIMIT {
            items.push(item);
        }
    }
    write_history(path, &items)?;
    Ok(items)
}

fn clear_history(path: &Path) -> Result<(), String> {
    let _guard = HISTORY_LOCK
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    write_history(path, &[])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_history_path(tag: &str) -> PathBuf {
        let sequence = TEMP_SEQUENCE.fetch_add(1, Ordering::Relaxed);
        std::env::temp_dir().join(format!(
            "slime_library_search_history_{tag}_{}_{sequence}.json",
            std::process::id()
        ))
    }

    #[test]
    fn missing_file_returns_empty_history() {
        let path = temp_history_path("missing");
        assert!(read_history(&path).unwrap().is_empty());
    }

    #[test]
    fn add_dedupes_trims_and_caps_limit() {
        let path = temp_history_path("add");
        let _ = fs::remove_file(&path);
        for index in 0..25 {
            let keyword = format!(" 关键词{index} ");
            add_history(&path, keyword.trim()).unwrap();
        }
        let history = read_history(&path).unwrap();
        assert_eq!(history.len(), HISTORY_LIMIT);
        assert_eq!(history[0], "关键词24");

        add_history(&path, "关键词20").unwrap();
        let history = read_history(&path).unwrap();
        assert_eq!(history[0], "关键词20");
        assert_eq!(history.iter().filter(|item| *item == "关键词20").count(), 1);
        let _ = fs::remove_file(&path);
    }

    #[test]
    fn clear_persists_empty_history() {
        let path = temp_history_path("clear");
        let _ = fs::remove_file(&path);
        add_history(&path, "关键词").unwrap();
        clear_history(&path).unwrap();
        assert!(read_history(&path).unwrap().is_empty());
        let raw = fs::read_to_string(&path).unwrap();
        assert_eq!(
            serde_json::from_str::<Value>(&raw).unwrap(),
            json!({"items": []})
        );
        let _ = fs::remove_file(&path);
    }

    #[test]
    fn malformed_file_is_reported_instead_of_overwritten() {
        let path = temp_history_path("malformed");
        fs::write(&path, "not json").unwrap();
        assert!(read_history(&path).is_err());
        assert!(add_history(&path, "关键词").is_err());
        assert_eq!(fs::read_to_string(&path).unwrap(), "not json");
        let _ = fs::remove_file(&path);
    }

    #[test]
    fn invalid_keyword_is_rejected() {
        assert!(normalize_keyword("   ").is_err());
        assert!(normalize_keyword(&"a".repeat(KEYWORD_MAX_CHARS + 1)).is_err());
    }
}
