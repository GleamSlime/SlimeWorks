//! 节点 HTTP 请求头解析的限流与超时保护。
//!
//! 单次读超时挡不住慢速请求：每个字节都在 10s 内到达就永远读不完。
//! 这里对请求行、单个头、头总量、头数量和整段请求读取设统一上限与总 deadline，
//! 超限立即回 400/431/408 并关闭连接，避免连接线程被长期占住。

use std::io::{BufRead, BufReader, ErrorKind, Read, Write};
use std::net::TcpStream;
use std::time::{Duration, Instant};

pub(super) const REQUEST_DEADLINE: Duration = Duration::from_secs(15);
pub(super) const REQUEST_LINE_MAX_BYTES: usize = 8 * 1024;
pub(super) const HEADER_TOTAL_MAX_BYTES: usize = 64 * 1024;
pub(super) const MAX_HEADER_COUNT: usize = 100;
const READ_TIMEOUT_PER_IO: Duration = Duration::from_secs(10);

pub(super) struct RequestHead {
    pub method: String,
    pub path: String,
    pub content_length: usize,
    pub range_header: Option<String>,
    pub auth_header: Option<String>,
    pub host_header: Option<String>,
    pub origin_header: Option<String>,
    pub content_type: Option<String>,
    pub accept_gzip: bool,
}

