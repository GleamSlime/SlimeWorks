//! 游戏库外部 HTTP 访问（萌娘百科 / 2DFan）：
//! 浏览器导航请求头、全平台系统代理探测与共享阻塞式 Client。

use std::sync::OnceLock;

use anyhow::{Context, Result};
use parking_lot::Mutex;
use reqwest::blocking::Client;
use reqwest::header::{HeaderMap, HeaderName, HeaderValue, ACCEPT, ACCEPT_LANGUAGE};
use slime_logger::{sw_info, sw_warn};

#[cfg(target_os = "macos")]
static BROWSER_UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36";
#[cfg(target_os = "windows")]
static BROWSER_UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36";
#[cfg(not(any(target_os = "macos", target_os = "windows")))]
static BROWSER_UA: &str = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 Safari/537.36";
static BROWSER_ACCEPT: &str = "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7";
static BROWSER_ACCEPT_LANG: &str = "zh-CN,zh;q=0.9,en;q=0.8,en-GB;q=0.7,ja;q=0.6,zh-TW;q=0.5";

/// 规范化代理地址：裸 `host:port` 补成 `http://host:port`；
/// 仅接受 reqwest 当前可用的 http/https 代理，socks 等其它协议返回 None，
/// 避免把 `http://socks5://...` 这种非法地址交给 reqwest 后静默退回直连。
fn normalize_http_proxy_url(raw: &str) -> Option<String> {
    let trimmed = raw.trim().trim_matches('"').trim();
    if trimmed.is_empty()
        || trimmed.contains('=')
        || trimmed.contains(';')
        || trimmed.contains(' ')
        || trimmed.contains('\t')
        || trimmed.contains('\n')
        || trimmed.contains('\r')
    {
        return None;
    }
    let lower = trimmed.to_ascii_lowercase();
    if lower.starts_with("http://") || lower.starts_with("https://") {
        let rest = trimmed.splitn(2, "://").nth(1)?.trim();
        if rest.is_empty() || rest.starts_with('/') {
            return None;
        }
        return Some(trimmed.to_string());
    }
    if lower.contains("://") {
        return None;
    }
    if trimmed.contains('/') {
        return None;
    }
    Some(format!("http://{}", trimmed))
}

/// 解析 Windows 注册表 `ProxyServer` 的值。
///
/// 常见两种形态：
/// - 统一代理：`127.0.0.1:7890` / `http://127.0.0.1:7890`；
/// - 分协议代理：`http=127.0.0.1:7890;https=127.0.0.1:7890;socks=127.0.0.1:7891`
///   （Clash Verge 等默认写这种；旧实现直接拼 `http://` 得到非法 URL，代理失效后退回直连）。
/// 分协议时优先 https 项，其次 http 项。
#[cfg(any(target_os = "windows", test))]
fn parse_windows_proxy_server(raw: &str) -> Option<String> {
    let trimmed = raw.trim().trim_matches('"').trim();
    if trimmed.is_empty() {
        return None;
    }
    if !trimmed.contains('=') {
        return normalize_http_proxy_url(trimmed);
    }
    let mut entries: Vec<(String, String)> = Vec::new();
    for part in trimmed.split(';') {
        let part = part.trim();
        if part.is_empty() {
            continue;
        }
        let Some((key, value)) = part.split_once('=') else {
            continue;
        };
        entries.push((key.trim().to_ascii_lowercase(), value.trim().to_string()));
    }
    for wanted in ["https", "http"] {
        if let Some((_, value)) = entries.iter().find(|(key, _)| key == wanted) {
            if let Some(url) = normalize_http_proxy_url(value) {
                return Some(url);
            }
        }
    }
    None
}

