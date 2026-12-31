use super::types::*;
use super::NodeServerConfig;
use hyper::{Body, Method, Request, Response, StatusCode};
use std::convert::Infallible;
use std::sync::Arc;

/// 路由请求到对应的处理器
pub async fn route_request(
    req: Request<Body>,
    config: Arc<NodeServerConfig>,
) -> Result<Response<Body>, Infallible> {
    // 没有连接信息的兼容入口不得声称请求来自回环；秘密写入会 fail-closed。
    route_request_from(req, config, super::RequestContext::unavailable()).await
}

/// hyper 连接入口必须传入真实对端地址；缺少来源的兼容入口按不可信来源处理。
pub async fn route_request_from(
    req: Request<Body>,
    config: Arc<NodeServerConfig>,
    context: super::RequestContext,
) -> Result<Response<Body>, Infallible> {
    let method = req.method().clone();
    let path = req.uri().path().to_string();

    match (method, path.as_str()) {
        // 健康检查
        (Method::GET, "/health") => {
            let response = NodeResponse::success(serde_json::json!({
                "name": config.name,
                "port": config.port,
            }));
            Ok(json_response(response))
        }

        // 动作分发
        (Method::POST, "/node/call") => handle_node_call(req, config, context).await,

        (Method::GET, "/logs") | (Method::GET, "/logs/") => {
            let response = super::debug_logs::handle_http("GET", "/logs", &config, false)
                .expect("日志页路由应匹配");
            Ok(log_hyper_response(response))
        }
        (Method::GET, p) if p.starts_with("/logs/api/") => {
            let path = req
                .uri()
                .path_and_query()
                .map(|pq| pq.as_str())
                .unwrap_or(p)
                .to_string();
            let authorized = super::is_authorized(
                &config,
                req.headers().get("x-sw-auth").and_then(|v| v.to_str().ok()),
                "GET",
                &path,
            );
            let log_path = path.clone();
            let response = tokio::task::spawn_blocking(move || {
                super::debug_logs::handle_http("GET", &log_path, &config, authorized)
                    .expect("日志 API 路由应匹配")
            })
            .await
            .unwrap_or_else(|_| {
                super::debug_logs::LogHttpResponse::error(500, "日志查询任务异常")
            });
            Ok(log_hyper_response(response))
        }

        // 媒体文件服务。HEAD 与 GET 同路由：AVFoundation 会在正式拉流前先探测
        // 头部（Content-Length/Accept-Ranges），只回 404/405 会让播放器直接报
        // NSURLErrorDomain Code=-1。
        (Method::GET, "/node/media") => super::media_handler::handle_media_request(req).await,
        (Method::HEAD, "/node/media") => {
            let response = super::media_handler::handle_media_request(req).await?;
            // HEAD 语义：保留状态码与全部响应头（含 Content-Length/Content-Range），
            // 只丢弃正文。
            let (parts, _) = response.into_parts();
            Ok(Response::from_parts(parts, Body::empty()))
        }

        // 小说封面按需流（生产路径在 mod.rs 原生 TCP 分支，这里保持双路由一致）
        (Method::GET, "/node/novel_cover") => handle_novel_cover_request(req, false).await,
        (Method::GET, "/node/novel_folder_cover") => handle_novel_cover_request(req, true).await,
        (Method::GET, "/node/novel_epub_image") => handle_novel_epub_image_request(req).await,
        (Method::GET, "/node/novel_file") => handle_novel_file_request(req).await,

        // 输入法词库 / 剪切板密文下载（生产路径在 mod.rs 原生 TCP 分支，这里保持同一契约）
        (Method::GET | Method::HEAD, p) if p == super::download_routes::IME_DICT_ROUTE => {
            handle_download_route(req, config, super::download_routes::IME_DICT_ROUTE).await
        }
        (Method::GET | Method::HEAD, p) if p == super::download_routes::CLIPBOARD_BLOB_ROUTE => {
            handle_download_route(req, config, super::download_routes::CLIPBOARD_BLOB_ROUTE).await
        }

        // 文件上传
        (Method::POST, "/node/upload") => super::handlers::handle_upload(req).await,

        // 404
        _ => {
            let response = NodeResponse::error("Not Found".to_string());
            let mut resp = json_response(response);
            *resp.status_mut() = StatusCode::NOT_FOUND;
            Ok(resp)
        }
    }
}

