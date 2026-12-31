//! `/node/ime/dict` 与 `/node/clipboard/blob` 的契约测试。
//!
//! 走真实 socket + 原生 TCP 处理函数（生产路径），并覆盖 hyper 备用路由；
//! 数据目录使用 `super::super::ime_clipboard::test_data_root()` 的进程级临时目录，不触碰用户真实数据。

use super::*;
use base64::Engine as _;
use hyper::Request;
use serde_json::json;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Arc, OnceLock};
use std::time::Duration;

const AUTH_CODE: &str = "slime-node";

struct Fixture {
    dict_bytes: Vec<u8>,
    dict_sha: String,
    blob_bytes: Vec<u8>,
    blob_sha: String,
    blob_item_id: &'static str,
    blob_nonce_b64: String,
    blob_plain_size: u64,
    deleted_item_id: &'static str,
}

fn fixture() -> &'static Fixture {
    static FIXTURE: OnceLock<Fixture> = OnceLock::new();
    FIXTURE.get_or_init(|| {
        // ── 词库 fixture：写入 <root>/ime/dict 下的词库包与 manifest.json ──
        let ime_dir = super::super::ime_clipboard::ime_module_dir();
        let dict_dir = ime_dir.join("dict");
        std::fs::create_dir_all(&dict_dir).expect("创建词库测试目录");
        let dict_bytes = b"SLIME-IME-DICT-PAYLOAD-0123456789-abcdefghij".to_vec();
        let file_name = "full-1.0.0.tar.gz";
        let dict_file = dict_dir.join(file_name);
        std::fs::write(&dict_file, &dict_bytes).expect("写入词库测试文件");
        let (dict_sha, dict_size) =
            ime_module::manifest::sha256_file(&dict_file).expect("计算词库 SHA-256");
        let manifest = json!({
            "version": "1.0.0",
            "schema_version": 1,
            "min_client_version": "1.0.0",
            "schemas": ["luna_pinyin"],
            "tiers": {
                // 只发布 full 档：lite 档用于验证「未发布档位 → 404」
                "full": {"file": file_name, "sha256": dict_sha, "size_bytes": dict_size}
            }
        });
        std::fs::write(
            ime_module::manifest::manifest_path(&ime_dir),
            manifest.to_string(),
        )
        .expect("写入词库 manifest");
        super::super::ime_clipboard::ensure_ime_ready().expect("初始化输入法模块");

        // ── 剪切板 fixture：通过模块 API 正常写入一条密文与一条已删除条目 ──
        super::super::ime_clipboard::ensure_clipboard_ready().expect("初始化剪切板模块");
        let key = clipboard_module::crypto::derive_key(AUTH_CODE);
        let plaintext = "clipboard-fixture-你好".as_bytes();
        let blob_item_id = "item-fixture-0001";
        let kind = "text";
        let (nonce, ciphertext) =
            clipboard_module::crypto::encrypt(&key, blob_item_id, kind, plaintext)
                .expect("加密剪切板 fixture");
        let nonce_b64 = base64::engine::general_purpose::STANDARD.encode(nonce);
        let blob_sha = clipboard_module::crypto::sha256_hex(plaintext);
        let push = |event_id: &str,
                    item_id: &str,
                    seed: &[u8],
                    ciphertext: &[u8],
                    nonce_b64: &str| {
            let sha = clipboard_module::crypto::sha256_hex(seed);
            let result = clipboard_module::api::dispatch(
                "clipboard_push",
                json!({
                    "event_id": event_id,
                    "item": {
                        "item_id": item_id,
                        "kind": kind,
                        "mime": "text/plain",
                        "size": seed.len(),
                        "sha256": sha,
                        "nonce": nonce_b64,
                        // 必须用当前时间：早于保留期的条目会被 push 末尾的清理立刻打成墓碑
                        "created_at": clipboard_module::storage::now_unix(),
                        "device_id": "fixture-device",
                        "ciphertext_base64": base64::engine::general_purpose::STANDARD.encode(ciphertext)
                    }
                }),
            )
            .expect("clipboard_push 应成功");
            assert_eq!(result["accepted"], json!(true), "fixture push 结果: {result}");
        };
        push("evt-fixture-0001", blob_item_id, plaintext, &ciphertext, &nonce_b64);

        let deleted_item_id = "item-fixture-deleted";
        let (deleted_nonce, deleted_ciphertext) =
            clipboard_module::crypto::encrypt(&key, deleted_item_id, kind, b"to-be-deleted")
                .expect("加密已删除 fixture");
        push(
            "evt-fixture-0002",
            deleted_item_id,
            b"to-be-deleted",
            &deleted_ciphertext,
            &base64::engine::general_purpose::STANDARD.encode(deleted_nonce),
        );
        let deleted = clipboard_module::api::dispatch(
            "clipboard_delete",
            json!({"item_id": deleted_item_id}),
        )
        .expect("clipboard_delete 应成功");
        assert_eq!(deleted["deleted"], json!(true));

        Fixture {
            dict_bytes,
            dict_sha,
            blob_bytes: ciphertext,
            blob_sha,
            blob_item_id,
            blob_nonce_b64: nonce_b64,
            blob_plain_size: plaintext.len() as u64,
            deleted_item_id,
        }
    })
}

