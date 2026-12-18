//! 书库标签管理与全库扫描的节点 action。
//!
//! 规则读写、扫描执行都在节点侧完成；扫描任务放入阻塞线程池，
//! `start_novel_tag_scan` 立即返回任务状态，客户端轮询
//! `get_novel_tag_scan_status` 获取 N/N 进度，不拉取全库正文。

use novel_reader::api as novel_api;
use serde_json::{json, Value};

/// 节点 action 名称（与客户端 `NodeActions` 保持一致）。
const ACTION_LIST_RULES: &str = "list_novel_tag_rules";
const ACTION_SAVE_RULE: &str = "save_novel_tag_rule";
const ACTION_DELETE_RULE: &str = "delete_novel_tag_rule";
const ACTION_START_SCAN: &str = "start_novel_tag_scan";
const ACTION_SCAN_STATUS: &str = "get_novel_tag_scan_status";

/// 是否为标签管理相关 action。
pub fn handles(action: &str) -> bool {
    matches!(
        action,
        ACTION_LIST_RULES
            | ACTION_SAVE_RULE
            | ACTION_DELETE_RULE
            | ACTION_START_SCAN
            | ACTION_SCAN_STATUS
    )
}

/// 分发标签管理 action，未命中返回 None。
pub async fn try_handle(action: &str, params: &Value) -> Option<Result<Value, String>> {
    match action {
        ACTION_LIST_RULES => Some(handle_list_rules().await),
        ACTION_SAVE_RULE => Some(handle_save_rule(params).await),
        ACTION_DELETE_RULE => Some(handle_delete_rule(params).await),
        ACTION_START_SCAN => Some(handle_start_scan(params).await),
        ACTION_SCAN_STATUS => Some(handle_scan_status(params).await),
        _ => None,
    }
}

fn require_rule_id(params: &Value, action_label: &str) -> Result<String, String> {
    let rule_id = params["rule_id"].as_str().unwrap_or("").trim();
    if rule_id.is_empty() {
        return Err(format!("{action_label}: rule_id 不能为空"));
    }
    Ok(rule_id.to_string())
}

/// 兼容 `rule` 对象、`rule_json` 字符串和扁平字段三种传参形式。
fn parse_rule_input(params: &Value) -> Result<String, String> {
    if let Some(rule) = params.get("rule") {
        if !rule.is_object() {
            return Err("保存标签规则失败: rule 必须是对象".to_string());
        }
        return Ok(rule.to_string());
    }
    if let Some(raw) = params.get("rule_json").and_then(Value::as_str) {
        return Ok(raw.to_string());
    }
    let keywords = params
        .get("keywords")
        .cloned()
        .unwrap_or_else(|| json!([]));
    if !keywords.is_array() {
        return Err("保存标签规则失败: keywords 必须是字符串数组".to_string());
    }
    Ok(json!({
        "id": params.get("id").and_then(Value::as_str).unwrap_or(""),
        "name": params.get("name").and_then(Value::as_str).unwrap_or(""),
        "regex": params.get("regex").and_then(Value::as_str).unwrap_or(""),
        "keywords": keywords,
    })
    .to_string())
}

async fn handle_list_rules() -> Result<Value, String> {
    let raw = tokio::task::spawn_blocking(novel_api::list_tag_rules_json)
        .await
        .map_err(|e| format!("读取标签规则后台任务失败: {e}"))?
        .map_err(|e| format!("读取标签规则失败: {e}"))?;
    serde_json::from_str::<Value>(&raw).map_err(|e| format!("解析标签规则失败: {e}"))
}

async fn handle_save_rule(params: &Value) -> Result<Value, String> {
    let rule_json = parse_rule_input(params)?;
    let raw = tokio::task::spawn_blocking(move || novel_api::save_tag_rule_json(&rule_json))
        .await
        .map_err(|e| format!("保存标签规则后台任务失败: {e}"))?
        .map_err(|e| format!("保存标签规则失败: {e}"))?;
    serde_json::from_str::<Value>(&raw).map_err(|e| format!("解析标签规则失败: {e}"))
}