/// 解析 `reg query ... /v ProxyEnable` 输出，只有值为 1 才视为启用。
#[cfg(any(target_os = "windows", test))]
fn parse_windows_proxy_enable(output: &str) -> bool {
    output.lines().any(|line| {
        let trimmed = line.trim();
        if !trimmed.contains("ProxyEnable") || !trimmed.contains("REG_DWORD") {
            return false;
        }
        let Some((_, rest)) = trimmed.split_once("REG_DWORD") else {
            return false;
        };
        let value = rest.split_whitespace().next().unwrap_or("");
        let hex = value
            .strip_prefix("0x")
            .or_else(|| value.strip_prefix("0X"))
            .unwrap_or(value);
        u64::from_str_radix(hex, 16)
            .map(|v| v == 1)
            .unwrap_or(false)
    })
}

/// 从 `reg query` 输出中取出指定名称的 REG_SZ 值。
#[cfg(any(target_os = "windows", test))]
fn parse_windows_reg_sz(output: &str, value_name: &str) -> Option<String> {
    output.lines().find_map(|line| {
        let trimmed = line.trim();
        if !trimmed.contains(value_name) || !trimmed.contains("REG_SZ") {
            return None;
        }
        let (_, rest) = trimmed.split_once("REG_SZ")?;
        let value = rest.trim().trim_matches('"').trim();
        if value.is_empty() {
            None
        } else {
            Some(value.to_string())
        }
    })
}

/// 检测系统代理：优先读取环境变量，macOS 额外尝试 `scutil --proxy`，Windows 额外尝试注册表。
fn detect_system_proxy() -> Option<String> {
    // 1. 标准环境变量（裸 host:port 也规范化为 http://host:port）
    for var in &[
        "HTTPS_PROXY",
        "https_proxy",
        "HTTP_PROXY",
        "http_proxy",
        "ALL_PROXY",
        "all_proxy",
    ] {
        if let Ok(v) = std::env::var(var) {
            if let Some(url) = normalize_http_proxy_url(&v) {
                return Some(url);
            }
        }
    }

    // 2. macOS 系统代理（scutil --proxy）
    #[cfg(target_os = "macos")]
    {
        if let Some(p) = macos_scutil_proxy() {
            return Some(p);
        }
    }

    // 3. Windows 系统代理（注册表）
    #[cfg(target_os = "windows")]
    {
        if let Some(p) = windows_registry_proxy() {
            return Some(p);
        }
    }

    None
}

#[cfg(target_os = "macos")]
fn macos_scutil_proxy() -> Option<String> {
    let out = std::process::Command::new("scutil")
        .arg("--proxy")
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&out.stdout);

    // 优先 HTTPS
    let enabled = text
        .lines()
        .find(|l| l.contains("HTTPSEnable"))
        .and_then(|l| l.split(':').nth(1))
        .map(|v| v.trim() == "1")
        .unwrap_or(false);
    let (host_key, port_key) = if enabled {
        ("HTTPSProxy", "HTTPSPort")
    } else {
        let http_enabled = text
            .lines()
            .find(|l| l.contains("HTTPEnable"))
            .and_then(|l| l.split(':').nth(1))
            .map(|v| v.trim() == "1")
            .unwrap_or(false);
        if !http_enabled {
            return None;
        }
        ("HTTPProxy", "HTTPPort")
    };

    let host = text
        .lines()
        .find(|l| l.contains(host_key))
        .and_then(|l| l.split(':').nth(1))
        .map(|v| v.trim().to_string())?;
    let port = text
        .lines()
        .find(|l| l.contains(port_key))
        .and_then(|l| l.split(':').nth(1))
        .map(|v| v.trim().to_string())
        .unwrap_or_else(|| "7890".to_string());

    if host.is_empty() {
        return None;
    }
    Some(format!("http://{}:{}", host, port))
}

#[cfg(target_os = "windows")]
fn windows_registry_proxy() -> Option<String> {
    use std::process::Command;
    let key = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings";
    let out = Command::new("reg")
        .args(["query", key, "/v", "ProxyEnable"])
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    if !parse_windows_proxy_enable(&text) {
        return None;
    }
    let out = Command::new("reg")
        .args(["query", key, "/v", "ProxyServer"])
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    let server = parse_windows_reg_sz(&text, "ProxyServer")?;
    parse_windows_proxy_server(&server)
}