/// 处理 /node/call 请求
async fn handle_node_call(
    req: Request<Body>,
    config: Arc<NodeServerConfig>,
    context: super::RequestContext,
) -> Result<Response<Body>, Infallible> {
    // 读取请求体
    let whole_body = match hyper::body::to_bytes(req.into_body()).await {
        Ok(bytes) => bytes,
        Err(e) => {
            return Ok(json_response(NodeResponse::error(format!(
                "读取请求体失败: {}",
                e
            ))));
        }
    };

    // 解析请求
    let node_req: NodeRequest = match serde_json::from_slice(&whole_body) {
        Ok(req) => req,
        Err(e) => {
            return Ok(json_response(NodeResponse::error(format!(
                "解析请求失败: {}",
                e
            ))));
        }
    };

    // 分发动作（写操作附带 operation_id 时由节点侧幂等去重）
    let operation_id = node_req.operation_id;
    match super::handlers::dispatch_action_with_idempotency(
        &node_req.action,
        node_req.params,
        &config,
        context,
        operation_id.as_deref(),
    )
    .await
    {
        Ok(data) => Ok(json_response(NodeResponse::success(data))),
        Err(e) => Ok(json_response(NodeResponse::error(e))),
    }
}

/// 处理 GET /node/novel_cover 与 /node/novel_folder_cover（hyper 分支；生产路径为
/// mod.rs 原生 TCP 分支，两者共用 handlers 读取函数，授权都在路由之前完成）。
async fn handle_novel_cover_request(
    req: Request<Body>,
    is_folder_cover: bool,
) -> Result<Response<Body>, Infallible> {
    let query = req.uri().query().unwrap_or("");
    let params: std::collections::HashMap<String, String> =
        url::form_urlencoded::parse(query.as_bytes())
            .into_owned()
            .collect();
    let target_id = params
        .get(if is_folder_cover { "folder_id" } else { "novel_id" })
        .cloned()
        .unwrap_or_default();
    let width = params
        .get("width")
        .and_then(|s| s.parse::<u32>().ok())
        .unwrap_or(0);
    let result = tokio::task::spawn_blocking(move || {
        if is_folder_cover {
            super::handlers::read_novel_folder_cover_bytes(&target_id)
        } else {
            super::handlers::read_novel_cover_bytes(&target_id, width)
        }
    })
    .await
    .unwrap_or(Err(super::handlers::NovelCoverError::NotFound));
    match result {
        Ok((bytes, content_type)) => Ok(Response::builder()
            .status(StatusCode::OK)
            .header("Content-Type", content_type)
            .header("Content-Length", bytes.len().to_string())
            .body(Body::from(bytes))
            .unwrap()),
        Err(e) => {
            let status = match e {
                super::handlers::NovelCoverError::MissingId
                | super::handlers::NovelCoverError::BadRequest => StatusCode::BAD_REQUEST,
                _ => StatusCode::NOT_FOUND,
            };
            Ok(Response::builder()
                .status(status)
                .header("Content-Type", "text/plain; charset=utf-8")
                .body(Body::from(e.message()))
                .unwrap())
        }
    }
}

/// 处理 GET /node/novel_file（hyper 分支；生产路径为 mod.rs 的裸 TCP 路由）。
async fn handle_novel_file_request(
    req: Request<Body>,
) -> Result<Response<Body>, Infallible> {
    let query = req.uri().query().unwrap_or("");
    let params: std::collections::HashMap<String, String> =
        url::form_urlencoded::parse(query.as_bytes())
            .into_owned()
            .collect();
    let novel_id = params.get("novel_id").cloned().unwrap_or_default();
    let result = tokio::task::spawn_blocking(move || {
        super::handlers::read_novel_file_bytes(&novel_id)
    })
    .await
    .unwrap_or(Err(super::handlers::NovelCoverError::NotFound));
    match result {
        Ok((bytes, content_type)) => Ok(Response::builder()
            .status(StatusCode::OK)
            .header("Content-Type", content_type)
            .header("Content-Length", bytes.len().to_string())
            .body(Body::from(bytes))
            .unwrap()),
        Err(e) => {
            let status = match e {
                super::handlers::NovelCoverError::MissingId
                | super::handlers::NovelCoverError::BadRequest => StatusCode::BAD_REQUEST,
                _ => StatusCode::NOT_FOUND,
            };
            Ok(Response::builder()
                .status(status)
                .header("Content-Type", "text/plain; charset=utf-8")
                .body(Body::from(e.message()))
                .unwrap())
        }
    }
}

