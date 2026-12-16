use super::{is_loopback_host, NodeServerConfig};

/// 规范化后的 authority（host + port），用于完整同源比较。
#[derive(Debug, Clone, PartialEq, Eq)]
struct ParsedAuthority {
    /// 小写域名，或带方括号的 IPv6 字面量 / IPv4 字符串
    host: String,
    port: u16,
}

/// 解析 Host 请求头里的 host[:port]。缺失端口时用 `default_port` 补齐。
/// 任一字符/端口不合法都返回 None，由调用方 fail-closed 拒绝。
fn parse_host_authority(raw: &str, default_port: u16) -> Option<ParsedAuthority> {
    let host = raw.trim().to_ascii_lowercase();
    if host.is_empty() {
        return None;
    }
    if host.contains('\0')
        || host.contains('/')
        || host.contains('\\')
        || host.contains('@')
        || host.contains('?')
        || host.contains('#')
        || host.contains(' ')
        || host.contains('\t')
        || host.contains('\r')
        || host.contains('\n')
    {
        return None;
    }
    if host.starts_with('[') {
        let end = host.find(']')?;
        if end <= 1 {
            return None;
        }
        let name = host[..=end].to_string();
        let rest = &host[end + 1..];
        let port = if rest.is_empty() {
            default_port
        } else {
            let value = rest.strip_prefix(':')?;
            let parsed = value.parse::<u16>().ok()?;
            if parsed == 0 {
                return None;
            }
            parsed
        };
        return Some(ParsedAuthority { host: name, port });
    }
    if host.matches(':').count() > 1 {
        // 未加方括号的 IPv6 不是合法 Host/authority
        return None;
    }
    let (name, port) = match host.rsplit_once(':') {
        Some((name, value)) => {
            if name.is_empty() {
                return None;
            }
            let parsed = value.parse::<u16>().ok()?;
            if parsed == 0 {
                return None;
            }
            (name.to_string(), parsed)
        }
        None => (host, default_port),
    };
    Some(ParsedAuthority {
        host: name,
        port,
    })
}

/// 解析 Origin，仅接受裸 `scheme://host[:port]`，拒绝 `null`、畸形值、
/// 带路径/查询/用户信息的 Origin。返回 (scheme, authority)。
fn parse_origin(origin: &str) -> Option<(String, ParsedAuthority)> {
    let trimmed = origin.trim();
    if trimmed.is_empty() || trimmed.eq_ignore_ascii_case("null") {
        return None;
    }
    let url = url::Url::parse(trimmed).ok()?;
    let scheme = url.scheme().to_ascii_lowercase();
    if scheme != "http" && scheme != "https" {
        return None;
    }
    if !url.username().is_empty() || url.password().is_some() {
        return None;
    }
    if url.query().is_some() || url.fragment().is_some() {
        return None;
    }
    if !(url.path().is_empty() || url.path() == "/") {
        return None;
    }
    let host = match url.host()? {
        url::Host::Domain(domain) => domain.to_ascii_lowercase(),
        url::Host::Ipv4(ip) => ip.to_string(),
        url::Host::Ipv6(ip) => format!("[{}]", ip),
    };
    let default_port = if scheme == "https" { 443 } else { 80 };
    let port = url.port_or_known_default().unwrap_or(default_port);
    Some((scheme, ParsedAuthority { host, port }))
}

/// 请求来源校验（fail-closed）：挡掉「用户访问恶意网页时被驱动着打节点」。
///
/// 1. 缺 Host / 畸形 Host 一律拒绝；HTTP/1.1 的 Host 缺失在读取请求头时已回 400。
/// 2. 带 Origin（包括 `Origin: null`）必须能严格解析，且必须与 Host 的
///    scheme + host + port 完全一致；畸形 Origin 直接拒绝而不是当作“非浏览器请求”。
/// 3. 只监听回环时 Host 必须是回环名，挡住 DNS rebinding。
pub(super) fn request_source_allowed(
    config: &NodeServerConfig,
    host_header: Option<&str>,
    origin: Option<&str>,
) -> bool {
    let Some(raw_host) = host_header.map(str::trim).filter(|h| !h.is_empty()) else {
        return false;
    };
    let expected_scheme = if config.trusted_tls_termination {
        "https"
    } else {
        "http"
    };
    let expected_default_port = if expected_scheme == "https" { 443 } else { 80 };
    let Some(host) = parse_host_authority(raw_host, expected_default_port) else {
        return false;
    };
    if is_loopback_host(&config.host) {
        let host_is_loopback = matches!(
            host.host.as_str(),
            "127.0.0.1" | "localhost" | "::1" | "[::1]"
        );
        if !host_is_loopback {
            return false;
        }
    }
    if let Some(raw_origin) = origin {
        let Some((origin_scheme, origin_authority)) = parse_origin(raw_origin) else {
            return false;
        };
        if origin_scheme != expected_scheme || origin_authority != host {
            return false;
        }
    }
    true
}


#[cfg(test)]
mod tests {
    use super::*;

    fn config_with_code(code: &str) -> NodeServerConfig {
        let mut config = NodeServerConfig::default();
        config.auth_code_hash = super::super::auth_code_hash(code);
        config
    }

