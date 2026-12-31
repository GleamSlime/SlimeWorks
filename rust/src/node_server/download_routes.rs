//! `/node/ime/dict` 与 `/node/clipboard/blob` 的二进制下载路由。
//!
//! 两个路由都是独立鉴权的只读 GET/HEAD 接口（响应含词库文件 / 剪切板密文，
//! 刻意不加入 `is_authorized` 的 query 鉴权白名单，必须带 `X-SW-Auth` 头）。
//! 生产路径为 `mod.rs` 原生 TCP：在来源校验与授权校验之后、通用 body 读取之前
//! 分流，逐块写出二进制响应，不走 JSON / gzip 包装；`router.rs`（hyper 备用路径）
//! 复用同一份响应规划逻辑，保证头部、Range、状态码契约一致。

use super::http_status::status_text;
use super::ime_clipboard::{
    clipboard_module_dir, ensure_clipboard_ready, ensure_ime_ready, ime_module_dir,
};
use hyper::{Body, Response, StatusCode};
use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom, Write};
use std::net::TcpStream;
use std::path::PathBuf;

/// 词库下载路由路径。
pub(crate) const IME_DICT_ROUTE: &str = "/node/ime/dict";
/// 剪切板密文下载路由路径。
pub(crate) const CLIPBOARD_BLOB_ROUTE: &str = "/node/clipboard/blob";

/// 是否是需要走二进制下载早期分流的路径（不含方法判断）。
pub(crate) fn is_download_route(route: &str) -> bool {
    route == IME_DICT_ROUTE || route == CLIPBOARD_BLOB_ROUTE
}

/// 单段 Range 解析结果。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum RangeOutcome {
    /// 没带 Range 头（或为空）：整份 200 返回。
    Full,
    /// 合法单段闭区间 `[start, end]`（已裁剪到资源尾部）：206 返回。
    Partial { start: u64, end: u64 },
    /// 语法非法、多段或多区间越界：统一 416 + `Content-Range: bytes */total`。
    Unsatisfiable,
}

/// 解析单段 Range 请求头：`bytes=start-end` / `bytes=start-` / `bytes=-suffix`。
///
/// 只支持单段（多段 `bytes=0-1,3-4` 按非法返回 416）；起点越界、终点小于起点、
/// 后缀为 0、资源长度为 0 都视为不可满足，由调用方回 416 而不是悄悄回整份。
pub(crate) fn parse_range_header(raw: Option<&str>, total: u64) -> RangeOutcome {
    let Some(raw) = raw.map(str::trim).filter(|value| !value.is_empty()) else {
        return RangeOutcome::Full;
    };
    let bytes = raw.as_bytes();
    if bytes.len() < 6 || !bytes[..6].eq_ignore_ascii_case(b"bytes=") {
        return RangeOutcome::Unsatisfiable;
    }
    // 前 6 字节已确认是 ASCII，此处的切片一定落在字符边界上。
    let spec = &raw[6..];
    // 逗号表示多段 Range：不是本路由承诺的单段语义，按非法拒绝。
    if spec.contains(',') {
        return RangeOutcome::Unsatisfiable;
    }
    let Some((first_raw, last_raw)) = spec.split_once('-') else {
        return RangeOutcome::Unsatisfiable;
    };
    let first = first_raw.trim();
    let last = last_raw.trim();
    if first.is_empty() && last.is_empty() {
        return RangeOutcome::Unsatisfiable;
    }
    // 空资源没有任何字节可满足任何区间（含后缀区间）。
    if total == 0 {
        return RangeOutcome::Unsatisfiable;
    }
    let parse_index = |text: &str| -> Option<u64> {
        if text.is_empty() || !text.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        text.parse::<u64>().ok()
    };

    if first.is_empty() {
        // 后缀区间：`bytes=-N` 表示最后 N 字节；N 超过总长时整份返回。
        let Some(suffix) = parse_index(last) else {
            return RangeOutcome::Unsatisfiable;
        };
        if suffix == 0 {
            return RangeOutcome::Unsatisfiable;
        }
        let start = total.saturating_sub(suffix);
        return RangeOutcome::Partial {
            start,
            end: total - 1,
        };
    }

    let Some(start) = parse_index(first) else {
        return RangeOutcome::Unsatisfiable;
    };
    if start >= total {
        return RangeOutcome::Unsatisfiable;
    }
    let end = if last.is_empty() {
        total - 1
    } else {
        let Some(end) = parse_index(last) else {
            return RangeOutcome::Unsatisfiable;
        };
        if end < start {
            return RangeOutcome::Unsatisfiable;
        }
        end.min(total - 1)
    };
    RangeOutcome::Partial { start, end }
}