/// 浏览器导航请求默认头。
///
/// Cloudflare 会把缺少 Fetch Metadata（`Sec-Fetch-*`）的页面请求识别为脚本客户端，
/// 直接返回 403 challenge；补齐与真实浏览器导航一致的请求头后即可正常拿到页面
/// （不涉及放宽任何鉴权或校验，仍只访问公开百科页面）。
fn browser_default_headers() -> HeaderMap {
    let mut headers = HeaderMap::new();
    headers.insert(ACCEPT, HeaderValue::from_static(BROWSER_ACCEPT));
    headers.insert(
        ACCEPT_LANGUAGE,
        HeaderValue::from_static(BROWSER_ACCEPT_LANG),
    );
    headers.insert(
        HeaderName::from_static("sec-fetch-dest"),
        HeaderValue::from_static("document"),
    );
    headers.insert(
        HeaderName::from_static("sec-fetch-mode"),
        HeaderValue::from_static("navigate"),
    );
    headers.insert(
        HeaderName::from_static("sec-fetch-site"),
        HeaderValue::from_static("none"),
    );
    headers.insert(
        HeaderName::from_static("sec-fetch-user"),
        HeaderValue::from_static("?1"),
    );
    headers.insert(
        HeaderName::from_static("upgrade-insecure-requests"),
        HeaderValue::from_static("1"),
    );
    headers
}

/// 构建带浏览器 UA、60s 超时、系统代理的阻塞式 HTTP Client，并缓存为全局单例。
/// 遇到连接级别错误时，可以通过 `reset_browser_client()` 让下次请求重新创建。
static BROWSER_CLIENT: OnceLock<Mutex<Option<Client>>> = OnceLock::new();

fn client_registry() -> &'static Mutex<Option<Client>> {
    BROWSER_CLIENT.get_or_init(|| Mutex::new(None))
}

/// 获取（或首次创建）全局共享的 HTTP Client。
pub(crate) fn get_browser_client() -> Result<Client> {
    let mut guard = client_registry().lock();
    if guard.is_none() {
        *guard = Some(build_browser_client()?);
    }
    // clone() 是轻量级的 Arc 克隆
    Ok(guard.as_ref().unwrap().clone())
}

/// 连接失败后重置 Client，让下次请求重新握手。
pub(crate) fn reset_browser_client() {
    *client_registry().lock() = None;
    sw_info!("[http] Client 已重置，下次请求将重新建立 TLS 连接");
}

/// 执行一次 GET 请求，遇到连接错误时重置 Client 并重试一次。
pub(crate) fn get_with_retry(url: &str) -> Result<reqwest::blocking::Response> {
    let client = get_browser_client()?;
    match client.get(url).send() {
        Ok(r) => Ok(r),
        Err(e) if e.is_connect() || e.is_timeout() => {
            sw_warn!("[http] 连接失败（{}），重置 Client 后重试: {}", url, e);
            reset_browser_client();
            let client2 = get_browser_client()?;
            client2
                .get(url)
                .send()
                .context(format!("请求失败（重试后）: {}", url))
        }
        Err(e) => Err(anyhow::anyhow!(e)),
    }
}

