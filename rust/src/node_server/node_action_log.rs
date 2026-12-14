use serde_json::{Map, Value};

/// 在结构化设备日志的共同入库边界处理 node_action。
///
/// `markdown_backup_set_secret` 的 `value` 不按常规敏感字段命名，必须按 action
/// 精确打码；`kind` 与 `vault_id` 保留用于定位备份配置问题。
pub fn sanitize_extra(category: &str, extra: &Value) -> Value {
    let mut extra = extra.clone();
    if category == "node_action"
        && extra.get("action").and_then(Value::as_str)
            == Some("markdown_backup_set_secret")
    {
        if let Some(params) = extra.get_mut("params").and_then(Value::as_object_mut) {
            mask_value(params);
        }
    }
    super::debug_logs::redact_value("extra", extra, 0)
}

fn mask_value(params: &mut Map<String, Value>) {
    if params.contains_key("value") {
        params.insert("value".to_string(), Value::String("***".to_string()));
    }
}

/// 用原始事件里的秘密清理最终规范化事件的 message/error/stack 等文本。
/// `extra` 已先由 [sanitize_extra] 打码；这里堵住异常和堆栈重复携带秘密的路径。
pub fn sanitize_event(mut event: Value, source: &Value) -> Value {
    let Some(secret) = source
        .get("extra")
        .and_then(|extra| {
            let action = extra.get("action").and_then(Value::as_str)?;
            (action == "markdown_backup_set_secret").then_some(extra)
        })
        .and_then(|extra| extra.get("params"))
        .and_then(|params| params.get("value"))
        .and_then(Value::as_str)
        .filter(|secret| !secret.is_empty())
    else {
        return event;
    };
    replace_secret_in_strings(&mut event, secret);
    event
}

fn replace_secret_in_strings(value: &mut Value, secret: &str) {
    match value {
        Value::String(text) => *text = text.replace(secret, "***"),
        Value::Array(items) => {
            for item in items {
                replace_secret_in_strings(item, secret);
            }
        }
        Value::Object(items) => {
            for item in items.values_mut() {
                replace_secret_in_strings(item, secret);
            }
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn backup_secret_value_is_masked_but_kind_and_vault_are_kept() {
        let safe = sanitize_extra(
            "node_action",
            &json!({
                "action": "markdown_backup_set_secret",
                "params": {
                    "kind": "vault_password",
                    "vault_id": "vault-1",
                    "value": "node-log-secret"
                }
            }),
        );
        let text = safe.to_string();
        assert!(!text.contains("node-log-secret"));
        assert_eq!(safe["params"]["value"], json!("***"));
        assert_eq!(safe["params"]["kind"], json!("vault_password"));
        assert_eq!(safe["params"]["vault_id"], json!("vault-1"));
    }

    #[test]
    fn error_and_stack_are_scrubbed_with_original_secret() {
        let source = json!({
            "category": "node_action",
            "extra": {
                "action": "markdown_backup_set_secret",
                "params": {"value": "leaked-secret", "kind": "smtp_password"}
            }
        });
        let normalized = json!({
            "category": "node_action",
            "message": "failed leaked-secret",
            "error": "secret leaked-secret",
            "stack": "frame leaked-secret",
            "extra": sanitize_extra("node_action", &source["extra"]),
        });
        let safe = sanitize_event(normalized, &source);
        let text = safe.to_string();
        assert!(!text.contains("leaked-secret"));
        assert_eq!(safe["error"], json!("secret ***"));
        assert_eq!(safe["stack"], json!("frame ***"));
        assert_eq!(safe["extra"]["params"]["kind"], json!("smtp_password"));
    }

    #[test]
    fn ordinary_action_named_value_is_not_masked_by_backup_rule() {
        let safe = sanitize_extra(
            "node_action",
            &json!({"action": "save_layout", "params": {"value": "layout"}}),
        );
        assert_eq!(safe["params"]["value"], json!("layout"));
    }
}