/// 处理 GET /node/novel_epub_image（hyper 分支；生产路径为 mod.rs 的裸 TCP 路由）。
async fn handle_novel_epub_image_request(
    req: Request<Body>,
) -> Result<Response<Body>, Infallible> {
    let query = req.uri().query().unwrap_or("");
    let params: std::collections::HashMap<String, String> =
        url::form_urlencoded::parse(query.as_bytes())
            .into_owned()
            .collect();
    let novel_id = params.get("novel_id").cloned().unwrap_or_default();
    let resource = params.get("resource").cloned().unwrap_or_default();
    let result = tokio::task::spawn_blocking(move || {
        super::handlers::read_novel_epub_image_bytes(&novel_id, &resource)
    })
    .await
    .unwrap_or(Err(super::handlers::NovelCoverError::NotFound));
    match result {
        Ok((bytes, content_type)) => Ok(Response::builder()
            .status(StatusCode::OK)
            .header("Content-Type", content_type)
            .header("Content-Length", bytes.len().to_string())
            .header("Cache-Control", "private, max-age=86400")
            .body(Body::from(bytes))
            .unwrap()),
        Err(e) => {
            let status = match e {
                super::handlers::NovelCoverError::MissingId
                | super::handlers::NovelCoverError::BadRequest => StatusCode::BAD_REQUEST,
                _ => StatusCode::NOT_FOUND,
            };
            Ok(Response::builder()
                .status(status)
                .header("Content-Type", "text/plain; charset=utf-8")
                .body(Body::from(e.message()))
                .unwrap())
        }
    }
}

/// 处理 GET/HEAD /node/ime/dict 与 /node/clipboard/blob（hyper 备用分支）。
///
/// 这两个路由刻意不加入 query 鉴权白名单（响应含词库/敏感密文），必须带
/// `X-SW-Auth` 请求头；鉴权通过后再在阻塞线程里做模块初始化与文件读取。
async fn handle_download_route(
    req: Request<Body>,
    config: Arc<NodeServerConfig>,
    route: &'static str,
) -> Result<Response<Body>, Infallible> {
    let method = req.method().clone();
    let head = method == Method::HEAD;
    let path = req
        .uri()
        .path_and_query()
        .map(|pq| pq.as_str().to_string())
        .unwrap_or_else(|| route.to_string());
    let auth_header = req
        .headers()
        .get(super::AUTH_HEADER)
        .and_then(|value| value.to_str().ok());
    if !super::is_authorized(&config, auth_header, method.as_str(), &path) {
        let mut response = json_response(NodeResponse::error(
            "未授权：缺少或错误的 X-SW-Auth 请求头".to_string(),
        ));
        *response.status_mut() = StatusCode::UNAUTHORIZED;
        return Ok(response);
    }

    let query = req.uri().query().unwrap_or("").to_string();
    let range = req
        .headers()
        .get("range")
        .and_then(|value| value.to_str().ok())
        .map(str::to_string);
    let parts = tokio::task::spawn_blocking(move || {
        super::download_routes::collect_hyper_parts(route, &query, range.as_deref(), head)
    })
    .await;

    match parts {
        Ok(Ok((status, headers, body))) => {
            Ok(super::download_routes::hyper_response(status, &headers, body))
        }
        Ok(Err(err)) => Ok(plain_error_response(
            StatusCode::INTERNAL_SERVER_ERROR,
            &format!("download error: {err}"),
        )),
        Err(_) => Ok(plain_error_response(
            StatusCode::INTERNAL_SERVER_ERROR,
            "download error: 下载后台任务失败",
        )),
    }
}

/// 下载路由的纯文本错误响应（与原生 TCP 分支的 text/plain 口径一致）。
fn plain_error_response(status: StatusCode, message: &str) -> Response<Body> {
    Response::builder()
        .status(status)
        .header("Content-Type", "text/plain; charset=utf-8")
        .header("Content-Length", message.len().to_string())
        .body(Body::from(message.to_string()))
        .unwrap()
}

fn log_hyper_response(response: super::debug_logs::LogHttpResponse) -> Response<Body> {
    let status = StatusCode::from_u16(response.status).unwrap_or(StatusCode::INTERNAL_SERVER_ERROR);
    let mut builder = Response::builder()
        .status(status)
        .header("Content-Type", response.content_type)
        .header("Cache-Control", "no-store")
        .header("X-Content-Type-Options", "nosniff")
        .header("Referrer-Policy", "no-referrer")
        .header(
            "Content-Security-Policy",
            "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; img-src 'self' data:",
        );
    if let Some(name) = response.download_name {
        builder = builder.header(
            "Content-Disposition",
            format!("attachment; filename=\"{name}\""),
        );
    }
    builder.body(Body::from(response.body)).unwrap()
}