fn test_config() -> super::super::NodeServerConfig {
    super::super::NodeServerConfig {
        host: "127.0.0.1".to_string(),
        port: 0,
        name: "下载路由测试节点".to_string(),
        auth_code_hash: super::super::auth_code_hash(AUTH_CODE),
        ..Default::default()
    }
}

/// 起一个真实监听 socket 的节点线程，返回端口与授权摘要。
fn start_server() -> (u16, String) {
    let config = Arc::new(test_config());
    let digest = config.auth_code_hash.clone().expect("测试配置应带授权摘要");
    let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
    let port = listener.local_addr().expect("local_addr").port();
    let server_cfg = Arc::clone(&config);
    let _server = std::thread::spawn(move || {
        for incoming in listener.incoming() {
            match incoming {
                Ok(stream) => super::super::handle_connection(stream, Arc::clone(&server_cfg)),
                Err(_) => break,
            }
        }
    });
    (port, digest)
}

fn send_request(port: u16, method: &str, target: &str, extra_headers: &str) -> (String, Vec<u8>) {
    let mut stream = TcpStream::connect(("127.0.0.1", port)).expect("connect");
    stream
        .set_read_timeout(Some(Duration::from_secs(10)))
        .ok();
    let request = format!(
        "{method} {target} HTTP/1.1\r\nHost: 127.0.0.1\r\n{extra_headers}Connection: close\r\n\r\n"
    );
    stream.write_all(request.as_bytes()).expect("write");
    let mut raw = Vec::new();
    stream.read_to_end(&mut raw).expect("read");
    split_response(&raw)
}

fn split_response(raw: &[u8]) -> (String, Vec<u8>) {
    let pos = raw
        .windows(4)
        .position(|window| window == b"\r\n\r\n")
        .unwrap_or_else(|| panic!("响应缺少头部终止符: {}", String::from_utf8_lossy(raw)));
    (
        String::from_utf8_lossy(&raw[..pos]).to_string(),
        raw[pos + 4..].to_vec(),
    )
}

fn status_code(head: &str) -> u16 {
    head.lines()
        .next()
        .and_then(|line| line.split_whitespace().nth(1))
        .and_then(|code| code.parse().ok())
        .unwrap_or_else(|| panic!("无法解析状态行: {head}"))
}

fn header(head: &str, name: &str) -> Option<String> {
    let wanted = name.to_ascii_lowercase();
    head.lines().skip(1).find_map(|line| {
        let (key, value) = line.split_once(':')?;
        (key.trim().to_ascii_lowercase() == wanted).then(|| value.trim().to_string())
    })
}

fn auth_headers(digest: &str) -> String {
    format!("X-SW-Auth: {digest}\r\n")
}

