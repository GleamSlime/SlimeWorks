//! 节点日志与结构化事件共用的敏感信息脱敏。
//!
//! 键名覆盖精确名、后缀与包含匹配（如 `newPassword` / `db_password` / `accessToken`），
//! 字符串值统一走文本脱敏，防止密钥藏在 `password=...`、Authorization 头或 URL 参数里。

use regex::Regex;
use serde_json::{json, Map, Value};
use std::sync::OnceLock;

const EXACT_KEYS: &[&str] = &[
    "password",
    "passwd",
    "pwd",
    "auth",
    "authcode",
    "authorization",
    "accesscode",
    "code",
    "verifycode",
    "smscode",
    "token",
    "accesstoken",
    "refreshtoken",
    "cookie",
    "setcookie",
    "secret",
    "apikey",
    "privatekey",
    "credential",
    "credentials",
    "session",
    "swauth",
];

const SENSITIVE_FRAGMENTS: &[&str] = &[
    "password",
    "passwd",
    "pwd",
    "secret",
    "token",
    "credential",
    "apikey",
    "privatekey",
    "accesskey",
    "secretkey",
    "authcode",
    "accesscode",
    "verifycode",
    "smscode",
    "cookie",
    "session",
    "swauth",
];

fn normalize_key(key: &str) -> String {
    let mut normalized = String::with_capacity(key.len() + 8);
    for ch in key.trim().chars() {
        if ch.is_uppercase() {
            normalized.push('_');
            normalized.push(ch.to_ascii_lowercase());
        } else {
            normalized.push(ch.to_ascii_lowercase());
        }
    }
    normalized
        .trim_matches(|c| c == '_' || c == '-' || c == '.')
        .replace(['_', '-', '.'], "")
}

/// 判断字段名是否敏感：覆盖精确名、后缀/包含（如 `user_password`、`dbPassword`）及中文关键字。
pub(crate) fn sensitive_key(key: &str) -> bool {
    let compact = normalize_key(key);
    EXACT_KEYS.contains(&compact.as_str())
        || SENSITIVE_FRAGMENTS.iter().any(|frag| compact.contains(frag))
        || key.contains("密码")
        || key.contains("授权码")
        || key.contains("验证码")
        || key.contains("令牌")
        || key.contains("密钥")
        || key.contains("凭据")
}

fn secret_patterns() -> &'static [Regex] {
    static PATTERNS: OnceLock<Vec<Regex>> = OnceLock::new();
    PATTERNS.get_or_init(|| {
        vec![
            Regex::new(r"(?i)((?:bearer|basic)\s+)[A-Za-z0-9._~+/=-]+").unwrap(),
            Regex::new(
                r"(?i)((?:cookie|set-cookie|authorization)\s*[:=]\s*)[^;\r\n,]+",
            )
            .unwrap(),
            Regex::new(
                r#"(?i)((?:sw_auth|auth|auth_code|access_code|token|access_token|refresh_token|password|passwd|pwd|code|secret|api_key|apikey|private_key|privatekey|credential|credentials|cookie|session)=)([^&\s"']+)"#,
            )
            .unwrap(),
            Regex::new(
                r#"(?i)(["']?(?:sw_auth|auth|auth_code|access_code|token|access_token|refresh_token|password|passwd|pwd|code|secret|api_key|apikey|private_key|privatekey|credential|credentials|cookie|session|authorization)["']?\s*[:：]\s*)(?:"[^"]*"|'[^']*'|[^\s,"'&}]+)"#,
            )
            .unwrap(),
            Regex::new(
                r#"(?i)((?:\\+["']?(?:sw_auth|auth|auth_code|access_code|token|access_token|refresh_token|password|passwd|pwd|code|secret|api_key|apikey|private_key|privatekey|credential|credentials|cookie|session|authorization)\\+["']?\s*[:：]\s*\\?["']?))([^,"'\\}]+)"#,
            )
            .unwrap(),
        ]
    })
}

pub(crate) fn redact_text(input: &str, max_chars: usize) -> String {
    let mut value = input.replace(['\r', '\n'], " ⏎ ");
    for pattern in secret_patterns() {
        value = pattern
            .replace_all(&value, |caps: &regex::Captures<'_>| {
                if let Some(prefix) = caps.get(1) {
                    format!("{}***", prefix.as_str())
                } else {
                    "***".to_string()
                }
            })
            .to_string();
    }
    let mut chars = value.chars();
    let truncated: String = chars.by_ref().take(max_chars).collect();
    if chars.next().is_some() {
        format!("{}…[截断]", truncated)
    } else {
        truncated
    }
}

pub(crate) fn redact_value(key: &str, value: Value, depth: usize) -> Value {
    if depth > 5 {
        return json!("[嵌套过深]");
    }
    if sensitive_key(key) {
        return json!("***");
    }
    match value {
        Value::Object(map) => {
            let mut out = Map::new();
            for (k, v) in map.into_iter().take(80) {
                out.insert(k.clone(), redact_value(&k, v, depth + 1));
            }
            Value::Object(out)
        }
        Value::Array(items) => Value::Array(
            items
                .into_iter()
                .take(50)
                .map(|v| redact_value("", v, depth + 1))
                .collect(),
        ),
        // 非敏感字段的字符串值也统一走文本脱敏，覆盖藏在自由文本里的密钥
        Value::String(s) => Value::String(redact_text(&s, 2000)),
        other => other,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sensitive_key_matches_suffix_and_substrings() {
        for key in [
            "user_password",
            "dbPassword",
            "newPasswd",
            "accessToken",
            "client_secret",
            "apiKey",
            "private_key",
            "credentialData",
            "my_pwd",
            "vault_password_hash",
            "密码",
        ] {
            assert!(sensitive_key(key), "应识别为敏感键: {key}");
        }
        for key in ["keyword", "author", "search", "name"] {
            assert!(!sensitive_key(key), "不应误判为敏感键: {key}");
        }
    }

    #[test]
    fn redact_value_masks_suffix_keys_and_text_values() {
        let safe = redact_value(
            "params",
            json!({
                "dbPassword": "db-secret",
                "accessToken": "token-secret",
                "client_secret": "secret-value",
                "apiKey": "api-secret",
                "privateKey": "private-secret",
                "credentialData": "cred-secret",
                "note": "password=plain-secret",
                "keyword": "保留我"
            }),
            0,
        )
        .to_string();
        for secret in [
            "db-secret",
            "token-secret",
            "secret-value",
            "api-secret",
            "private-secret",
            "cred-secret",
            "plain-secret",
        ] {
            assert!(!safe.contains(secret), "敏感值泄漏 {secret}: {safe}");
        }
        assert!(safe.contains("保留我"), "普通字段不应被改动: {safe}");
    }
}