/// 创建 JSON 响应
fn json_response(resp: NodeResponse) -> Response<Body> {
    let body = serde_json::to_string(&resp)
        .unwrap_or_else(|_| r#"{"success":false,"error":"JSON 序列化失败"}"#.to_string());

    Response::builder()
        .header("Content-Type", "application/json; charset=utf-8")
        .body(Body::from(body))
        .unwrap()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    /// 构造不依赖外部状态的测试节点配置
    fn test_config() -> Arc<NodeServerConfig> {
        Arc::new(NodeServerConfig {
            host: "127.0.0.1".to_string(),
            port: 19998,
            name: "路由单元测试节点".to_string(),
            auth_code_hash: None,
            ..NodeServerConfig::default()
        })
    }

    /// 直构 hyper Request 走完整 route_request，返回 (状态码, Content-Type, JSON 体)；
    /// 根 crate 的 tokio 无 macros feature，用 node_server 的全局共享 runtime 驱动
    fn drive(method: Method, uri: &str, body: Body) -> (StatusCode, String, Value) {
        super::super::shared_runtime().block_on(async move {
            let req = Request::builder()
                .method(method)
                .uri(uri)
                .body(body)
                .expect("构造测试 Request 应成功");
            let resp = route_request(req, test_config())
                .await
                .expect("route_request 签名为 Infallible");
            let status = resp.status();
            let ctype = resp
                .headers()
                .get("Content-Type")
                .and_then(|v| v.to_str().ok())
                .unwrap_or("")
                .to_string();
            let bytes = hyper::body::to_bytes(resp.into_body()).await.unwrap();
            let json: Value = serde_json::from_slice(&bytes).unwrap_or_else(|e| {
                panic!(
                    "响应体应为 JSON: {e}, raw={}",
                    String::from_utf8_lossy(&bytes)
                )
            });
            (status, ctype, json)
        })
    }

    /// GET /health：200 + success 包装 + 配置回显
    #[test]
    fn health_returns_200_with_config_echo() {
        let (status, ctype, body) = drive(Method::GET, "/health", Body::empty());
        assert_eq!(status, StatusCode::OK);
        assert!(ctype.starts_with("application/json"), "ctype = {ctype}");
        assert_eq!(body["success"], json!(true));
        assert_eq!(body["data"]["name"], json!("路由单元测试节点"));
        assert_eq!(body["data"]["port"], json!(19998));
    }

    /// 未知路径：404 + error "Not Found"
    #[test]
    fn unknown_path_returns_404_not_found() {
        for uri in ["/", "/nope", "/node", "/node/callx", "/HEALTH", "/health/extra"] {
            let (status, ctype, body) = drive(Method::GET, uri, Body::empty());
            assert_eq!(status, StatusCode::NOT_FOUND, "路径 {uri} 应 404");
            assert!(ctype.starts_with("application/json"));
            assert_eq!(body["success"], json!(false));
            assert_eq!(body["error"], json!("Not Found"));
        }
    }

    /// 方法不匹配一律落到 404 兜底分支（路由按 (method, path) 精确匹配）
    #[test]
    fn wrong_method_falls_through_to_404() {
        // /health 只接受 GET
        let (status, _, body) = drive(Method::POST, "/health", Body::from("{}"));
        assert_eq!(status, StatusCode::NOT_FOUND);
        assert_eq!(body["error"], json!("Not Found"));
        // /node/call 与 /node/upload 只接受 POST（不触达 media/upload 处理器的 GET 分支）
        for (method, uri) in [
            (Method::GET, "/node/call"),
            (Method::PUT, "/node/call"),
            (Method::DELETE, "/node/call"),
            (Method::GET, "/node/upload"),
            (Method::PUT, "/node/upload"),
            (Method::DELETE, "/node/media"),
            (Method::POST, "/node/media"),
        ] {
            let (status, _, body) = drive(method, uri, Body::from("{}"));
            assert_eq!(status, StatusCode::NOT_FOUND, "{uri} 非约定方法应 404");
            assert_eq!(body["success"], json!(false));
        }
    }

    /// POST /node/call 坏 JSON：HTTP 200 但 success=false，错误文案含「解析请求失败」
    #[test]
    fn node_call_malformed_json_body_returns_parse_error() {
        for raw in [
            "", // 空 body
            "{", // 截断 JSON
            r#"{"action": "#,
            "not json at all",
            r#"{"action": 123}"#, // action 类型错误（应为字符串）
            r#"[1,2,3]"#,         // 顶层不是对象
        ] {
            let (status, _, body) = drive(Method::POST, "/node/call", Body::from(raw));
            assert_eq!(status, StatusCode::OK, "解析错误应以 200 + success:false 返回");
            assert_eq!(body["success"], json!(false), "raw = {raw}");
            let err = body["error"].as_str().unwrap_or_default();
            assert!(err.contains("解析请求失败"), "raw = {raw}, err = {err}");
        }
    }

    /// POST /node/call 缺 action 字段：serde 反序列化失败同样走解析错误分支
    #[test]
    fn node_call_missing_action_field_is_parse_error() {
        let (_, _, body) = drive(Method::POST, "/node/call", Body::from(r#"{"params":{}}"#));
        assert_eq!(body["success"], json!(false));
        assert!(body["error"].as_str().unwrap().contains("解析请求失败"));
    }

    /// POST /node/call 合法 JSON + 未知 action：分发层兜底错误（不触 DB）
    #[test]
    fn node_call_unknown_action_returns_unsupported_error() {
        let (status, _, body) = drive(
            Method::POST,
            "/node/call",
            Body::from(r#"{"action":"no_such_action_xyz","params":{"a":1}}"#),
        );
        assert_eq!(status, StatusCode::OK);
        assert_eq!(body["success"], json!(false));
        let err = body["error"].as_str().unwrap();
        assert!(err.contains("不支持的动作"), "err = {err}");
        assert!(err.contains("no_such_action_xyz"));
    }

    #[test]
    fn hyper_node_call_passes_remote_context_to_backup_secret_policy() {
        let response = super::super::shared_runtime().block_on(async {
            let req = Request::builder()
                .method(Method::POST)
                .uri("/node/call")
                // 伪造 https 不得提升来源可信度。
                .header("X-Forwarded-Proto", "https")
                .body(Body::from(
                    r#"{"action":"markdown_backup_set_secret","params":{"kind":"vault_password","value":"secret"}}"#,
                ))
                .unwrap();
            route_request_from(
                req,
                test_config(),
                crate::node_server::RequestContext::new(
                    "192.0.2.44:51234".parse().unwrap(),
                ),
            )
            .await
            .unwrap()
        });
        let bytes = super::super::shared_runtime().block_on(hyper::body::to_bytes(response.into_body())).unwrap();
        let body: Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(body["success"], json!(false));
        assert_eq!(body["error"], json!("markdown_backup_insecure_transport"));
    }

    /// /node/novel_folder_cover：缺 folder_id 返回 400；非法/无缓存 folder_id 返回 404。
    /// 响应是纯文本错误体（与 /node/novel_cover 一致），不走 JSON 包装。
    #[test]
    fn novel_folder_cover_route_handles_missing_and_unknown_folder_id() {
        for (uri, status) in [
            ("/node/novel_folder_cover", StatusCode::BAD_REQUEST),
            ("/node/novel_folder_cover?folder_id=", StatusCode::BAD_REQUEST),
            ("/node/novel_folder_cover?folder_id=ghost_folder", StatusCode::NOT_FOUND),
            ("/node/novel_folder_cover?folder_id=../escape", StatusCode::NOT_FOUND),
        ] {
            let response = super::super::shared_runtime().block_on(async {
                let req = Request::builder()
                    .method(Method::GET)
                    .uri(uri)
                    .body(Body::empty())
                    .unwrap();
                route_request(req, test_config()).await.unwrap()
            });
            assert_eq!(response.status(), status, "uri = {uri}");
            let ctype = response
                .headers()
                .get("Content-Type")
                .and_then(|v| v.to_str().ok())
                .unwrap_or("");
            assert!(ctype.starts_with("text/plain"), "uri = {uri}, ctype = {ctype}");
        }
    }

    /// POST /node/call 纯内存动作 ping：success=true 且 data.pong=true
    #[test]
    fn node_call_ping_action_returns_pong() {
        let (status, ctype, body) = drive(Method::POST, "/node/call", Body::from(r#"{"action":"ping"}"#));
        assert_eq!(status, StatusCode::OK);
        assert!(ctype.starts_with("application/json"));
        assert_eq!(body["success"], json!(true));
        assert_eq!(body["data"], json!({"pong": true}));
        // params 缺省（#[serde(default)]）应补 Null 而不报错
        let (_, _, body2) = drive(Method::POST, "/node/call", Body::from(r#"{"action":"get_status"}"#));
        assert_eq!(body2["data"]["name"], json!("路由单元测试节点"));
    }
}
