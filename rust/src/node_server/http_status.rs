//! 节点本机 HTTP 响应的状态行文案。

pub(crate) fn status_text(code: u16) -> String {
    let reason = match code {
        200 => "OK",
        204 => "No Content",
        206 => "Partial Content",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        413 => "Payload Too Large",
        415 => "Unsupported Media Type",
        416 => "Range Not Satisfiable",
        500 => "Internal Server Error",
        503 => "Service Unavailable",
        // 未知码必须原样带出数字：早前默认回 "200 OK"，等于把没登记过的
        // 拒绝（415/403）伪装成成功，客户端的状态分支永远不会触发。
        _ => "",
    };
    if reason.is_empty() {
        code.to_string()
    } else {
        format!("{code} {reason}")
    }
}