// ── Range 解析纯函数 ─────────────────────────────────────────────────────────

#[test]
fn range_parser_handles_single_segment_forms_and_rejects_invalid() {
    // 无 Range 头 → 整份
    assert_eq!(parse_range_header(None, 100), RangeOutcome::Full);
    assert_eq!(parse_range_header(Some("   "), 100), RangeOutcome::Full);
    // start-end（终点越界裁剪到尾部）
    assert_eq!(
        parse_range_header(Some("bytes=10-19"), 100),
        RangeOutcome::Partial { start: 10, end: 19 }
    );
    assert_eq!(
        parse_range_header(Some("bytes=90-500"), 100),
        RangeOutcome::Partial { start: 90, end: 99 }
    );
    // start-
    assert_eq!(
        parse_range_header(Some("bytes=40-"), 100),
        RangeOutcome::Partial { start: 40, end: 99 }
    );
    // -suffix（超过总长时整份，从 0 开始）
    assert_eq!(
        parse_range_header(Some("bytes=-10"), 100),
        RangeOutcome::Partial { start: 90, end: 99 }
    );
    assert_eq!(
        parse_range_header(Some("bytes=-500"), 100),
        RangeOutcome::Partial { start: 0, end: 99 }
    );
    // 大小写单位容忍
    assert_eq!(
        parse_range_header(Some("BYTES=0-0"), 100),
        RangeOutcome::Partial { start: 0, end: 0 }
    );
    // 非法 / 越界 / 多段 / 空资源一律 416
    for bad in [
        "items=0-1",
        "bytes=abc",
        "bytes=10-5",
        "bytes=100-",
        "bytes=100-200",
        "bytes=-0",
        "bytes=-",
        "bytes=0-1,4-5",
        "bytes=1",
        "bytes=+1-2",
    ] {
        assert_eq!(
            parse_range_header(Some(bad), 100),
            RangeOutcome::Unsatisfiable,
            "Range: {bad}"
        );
    }
    assert_eq!(
        parse_range_header(Some("bytes=0-0"), 0),
        RangeOutcome::Unsatisfiable
    );
}

// ── 鉴权 ─────────────────────────────────────────────────────────────────────

#[test]
fn download_routes_require_auth_header() {
    let (port, digest) = start_server();
    // 不带 X-SW-Auth：两个路由都必须 401
    for target in [
        "/node/ime/dict?tier=full",
        "/node/ime/dict",
        "/node/clipboard/blob?item_id=item-fixture-0001",
    ] {
        let (head, _) = send_request(port, "GET", target, "");
        assert_eq!(status_code(&head), 401, "{target}: {head}");
        // HEAD 同样受保护（401 由通用鉴权分支回 JSON 错误体，不在这里断言无正文）
        let (head, _) = send_request(port, "HEAD", target, "");
        assert_eq!(status_code(&head), 401, "HEAD {target}: {head}");
    }
    // query 里塞 sw_auth 不生效：这两个路由刻意不在 query 鉴权白名单里
    let (head, _) = send_request(
        port,
        "GET",
        &format!("/node/ime/dict?tier=full&sw_auth={digest}"),
        "",
    );
    assert_eq!(status_code(&head), 401, "query 鉴权不得放行词库下载: {head}");
    let (head, _) = send_request(
        port,
        "GET",
        &format!("/node/clipboard/blob?item_id=item-fixture-0001&sw_auth={digest}"),
        "",
    );
    assert_eq!(status_code(&head), 401, "query 鉴权不得放行剪切板密文: {head}");
}

// ── 词库下载 ─────────────────────────────────────────────────────────────────