/// 响应正文来源：文件按需 seek 流式写，内存字节直接切片。
enum ContentSource {
    File(PathBuf),
    Bytes(Vec<u8>),
}

/// 实际写出的正文形态（HEAD 时恒为 `Empty`，但头部仍按 GET 计算）。
pub(crate) enum DownloadBody {
    Empty,
    Bytes(Vec<u8>),
    FileSlice { path: PathBuf, offset: u64, len: u64 },
}

/// 一次下载请求的完整响应规划：状态码 + 头部（含 Content-Length）+ 正文。
pub(crate) struct DownloadReply {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: DownloadBody,
}

impl DownloadReply {
    /// 把正文读成完整字节（hyper 备用路径用；生产原生 TCP 走流式写）。
    pub(crate) fn read_body_bytes(&self) -> std::io::Result<Vec<u8>> {
        match &self.body {
            DownloadBody::Empty => Ok(Vec::new()),
            DownloadBody::Bytes(bytes) => Ok(bytes.clone()),
            DownloadBody::FileSlice { path, offset, len } => {
                let mut file = std::fs::File::open(path)?;
                file.seek(SeekFrom::Start(*offset))?;
                let mut bytes = vec![0u8; *len as usize];
                file.read_exact(&mut bytes)?;
                Ok(bytes)
            }
        }
    }
}