fn build_browser_client() -> Result<Client> {
    let mut builder = Client::builder()
        .timeout(std::time::Duration::from_secs(60))
        .user_agent(BROWSER_UA)
        .default_headers(browser_default_headers())
        .cookie_store(true)
        .danger_accept_invalid_certs(false)
        .redirect(reqwest::redirect::Policy::limited(10));

    if let Some(proxy_url) = detect_system_proxy() {
        sw_info!("使用系统代理: {}", proxy_url);
        match reqwest::Proxy::all(&proxy_url) {
            Ok(proxy) => {
                builder = builder.proxy(proxy);
            }
            Err(e) => {
                sw_warn!("代理配置失败，跳过: {}", e);
            }
        }
    }

    Ok(builder.build().context("构建 HTTP Client 失败")?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn browser_default_headers_include_navigation_metadata() {
        let headers = browser_default_headers();
        assert_eq!(
            headers.get("sec-fetch-mode").and_then(|v| v.to_str().ok()),
            Some("navigate")
        );
        assert_eq!(
            headers.get("sec-fetch-dest").and_then(|v| v.to_str().ok()),
            Some("document")
        );
        assert_eq!(
            headers.get("sec-fetch-site").and_then(|v| v.to_str().ok()),
            Some("none")
        );
        assert_eq!(
            headers
                .get("upgrade-insecure-requests")
                .and_then(|v| v.to_str().ok()),
            Some("1")
        );
        assert!(headers.contains_key(ACCEPT));
        assert!(headers.contains_key(ACCEPT_LANGUAGE));
    }

    #[test]
    fn normalize_http_proxy_url_handles_bare_and_schemes() {
        assert_eq!(
            normalize_http_proxy_url("127.0.0.1:7890"),
            Some("http://127.0.0.1:7890".to_string())
        );
        assert_eq!(
            normalize_http_proxy_url(" http://127.0.0.1:7890 "),
            Some("http://127.0.0.1:7890".to_string())
        );
        assert_eq!(
            normalize_http_proxy_url("https://proxy.example.com:443"),
            Some("https://proxy.example.com:443".to_string())
        );
        assert_eq!(normalize_http_proxy_url(""), None);
        assert_eq!(normalize_http_proxy_url("   "), None);
        // socks 等未启用协议返回 None，避免拼出非法地址
        assert_eq!(normalize_http_proxy_url("socks5://127.0.0.1:7891"), None);
        assert_eq!(normalize_http_proxy_url("http=127.0.0.1:7890"), None);
    }

    #[test]
    fn parse_windows_proxy_server_supports_per_protocol_values() {
        // Clash Verge 等分协议写法：优先 https，其次 http
        assert_eq!(
            parse_windows_proxy_server("http=127.0.0.1:7890;https=127.0.0.1:7891"),
            Some("http://127.0.0.1:7891".to_string())
        );
        assert_eq!(
            parse_windows_proxy_server("http=127.0.0.1:7890;socks=127.0.0.1:7891"),
            Some("http://127.0.0.1:7890".to_string())
        );
        assert_eq!(
            parse_windows_proxy_server(" HTTP=127.0.0.1:7890 ; HTTPS=127.0.0.1:7891 ;"),
            Some("http://127.0.0.1:7891".to_string())
        );
        // 旧式统一代理写法保持兼容
        assert_eq!(
            parse_windows_proxy_server("127.0.0.1:7890"),
            Some("http://127.0.0.1:7890".to_string())
        );
        assert_eq!(
            parse_windows_proxy_server("http://127.0.0.1:7890"),
            Some("http://127.0.0.1:7890".to_string())
        );
        // 只有 socks 项时不能交给未启用 socks 的 reqwest
        assert_eq!(parse_windows_proxy_server("socks=127.0.0.1:7891"), None);
        assert_eq!(parse_windows_proxy_server(""), None);
    }

    #[test]
    fn parse_windows_registry_outputs() {
        let enable_on = "\r\nHKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings\r\n    ProxyEnable    REG_DWORD    0x1\r\n\r\n";
        let enable_off = "    ProxyEnable    REG_DWORD    0x0\r\n";
        assert!(parse_windows_proxy_enable(enable_on));
        assert!(!parse_windows_proxy_enable(enable_off));
        assert!(parse_windows_proxy_enable(
            "ProxyEnable REG_DWORD 0x00000001"
        ));
        assert!(!parse_windows_proxy_enable("ProxyEnable REG_DWORD 0xZZ"));

        let server = "    ProxyServer    REG_SZ    127.0.0.1:7890\r\n";
        assert_eq!(
            parse_windows_reg_sz(server, "ProxyServer").as_deref(),
            Some("127.0.0.1:7890")
        );
        assert_eq!(parse_windows_reg_sz(server, "ProxyOverride"), None);
    }
}