#[test]
fn ime_dict_get_returns_200_with_digest_headers_and_bytes() {
    let fixture = fixture();
    let (port, digest) = start_server();
    let (head, body) = send_request(
        port,
        "GET",
        "/node/ime/dict?tier=full&version=1.0.0",
        &auth_headers(&digest),
    );
    assert_eq!(status_code(&head), 200, "{head}");
    assert_eq!(
        header(&head, "Content-Type").as_deref(),
        Some("application/octet-stream")
    );
    assert_eq!(
        header(&head, "Content-Length").as_deref(),
        Some(fixture.dict_bytes.len().to_string().as_str())
    );
    assert_eq!(header(&head, "Accept-Ranges").as_deref(), Some("bytes"));
    assert_eq!(
        header(&head, "ETag"),
        Some(format!("\"{}\"", fixture.dict_sha))
    );
    assert_eq!(
        header(&head, "X-Content-SHA256"),
        Some(fixture.dict_sha.clone())
    );
    assert_eq!(body, fixture.dict_bytes);
    // 响应不得被 gzip 包装（即便客户端声明接受 gzip）
    let (gz_head, gz_body) = send_request(
        port,
        "GET",
        "/node/ime/dict?tier=full",
        &format!("{}Accept-Encoding: gzip, deflate\r\n", auth_headers(&digest)),
    );
    assert_eq!(status_code(&gz_head), 200, "{gz_head}");
    assert!(header(&gz_head, "Content-Encoding").is_none());
    assert_eq!(gz_body, fixture.dict_bytes);
}

#[test]
fn ime_dict_range_returns_206_and_invalid_range_416() {
    let fixture = fixture();
    let (port, digest) = start_server();
    let total = fixture.dict_bytes.len();
    let range_get = |range: &str| {
        send_request(
            port,
            "GET",
            "/node/ime/dict?tier=full",
            &format!("{}Range: {range}\r\n", auth_headers(&digest)),
        )
    };

    let (head, body) = range_get("bytes=5-14");
    assert_eq!(status_code(&head), 206, "{head}");
    assert_eq!(
        header(&head, "Content-Range"),
        Some(format!("bytes 5-14/{total}"))
    );
    assert_eq!(header(&head, "Content-Length").as_deref(), Some("10"));
    assert_eq!(header(&head, "Accept-Ranges").as_deref(), Some("bytes"));
    assert_eq!(
        header(&head, "ETag"),
        Some(format!("\"{}\"", fixture.dict_sha))
    );
    assert_eq!(body, fixture.dict_bytes[5..=14]);

    let (head, body) = range_get("bytes=10-");
    assert_eq!(status_code(&head), 206, "{head}");
    assert_eq!(
        header(&head, "Content-Range"),
        Some(format!("bytes 10-{}/{total}", total - 1))
    );
    assert_eq!(body, fixture.dict_bytes[10..]);

    let (head, body) = range_get("bytes=-6");
    assert_eq!(status_code(&head), 206, "{head}");
    assert_eq!(
        header(&head, "Content-Range"),
        Some(format!("bytes {}-{}/{total}", total - 6, total - 1))
    );
    assert_eq!(body, fixture.dict_bytes[total - 6..]);

    // 越界 / 多段 / 非法：416 + Content-Range: bytes */total
    for bad in ["bytes=99999-", "bytes=0-1,4-5", "bytes=9-2", "bytes=-0"] {
        let (head, _) = range_get(bad);
        assert_eq!(status_code(&head), 416, "Range {bad}: {head}");
        assert!(
            head.starts_with("HTTP/1.1 416 Range Not Satisfiable"),
            "状态行应带标准原因短语: {head}"
        );
        assert_eq!(
            header(&head, "Content-Range"),
            Some(format!("bytes */{total}")),
            "Range {bad}"
        );
    }
}