/// 头部值安全化：允许可见 ASCII（含空格），其余字节（CR/LF、控制字符、非 ASCII）
/// 一律百分号转义。
///
/// 剪切板的 mime / device_id 只做了长度校验、允许任意字符；直接拼进裸 TCP
/// 响应头会被 CRLF 注入拆分响应，hyper 也会因非法 HeaderValue 拒绝。转义后
/// 两种传输路径拿到完全一致的头部值。
fn header_safe(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    for &byte in raw.as_bytes() {
        if (0x20..=0x7e).contains(&byte) && byte != b'%' {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

fn error_reply(
    status: u16,
    message: &str,
    head: bool,
    extra: Vec<(String, String)>,
) -> DownloadReply {
    let bytes = message.as_bytes().to_vec();
    let content_length = bytes.len().to_string();
    let mut headers = vec![
        (
            "Content-Type".to_string(),
            "text/plain; charset=utf-8".to_string(),
        ),
        ("Content-Length".to_string(), content_length),
    ];
    headers.extend(extra);
    DownloadReply {
        status,
        headers,
        body: if head {
            DownloadBody::Empty
        } else {
            DownloadBody::Bytes(bytes)
        },
    }
}

/// 统一组装成功响应：200 整份 / 206 单段 / 416 不可满足；HEAD 仅去正文。
fn content_reply(
    source: ContentSource,
    total: u64,
    sha256: &str,
    extra_headers: Vec<(String, String)>,
    range: Option<&str>,
    head: bool,
) -> DownloadReply {
    let (status, start, len, content_range) = match parse_range_header(range, total) {
        RangeOutcome::Unsatisfiable => {
            return error_reply(
                416,
                "range not satisfiable",
                head,
                vec![("Content-Range".to_string(), format!("bytes */{total}"))],
            );
        }
        RangeOutcome::Full => (200u16, 0u64, total, None),
        RangeOutcome::Partial { start, end } => (
            206u16,
            start,
            end - start + 1,
            Some(format!("bytes {start}-{end}/{total}")),
        ),
    };

    let mut headers = vec![
        (
            "Content-Type".to_string(),
            "application/octet-stream".to_string(),
        ),
        ("Content-Length".to_string(), len.to_string()),
        ("Accept-Ranges".to_string(), "bytes".to_string()),
        ("ETag".to_string(), format!("\"{sha256}\"")),
        ("X-Content-SHA256".to_string(), sha256.to_string()),
    ];
    headers.extend(extra_headers);
    if let Some(content_range) = content_range {
        headers.push(("Content-Range".to_string(), content_range));
    }

    let body = if head {
        DownloadBody::Empty
    } else {
        match source {
            ContentSource::File(path) => DownloadBody::FileSlice {
                path,
                offset: start,
                len,
            },
            ContentSource::Bytes(bytes) => {
                let start = start as usize;
                let end = start + len as usize;
                DownloadBody::Bytes(bytes[start..end].to_vec())
            }
        }
    };
    DownloadReply {
        status,
        headers,
        body,
    }
}

/// 词库错误 → HTTP 状态码：档位非法 / 版本不匹配为 400（客户端参数问题，
/// 重试无意义）；未发布、文件缺失、清单损坏、路径越界一律 404。
fn ime_error_status(err: &str) -> u16 {
    if err.contains("不支持的词库档位") || err.contains("版本不匹配") || err.contains("参数") {
        400
    } else {
        404
    }
}

/// 剪切板错误 → HTTP 状态码：非法 item_id 为 400；不存在 / 已删除 / 密文缺失
/// 或越界为 404；其余（数据库、长度异常等）按 500 处理。
fn clipboard_error_status(err: &str) -> u16 {
    if err.contains("ID 不合法") || err.contains("缺少有效") {
        400
    } else if err.contains("不存在")
        || err.contains("已删除")
        || err.contains("缺失")
        || err.contains("路径越界")
    {
        404
    } else {
        500
    }
}

/// 规划 `/node/ime/dict` 请求：先兜底初始化输入法模块，再按清单安全解析词库文件。
pub(crate) fn plan_ime_dict(
    tier: &str,
    version: Option<&str>,
    range: Option<&str>,
    head: bool,
) -> DownloadReply {
    if let Err(err) = ensure_ime_ready() {
        return error_reply(
            500,
            &format!("ime dict init error: {err}"),
            head,
            Vec::new(),
        );
    }
    let dir = ime_module_dir();
    let resolved = match ime_module::manifest::resolve_dict_file(&dir, tier, version) {
        Ok(resolved) => resolved,
        Err(err) => {
            return error_reply(
                ime_error_status(&err),
                &format!("ime dict error: {err}"),
                head,
                Vec::new(),
            );
        }
    };
    // Content-Length / Range 以磁盘真实长度为准：清单里的 size_bytes 只是声明值，
    // 与磁盘不一致时拿它声明响应长度会让客户端永远读不满或读越界。
    let total = match std::fs::metadata(&resolved.path) {
        Ok(meta) if meta.is_file() => meta.len(),
        _ => {
            return error_reply(404, "ime dict error: 词库文件不存在", head, Vec::new());
        }
    };
    content_reply(
        ContentSource::File(resolved.path),
        total,
        &resolved.sha256,
        Vec::new(),
        range,
        head,
    )
}

/// 规划 `/node/clipboard/blob` 请求：先兜底初始化剪切板模块，再读取密文与元数据。
pub(crate) fn plan_clipboard_blob(item_id: &str, range: Option<&str>, head: bool) -> DownloadReply {
    if let Err(err) = ensure_clipboard_ready() {
        return error_reply(
            500,
            &format!("clipboard init error: {err}"),
            head,
            Vec::new(),
        );
    }
    let (bytes, meta) = match clipboard_module::api::read_blob(item_id) {
        Ok(value) => value,
        Err(err) => {
            return error_reply(
                clipboard_error_status(&err),
                &format!("clipboard blob error: {err}"),
                head,
                Vec::new(),
            );
        }
    };
    let extra = vec![
        ("X-Clipboard-Kind".to_string(), header_safe(&meta.kind)),
        ("X-Clipboard-Mime".to_string(), header_safe(&meta.mime)),
        ("X-Clipboard-Nonce".to_string(), header_safe(&meta.nonce)),
        ("X-Clipboard-Size".to_string(), meta.size.to_string()),
        (
            "X-Clipboard-Device".to_string(),
            header_safe(&meta.device_id),
        ),
    ];
    // 响应体是密文（明文长度 + 16 字节 GCM 标签），Range/Content-Length 以密文
    // 实际长度为准；X-Clipboard-Size 保留明文大小声明。
    let total = bytes.len() as u64;
    content_reply(
        ContentSource::Bytes(bytes),
        total,
        &meta.sha256,
        extra,
        range,
        head,
    )
}

/// 按路由与 query 规划响应；非这两个路由返回 None。
pub(crate) fn plan_request(
    route: &str,
    query: &str,
    range: Option<&str>,
    head: bool,
) -> Option<DownloadReply> {
    match route {
        IME_DICT_ROUTE => {
            let params = parse_query(query);
            let tier = params.get("tier").map(String::as_str).unwrap_or("full");
            let version = params.get("version").map(String::as_str);
            Some(plan_ime_dict(tier, version, range, head))
        }
        CLIPBOARD_BLOB_ROUTE => {
            let params = parse_query(query);
            let item_id = params.get("item_id").map(String::as_str).unwrap_or("");
            Some(plan_clipboard_blob(item_id, range, head))
        }
        _ => None,
    }
}

fn parse_query(query: &str) -> HashMap<String, String> {
    url::form_urlencoded::parse(query.as_bytes())
        .into_owned()
        .collect()
}

/// 原生 TCP 路由入口：规划并逐块写出响应（不经过 JSON / gzip 包装）。
pub(crate) fn handle_native_tcp(
    stream: &mut TcpStream,
    route: &str,
    query: &str,
    range: Option<&str>,
    head: bool,
) {
    let Some(reply) = plan_request(route, query, range, head) else {
        return;
    };
    let _ = write_native_reply(stream, &reply);
}

fn write_native_reply(stream: &mut TcpStream, reply: &DownloadReply) -> std::io::Result<()> {
    let mut head = format!("HTTP/1.1 {}\r\n", status_text(reply.status));
    for (name, value) in &reply.headers {
        head.push_str(name);
        head.push_str(": ");
        head.push_str(value);
        head.push_str("\r\n");
    }
    head.push_str("Connection: close\r\n\r\n");
    stream.write_all(head.as_bytes())?;
    match &reply.body {
        DownloadBody::Empty => {}
        DownloadBody::Bytes(bytes) => stream.write_all(bytes)?,
        DownloadBody::FileSlice { path, offset, len } => {
            let mut file = std::fs::File::open(path)?;
            file.seek(SeekFrom::Start(*offset))?;
            let mut remaining = *len;
            let mut buf = [0u8; 64 * 1024];
            while remaining > 0 {
                let want = remaining.min(buf.len() as u64) as usize;
                let read = file.read(&mut buf[..want])?;
                if read == 0 {
                    // 文件在传输途中被截短：停止写正文，客户端会因少于 Content-Length 判失败。
                    break;
                }
                stream.write_all(&buf[..read])?;
                remaining -= read as u64;
            }
        }
    }
    stream.flush()
}

/// 原生 TCP 早期分流：仅在 GET/HEAD 且命中下载路由时接管连接，返回是否已处理。
///
/// 放在授权与来源校验之后、通用 body 读取之前，避免大文件走 JSON/gzip 路径或按
/// Content-Length 预分配；这两个接口含词库/敏感密文，必须带 X-SW-Auth 头（未加入
/// query 鉴权白名单）。模块惰性初始化由 `plan_request` 先 ensure 再解析/读取。
pub(crate) fn try_handle_native_tcp(
    stream: &mut TcpStream,
    method: &str,
    route: &str,
    path: &str,
    range: Option<&str>,
) -> bool {
    if !matches!(method, "GET" | "HEAD") || !is_download_route(route) {
        return false;
    }
    let query = path.splitn(2, '?').nth(1).unwrap_or("");
    handle_native_tcp(stream, route, query, range, method == "HEAD");
    true
}

/// hyper 备用路径的阻塞段：规划响应并收集正文（文件在阻塞线程里读完）。
pub(crate) fn collect_hyper_parts(
    route: &str,
    query: &str,
    range: Option<&str>,
    head: bool,
) -> Result<(u16, Vec<(String, String)>, Vec<u8>), String> {
    let reply = plan_request(route, query, range, head)
        .ok_or_else(|| format!("未知下载路由: {route}"))?;
    let bytes = reply
        .read_body_bytes()
        .map_err(|e| format!("读取下载内容失败: {e}"))?;
    Ok((reply.status, reply.headers, bytes))
}

/// 把阻塞段收集到的状态码 / 头部 / 正文组装成 hyper 响应。
pub(crate) fn hyper_response(
    status: u16,
    headers: &[(String, String)],
    body: Vec<u8>,
) -> Response<Body> {
    let status = StatusCode::from_u16(status).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
    let mut builder = Response::builder().status(status);
    for (name, value) in headers {
        builder = builder.header(name.as_str(), value.as_str());
    }
    builder
        .body(Body::from(body))
        .unwrap_or_else(|_| {
            Response::builder()
                .status(StatusCode::INTERNAL_SERVER_ERROR)
                .header("Content-Type", "text/plain; charset=utf-8")
                .body(Body::from("download response build error"))
                .unwrap()
        })
}

#[cfg(test)]
#[path = "download_routes_tests.rs"]
mod tests;