pub(super) enum HeadError {
    RequestLineTooLong,
    HeaderTooLarge,
    Timeout,
    BadRequest(&'static str),
    Io,
}

enum LineOutcome {
    Line(String),
    Eof,
    TooLong,
    Timeout,
    BadUtf8,
    Io,
}

fn read_limited_line(
    reader: &mut BufReader<TcpStream>,
    max_bytes: usize,
    deadline: Instant,
) -> LineOutcome {
    let mut buf: Vec<u8> = Vec::new();
    loop {
        let now = Instant::now();
        if now >= deadline {
            return LineOutcome::Timeout;
        }
        let remaining = deadline
            .saturating_duration_since(now)
            .min(READ_TIMEOUT_PER_IO)
            .max(Duration::from_millis(1));
        if reader.get_ref().set_read_timeout(Some(remaining)).is_err() {
            return LineOutcome::Io;
        }
        let (chunk, done) = {
            let available = match reader.fill_buf() {
                Ok(bytes) => bytes,
                Err(e) if e.kind() == ErrorKind::Interrupted => continue,
                Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {
                    return LineOutcome::Timeout;
                }
                Err(_) => return LineOutcome::Io,
            };
            if available.is_empty() {
                return if buf.is_empty() {
                    LineOutcome::Eof
                } else {
                    LineOutcome::Io
                };
            }
            let pos = available.iter().position(|b| *b == b'\n');
            let take = pos.map(|p| p + 1).unwrap_or(available.len());
            (available[..take].to_vec(), pos.is_some())
        };
        if buf.len() + chunk.len() > max_bytes {
            return LineOutcome::TooLong;
        }
        buf.extend_from_slice(&chunk);
        reader.consume(chunk.len());
        if done {
            return match String::from_utf8(buf) {
                Ok(line) => LineOutcome::Line(line),
                Err(_) => LineOutcome::BadUtf8,
            };
        }
    }
}

pub(super) fn read_request_head(
    reader: &mut BufReader<TcpStream>,
    deadline: Instant,
) -> Result<RequestHead, HeadError> {
    let request_line = match read_limited_line(reader, REQUEST_LINE_MAX_BYTES, deadline) {
        LineOutcome::Line(line) => line,
        LineOutcome::TooLong => return Err(HeadError::RequestLineTooLong),
        LineOutcome::Timeout => return Err(HeadError::Timeout),
        LineOutcome::BadUtf8 => return Err(HeadError::BadRequest("请求行编码非法")),
        LineOutcome::Eof | LineOutcome::Io => return Err(HeadError::BadRequest("请求不完整")),
    };
    let request_line = request_line.trim();
    let mut parts = request_line.splitn(3, ' ');
    let method = parts.next().unwrap_or("");
    let path = parts.next().unwrap_or("");
    let version = parts.next().unwrap_or("");
    if method.is_empty() || path.is_empty() || version.is_empty() {
        return Err(HeadError::BadRequest("请求行格式非法"));
    }
    let requires_host = version.eq_ignore_ascii_case("HTTP/1.1");
    let mut head = RequestHead {
        method: method.to_uppercase(),
        path: path.to_string(),
        content_length: 0,
        range_header: None,
        auth_header: None,
        host_header: None,
        origin_header: None,
        content_type: None,
        accept_gzip: false,
    };

    let mut header_count = 0usize;
    let mut header_bytes = 0usize;
    loop {
        let raw = match read_limited_line(reader, HEADER_TOTAL_MAX_BYTES, deadline) {
            LineOutcome::Line(line) => line,
            LineOutcome::TooLong => return Err(HeadError::HeaderTooLarge),
            LineOutcome::Timeout => return Err(HeadError::Timeout),
            LineOutcome::BadUtf8 => return Err(HeadError::BadRequest("请求头编码非法")),
            LineOutcome::Eof | LineOutcome::Io => {
                return Err(HeadError::BadRequest("请求头不完整"))
            }
        };
        let line = raw.trim();
        if line.is_empty() {
            break;
        }
        header_count += 1;
        if header_count > MAX_HEADER_COUNT {
            return Err(HeadError::HeaderTooLarge);
        }
        header_bytes = header_bytes.saturating_add(raw.len());
        if header_bytes > HEADER_TOTAL_MAX_BYTES {
            return Err(HeadError::HeaderTooLarge);
        }
        let lower = line.to_ascii_lowercase();
        if lower.starts_with("content-length:") {
            head.content_length = line[15..].trim().parse().unwrap_or(0);
        } else if lower.starts_with("range:") {
            head.range_header = Some(line[6..].trim().to_string());
        } else if lower.starts_with("x-sw-auth:") {
            head.auth_header = Some(line[10..].trim().to_string());
        } else if lower.starts_with("host:") {
            // 重复 Host 会造成不同解析方各认一份，按畸形请求直接拒绝
            if head.host_header.is_some() {
                return Err(HeadError::BadRequest("请求包含多个 Host 头"));
            }
            head.host_header = Some(line[5..].trim().to_string());
        } else if lower.starts_with("origin:") {
            if head.origin_header.is_some() {
                return Err(HeadError::BadRequest("请求包含多个 Origin 头"));
            }
            head.origin_header = Some(line[7..].trim().to_string());
        } else if lower.starts_with("content-type:") {
            head.content_type = Some(line[13..].trim().to_string());
        } else if lower.starts_with("accept-encoding:") {
            head.accept_gzip = super::accepts_gzip(&line[16..]);
        }
    }
    if requires_host
        && head
            .host_header
            .as_deref()
            .map(|host| host.trim().is_empty())
            .unwrap_or(true)
    {
        return Err(HeadError::BadRequest("HTTP/1.1 缺少 Host 请求头"));
    }
    Ok(head)
}

/// 在总 deadline 内读满请求体；每次 IO 更新剩余超时，避免慢速 body 绕过限制。
pub(super) fn read_exact_with_deadline(
    reader: &mut BufReader<TcpStream>,
    buf: &mut [u8],
    deadline: Instant,
) -> Result<(), HeadError> {
    let mut offset = 0usize;
    while offset < buf.len() {
        let now = Instant::now();
        if now >= deadline {
            return Err(HeadError::Timeout);
        }
        let remaining = deadline
            .saturating_duration_since(now)
            .min(READ_TIMEOUT_PER_IO)
            .max(Duration::from_millis(1));
        if reader.get_ref().set_read_timeout(Some(remaining)).is_err() {
            return Err(HeadError::Io);
        }
        match reader.read(&mut buf[offset..]) {
            Ok(0) => return Err(HeadError::BadRequest("请求体不完整")),
            Ok(n) => offset += n,
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {
                return Err(HeadError::Timeout);
            }
            Err(_) => return Err(HeadError::Io),
        }
    }
    Ok(())
}

pub(super) fn write_head_error(stream: &mut TcpStream, err: &HeadError) {
    let (status, reason, message) = match err {
        HeadError::RequestLineTooLong => (400, "Bad Request", "请求行超过 8KB 上限"),
        HeadError::HeaderTooLarge => (
            431,
            "Request Header Fields Too Large",
            "请求头超过大小或数量上限",
        ),
        HeadError::Timeout => (408, "Request Timeout", "请求超时"),
        HeadError::BadRequest(message) => (400, "Bad Request", *message),
        HeadError::Io => (400, "Bad Request", "读取请求失败"),
    };
    let body = super::types::NodeResponse::error(message.to_string()).to_json();
    let response = format!(
        "HTTP/1.1 {} {}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
        status,
        reason,
        body.len(),
        body
    );
    let _ = stream.write_all(response.as_bytes());
    let _ = stream.flush();
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::sync::Arc;
    use std::time::Instant;

    fn spawn_server(
        deadline: Option<Instant>,
    ) -> (u16, std::thread::JoinHandle<()>) {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let handle = std::thread::spawn(move || {
            let (stream, _) = listener.accept().expect("accept");
            let config = Arc::new(super::super::types::NodeServerConfig::default());
            match deadline {
                Some(deadline) => {
                    super::super::handle_connection_with_deadline(stream, config, deadline)
                }
                None => super::super::handle_connection(stream, config),
            }
        });
        (port, handle)
    }

    fn send_and_read(request: &str) -> String {
        let (port, server) = spawn_server(None);
        let mut client =
            TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
        client.write_all(request.as_bytes()).expect("write");
        let mut response = String::new();
        client.read_to_string(&mut response).expect("read");
        server.join().expect("server");
        response
    }

    #[test]
    fn oversized_request_line_returns_400_and_closes() {
        let request = format!(
            "GET /{} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n",
            "a".repeat(REQUEST_LINE_MAX_BYTES)
        );
        let response = send_and_read(&request);
        assert!(response.starts_with("HTTP/1.1 400"), "got: {response}");
        assert!(response.contains("Connection: close"), "got: {response}");
    }

    #[test]
    fn too_many_headers_returns_431_and_closes() {
        let mut request = String::from("GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\n");
        for i in 0..=MAX_HEADER_COUNT {
            request.push_str(&format!("X-H-{i}: 1\r\n"));
        }
        request.push_str("\r\n");
        let response = send_and_read(&request);
        assert!(response.starts_with("HTTP/1.1 431"), "got: {response}");
        assert!(response.contains("Connection: close"), "got: {response}");
    }

    #[test]
    fn oversized_headers_return_431_and_close() {
        let mut request = String::from("GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\n");
        request.push_str(&format!("X-Big: {}\r\n\r\n", "b".repeat(HEADER_TOTAL_MAX_BYTES)));
        let response = send_and_read(&request);
        assert!(response.starts_with("HTTP/1.1 431"), "got: {response}");
        assert!(response.contains("Connection: close"), "got: {response}");
    }

    #[test]
    fn slow_request_hits_total_deadline_and_returns_408() {
        let (port, server) = spawn_server(Some(Instant::now() + Duration::from_millis(200)));
        let mut client =
            TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
        // 请求头未以空行结束，连接保持半开；总 deadline 到期必须主动响应并关闭
        client.write_all(b"GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\n").expect("write");
        let mut response = String::new();
        client.read_to_string(&mut response).expect("read");
        server.join().expect("server");
        assert!(response.starts_with("HTTP/1.1 408"), "got: {response}");
        assert!(response.contains("Connection: close"), "got: {response}");
    }
}