#[test]
fn ime_dict_head_returns_same_headers_without_body() {
    let fixture = fixture();
    let (port, digest) = start_server();
    let total = fixture.dict_bytes.len();
    let (head, body) = send_request(
        port,
        "HEAD",
        "/node/ime/dict?tier=full",
        &auth_headers(&digest),
    );
    assert_eq!(status_code(&head), 200, "{head}");
    assert_eq!(header(&head, "Content-Length").as_deref(), Some(total.to_string().as_str()));
    assert_eq!(header(&head, "Accept-Ranges").as_deref(), Some("bytes"));
    assert_eq!(
        header(&head, "ETag"),
        Some(format!("\"{}\"", fixture.dict_sha))
    );
    assert_eq!(
        header(&head, "X-Content-SHA256"),
        Some(fixture.dict_sha.clone())
    );
    assert_eq!(
        header(&head, "Content-Type").as_deref(),
        Some("application/octet-stream")
    );
    assert!(body.is_empty(), "HEAD 不得写正文，实际 {} 字节", body.len());

    // HEAD + Range：与 GET 同状态码/头部（Content-Length 为分片长度），仍无正文
    let (head, body) = send_request(
        port,
        "HEAD",
        "/node/ime/dict?tier=full",
        &format!("{}Range: bytes=0-9\r\n", auth_headers(&digest)),
    );
    assert_eq!(status_code(&head), 206, "{head}");
    assert_eq!(header(&head, "Content-Length").as_deref(), Some("10"));
    assert_eq!(
        header(&head, "Content-Range"),
        Some(format!("bytes 0-9/{total}"))
    );
    assert!(body.is_empty());
}

#[test]
fn ime_dict_maps_tier_and_version_errors_to_400() {
    let _fixture = fixture();
    let (port, digest) = start_server();
    // 非法档位 / 版本不匹配 → 400，不得返回成功
    for target in [
        "/node/ime/dict?tier=huge",
        "/node/ime/dict?tier=",
        "/node/ime/dict?tier=full&version=9.9.9",
    ] {
        let (head, body) = send_request(port, "GET", target, &auth_headers(&digest));
        assert_eq!(status_code(&head), 400, "{target}: {head}");
        assert!(!body.is_empty());
    }
    // 合法但未发布的档位（fixture 只发布 full 档）→ 404，不得返回成功
    let (head, _) = send_request(
        port,
        "GET",
        "/node/ime/dict?tier=lite",
        &auth_headers(&digest),
    );
    assert_eq!(status_code(&head), 404, "未发布档位应 404: {head}");
    assert_eq!(ime_error_status("节点未发布 lite 档词库"), 404);
    assert_eq!(ime_error_status("词库文件路径越界"), 404);
}

// ── 剪切板密文下载 ───────────────────────────────────────────────────────────

#[test]
fn clipboard_blob_get_returns_200_with_metadata_headers_range_and_head() {
    let fixture = fixture();
    let (port, digest) = start_server();
    let target = format!("/node/clipboard/blob?item_id={}", fixture.blob_item_id);
    let total = fixture.blob_bytes.len();

    let (head, body) = send_request(port, "GET", &target, &auth_headers(&digest));
    assert_eq!(status_code(&head), 200, "{head}");
    assert_eq!(
        header(&head, "Content-Type").as_deref(),
        Some("application/octet-stream")
    );
    assert_eq!(
        header(&head, "Content-Length").as_deref(),
        Some(total.to_string().as_str())
    );
    assert_eq!(header(&head, "Accept-Ranges").as_deref(), Some("bytes"));
    assert_eq!(
        header(&head, "ETag"),
        Some(format!("\"{}\"", fixture.blob_sha))
    );
    assert_eq!(
        header(&head, "X-Content-SHA256"),
        Some(fixture.blob_sha.clone())
    );
    assert_eq!(header(&head, "X-Clipboard-Kind").as_deref(), Some("text"));
    assert_eq!(
        header(&head, "X-Clipboard-Mime").as_deref(),
        Some("text/plain")
    );
    assert_eq!(
        header(&head, "X-Clipboard-Nonce").as_deref(),
        Some(fixture.blob_nonce_b64.as_str())
    );
    assert_eq!(
        header(&head, "X-Clipboard-Size").as_deref(),
        Some(fixture.blob_plain_size.to_string().as_str())
    );
    assert_eq!(
        header(&head, "X-Clipboard-Device").as_deref(),
        Some("fixture-device")
    );
    assert_eq!(body, fixture.blob_bytes);

    // Range 206
    let (head, body) = send_request(
        port,
        "GET",
        &target,
        &format!("{}Range: bytes=0-3\r\n", auth_headers(&digest)),
    );
    assert_eq!(status_code(&head), 206, "{head}");
    assert_eq!(
        header(&head, "Content-Range"),
        Some(format!("bytes 0-3/{total}"))
    );
    assert_eq!(header(&head, "Content-Length").as_deref(), Some("4"));
    assert_eq!(body, fixture.blob_bytes[..4]);

    // HEAD：同头部无正文
    let (head, body) = send_request(port, "HEAD", &target, &auth_headers(&digest));
    assert_eq!(status_code(&head), 200, "{head}");
    assert_eq!(
        header(&head, "Content-Length").as_deref(),
        Some(total.to_string().as_str())
    );
    assert_eq!(
        header(&head, "ETag"),
        Some(format!("\"{}\"", fixture.blob_sha))
    );
    assert_eq!(
        header(&head, "X-Clipboard-Kind").as_deref(),
        Some("text")
    );
    assert!(body.is_empty());
}

