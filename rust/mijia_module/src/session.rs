/// 识别小米云包装后的会话失效，避免把 SERVICETOKEN_EXPIRED 当作普通网络错误无限重试。
pub fn is_expired_error(message: &str) -> bool {
    let upper = message.to_ascii_uppercase();
    [
        "SESSION_EXPIRED",
        "SERVICETOKEN_EXPIRED",
        "SERVICE_TOKEN_EXPIRED",
        "\"CODE\":3",
        "CODE=3",
        "HTTP 401",
        "HTTP 426",
        "STATUS CODE: 401",
        "STATUS CODE: 426",
        "CLIENT ERROR (401",
        "CLIENT ERROR (426",
    ]
    .iter()
    .any(|needle| upper.contains(needle))
}

#[cfg(test)]
mod tests {
    use super::is_expired_error;

    #[test]
    fn recognizes_wrapped_cloud_session_errors() {
        assert!(is_expired_error("SESSION_EXPIRED"));
        assert!(is_expired_error(
            "小米云返回异常 426: {\"code\":-1,\"message\":\"SERVICETOKEN_EXPIRED\"}"
        ));
        assert!(is_expired_error(
            "HTTP status client error (401 Unauthorized)"
        ));
        assert!(!is_expired_error("请求超时"));
        assert!(!is_expired_error("HTTP 500 Internal Server Error"));
    }
}