async fn handle_delete_rule(params: &Value) -> Result<Value, String> {
    let rule_id = require_rule_id(params, "删除标签规则失败")?;
    let removed_books = tokio::task::spawn_blocking(move || novel_api::delete_tag_rule(&rule_id))
        .await
        .map_err(|e| format!("删除标签规则后台任务失败: {e}"))?
        .map_err(|e| format!("删除标签规则失败: {e}"))?;
    Ok(json!({"ok": true, "removed_books": removed_books}))
}

async fn handle_start_scan(params: &Value) -> Result<Value, String> {
    let rule_id = require_rule_id(params, "启动标签扫描失败")?;
    let status = novel_api::start_tag_scan(rule_id)
        .await
        .map_err(|e| format!("启动标签扫描失败: {e}"))?;
    serde_json::to_value(status).map_err(|e| format!("序列化扫描状态失败: {e}"))
}

async fn handle_scan_status(params: &Value) -> Result<Value, String> {
    let job_id = params
        .get("job_id")
        .and_then(Value::as_str)
        .map(|value| value.trim().to_string())
        .filter(|value| !value.is_empty());
    let status = tokio::task::spawn_blocking(move || novel_api::get_tag_scan_status(job_id))
        .await
        .map_err(|e| format!("查询标签扫描状态后台任务失败: {e}"))?
        .map_err(|e| format!("查询标签扫描状态失败: {e}"))?;
    match status {
        Some(status) => {
            serde_json::to_value(status).map_err(|e| format!("序列化扫描状态失败: {e}"))
        }
        None => Ok(Value::Null),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognizes_all_tag_actions() {
        assert!(handles(ACTION_LIST_RULES));
        assert!(handles(ACTION_SAVE_RULE));
        assert!(handles(ACTION_DELETE_RULE));
        assert!(handles(ACTION_START_SCAN));
        assert!(handles(ACTION_SCAN_STATUS));
        assert!(!handles("get_novel_details"));
    }

    #[test]
    fn parse_rule_input_accepts_rule_object_json_and_flat_params() {
        let object_json = parse_rule_input(&json!({
            "rule": {"id": "r1", "name": "星辰", "regex": "星.*辰", "keywords": ["星辰"]}
        }))
        .unwrap();
        let parsed: novel_api::TagRule = serde_json::from_str(&object_json).unwrap();
        assert_eq!(parsed.name, "星辰");
        assert_eq!(parsed.keywords, vec!["星辰".to_string()]);

        let raw_json = parse_rule_input(&json!({
            "rule_json": "{\"id\":\"r2\",\"name\":\"魔法\",\"regex\":\"\",\"keywords\":[\"魔法\"]}"
        }))
        .unwrap();
        let parsed: novel_api::TagRule = serde_json::from_str(&raw_json).unwrap();
        assert_eq!(parsed.id, "r2");

        let flat_json = parse_rule_input(&json!({
            "name": "武侠", "regex": "江湖", "keywords": ["武功"]
        }))
        .unwrap();
        let parsed: novel_api::TagRule = serde_json::from_str(&flat_json).unwrap();
        assert_eq!(parsed.name, "武侠");
        assert_eq!(parsed.keywords, vec!["武功".to_string()]);

        assert!(parse_rule_input(&json!({"rule": "bad"})).is_err());
        assert!(parse_rule_input(&json!({"name": "x", "keywords": "bad"})).is_err());
    }

    #[test]
    fn require_rule_id_trims_and_rejects_blank() {
        assert_eq!(
            require_rule_id(&json!({"rule_id": " r1 "}), "测试").unwrap(),
            "r1"
        );
        assert!(require_rule_id(&json!({}), "测试").unwrap_err().contains("不能为空"));
        assert!(require_rule_id(&json!({"rule_id": "  "}), "测试")
            .unwrap_err()
            .contains("不能为空"));
    }
}