#[test]
fn clipboard_blob_maps_invalid_id_to_400_and_missing_or_deleted_to_404() {
    let fixture = fixture();
    let (port, digest) = start_server();
    for (target, expected) in [
        ("/node/clipboard/blob", 400u16),
        ("/node/clipboard/blob?item_id=", 400),
        ("/node/clipboard/blob?item_id=..%2Fescape", 400),
        ("/node/clipboard/blob?item_id=a%2Fb", 400),
        ("/node/clipboard/blob?item_id=no-such-item", 404),
        ("/node/clipboard/blob?item_id=item-fixture-deleted", 404),
    ] {
        let (head, _) = send_request(port, "GET", target, &auth_headers(&digest));
        assert_eq!(status_code(&head), expected, "{target}: {head}");
    }
    // 已删除条目确实存在墓碑，再确认不是路径拼错
    assert!(fixture.deleted_item_id.starts_with("item-"));
}

#[test]
fn non_get_head_methods_fall_through_to_404() {
    let _fixture = fixture();
    let (port, digest) = start_server();
    for (method, target) in [
        ("POST", "/node/ime/dict?tier=full"),
        ("PUT", "/node/ime/dict?tier=full"),
        ("DELETE", "/node/clipboard/blob?item_id=item-fixture-0001"),
    ] {
        let (head, _) = send_request(port, method, target, &auth_headers(&digest));
        assert_eq!(status_code(&head), 404, "{method} {target}: {head}");
    }
}

// ── hyper 备用路由 ───────────────────────────────────────────────────────────

