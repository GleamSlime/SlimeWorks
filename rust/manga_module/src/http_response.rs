/// HTTP 响应解析与错误分类
///
/// 避免把 HTML 拦截页/错误页、空响应等非 JSON 响应一律归为不可重试的解析错误。
use crate::error::{MangaError, MangaResult};
use serde_json::Value;
use slime_logger::sw_warn;

/// 日志与错误信息中保留的响应体最大字符数
const BODY_PREVIEW_CHARS: usize = 240;

/// 将响应体摘要压缩为单行，并按字符数截断
pub(crate) fn preview_body(body: &[u8], max_chars: usize) -> String {
    let text = String::from_utf8_lossy(body);
    let collapsed = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let mut out: String = collapsed.chars().take(max_chars).collect();
    if collapsed.chars().count() > max_chars {
        out.push('…');
    }
    out
}

/// 判断响应是否为 HTML 页面
fn looks_like_html(content_type: &str, body: &[u8]) -> bool {
    if content_type.to_ascii_lowercase().contains("html") {
        return true;
    }
    let head_len = body.len().min(64);
    String::from_utf8_lossy(&body[..head_len])
        .trim_start()
        .starts_with('<')
}

/// 解析 JSON 响应体；非 JSON 时按状态码与内容类型分类错误
pub(crate) fn parse_json_body(status: u16, content_type: &str, body: &[u8]) -> MangaResult<Value> {
    match serde_json::from_slice::<Value>(body) {
        Ok(value) => Ok(value),
        Err(parse_err) => {
            let preview = preview_body(body, BODY_PREVIEW_CHARS);
            let html = looks_like_html(content_type, body);
            sw_warn!(
                "[Manga] 响应不是有效 JSON status={} content_type={} html={} body={}",
                status,
                content_type,
                html,
                preview
            );
            if html {
                if status >= 400 {
                    // 4xx/5xx 的 HTML 错误页按 API 状态码处理，除 400/401 外可触发分流重试
                    Err(MangaError::Api(
                        status as u32,
                        format!(
                            "HTTP {} 返回 HTML 错误页（可能被网络拦截或分流节点异常）",
                            status
                        ),
                    ))
                } else {
                    // 200 仍是 HTML 通常是劫持页/挑战页，按网络错误重试其它分流
                    Err(MangaError::Network(format!(
                        "服务器返回 HTML 页面而非 JSON（HTTP {}，疑似拦截页）",
                        status
                    )))
                }
            } else if status >= 400 {
                Err(MangaError::Api(
                    status as u32,
                    format!("HTTP {} 返回非 JSON 响应: {}", status, parse_err),
                ))
            } else {
                Err(MangaError::Parse(format!(
                    "响应解析失败: {} body={}",
                    parse_err, preview
                )))
            }
        }
    }
}

/// 读取 reqwest 响应并解析 JSON，保留状态码分类
pub(crate) async fn read_reqwest_json(resp: reqwest::Response) -> MangaResult<Value> {
    let status = resp.status().as_u16();
    let content_type = resp
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .unwrap_or("")
        .to_string();
    let body = resp
        .bytes()
        .await
        .map_err(|e| MangaError::Network(format!("读取响应失败: {}", e)))?;
    parse_json_body(status, &content_type, &body)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn html_403_becomes_api_error_without_parse_prefix() {
        let body = b"<!DOCTYPE html><html><body>Forbidden</body></html>";
        let err = parse_json_body(403, "text/html; charset=utf-8", body).unwrap_err();
        match err {
            MangaError::Api(code, message) => {
                assert_eq!(code, 403);
                assert!(message.contains("HTML"));
                assert!(!message.starts_with("解析错误"));
            }
            other => panic!("期望 Api 错误，实际: {:?}", other),
        }
    }

    #[test]
    fn html_200_becomes_network_error() {
        let body = "<html><body>请验证您是真人</body></html>".as_bytes();
        let err = parse_json_body(200, "text/html", body).unwrap_err();
        match err {
            MangaError::Network(message) => {
                assert!(message.contains("HTML"));
                assert!(message.contains("200"));
            }
            other => panic!("期望 Network 错误，实际: {:?}", other),
        }
    }

    #[test]
    fn html_detected_without_content_type() {
        let body = b"  \n<!doctype html><html></html>";
        let err = parse_json_body(502, "", body).unwrap_err();
        assert!(matches!(err, MangaError::Api(502, _)));
    }

    #[test]
    fn non_json_502_without_html_becomes_api_error() {
        let err = parse_json_body(502, "text/plain", b"Bad Gateway").unwrap_err();
        assert!(matches!(err, MangaError::Api(502, _)));
    }

    #[test]
    fn invalid_json_200_stays_parse_error() {
        let err = parse_json_body(200, "application/json", b"{not-json").unwrap_err();
        assert!(matches!(err, MangaError::Parse(_)));
    }

    #[test]
    fn valid_utf8_json_parses_regardless_of_content_type() {
        let body = "{\"message\":\"漫画\"}".as_bytes();
        let value = parse_json_body(200, "text/html", body).unwrap();
        assert_eq!(value["message"], "漫画");
    }

    #[test]
    fn preview_body_collapses_and_truncates() {
        let long = format!("line1\n\nline2 {}", "x".repeat(400));
        let preview = preview_body(long.as_bytes(), 40);
        assert!(!preview.contains('\n'));
        assert_eq!(preview.chars().count(), 41);
        assert!(preview.ends_with('…'));
    }
}