    #[test]
    fn host_and_origin_parsing() {
        let host = parse_host_authority("127.0.0.1:17888", 80).unwrap();
        assert_eq!(host.host, "127.0.0.1");
        assert_eq!(host.port, 17888);
        assert_eq!(
            parse_host_authority("LocalHost", 80).unwrap(),
            ParsedAuthority {
                host: "localhost".to_string(),
                port: 80
            }
        );
        assert_eq!(
            parse_host_authority("[::1]:17888", 80).unwrap(),
            ParsedAuthority {
                host: "[::1]".to_string(),
                port: 17888
            }
        );
        assert_eq!(
            parse_host_authority("192.168.1.10", 80).unwrap(),
            ParsedAuthority {
                host: "192.168.1.10".to_string(),
                port: 80
            }
        );

        let (scheme, authority) = parse_origin("http://evil.com:8080").unwrap();
        assert_eq!(scheme, "http");
        assert_eq!(authority.host, "evil.com");
        assert_eq!(authority.port, 8080);
        // 带路径/查询/用户信息/null/畸形 Origin 全部拒绝
        assert!(parse_origin("null").is_none());
        assert!(parse_origin("http://evil.com/x").is_none());
        assert!(parse_origin("http://evil.com?x=1").is_none());
        assert!(parse_origin("http://user@evil.com").is_none());
        assert!(parse_origin("not a url").is_none());
        assert!(parse_origin("").is_none());
    }

    /// 来源校验 fail-closed：畸形/缺失 Host、Origin: null、畸形 Origin、端口不一致都要拒。
    #[test]
    fn request_source_guard_blocks_cross_site_and_rebinding() {
        let loopback = NodeServerConfig::default();
        let lan = NodeServerConfig {
            host: "0.0.0.0".to_string(),
            ..Default::default()
        };

        // 原生客户端（Dio/reqwest）不发 Origin，Host 合法即放行
        assert!(request_source_allowed(&loopback, Some("127.0.0.1:17888"), None));
        // 同源网页：scheme + host + port 完整一致才放行
        assert!(request_source_allowed(
            &loopback,
            Some("127.0.0.1:17888"),
            Some("http://127.0.0.1:17888")
        ));
        // 端口不一致 / scheme 不一致都要拒
        assert!(!request_source_allowed(
            &loopback,
            Some("127.0.0.1:17888"),
            Some("http://127.0.0.1:17889")
        ));
        assert!(!request_source_allowed(
            &loopback,
            Some("127.0.0.1:17888"),
            Some("https://127.0.0.1:17888")
        ));
        // Origin: null 与畸形 Origin 必须拒绝，不能当成“非浏览器请求”放行
        assert!(!request_source_allowed(
            &loopback,
            Some("127.0.0.1:17888"),
            Some("null")
        ));
        assert!(!request_source_allowed(
            &loopback,
            Some("127.0.0.1:17888"),
            Some("http://evil.example/path")
        ));
        assert!(!request_source_allowed(
            &loopback,
            Some("127.0.0.1:17888"),
            Some("not-a-url")
        ));
        assert!(!request_source_allowed(
            &loopback,
            Some("127.0.0.1:17888"),
            Some("")
        ));
        // 跨站网页：Origin 与 Host 不同 → 拒
        assert!(!request_source_allowed(
            &loopback,
            Some("127.0.0.1:17888"),
            Some("http://evil.com")
        ));
        // DNS rebinding：evil.com 解析到 127.0.0.1，Host 带着外域域名打回环端口 → 拒
        assert!(!request_source_allowed(
            &loopback,
            Some("evil.com:17888"),
            Some("http://evil.com:17888")
        ));
        // 缺 Host / 畸形 Host 一律 fail-closed
        assert!(!request_source_allowed(&loopback, None, None));
        assert!(!request_source_allowed(&loopback, Some("   "), Some("http://evil.com")));
        assert!(!request_source_allowed(&loopback, Some("127.0.0.1:99999"), None));
        assert!(!request_source_allowed(&loopback, Some("evil.com/x"), None));
        // 对外监听（0.0.0.0）时不做回环名限制，但仍要求 Origin 与 Host 同源
        assert!(request_source_allowed(&lan, Some("192.168.1.10:17888"), None));
        assert!(request_source_allowed(
            &lan,
            Some("192.168.1.10:17888"),
            Some("http://192.168.1.10:17888")
        ));
        assert!(!request_source_allowed(
            &lan,
            Some("192.168.1.10:17888"),
            Some("http://evil.com")
        ));
    }

    /// HTTP 层回归：缺 Host、Origin: null/畸形、端口不一致均拒绝；
    /// Sentry/存储接口不再下发 `Access-Control-Allow-Origin: *`。
    #[test]
    fn http_enforces_host_origin_and_no_cors_wildcard() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};
        use std::sync::Arc;

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => super::super::handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        let send = |request: String| -> String {
            let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
            stream.write_all(request.as_bytes()).expect("write");
            let mut response = String::new();
            stream.read_to_string(&mut response).expect("read");
            response
        };

        let missing_host = send("GET /health HTTP/1.1\r\n\r\n".to_string());
        assert!(missing_host.starts_with("HTTP/1.1 400"), "实际: {missing_host}");

        for origin in [
            "null".to_string(),
            "not a url".to_string(),
            "http://127.0.0.1:1".to_string(),
            "https://127.0.0.1:".to_string() + &port.to_string(),
        ] {
            let rejected = send(format!(
                "GET /node/nope HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: {origin}\r\nX-SW-Auth: {digest}\r\n\r\n"
            ));
            assert!(
                rejected.starts_with("HTTP/1.1 403"),
                "Origin {origin} 应 403，实际: {rejected}"
            );
        }

        let same_origin = send(format!(
            "GET /health HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\n\r\n"
        ));
        assert!(same_origin.starts_with("HTTP/1.1 200"), "实际: {same_origin}");

        for path in ["/sentry/1/envelope", "/api/1/store", "/api/1/envelope"] {
            let response = send(format!(
                "POST {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nX-SW-Auth: {digest}\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{{}}"
            ));
            assert!(
                !response.contains("Access-Control-Allow-Origin"),
                "{path} 不应再返回 ACAO 通配，实际: {response}"
            );
        }
    }
}