#[test]
fn hyper_download_routes_match_native_contract() {
    let fixture = fixture();
    let config = Arc::new(test_config());
    let digest = config.auth_code_hash.clone().expect("摘要");
    let call = |method: hyper::Method,
                uri: &str,
                auth: Option<&str>,
                range: Option<&str>| {
        let config = Arc::clone(&config);
        let uri = uri.to_string();
        let auth = auth.map(str::to_string);
        let range = range.map(str::to_string);
        super::super::shared_runtime().block_on(async move {
            let mut builder = Request::builder().method(method).uri(&uri);
            if let Some(auth) = auth {
                builder = builder.header("X-SW-Auth", auth);
            }
            if let Some(range) = range {
                builder = builder.header("Range", range);
            }
            let req = builder.body(Body::empty()).expect("构造 hyper 请求");
            let resp = super::super::route_request(req, config)
                .await
                .expect("route_request 为 Infallible");
            let status = resp.status().as_u16();
            let headers: Vec<(String, String)> = resp
                .headers()
                .iter()
                .map(|(k, v)| {
                    (
                        k.as_str().to_ascii_lowercase(),
                        v.to_str().unwrap_or("").to_string(),
                    )
                })
                .collect();
            let body = hyper::body::to_bytes(resp.into_body()).await.unwrap().to_vec();
            (status, headers, body)
        })
    };
    let get_header = |headers: &[(String, String)], name: &str| -> Option<String> {
        headers
            .iter()
            .find(|(k, _)| k == &name.to_ascii_lowercase())
            .map(|(_, v)| v.clone())
    };

    // 未授权 401
    let (status, _, _) = call(hyper::Method::GET, "/node/ime/dict?tier=full", None, None);
    assert_eq!(status, 401);
    let (status, _, _) = call(
        hyper::Method::GET,
        &format!("/node/clipboard/blob?item_id={}&sw_auth={digest}", fixture.blob_item_id),
        None,
        None,
    );
    assert_eq!(status, 401, "query 鉴权不得放行");

    // 词库 GET 200
    let (status, headers, body) = call(
        hyper::Method::GET,
        "/node/ime/dict?tier=full",
        Some(&digest),
        None,
    );
    assert_eq!(status, 200);
    assert_eq!(body, fixture.dict_bytes);
    assert_eq!(
        get_header(&headers, "content-type").as_deref(),
        Some("application/octet-stream")
    );
    assert_eq!(
        get_header(&headers, "etag"),
        Some(format!("\"{}\"", fixture.dict_sha))
    );
    assert_eq!(
        get_header(&headers, "x-content-sha256"),
        Some(fixture.dict_sha.clone())
    );

    // 词库 Range 206
    let (status, headers, body) = call(
        hyper::Method::GET,
        "/node/ime/dict?tier=full",
        Some(&digest),
        Some("bytes=0-4"),
    );
    assert_eq!(status, 206);
    assert_eq!(body, fixture.dict_bytes[..5]);
    assert_eq!(
        get_header(&headers, "content-range"),
        Some(format!("bytes 0-4/{}", fixture.dict_bytes.len()))
    );

    // 词库 HEAD 200 无正文
    let (status, headers, body) = call(
        hyper::Method::HEAD,
        "/node/ime/dict?tier=full",
        Some(&digest),
        None,
    );
    assert_eq!(status, 200);
    assert!(body.is_empty());
    assert_eq!(
        get_header(&headers, "content-length"),
        Some(fixture.dict_bytes.len().to_string())
    );
    assert_eq!(
        get_header(&headers, "etag"),
        Some(format!("\"{}\"", fixture.dict_sha))
    );

    // 字数越界 Range 416
    let (status, headers, _) = call(
        hyper::Method::GET,
        "/node/ime/dict?tier=full",
        Some(&digest),
        Some("bytes=99999-"),
    );
    assert_eq!(status, 416);
    assert_eq!(
        get_header(&headers, "content-range"),
        Some(format!("bytes */{}", fixture.dict_bytes.len()))
    );

    // 剪切板 200 + 额外头部；HEAD 无正文
    let target = format!("/node/clipboard/blob?item_id={}", fixture.blob_item_id);
    let (status, headers, body) = call(hyper::Method::GET, &target, Some(&digest), None);
    assert_eq!(status, 200);
    assert_eq!(body, fixture.blob_bytes);
    assert_eq!(
        get_header(&headers, "x-clipboard-nonce"),
        Some(fixture.blob_nonce_b64.clone())
    );
    assert_eq!(
        get_header(&headers, "x-clipboard-size"),
        Some(fixture.blob_plain_size.to_string())
    );
    assert_eq!(
        get_header(&headers, "x-clipboard-device").as_deref(),
        Some("fixture-device")
    );
    let (status, headers, body) = call(hyper::Method::HEAD, &target, Some(&digest), None);
    assert_eq!(status, 200);
    assert!(body.is_empty());
    assert_eq!(
        get_header(&headers, "content-length"),
        Some(fixture.blob_bytes.len().to_string())
    );

    // 剪切板不存在 404 / 非法 400
    let (status, _, _) = call(
        hyper::Method::GET,
        "/node/clipboard/blob?item_id=no-such-item",
        Some(&digest),
        None,
    );
    assert_eq!(status, 404);
    let (status, _, _) = call(
        hyper::Method::GET,
        "/node/clipboard/blob?item_id=..%2Fescape",
        Some(&digest),
        None,
    );
    assert_eq!(status, 400);
}
