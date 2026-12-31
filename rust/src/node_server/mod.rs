mod atomic_file;
mod dashboard_layout;
mod download_routes;
mod idempotency;
mod library_search_history;
pub mod debug_logs;
pub mod handlers;
mod novel_read;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
mod subtitle_tasks;
mod node_stats;
mod node_action_log;
mod media_handler;
pub mod novel_image;
pub mod novel_file;
pub mod novel_details;
pub mod path_guard;
mod request_source;
use request_source::request_source_allowed;
mod request_context;
mod request_limits;
mod log_redaction;
/// 节点服务器模块
///
/// 提供本地节点 HTTP 服务，支持以下路由：
/// - POST /node/call - 动作分发（调用 media_collection / novel_reader FFI 函数）
/// - GET  /node/media - 媒体文件服务（含图片缩放、Range 请求）
/// - POST /node/upload/archive - 目录归档上传（流式落盘 + 解压，见 upload_handler）
/// - POST /node/upload - 文件上传
/// - GET  /health - 健康检查
///
/// 除 `/health` 与日志外壳外，所有路由都要求授权码摘要（见 `AUTH_HEADER`）。
mod router;
mod types;
mod upload_handler;
mod wake;

pub use handlers::{dispatch_action, get_app_data_path};
pub use media_handler::*;
pub use request_context::RequestContext;
pub use router::*;
pub use types::*;

use std::io::{BufReader, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{
    atomic::{AtomicBool, AtomicUsize, Ordering},
    Arc, Mutex,
};

// 全局共享的多线程 tokio runtime，避免每次请求都创建/销毁 runtime 导致内存碎片
// 使用 multi-thread runtime 保证多个连接线程可并发调用 block_on
use std::sync::OnceLock;
static SHARED_RT: OnceLock<tokio::runtime::Runtime> = OnceLock::new();

fn shared_runtime() -> &'static tokio::runtime::Runtime {
    SHARED_RT.get_or_init(|| {
        // worker 数必须与并发连接容量同量级：连接线程各自 `block_on` 提交任务后
        // 就在等这个 runtime 出结果，worker 只有 2 个时第 3 个并发请求开始排队，
        // 而缩略图生成会占住 worker 几百毫秒（内部还要等同步 ffmpeg 子进程）。
        let workers = std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(4)
            .clamp(4, MAX_CONNECTIONS);
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(workers)
            // 未移入 spawn_blocking 的同步 IO 落在阻塞线程池上，给它足够的额度
            // 兜底，避免饿死 worker。
            .max_blocking_threads(workers * 4)
            .enable_all()
            .build()
            .expect("build node-server tokio runtime")
    })
}

/// 客户端约定的授权请求头名。值 = 授权码明文的 SHA-256 十六进制摘要，
/// 明文永不上线，抓包者拿到的摘要也无法反推回授权码。
pub const AUTH_HEADER: &str = "x-sw-auth";

/// 把明文授权码归一成待校验摘要。空串/全空白一律按"未启用"处理，
/// 否则会出现"配置留空 == 只接受空摘要"这种谁都能过的假安全状态。
pub fn auth_code_hash(auth_code: &str) -> Option<String> {
    let trimmed = auth_code.trim();
    if trimmed.is_empty() {
        return None;
    }
    Some(sha256_hex(trimmed))
}

fn sha256_hex(input: &str) -> String {
    use sha2::Digest as _;
    sha2::Sha256::digest(input.as_bytes())
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

/// 媒体流摘要的查询参数名。
///
/// 图片 `<img>`/视频 Range 播放这类 URL 由 Flutter 直接交给解码器，拿不到注入自定义
/// 请求头的机会，因此同一份 sha256 摘要允许以 `?sw_auth=<hex>` 形式提供。
/// API 调用（`/node/call`、`/node/upload`）仍走 `X-SW-Auth` 请求头。
pub const AUTH_QUERY_PARAM: &str = "sw_auth";

fn query_value<'a>(path: &'a str, key: &str) -> Option<&'a str> {
    let (_, query) = path.split_once('?')?;
    query.split('&').find_map(|pair| {
        let mut halves = pair.splitn(2, '=');
        match (halves.next(), halves.next()) {
            (Some(k), Some(v)) if k == key => Some(v),
            _ => None,
        }
    })
}

/// 请求是否通过授权校验。
///
/// 只刻意放行 `/health`（客户端要靠它区分“节点不在线”和“授权码不对”，
/// 锁死就没法给出可操作的错误提示）和 `/logs` 静态外壳。未配置授权码、
/// 缺少授权头一律拒绝，不再对回环监听开“免鉴权”的口子。
fn is_authorized(
    config: &NodeServerConfig,
    header_value: Option<&str>,
    method: &str,
    path: &str,
) -> bool {
    let route = path.split('?').next().unwrap_or(path);
    if route == "/health" || route == "/logs" || route == "/logs/" {
        return true;
    }
    // 只有图片/视频这类由 <img>/播放器直接发起的 GET/HEAD 才允许 query 鉴权：
    // 写 API 必须带 X-SW-Auth 请求头，避免授权摘要被写进 URL 日志后被用来改数据。
    // HEAD 是 AVPlayer/AVFoundation 探测 HTTP 媒体的常规动作（只取头部不取正文），
    // 与 GET 同为只读语义，必须走同一套鉴权口径，否则 iOS 会判定媒体不可用。
    let query_auth_allowed = (method.eq_ignore_ascii_case("GET")
        || method.eq_ignore_ascii_case("HEAD"))
        && matches!(route, "/node/media" | "/node/novel_cover" | "/node/novel_folder_cover" | "/node/novel_epub_image" | "/node/novel_file" | "/manga/img");
    let provided = header_value.or_else(|| {
        if query_auth_allowed {
            query_value(path, AUTH_QUERY_PARAM)
        } else {
            None
        }
    });
    // 诊断日志临时链接是独立的只读凭据：仅允许 GET/HEAD 日志 API，
    // 不能访问 /node/call、上传、媒体或其它数据接口。
    let log_read_route = matches!(route, "/logs/api/devices" | "/logs/api/events" | "/logs/api/download");
    let log_read_method = method.eq_ignore_ascii_case("GET") || method.eq_ignore_ascii_case("HEAD");
    if log_read_route && log_read_method {
        if let Some(token) = header_value {
            if debug_logs::verify_http_read_token(token.trim()) {
                return true;
            }
        }
    }
    match (&config.auth_code_hash, provided) {
        // 未配置授权码也必须 fail-closed：启动守卫虽然已经拒绝无码启动，
        // 但直接构造配置/旧调用点也不能因此绕过鉴权。
        (None, _) => false,
        (Some(expected), Some(provided)) => {
            let provided = provided.trim().to_ascii_lowercase();
            fixed_time_eq(provided.as_bytes(), expected.as_bytes())
        }
        (Some(_), None) => false,
    }
}

/// 摘要比较：等长与否都要跑满整个长度，不给「猜对前缀就耗时变长」留侧信道。
fn fixed_time_eq(a: &[u8], b: &[u8]) -> bool {
    let len = a.len().max(b.len());
    let mut diff = (a.len() ^ b.len()) as u8;
    for i in 0..len {
        let x = a.get(i).copied().unwrap_or(0);
        let y = b.get(i).copied().unwrap_or(0);
        diff |= x ^ y;
    }
    diff == 0
}

/// 监听地址是否是回环。与 `slime_node` 的启动守卫同一口径。
fn is_loopback_host(host: &str) -> bool {
    matches!(
        host.trim(),
        "127.0.0.1" | "localhost" | "::1" | "[::1]"
    )
}

// ── 全局单例 ─────────────────────────────────────────────────────────────────

struct NodeServerHandle {
    running: Arc<AtomicBool>,
    /// 用一个连自己的 dummy 连接来"唤醒" accept 循环
    port: u16,
}

lazy_static::lazy_static! {
    static ref NODE_SERVER: Mutex<Option<NodeServerHandle>> = Mutex::new(None);
}

/// 最大并发连接数，防止 FD 耗尽。
///
/// 远端列表页一屏几十张封面是同时发起的：上限压得太低（原 30）时，超出部分
/// 直接被回 503 让客户端重试，表现为「封面一张张慢慢出、上行跑不满」。
/// 每个连接只是一个阻塞线程 + 一个 socket，128 路对桌面节点完全吃得下。
const MAX_CONNECTIONS: usize = 128;
static ACTIVE_CONNECTIONS: AtomicUsize = AtomicUsize::new(0);
/// 因并发打满而拒绝连接的次数（只用于日志节流）
static BUSY_REJECTIONS: AtomicUsize = AtomicUsize::new(0);

/// 通用请求体（非归档上传）的体积上限。
///
/// 通用 body 路径是 `vec![0u8; content_length]`——长度完全由客户端声明的
/// `Content-Length` 决定，先分配再读。申报 1 GiB 就真分配 1 GiB，
/// 10 秒读超时救不了**已经完成的分配**，一个请求就能把节点 RSS 顶起来。
///
/// 32 MiB 的现实依据：`markdown_save_document` 允许 5 MiB 正文，而 JSON
/// 字符串中的控制字符最坏可膨胀到 6 字节/字符，再加上 Base64 图片等参数，
/// 8 MiB 会让合法正文仅在远程节点失败。其他批量导入仍受业务自身限额约束。
/// 归档上传走独立通道（`/node/upload/archive`，上限 8 GiB 且流式落盘）。
const MAX_BODY_BYTES: usize = 32 * 1024 * 1024;

/// 并发打满时回一个 503，而不是静默断开。
///
/// 静默 RST 在客户端看来和「节点死了」完全一样，会让一次偶发的连接数峰值
/// 直接把节点判成熔断；回 503 则是「我在线，只是忙」，探测据此解除熔断。
fn reject_busy(stream: &mut TcpStream) {
    let count = BUSY_REJECTIONS.fetch_add(1, Ordering::Relaxed) + 1;
    if count == 1 || count % 50 == 0 {
        println!(
            "[node-conn] 并发已满(>={})，第 {} 次回 503",
            MAX_CONNECTIONS, count
        );
    }
    let body = types::NodeResponse::error(format!(
        "node busy: {} concurrent connections",
        MAX_CONNECTIONS
    ))
    .to_json();
    let header = format!(
        "HTTP/1.1 503 Service Unavailable\r\nContent-Type: application/json\r\nContent-Length: {}\r\nRetry-After: 1\r\nConnection: close\r\n\r\n",
        body.len()
    );
    let _ = stream.write_all(header.as_bytes());
    let _ = stream.write_all(body.as_bytes());
    let _ = stream.flush();
}

// ── 辅助 ─────────────────────────────────────────────────────────────────────

/// 判断某个 PID 是否是 `slime_node` 进程。
///
/// 端口被占用时只清理「上一次留下的 slime_node」，绝不碰用户其它程序：
/// 之前无条件 `kill -9` / `taskkill /F` 会把恰好用同一端口的任意进程强杀。
fn is_slime_node_process(pid: u32) -> bool {
    #[cfg(unix)]
    {
        let out = std::process::Command::new("ps")
            .args(["-p", &pid.to_string(), "-o", "command="])
            .output();
        match out {
            Ok(out) => String::from_utf8_lossy(&out.stdout)
                .to_ascii_lowercase()
                .contains("slime_node"),
            Err(_) => false,
        }
    }
    #[cfg(windows)]
    {
        let out = std::process::Command::new("tasklist")
            .args(["/FI", &format!("PID eq {}", pid), "/FO", "CSV", "/NH"])
            .output();
        match out {
            Ok(out) => String::from_utf8_lossy(&out.stdout)
                .to_ascii_lowercase()
                .contains("slime_node"),
            Err(_) => false,
        }
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = pid;
        false
    }
}

/// 尝试清理占用端口的旧 `slime_node` 进程。
///
/// unix 用 lsof + kill -9；Windows 用 netstat 定位占用端口的 PID 后 taskkill /F。
/// **只清理能确认是 slime_node 的 PID**；被其它程序占用时保持不动，让 bind 失败
/// 并把真实错误抛给调用方，而不是替用户强杀无关进程。
fn kill_process_on_port(#[cfg_attr(not(any(unix, windows)), allow(unused_variables))] port: u16) {
    #[cfg(unix)]
    {
        // 只匹配「本地 LISTEN 该端口」的进程：
        // - `lsof -ti :port` 会把远端端口相同的出站连接也列进来——本机作为客户端
        //   连着远程节点（默认同端口）时会把自己 kill -9 自杀。
        // - 再显式排除自身 PID，双保险。
        let self_pid = std::process::id();
        if let Ok(out) = std::process::Command::new("lsof")
            .args(["-tiTCP", &format!(":{}", port), "-sTCP:LISTEN"])
            .output()
        {
            for line in String::from_utf8_lossy(&out.stdout).lines() {
                if let Ok(pid) = line.trim().parse::<u32>() {
                    if pid == 0 || pid == self_pid || !is_slime_node_process(pid) {
                        continue;
                    }
                    let _ = std::process::Command::new("kill")
                        .args(["-9", &pid.to_string()])
                        .output();
                }
            }
        }
        std::thread::sleep(std::time::Duration::from_millis(400));
    }

    #[cfg(windows)]
    {
        let self_pid = std::process::id();
        let suffix = format!(":{}", port);
        let mut targets: Vec<u32> = Vec::new();

        // netstat -ano -p tcp：数据行格式为 协议 本地地址 外部地址 状态 PID，
        // 表头会本地化但数据行不变；只取本地地址精确匹配 :port 的行，末列即 PID。
        if let Ok(out) = std::process::Command::new("netstat")
            .args(["-ano", "-p", "tcp"])
            .output()
        {
            for line in String::from_utf8_lossy(&out.stdout).lines() {
                let cols: Vec<&str> = line.split_whitespace().collect();
                if cols.len() < 5 {
                    continue;
                }
                // 本地地址（第 2 列）端口精确匹配，避免误伤连到远端 :port 的出站连接
                if !cols[1].ends_with(&suffix) {
                    continue;
                }
                if let Ok(pid) = cols[4].parse::<u32>() {
                    // 跳过自己与 PID 0（系统保留），且只清理确认是 slime_node 的进程
                    if pid != 0
                        && pid != self_pid
                        && !targets.contains(&pid)
                        && is_slime_node_process(pid)
                    {
                        targets.push(pid);
                    }
                }
            }
        }

        for pid in targets {
            let _ = std::process::Command::new("taskkill")
                .args(["/F", "/PID", &pid.to_string()])
                .output();
        }
        // taskkill 是异步回收端口，稍等再让调用方重绑
        std::thread::sleep(std::time::Duration::from_millis(400));
    }
}

/// 【临时埋点】节点侧单请求耗时，日志格式 `标签(+NN.NNNs)`。
/// 走 log_info 而不是 println：这样在节点那台机器的日志文件里也查得到。
fn trace_elapsed(started: std::time::Instant, label: &str) {
    let secs = started.elapsed().as_secs_f64();
    crate::api::logger::log_info(&format!("[耗时][节点] {label}(+{secs:.3}s)"));
}

/// 媒体路由的纯文本错误响应（与原有错误体格式一致）。
fn write_media_plain_error(
    stream: &mut TcpStream,
    is_head: bool,
    status_line: &str,
    body: &str,
) {
    let header = format!(
        "HTTP/1.1 {}\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        status_line,
        body.len()
    );
    let _ = stream.write_all(header.as_bytes());
    if !is_head {
        let _ = stream.write_all(body.as_bytes());
    }
}

/// 处理单个连接：解析请求行 → 调用路由 → 写回响应
///
/// 所有响应都显式带 `Connection: close`：一个连接只服务一个请求就 return
/// （socket 随即关闭），但 HTTP/1.1 默认 keep-alive。不写这个头，dart:io 会把
/// 已经收到 FIN 的 socket 放回空闲池复用，下一个请求发进死连接后收不到任何
/// 响应，只能干等到 Dio 的 receiveTimeout（12s）才失败重试 —— 这正是
/// 「远程节点取数要卡 10 秒以上」的根因。
fn handle_connection(stream: TcpStream, config: Arc<NodeServerConfig>) {
    let deadline = std::time::Instant::now() + request_limits::REQUEST_DEADLINE;
    handle_connection_with_deadline(stream, config, deadline);
}

fn handle_connection_with_deadline(mut stream: TcpStream, config: Arc<NodeServerConfig>, request_deadline: std::time::Instant) {
    let conn_started = std::time::Instant::now();
    // 关闭 Nagle：一屏封面是几十个几十 KB 的小响应，Nagle 会把它们攒着等 ACK，
    // 叠加对端延迟确认后每条连接要多等一个 RTT。表现是上行长期跑不满、
    // 预览大图的连续 Range 请求却不受影响（分块足够大）。
    let _ = stream.set_nodelay(true);
    stream
        .set_read_timeout(Some(std::time::Duration::from_secs(10)))
        .ok();
    // 写超时同样必需：只设读超时时，对端把窗口降到 0（断网、设备休眠、
    // 客户端不读）会让 write_all 永久阻塞在这条连接上。连接线程是每连接一条，
    // 128 个这样的连接就把 CONNECTION 上限占满，节点等于静默停摆。
    stream
        .set_write_timeout(Some(std::time::Duration::from_secs(30)))
        .ok();

    let context = stream
        .peer_addr()
        .map(RequestContext::new)
        .unwrap_or_else(|_| RequestContext::unavailable());
    // try_clone 失败通常意味着 FD 已耗尽，安全返回即可
    let cloned = match stream.try_clone() {
        Ok(s) => s,
        Err(e) => {
            println!("[node-conn] stream clone failed (fd exhausted?): {}", e);
            return;
        }
    };
    let mut reader = BufReader::new(cloned);

    // 请求行/请求头解析与限流（请求行 8KB、头 64KB、100 个头、总 deadline 15s）
    let request_limits::RequestHead {
        method,
        path,
        content_length,
        range_header,
        auth_header,
        host_header,
        origin_header,
        content_type,
        accept_gzip,
    } = match request_limits::read_request_head(&mut reader, request_deadline) {
        Ok(head) => head,
        Err(err) => {
            request_limits::write_head_error(&mut stream, &err);
            return;
        }
    };

    // ── 来源校验 ─────────────────────────────────────────────────────────────
    // 授权码挡的是「不知道码的人」，这一道挡的是「浏览器里的任意网页」：
    // 用户访问恶意网页时，页面可以对节点发起带用户 ambient 权限的请求；
    // 这里对 Origin/Host 做 fail-closed 同源校验，即使没有 CORS 也挡住跨站写入。
    if !request_source_allowed(&config, host_header.as_deref(), origin_header.as_deref()) {
        let deny =
            types::NodeResponse::error("拒绝：请求来源与节点地址不一致".to_string()).to_json();
        let _ = stream.write_all(
            format!(
                "HTTP/1.1 403 Forbidden\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                deny.len(),
                deny
            )
            .as_bytes(),
        );
        return;
    }

    // 所有路由都不再发送 `Access-Control-Allow-Origin: *`：原生客户端不需要 CORS，
    // 放开只会让任意网页跨域读走响应。响应头里不再拼接 CORS 字段。

    // ── 授权校验 ─────────────────────────────────────────────────────────────
    // 刻意放在读 body 之前：未授权的请求连 body 都不必进内存，顺带堵掉
    // "用超大 Content-Length 打爆节点内存"这条最省事的打法。
    let request_authorized = is_authorized(&config, auth_header.as_deref(), &method, &path);
    if !request_authorized {
        let deny = types::NodeResponse::error("未授权：缺少或错误的 X-SW-Auth 请求头".to_string())
            .to_json();
        let _ = stream.write_all(
            format!(
                "HTTP/1.1 401 Unauthorized\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                deny.len(),
                deny
            )
            .as_bytes(),
        );
        return;
    }

    let route = path.split('?').next().unwrap_or(&path).to_string();

    // ── 输入法词库 / 剪切板密文下载分流 ───────────────────────────────────────
    // 只允许 GET/HEAD（其它方法继续落到后面的 404）；放在授权与来源校验之后、
    // 通用 body 读取之前，避免大文件走 JSON/gzip 路径或按 Content-Length 预分配。
    // 未加入 query 鉴权白名单：这两个接口含词库/敏感密文，必须带 X-SW-Auth 头。
    // 模块惰性初始化由 download_routes 内部先 ensure 再解析/读取（本函数所在
    // 线程就是每连接阻塞线程，不占 async worker）。
    if matches!(method.as_str(), "GET" | "HEAD") && download_routes::is_download_route(&route) {
        let query = path.splitn(2, '?').nth(1).unwrap_or("").to_string();
        download_routes::handle_native_tcp(
            &mut stream,
            &route,
            &query,
            range_header.as_deref(),
            method == "HEAD",
        );
        return;
    }

    // ── 归档上传分流 ─────────────────────────────────────────────────────────
    // 必须走独立通道：下面的通用 body 读取是 `vec![0u8; content_length]`，
    // 一个几百 MB 的目录归档会直接把节点内存打爆。
    if method == "POST" && route == "/node/upload/archive" {
        let query = path.splitn(2, '?').nth(1).unwrap_or("").to_string();
        upload_handler::handle_archive_upload(stream, &mut reader, &query, content_length);
        return;
    }

    // ── 单文件上传分流 ───────────────────────────────────────────────────────
    // 与归档上传同样的理由：媒体文件动辄几百 MB，绝不能走下面那条
    // `vec![0u8; content_length]` 的通用读取（那会直接把节点内存打爆，
    // 而且 MAX_BODY_BYTES 只有 8MB，正常媒体文件根本过不去）。
    // 这里流式落盘到目标集合目录，落完再由调用方触发重扫入库。
    if method == "POST" && route == "/node/upload" {
        let query = path.splitn(2, '?').nth(1).unwrap_or("").to_string();
        upload_handler::handle_file_upload(stream, &mut reader, &query, content_length);
        return;
    }

    if route == "/logs" || route == "/logs/" || route.starts_with("/logs/api/") {
        if let Some(log_response) =
            debug_logs::handle_http(&method, &path, &config, request_authorized)
        {
            let disposition = log_response
                .download_name
                .as_ref()
                .map(|name| format!("Content-Disposition: attachment; filename=\"{name}\"\r\n"))
                .unwrap_or_default();
            let security = "X-Content-Type-Options: nosniff\r\nCache-Control: no-store\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; img-src 'self' data:\r\nReferrer-Policy: no-referrer\r\n";
            let status_text = match log_response.status {
                200 => "OK",
                400 => "Bad Request",
                401 => "Unauthorized",
                403 => "Forbidden",
                405 => "Method Not Allowed",
                _ => "Internal Server Error",
            };
            let header = format!(
                "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\n{}{}Connection: close\r\n\r\n",
                log_response.status,
                status_text,
                log_response.content_type,
                log_response.body.len(),
                security,
                disposition,
            );
            let _ = stream.write_all(header.as_bytes());
            let _ = stream.write_all(&log_response.body);
            return;
        }
    }

    // 读 body
    //
    // 体积上限必须卡在**分配之前**：`vec![0u8; content_length]` 是按客户端
    // 声明值直接分配，等读完再判等于没判。超限时连 body 都不读——
    // 连接随即 close，客户端写不完只会拿到 RST，不存在半截请求进业务层。
    if content_length > MAX_BODY_BYTES {
        let body_str = types::NodeResponse::error(format!(
            "请求体过大: {} 字节，上限 {} 字节",
            content_length, MAX_BODY_BYTES
        ))
        .to_json();
        let _ = stream.write_all(
            format!(
                "HTTP/1.1 413 Payload Too Large\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                body_str.len(),
                body_str
            )
            .as_bytes(),
        );
        return;
    }
    let mut body = vec![0u8; content_length];
    if content_length > 0 {
        if let Err(err) =
            request_limits::read_exact_with_deadline(&mut reader, &mut body, request_deadline)
        {
            request_limits::write_head_error(&mut stream, &err);
            return;
        }
    }

    // ── 路由分发 ─────────────────────────────────────────────────────────────

    // Sentry 的 HTTP 路由（`/sentry/*` 与 `/api/*/store|envelope`）在下面的
    // match 里直接调 `sentry_log::api::*`，**不经过 dispatch_action**，
    // 所以它的惰性初始化兜底必须在这里先做一次。少了这一步，全新空 data-dir
    // 起的节点上 `/sentry/stats` 会回「Sentry日志存储未初始化」，客户端
    // 日志中心表现为一片空白（全量回归脚本的 C 小节就是这么抓到的）。
    //
    // 只对这几个前缀生效，其它路由零额外开销（一次字符串前缀比较）。
    let route_before_query = path.split('?').next().unwrap_or(&path);
    if route_before_query.starts_with("/sentry/")
        || (route_before_query.starts_with("/api/")
            && (route_before_query.contains("/store") || route_before_query.contains("/envelope")))
    {
        if let Err(e) = handlers::ensure_sentry_ready() {
            let body = serde_json::json!({"error": e}).to_string();
            let header = format!(
                "HTTP/1.1 500 Internal Server Error\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                body.len()
            );
            let _ = stream.write_all(header.as_bytes());
            let _ = stream.write_all(body.as_bytes());
            return;
        }
    }

    let (status, body_str) = match (method.as_str(), path.split('?').next().unwrap_or(&path)) {
        ("GET", "/health") => {
            let data = serde_json::json!({
                "success": true,
                "data": { "name": config.name, "port": config.port }
            });
            (200, data.to_string())
        }

        ("POST", "/node/call") => {
            // 写口只认 JSON：浏览器的 text/plain / form 属"简单请求"，不发预检就能
            // 打到本口，配合来源校验是第二道防线（原生客户端本来就发 application/json）。
            let is_json = content_type
                .as_deref()
                .map(|ct| ct.to_ascii_lowercase().contains("application/json"))
                .unwrap_or(false);
            if !is_json {
                (
                    415,
                    types::NodeResponse::error("POST /node/call 需要 Content-Type: application/json".to_string()).to_json(),
                )
            } else {
            let req_str = String::from_utf8_lossy(&body).to_string();
            match serde_json::from_str::<types::NodeRequest>(&req_str) {
                Ok(node_req) => {
                    // ping 就地回答，绝不排进共享 runtime 的队列：客户端拿它判定节点存活，
                    // 一旦排在缩略图生成/目录导入后面，探测超时就等于「节点死了」，
                    // 结果是节点一忙就被错误熔断。
                    if node_req.action == "ping" {
                        let data = serde_json::json!({ "pong": true });
                        (200, types::NodeResponse::success(data).to_json())
                    } else {
                        // 复用全局共享的 tokio runtime，避免每次请求创建/销毁 runtime
                        let action_started = std::time::Instant::now();
                        let result = shared_runtime().block_on(handlers::dispatch_action_with_idempotency(
                            &node_req.action, node_req.params, &config, context,
                            node_req.operation_id.as_deref(),
                        ));
                        // 【临时埋点】节点侧动作执行耗时，>300ms 的都会被看到
                        trace_elapsed(
                            action_started,
                            &format!("节点动作 {}", node_req.action),
                        );
                        let response = match result {
                            Ok(data) => (200, types::NodeResponse::success(data).to_json()),
                            Err(e) => (500, types::NodeResponse::error(e).to_json()),
                        };
                        // 只统计通过鉴权、JSON 解析成功且非 ping 的 action；
                        // 成功与业务错误都算一次完成请求，媒体流/上传不在此入口。
                        node_stats::record_completed(body.len(), response.1.len());
                        response
                    }
                }
                Err(e) => (
                    400,
                    types::NodeResponse::error(format!("解析请求失败: {}", e)).to_json(),
                ),
            }
            }
        }

        ("GET" | "HEAD", "/node/media") => {
            // HEAD 只回响应头：iOS AVFoundation 播放 HTTP 媒体前会先探测
            // Content-Length/Accept-Ranges，只支持 GET 时会被判成资源不可用。
            let is_head = method == "HEAD";
            // 提取 query string（不依赖 hyper）
            let query = path.splitn(2, '?').nth(1).unwrap_or("").to_string();
            let query_params: std::collections::HashMap<String, String> =
                url::form_urlencoded::parse(query.as_bytes())
                    .into_owned()
                    .collect();
            let requested_path = match media_handler::resolve_media_param_path(&query_params) {
                Ok(value) => value,
                Err(e) => {
                    let status_line = if e.message().starts_with("unsupported") {
                        "415 Unsupported Media Type"
                    } else if e.message() == "file not found" {
                        "404 Not Found"
                    } else {
                        "400 Bad Request"
                    };
                    return write_media_plain_error(
                        &mut stream,
                        is_head,
                        status_line,
                        &format!("media error: {}", e.message()),
                    );
                }
            };
            // 在任何 ffmpeg / 缓存写入之前先收口并 canonicalize，
            // 后续内容类型判断和流式读取都只使用 canonical 路径。
            let roots = path_guard::read_roots();
            let file_path = match media_handler::validate_media_path(&requested_path, &roots) {
                Ok(real) => real.to_string_lossy().to_string(),
                Err(e) => {
                    let status_line = if media_handler::is_outside_roots_error(&e.message()) {
                        "403 Forbidden"
                    } else if media_handler::is_unsupported_media_type_error(&e.message()) {
                        "415 Unsupported Media Type"
                    } else if e.message().starts_with("path must be absolute") {
                        "400 Bad Request"
                    } else {
                        "404 Not Found"
                    };
                    return write_media_plain_error(
                        &mut stream,
                        is_head,
                        status_line,
                        &format!("media error: {}", e.message()),
                    );
                }
            };
            let is_cover = query.split('&').any(|p| p == "mode=cover");
            let has_width = query
                .split('&')
                .any(|p| p.starts_with("width=") && p.len() > 6);

            // 【临时埋点】媒体流/出图的分段耗时（两条分支各自结束时报一次）
            let media_started = std::time::Instant::now();
            // 非 Range 请求且是图片/封面模式 → 走缩略图生成（原逻辑）
            if range_header.is_none()
                && (is_cover || has_width || media_handler::is_image_path(&file_path))
            {
                let result = shared_runtime().block_on(media_handler::handle_media_query(&query));
                match result {
                    Ok(response_bytes) => {
                        let content_type = media_handler::guess_media_content_type(&file_path);
                        let header = format!(
                            "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                            content_type,
                            response_bytes.len()
                        );
                        let _ = stream.write_all(header.as_bytes());
                        if !is_head {
                            let _ = stream.write_all(&response_bytes);
                        }
                        trace_elapsed(
                            media_started,
                            &format!("节点出图 {} bytes={}", file_path, response_bytes.len()),
                        );
                        return;
                    }
                    Err(e) => {
                        // 出图失败的语义分四档，客户端据此决定下一步：
                        // - 体积超限 → 413（客户端应改带 width 走缩略图，不必重试原图）
                        // - 路径非法 → 400（调用方拼错了 URL，重试无意义）
                        // - 路径越界 → 403（节点拒绝，重试同样无意义）
                        // - 其余（文件缺失、无内嵌封面）→ 404
                        let status_line = if media_handler::is_payload_too_large_error(&e) {
                            "413 Payload Too Large"
                        } else if media_handler::is_outside_roots_error(&e) {
                            "403 Forbidden"
                        } else if media_handler::is_unsupported_media_type_error(&e) {
                            "415 Unsupported Media Type"
                        } else if e.starts_with("path must be absolute") || e == "missing path" {
                            "400 Bad Request"
                        } else {
                            "404 Not Found"
                        };
                        let err_body = format!("media error: {}", e);
                        let header = format!(
                            "HTTP/1.1 {}\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                            status_line,
                            err_body.len()
                        );
                        let _ = stream.write_all(header.as_bytes());
                        if !is_head {
                            let _ = stream.write_all(err_body.as_bytes());
                        }
                        trace_elapsed(media_started, &format!("节点出图失败 {}", file_path));
                        return;
                    }
                }
            }

            // 视频/音频文件：支持 Range 请求的流式分发。
            // 非 faststart 的 MP4（moov 在文件尾）远程播放会反复跳尾读索引，
            // 表现为「打开半天、之后断续」——有重封装副本就改发副本，
            // 没有就后台排一个（本次仍发原文件，下次命中）。
            let served_path = media_handler::prefer_faststart_variant(&file_path);
            match media_handler::prepare_media_file(&served_path, range_header.as_deref()) {
                Ok(media) => {
                    let status = media.status_line().to_string();
                    let content_length = media.length();
                    let mut header = format!("HTTP/1.1 {}\r\n", status);
                    for (k, v) in media.headers() {
                        header.push_str(&format!("{}: {}\r\n", k, v));
                    }
                    header.push_str("Connection: close\r\n\r\n");
                    // 先把响应头发出去再读文件：旧实现整块读完 2MiB 才写任何字节，
                    // 磁盘慢时客户端迟迟收不到首字节。
                    if stream.write_all(header.as_bytes()).is_ok() {
                        // HEAD 只需要头部；不读文件正文，避免为一次探测做整块 IO。
                        if is_head {
                            return;
                        }
                        // 非音视频 Range 分片仍受 60s 总时限约束。音视频无论是否
                        // 带 Range，都可能连续发送到 EOF（AVPlayer 的 bytes=start-），
                        // 不能套用这个上限，否则长视频播放到一半会被节点主动断开；
                        // 每次 write_all 仍有 30s socket 写超时，停滞连接不会无限占用线程。
                        let is_av = media_handler::is_av_path(&file_path);
                        let deadline = if range_header.is_some() && !is_av {
                            Some(
                                std::time::Instant::now()
                                    + std::time::Duration::from_secs(60),
                            )
                        } else {
                            None
                        };
                        match media.write_to(&mut stream, deadline) {
                            Ok(sent) => trace_elapsed(
                                media_started,
                                &format!("节点流媒体 {} bytes={}", file_path, sent),
                            ),
                            Err(e) => trace_elapsed(
                                media_started,
                                &format!(
                                    "节点流媒体中断 {} expected={} err={}",
                                    file_path, content_length, e
                                ),
                            ),
                        }
                    }
                    return;
                }
                Err(e) => {
                    // 文件不存在必须是 404（与 hyper 路径 handle_media_request 对齐）：
                    // 客户端靠它区分「这个字幕文件没有」与「节点出错了」，
                    // 统一回 500 会让逐候选探测字幕的逻辑在第一候选就中断。
                    // 路径越界另算 403：它是节点的主动拒绝，不是资源缺失。
                    let status_line = if e.starts_with("file not found") {
                        "404 Not Found"
                    } else if media_handler::is_outside_roots_error(&e) {
                        "403 Forbidden"
                    } else if media_handler::is_unsupported_media_type_error(&e) {
                        "415 Unsupported Media Type"
                    } else {
                        "500 Internal Server Error"
                    };
                    let err_body = format!("media error: {}", e);
                    let header = format!(
                        "HTTP/1.1 {}\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        status_line,
                        err_body.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    if !is_head {
                        let _ = stream.write_all(err_body.as_bytes());
                    }
                    return;
                }
            }
        }

        // ── 小说封面按需流式接口 ─────────────────────────────────────────────
        // 与 /node/media 同一授权口径：上方 is_authorized 已统一校验
        // X-SW-Auth 头或 ?sw_auth=<sha256> 查询参数（Image.network 注不了头，走后者）。
        // 只按 novel_id 反查库内封面路径，不接受任意文件路径。
        ("GET", "/node/novel_cover" | "/node/novel_folder_cover") => {
            let query = path.splitn(2, '?').nth(1).unwrap_or("");
            let params: std::collections::HashMap<String, String> =
                url::form_urlencoded::parse(query.as_bytes())
                    .into_owned()
                    .collect();
            let is_folder_cover = path.starts_with("/node/novel_folder_cover");
            let novel_id = params.get(if is_folder_cover { "folder_id" } else { "novel_id" }).cloned().unwrap_or_default();
            let width = params
                .get("width")
                .and_then(|s| s.parse::<u32>().ok())
                .unwrap_or(0);
            // 查库 + 读盘/缩略图生成都是阻塞操作，移入共享 runtime 的 blocking 池
            let result = shared_runtime().block_on(async move {
                tokio::task::spawn_blocking(move || if is_folder_cover { handlers::read_novel_folder_cover_bytes(&novel_id) } else { handlers::read_novel_cover_bytes(&novel_id, width) })
                .await
                .map_err(|_| handlers::NovelCoverError::NotFound)?
            });
            match result {
                Ok((bytes, content_type)) => {
                    let header = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        content_type,
                        bytes.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    let _ = stream.write_all(&bytes);
                }
                Err(e) => {
                    let status_line = match e {
                        handlers::NovelCoverError::MissingId
                        | handlers::NovelCoverError::BadRequest => "400 Bad Request",
                        _ => "404 Not Found",
                    };
                    let err_body = format!("novel cover error: {}", e.message());
                    let header = format!(
                        "HTTP/1.1 {}\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        status_line,
                        err_body.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    let _ = stream.write_all(err_body.as_bytes());
                }
            }
            return;
        }

        // ── EPUB 章节图片按需接口 ─────────────────────────────────────────────
        // 远程阅读章节内容不再内嵌 base64，只返回 epub 内部资源路径，图片由客户端
        // 走这里按需加载并进入 Flutter 图片缓存，避免整章 JSON 被图片撑大。
        ("GET", "/node/novel_epub_image") => {
            let query = path.splitn(2, '?').nth(1).unwrap_or("");
            let params: std::collections::HashMap<String, String> =
                url::form_urlencoded::parse(query.as_bytes())
                    .into_owned()
                    .collect();
            let novel_id = params.get("novel_id").cloned().unwrap_or_default();
            let resource = params.get("resource").cloned().unwrap_or_default();
            let result = shared_runtime().block_on(async move {
                tokio::task::spawn_blocking(move || {
                    handlers::read_novel_epub_image_bytes(&novel_id, &resource)
                })
                .await
                .map_err(|_| handlers::NovelCoverError::NotFound)?
            });
            match result {
                Ok((bytes, content_type)) => {
                    let header = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nContent-Length: {}\r\nCache-Control: private, max-age=86400\r\nConnection: close\r\n\r\n",
                        content_type,
                        bytes.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    let _ = stream.write_all(&bytes);
                }
                Err(e) => {
                    let status_line = match e {
                        handlers::NovelCoverError::MissingId
                        | handlers::NovelCoverError::BadRequest => "400 Bad Request",
                        _ => "404 Not Found",
                    };
                    let err_body = format!("novel image error: {}", e.message());
                    let header = format!(
                        "HTTP/1.1 {}\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        status_line,
                        err_body.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    let _ = stream.write_all(err_body.as_bytes());
                }
            }
            return;
        }

        // ── 小说原文件下载接口 ────────────────────────────────────────────────
        ("GET", "/node/novel_file") => {
            let query = path.splitn(2, '?').nth(1).unwrap_or("");
            let params: std::collections::HashMap<String, String> =
                url::form_urlencoded::parse(query.as_bytes())
                    .into_owned()
                    .collect();
            let novel_id = params.get("novel_id").cloned().unwrap_or_default();
            let result = shared_runtime().block_on(async move {
                tokio::task::spawn_blocking(move || handlers::read_novel_file_bytes(&novel_id))
                    .await
                    .map_err(|_| handlers::NovelCoverError::NotFound)?
            });
            match result {
                Ok((bytes, content_type)) => {
                    let header = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        content_type,
                        bytes.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    let _ = stream.write_all(&bytes);
                }
                Err(e) => {
                    let status_line = match e {
                        handlers::NovelCoverError::MissingId
                        | handlers::NovelCoverError::BadRequest => "400 Bad Request",
                        _ => "404 Not Found",
                    };
                    let err_body = format!("novel file error: {}", e.message());
                    let header = format!(
                        "HTTP/1.1 {}\r\nContent-Type: text/plain\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        status_line,
                        err_body.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    let _ = stream.write_all(err_body.as_bytes());
                }
            }
            return;
        }

        // ── Manga 中转路由 ────────────────────────────────────────────────────
        // 移动端在选择 "PC中转" 分流模式后，所有 Manga 请求都会发到这里。
        // PC 使用其自身的分流配置（channel + token）代为请求 Manga 并返回数据。
        ("GET", "/manga/ping") => (
            200,
            serde_json::json!({"success": true, "data": "pong"}).to_string(),
        ),

        ("GET", "/manga/token") => {
            let token = manga_module::api::manga_relay_get_token();
            (
                200,
                serde_json::json!({"success": true, "data": token}).to_string(),
            )
        }

        ("POST", "/manga/api") => {
            #[derive(serde::Deserialize)]
            struct RelayReq {
                path: String,
                method: String,
                body: Option<serde_json::Value>,
            }
            let req_str = String::from_utf8_lossy(&body).to_string();
            match serde_json::from_str::<RelayReq>(&req_str) {
                Ok(relay_req) => {
                    let result = shared_runtime().block_on(manga_module::api::manga_relay_api(
                        relay_req.path,
                        relay_req.method,
                        relay_req.body,
                    ));
                    match result {
                        Ok(data) => (
                            200,
                            serde_json::json!({"success": true, "data": data}).to_string(),
                        ),
                        Err(e) => (
                            500,
                            serde_json::json!({"success": false, "error": format!("{}", e)})
                                .to_string(),
                        ),
                    }
                }
                Err(e) => (
                    400,
                    serde_json::json!({"success": false, "error": format!("请求解析失败: {}", e)})
                        .to_string(),
                ),
            }
        }

        ("GET", "/manga/img") => {
            // 二进制图片响应：直接写流并返回，不走统一的 JSON 响应路径
            let query = path.splitn(2, '?').nth(1).unwrap_or("");
            let params: Vec<(String, String)> = url::form_urlencoded::parse(query.as_bytes())
                .into_owned()
                .collect();
            let file_server = params
                .iter()
                .find(|(k, _)| k == "file_server")
                .map(|(_, v)| v.clone())
                .unwrap_or_default();
            let img_path = params
                .iter()
                .find(|(k, _)| k == "path")
                .map(|(_, v)| v.clone())
                .unwrap_or_default();

            let result = shared_runtime().block_on(manga_module::api::manga_relay_image(
                file_server,
                img_path,
            ));
            match result {
                Ok(bytes) => {
                    let header = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: image/jpeg\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        bytes.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    let _ = stream.write_all(&bytes);
                    return;
                }
                Err(e) => {
                    let err_body = serde_json::json!({"success": false, "error": format!("{}", e)})
                        .to_string();
                    let header = format!(
                        "HTTP/1.1 500 Internal Server Error\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        err_body.len()
                    );
                    let _ = stream.write_all(header.as_bytes());
                    let _ = stream.write_all(err_body.as_bytes());
                    return;
                }
            }
        }

        // ── Sentry 兼容路由 ──────────────────────────────────────────────────
        // 兼容 Sentry SDK 的 store 和 envelope 端点
        // POST /api/{project_id}/store/ - 旧版 JSON 事件提交
        // POST /api/{project_id}/envelope/ - 新版 Envelope 格式提交
        // GET  /sentry/logs - 内部查询接口
        // GET  /sentry/stats - 统计接口
        // GET  /sentry/projects - 项目列表
        // DELETE /sentry/events/{event_id} - 删除事件
        ("POST", p) if p.starts_with("/api/") && p.contains("/store") => {
            let project_id = extract_sentry_project_id(&path);
            let body_str = String::from_utf8_lossy(&body).to_string();
            match sentry_log::api::sentry_log_store_raw_event(project_id, body_str) {
                Ok(()) => {
                    let resp = serde_json::json!({"id": "ok"});
                    (200, resp.to_string())
                }
                Err(e) => {
                    println!("[sentry] 存储事件失败: {}", e);
                    (400, serde_json::json!({"error": e}).to_string())
                }
            }
        }

        ("POST", p) if p.starts_with("/api/") && p.contains("/envelope") => {
            let project_id = extract_sentry_project_id(&path);
            let body_str = String::from_utf8_lossy(&body).to_string();
            match sentry_log::api::sentry_log_store_envelope(project_id, body_str) {
                Ok(()) => {
                    let resp = serde_json::json!({"id": "ok"});
                    (200, resp.to_string())
                }
                Err(e) => {
                    println!("[sentry] 存储envelope失败: {}", e);
                    (400, serde_json::json!({"error": e}).to_string())
                }
            }
        }

        ("GET", "/sentry/logs") => {
            let query = path.splitn(2, '?').nth(1).unwrap_or("");
            let filter = parse_sentry_log_filter(query);
            match sentry_log::api::sentry_log_query(filter) {
                Ok(result) => (
                    200,
                    serde_json::to_string(&result).unwrap_or_else(|_| "{}".to_string()),
                ),
                Err(e) => (500, serde_json::json!({"error": e}).to_string()),
            }
        }

        ("GET", "/sentry/stats") => match sentry_log::api::sentry_log_get_stats() {
            Ok(stats) => (
                200,
                serde_json::to_string(&stats).unwrap_or_else(|_| "{}".to_string()),
            ),
            Err(e) => (500, serde_json::json!({"error": e}).to_string()),
        },

        ("GET", "/sentry/projects") => match sentry_log::api::sentry_log_get_projects() {
            Ok(projects) => (
                200,
                serde_json::to_string(&projects).unwrap_or_else(|_| "[]".to_string()),
            ),
            Err(e) => (500, serde_json::json!({"error": e}).to_string()),
        },

        ("GET", p) if p.starts_with("/sentry/events/") => {
            let event_id = path
                .trim_start_matches("/sentry/events/")
                .trim_end_matches('/')
                .to_string();
            match sentry_log::api::sentry_log_get_event(event_id) {
                Ok(Some(event)) => (
                    200,
                    serde_json::to_string(&event).unwrap_or_else(|_| "{}".to_string()),
                ),
                Ok(None) => (404, serde_json::json!({"error": "事件不存在"}).to_string()),
                Err(e) => (500, serde_json::json!({"error": e}).to_string()),
            }
        }

        ("DELETE", p) if p.starts_with("/sentry/events/") => {
            let event_id = path
                .trim_start_matches("/sentry/events/")
                .trim_end_matches('/')
                .to_string();
            match sentry_log::api::sentry_log_delete_event(event_id) {
                Ok(true) => (200, serde_json::json!({"success": true}).to_string()),
                Ok(false) => (404, serde_json::json!({"error": "事件不存在"}).to_string()),
                Err(e) => (500, serde_json::json!({"error": e}).to_string()),
            }
        }

        ("POST", "/sentry/events/delete_batch") => {
            let req_str = String::from_utf8_lossy(&body).to_string();
            #[derive(serde::Deserialize)]
            struct BatchDeleteReq {
                event_ids: Vec<String>,
            }
            match serde_json::from_str::<BatchDeleteReq>(&req_str) {
                Ok(req) => match sentry_log::api::sentry_log_delete_events(req.event_ids) {
                    Ok(count) => (200, serde_json::json!({"deleted": count}).to_string()),
                    Err(e) => (500, serde_json::json!({"error": e}).to_string()),
                },
                Err(e) => (
                    400,
                    serde_json::json!({"error": format!("解析请求失败: {}", e)}).to_string(),
                ),
            }
        }

        ("POST", "/sentry/projects/rename") => {
            let req_str = String::from_utf8_lossy(&body).to_string();
            #[derive(serde::Deserialize)]
            struct RenameReq {
                project_id: String,
                name: String,
            }
            match serde_json::from_str::<RenameReq>(&req_str) {
                Ok(req) => {
                    match sentry_log::api::sentry_log_update_project_name(req.project_id, req.name)
                    {
                        Ok(()) => (200, serde_json::json!({"success": true}).to_string()),
                        Err(e) => (500, serde_json::json!({"error": e}).to_string()),
                    }
                }
                Err(e) => (
                    400,
                    serde_json::json!({"error": format!("解析请求失败: {}", e)}).to_string(),
                ),
            }
        }

        ("POST", "/sentry/export") => {
            let req_str = String::from_utf8_lossy(&body).to_string();
            match serde_json::from_str::<sentry_log::types::SentryLogFilter>(&req_str) {
                Ok(filter) => match sentry_log::api::sentry_log_export_json(filter) {
                    Ok(json) => (200, json),
                    Err(e) => (500, serde_json::json!({"error": e}).to_string()),
                },
                Err(e) => (
                    400,
                    serde_json::json!({"error": format!("解析过滤条件失败: {}", e)}).to_string(),
                ),
            }
        }

        ("DELETE", p) if p.starts_with("/sentry/projects/") && p.contains("/events") => {
            let project_id = path
                .trim_start_matches("/sentry/projects/")
                .trim_end_matches("/events")
                .trim_end_matches('/')
                .to_string();
            match sentry_log::api::sentry_log_clear_project_events(project_id) {
                Ok(count) => (200, serde_json::json!({"deleted": count}).to_string()),
                Err(e) => (500, serde_json::json!({"error": e}).to_string()),
            }
        }

        // ── 阿里云 DDNS 路由 ──────────────────────────────────────────────────
        ("GET", "/aliyun/status") => {
            match aliyun_module::api::aliyun_ddns_get_status() {
                Ok(status) => (
                    200,
                    serde_json::json!({"success": true, "data": serde_json::from_str::<serde_json::Value>(&status).unwrap_or(serde_json::json!({}))}).to_string(),
                ),
                Err(e) => (500, serde_json::json!({"success": false, "error": e}).to_string()),
            }
        }

        ("GET", "/aliyun/logs") => {
            match aliyun_module::api::aliyun_ddns_get_logs() {
                Ok(logs) => (
                    200,
                    serde_json::json!({"success": true, "data": serde_json::from_str::<serde_json::Value>(&logs).unwrap_or(serde_json::json!([]))}).to_string(),
                ),
                Err(e) => (500, serde_json::json!({"success": false, "error": e}).to_string()),
            }
        }

        ("GET", "/aliyun/watch_domains") => {
            match aliyun_module::api::aliyun_ddns_get_config() {
                Ok(config) => {
                    let config_val: serde_json::Value = serde_json::from_str(&config).unwrap_or(serde_json::json!({}));
                    let domains = config_val.get("watch_domains").cloned().unwrap_or(serde_json::json!([]));
                    (200, serde_json::json!({"success": true, "data": domains}).to_string())
                },
                Err(e) => (500, serde_json::json!({"success": false, "error": e}).to_string()),
            }
        }

        ("POST", "/aliyun/check_and_update") => {
            match shared_runtime().block_on(aliyun_module::api::aliyun_ddns_check_and_update()) {
                Ok(result) => (200, serde_json::json!({"success": true, "data": {"result": result}}).to_string()),
                Err(e) => (500, serde_json::json!({"success": false, "error": e}).to_string()),
            }
        }

        _ => (
            404,
            types::NodeResponse::error("Not Found".to_string()).to_json(),
        ),
    };

    write_json_response(&mut stream, status, &body_str, accept_gzip).ok();
    // 【临时埋点】从 accept 到写完响应的整段占用时间（含读请求体）
    trace_elapsed(
        conn_started,
        &format!("节点响应 {} {} status={}", method, route, status),
    );

}

/// JSON 响应压缩阈值：比这更小的包，gzip 的头部（18 字节）和 CPU 比省下的带宽还多。
/// 更要紧的是 `ping`/连通性探测走的也是这条写回路径 —— 探测响应一旦被压缩排队，
/// 节点就会在忙的时候被误判成失联。
const GZIP_MIN_BODY_BYTES: usize = 1024;

/// 请求头的 `Accept-Encoding` 是否表示接受 gzip。
///
/// 按逗号拆 token、容忍 `gzip;q=0.5` 这类带权重的写法，`gzip;q=0` 是明确拒绝不算接受；
/// 不认通配 `*`（客户端用 `*` 通常只是占位，压缩与否则应由它自己声明 gzip 决定）。
fn accepts_gzip(value: &str) -> bool {
    value.split(',').any(|token| {
        let mut parts = token.trim().split(';');
        let name = parts.next().unwrap_or("").trim().to_ascii_lowercase();
        if name != "gzip" {
            return false;
        }
        // 权重解析不出来时按接受处理：宁可多发一次压缩，也别把请求卡死
        parts
            .find_map(|p| {
                p.trim()
                    .strip_prefix("q=")
                    .and_then(|q| q.trim().parse::<f32>().ok())
            })
            .map_or(true, |q| q > 0.0)
    })
}

/// 用 flate2 的纯 Rust 后端压缩响应体。
fn gzip_body(raw: &[u8]) -> std::io::Result<Vec<u8>> {
    use flate2::{write::GzEncoder, Compression};
    let mut encoder = GzEncoder::new(Vec::with_capacity(raw.len() / 3), Compression::new(6));
    encoder.write_all(raw)?;
    encoder.finish()
}

/// 写出 JSON 响应：客户端接受 gzip 且体积过阈值时改发压缩体。
///
/// 压缩失败（内存吃紧等）回退明文，绝不让一个已经算出来的响应凭空变成连接错误。
/// 明文回退必须发生在写任何字节之前，否则 `Content-Length` 已经按压缩长度发出去了。
fn write_json_response(
    stream: &mut TcpStream,
    status: u16,
    body_str: &str,
    accept_gzip: bool,
) -> std::io::Result<()> {
    let mut head = String::with_capacity(256);
    head.push_str(&format!(
        "HTTP/1.1 {}\r\nContent-Type: application/json; charset=utf-8\r\n",
        status_text(status)
    ));

    let mut payload: Vec<u8> = Vec::new();
    let mut gzipped = false;
    if accept_gzip && body_str.len() >= GZIP_MIN_BODY_BYTES {
        if let Ok(compressed) = gzip_body(body_str.as_bytes()) {
            // 压缩反而更大（已经是高熵内容）时不如直接发明文
            if compressed.len() < body_str.len() {
                payload = compressed;
                gzipped = true;
            }
        }
    }
    if !gzipped {
        payload = body_str.as_bytes().to_vec();
    }
    if gzipped {
        // Vary 不能省：中间缓存（将来若走 CDN）按这个头区分两种编码的副本
        head.push_str("Content-Encoding: gzip\r\nVary: Accept-Encoding\r\n");
    }
    head.push_str(&format!(
        "Content-Length: {}\r\nConnection: close\r\n\r\n",
        payload.len()
    ));

    stream.write_all(head.as_bytes())?;
    stream.write_all(&payload)
}

fn status_text(code: u16) -> String {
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

/// 从Sentry路径中提取project_id
/// 例如: /api/1/store/ -> "1"
///       /api/2/envelope/ -> "2"
fn extract_sentry_project_id(path: &str) -> String {
    let path = path.trim_end_matches('/');
    let parts: Vec<&str> = path.split('/').collect();
    // /api/{project_id}/store 或 /api/{project_id}/envelope
    if parts.len() >= 3 && parts[1] == "api" {
        parts[2].to_string()
    } else {
        "1".to_string()
    }
}

/// 从查询字符串解析Sentry日志过滤条件
fn parse_sentry_log_filter(query: &str) -> sentry_log::types::SentryLogFilter {
    let params: Vec<(String, String)> = url::form_urlencoded::parse(query.as_bytes())
        .into_owned()
        .collect();

    let get_param = |key: &str| -> Option<String> {
        params
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.clone())
    };

    sentry_log::types::SentryLogFilter {
        project_id: get_param("project_id"),
        level: get_param("level").map(|l| sentry_log::types::SentryLevel::parse(&l)),
        query: get_param("query"),
        environment: get_param("environment"),
        start_time: get_param("start_time"),
        end_time: get_param("end_time"),
        offset: get_param("offset")
            .and_then(|v| v.parse().ok())
            .unwrap_or(0),
        limit: get_param("limit")
            .and_then(|v| v.parse().ok())
            .unwrap_or(50),
    }
}

// ── 公开 API ─────────────────────────────────────────────────────────────────

/// 启动节点服务器。
///
/// 无论回环还是对外监听都必须提供非空 `auth_code`；除 `/health` 与日志外壳外的
/// 所有路由都要求 `X-SW-Auth` 头（或只读媒体 GET 的 `?sw_auth=`）等于授权码的 SHA-256 摘要。
pub fn start_node_server(
    host: String,
    port: u16,
    name: String,
    auth_code: String,
) -> Result<(), String> {
    start_node_server_with_options(
        host,
        port,
        name,
        auth_code,
        NodeServerOptions::default(),
    )
}

/// 启动节点服务器并接收显式管理员选项；旧四参签名保持兼容。
pub fn start_node_server_with_options(
    host: String,
    port: u16,
    name: String,
    auth_code: String,
    options: NodeServerOptions,
) -> Result<(), String> {
    // 与 `slime_node` 的启动守卫同一口径：无论回环还是对外监听都必须配置授权码。
    // 回环节点同样会被浏览器里的任意网页/DNS rebinding 打到，不能靠“只监听 127.0.0.1”
    // 当作鉴权替代；本机客户端已统一携带 X-SW-Auth 摘要。
    if auth_code_hash(&auth_code).is_none() {
        return Err(
            "拒绝启动：未配置授权码。回环与对外监听都必须设置授权码（本机客户端会自动生成并携带）。"
                .to_string(),
        );
    }
    let mut guard = NODE_SERVER
        .lock()
        .map_err(|e| format!("获取锁失败: {}", e))?;

    // 停旧服务
    if let Some(old) = guard.take() {
        old.running.store(false, Ordering::SeqCst);
        // 发一个 dummy 连接唤醒 accept 循环
        let _ = std::net::TcpStream::connect(format!("127.0.0.1:{}", old.port));
        std::thread::sleep(std::time::Duration::from_millis(200));
    }

    kill_process_on_port(port);

    // 绑定 socket（同步，在调用方线程完成，立即可见）
    let listener = TcpListener::bind(format!("{}:{}", host, port))
        .map_err(|e| format!("绑定端口 {} 失败: {}", port, e))?;

    debug_logs::initialize_http_access();
    let running = Arc::new(AtomicBool::new(true));
    let auth_code_hash = auth_code_hash(&auth_code);
    let config = Arc::new(NodeServerConfig {
        host,
        port,
        name,
        auth_code_hash: auth_code_hash.clone(),
        trusted_tls_termination: options.trusted_tls_termination,
    });
    // 只报状态，绝不打印摘要本身：日志里的摘要等价于口令
    println!("[node-server] auth check enabled (sha256 header)");

    {
        let running = Arc::clone(&running);
        let config = Arc::clone(&config);
        std::thread::Builder::new()
            .name("node-server-accept".into())
            .spawn(move || {
                // accept 瞬态失败（EMFILE / ECONNABORTED / 半开连接）连续计数：
                // 历史上这里直接 break 而 running 仍为 true，accept 线程死掉后
                // 上层看「节点在运行」、实际没人再接受连接，只能重启 App。
                const MAX_CONSECUTIVE_ACCEPT_ERRORS: u32 = 10;
                let mut consecutive_errors: u32 = 0;
                while running.load(Ordering::SeqCst) {
                    match listener.accept() {
                        Ok((mut stream, _addr)) => {
                            // 成功一次即清零：瞬态错误必须是「连续」才算致命
                            consecutive_errors = 0;
                            if !running.load(Ordering::SeqCst) {
                                break;
                            }
                            let cfg = Arc::clone(&config);
                            // 限制最大并发连接数，防止 FD 耗尽
                            if ACTIVE_CONNECTIONS.fetch_add(1, Ordering::Relaxed) >= MAX_CONNECTIONS
                            {
                                ACTIVE_CONNECTIONS.fetch_sub(1, Ordering::Relaxed);
                                reject_busy(&mut stream);
                                continue;
                            }
                            let spawn_result = std::thread::Builder::new()
                                .name("node-conn".into())
                                .spawn(move || {
                                    handle_connection(stream, cfg);
                                    ACTIVE_CONNECTIONS.fetch_sub(1, Ordering::Relaxed);
                                });
                            if spawn_result.is_err() {
                                ACTIVE_CONNECTIONS.fetch_sub(1, Ordering::Relaxed);
                            }
                        }
                        Err(e) => {
                            if !running.load(Ordering::SeqCst) {
                                // 主动停止时 accept 会因 dummy 连接/关闭而报错，属正常路径
                                break;
                            }
                            consecutive_errors += 1;
                            // 瞬态错误（EMFILE 句柄耗尽、ECONNABORTED 半开连接、
                            // 对端复位）不该让节点停止服务：sleep 后重试即可。
                            // 只有连续失败到阈值才判定为真故障，避免死循环刷日志。
                            if consecutive_errors < MAX_CONSECUTIVE_ACCEPT_ERRORS {
                                crate::api::logger::log_warn(&format!(
                                    "[node-server] accept 失败(第 {} 次)，100ms 后重试: {}",
                                    consecutive_errors, e
                                ));
                                std::thread::sleep(std::time::Duration::from_millis(100));
                                continue;
                            }
                            // 连续失败到阈值：这条线程彻底退出，running 必须同步置 false，
                            // 否则 is_node_server_running() 会一直报 true 而实际无人 accept。
                            crate::api::logger::log_error(&format!(
                                "[node-server] accept 连续失败 {} 次，停止监听: {}",
                                consecutive_errors, e
                            ));
                            running.store(false, Ordering::SeqCst);
                            break;
                        }
                    }
                }
            })
            .map_err(|e| format!("启动线程失败: {}", e))?;
    }

    // 空闲内存清理线程：每分钟检测一次，若媒体条目缓存超过 5 分钟未访问则自动释放
    {
        let running = Arc::clone(&running);
        std::thread::Builder::new()
            .name("node-idle-cleanup".into())
            .spawn(move || {
                const IDLE_THRESHOLD_SECS: u64 = 5 * 60; // 5 分钟无访问则释放
                const CHECK_INTERVAL_SECS: u64 = 60; // 每分钟检测一次
                while running.load(Ordering::Relaxed) {
                    std::thread::sleep(std::time::Duration::from_secs(CHECK_INTERVAL_SECS));
                    if !running.load(Ordering::Relaxed) {
                        break;
                    }
                    if media_collection::api::check_and_release_if_idle(IDLE_THRESHOLD_SECS) {
                        println!(
                            "[node-server] 媒体条目缓存空闲超过 {}s，已自动释放",
                            IDLE_THRESHOLD_SECS
                        );
                    }
                }
            })
            .ok(); // 线程创建失败不影响主逻辑
    }

    // 采集调度使用共享 runtime；不能在一次性请求 runtime 里 spawn，否则请求
    // 返回后后台任务会随 runtime 一起销毁。恢复函数内部自行记录非致命错误。
    shared_runtime().spawn(handlers::restore_automation_on_startup());

    // 无头节点重启后续跑中断任务；恢复失败只告警，不能阻止节点提供其它服务。
    if let Err(error) = novel_reader::resume_novel_ai_tasks() {
        crate::api::logger::log_warn(&format!(
            "[node-server] 恢复小说 AI 检测任务失败: {}",
            error
        ));
    }

    *guard = Some(NodeServerHandle { running, port });
    Ok(())
}

pub fn stop_node_server() -> Result<(), String> {
    let mut guard = NODE_SERVER
        .lock()
        .map_err(|e| format!("获取锁失败: {}", e))?;
    if let Some(old) = guard.take() {
        old.running.store(false, Ordering::SeqCst);
        let _ = std::net::TcpStream::connect(format!("127.0.0.1:{}", old.port));
    }
    // 节点停止后立即释放媒体条目内存缓存，避免闲置时占用大量内存
    media_collection::api::release_items_from_memory();
    Ok(())
}

pub fn is_node_server_running() -> bool {
    NODE_SERVER
        .lock()
        .map(|g| {
            g.as_ref()
                .map_or(false, |h| h.running.load(Ordering::SeqCst))
        })
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn config_with_code(auth_code: &str) -> NodeServerConfig {
        NodeServerConfig {
            auth_code_hash: auth_code_hash(auth_code),
            ..Default::default()
        }
    }

    #[test]
    fn auth_code_hash_matches_known_sha256_vector() {
        // 与 `printf test | shasum -a 256` 的输出对齐，确保线上摘要可对账
        assert_eq!(
            auth_code_hash("test").as_deref(),
            Some("9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08")
        );
    }

    #[test]
    fn blank_auth_code_fails_closed() {
        // 空授权码不再是“免校验”，而是拒绝一切受保护路由
        assert_eq!(auth_code_hash(""), None);
        assert_eq!(auth_code_hash("   "), None);
        assert!(!is_authorized(
            &NodeServerConfig::default(),
            None,
            "POST",
            "/node/call"
        ));
        // /health 仍开放，供客户端区分失联与鉴权失败
        assert!(is_authorized(
            &NodeServerConfig::default(),
            None,
            "GET",
            "/health"
        ));
    }

    #[test]
    fn trimming_and_case_of_header_value_are_tolerated() {
        let config = config_with_code("test");
        let correct = "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08";
        assert!(is_authorized(&config, Some(correct), "POST", "/node/call"));
        assert!(is_authorized(
            &config,
            Some(&correct.to_uppercase()),
            "POST",
            "/node/call"
        ));
        assert!(is_authorized(
            &config,
            Some(&format!("  {correct} ")),
            "POST",
            "/node/call"
        ));
        // 前后空白参与明文哈希：授权码本身不会带空白
        assert_eq!(
            config_with_code("  test  ").auth_code_hash,
            config.auth_code_hash
        );
    }

    #[test]
    fn missing_or_wrong_header_is_rejected() {
        let config = config_with_code("slime-node");
        assert!(!is_authorized(&config, None, "POST", "/node/call"));
        assert!(!is_authorized(&config, Some(""), "POST", "/node/call"));
        assert!(!is_authorized(
            &config,
            Some("9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"),
            "POST",
            "/node/call"
        ));
        // 带 query 的路径同样受保护（路径比对只看 ? 之前）
        assert!(!is_authorized(
            &config,
            None,
            "GET",
            "/node/media?path=/tmp/a.jpg&width=320"
        ));
    }

    #[test]
    fn health_stays_open_and_options_requires_auth() {
        let config = config_with_code("slime-node");
        assert!(is_authorized(&config, None, "GET", "/health"));
        // CORS 已关闭，不再对 OPTIONS 预检免鉴权
        assert!(!is_authorized(&config, None, "OPTIONS", "/node/call"));
    }

    #[test]
    fn status_text_never_falls_back_to_ok() {
        assert_eq!(status_text(200), "200 OK");
        assert_eq!(status_text(415), "415 Unsupported Media Type");
        // 未登记的状态码也要带出真实数字，不能伪装成 200
        assert_eq!(status_text(429), "429");
    }

    #[test]
    fn digest_compare_is_length_safe() {        // 常数时间比较的等价性：含长度差异与逐字节差异
        assert!(fixed_time_eq(b"abcd", b"abcd"));
        assert!(!fixed_time_eq(b"abcd", b"abcde"));
        assert!(!fixed_time_eq(b"abcd", b"abc"));
        assert!(!fixed_time_eq(b"", b"a"));
        assert!(fixed_time_eq(b"", b""));
    }



    /// 写口的 Content-Type 门禁：浏览器的 form/text/plain 简单请求不发预检，
    /// 必须先被 415 挡掉；原生客户端本来就发 application/json。
    #[test]
    fn node_call_requires_json_content_type() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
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
        let body = r#"{"action":"ping","params":{}}"#;
        let call = |ctype: &str| {
            send(format!(
                "POST /node/call HTTP/1.1\r\nHost: 127.0.0.1\r\nX-SW-Auth: {digest}\r\n{ctype}Content-Length: {}\r\n\r\n{}",
                body.len(),
                body
            ))
        };

        // 表单类型（浏览器简单请求）必须 415，且不进业务层
        let form = call("Content-Type: application/x-www-form-urlencoded\r\n");
        assert!(form.starts_with("HTTP/1.1 415"), "表单请求应 415，实际: {form}");
        // 完全不带 Content-Type 同样拒绝，避免默认值被放宽
        assert!(call("").starts_with("HTTP/1.1 415"));
        // 正常 JSON 客户端不受影响
        assert!(call("Content-Type: application/json\r\n").starts_with("HTTP/1.1 200"));
    }

    /// 来源非法时在鉴权之前回 403：跨站网页即使猜对了授权码摘要也打不动本机节点。
    #[test]
    fn cross_site_origin_is_rejected_before_auth() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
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

        // 带正确摘要 + 跨站 Origin：仍应 403（来源关卡在鉴权之前）
        let rejected = send(format!(
            "GET /node/nope HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://evil.example\r\nX-SW-Auth: {digest}\r\n\r\n"
        ));
        assert!(rejected.starts_with("HTTP/1.1 403"), "实际: {rejected}");
        assert!(
            !rejected.contains("Access-Control-Allow-Origin"),
            "拒绝响应不该再带 ACAO: {rejected}"
        );

        // DNS rebinding：Host 指向外域、回环监听 → 403
        assert!(send(format!(
            "GET /health HTTP/1.1\r\nHost: evil.example:{port}\r\n\r\n"
        ))
        .starts_with("HTTP/1.1 403"));

        // 原生客户端（无 Origin）照常通过来源关卡，落到鉴权层
        assert!(send("GET /node/nope HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".to_string())
            .starts_with("HTTP/1.1 401"));
    }

    #[test]
    fn start_rejects_empty_auth_even_on_loopback() {
        let err = start_node_server(
            "127.0.0.1".to_string(),
            0,
            "测试节点".to_string(),
            String::new(),
        )
        .expect_err("回环节点未配置授权码也必须拒绝启动");
        assert!(err.contains("未配置授权码"), "实际: {err}");
    }


    #[test]
    fn media_url_may_carry_digest_as_query_param() {
        let config = config_with_code("slime-node");
        let digest = config.auth_code_hash.clone().unwrap();
        // 图片/视频流拿不到请求头，允许 ?sw_auth=<摘要>
        assert!(is_authorized(
            &config,
            None,
            "GET",
            &format!("/node/media?path=/tmp/a.jpg&sw_auth={digest}")
        ));
        assert!(!is_authorized(
            &config,
            None,
            "GET",
            "/node/media?path=/tmp/a.jpg&sw_auth=deadbeef"
        ));
        // 摘要与其他 query 参数的顺序无关
        assert!(query_value(&format!("/x?sw_auth={digest}&p=1"), AUTH_QUERY_PARAM).is_some());
        assert!(query_value("/x?p=1", AUTH_QUERY_PARAM).is_none());
    }

    /// 走真 socket 的握手测试：请求头是手写解析（`line[10..]` 这类切片），
    /// 只用纯函数断言证明不了它切对了。
    #[test]
    fn socket_handshake_accepts_header_digest_and_rejects_query_on_api() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        // detached：accept 循环不阻塞测试结束，进程退出时随之回收
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        // 未知路由：授权通过后会是 404，未授权则是 401 —— 用状态码区分两道关卡
        let send = |request: &str| -> String {
            let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
            stream.write_all(request.as_bytes()).expect("write");
            let mut response = String::new();
            stream.read_to_string(&mut response).expect("read");
            response
        };

        assert!(send("GET /node/nope HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n").starts_with("HTTP/1.1 401"));
        assert!(send(&format!(
            "GET /node/nope HTTP/1.1\r\nHost: 127.0.0.1\r\nX-SW-Auth: {digest}\r\n\r\n"
        ))
        .starts_with("HTTP/1.1 404"));
        // 请求头名大小写不敏感（HTTP 语义）
        assert!(send(&format!(
            "GET /node/nope HTTP/1.1\r\nHost: 127.0.0.1\r\nx-sw-auth: {digest}\r\n\r\n"
        ))
        .starts_with("HTTP/1.1 404"));
        // 只有媒体类 GET（/node/media、/node/novel_cover、/manga/img）允许
        // ?sw_auth 查询鉴权；写 API / 普通路由带摘要也必须拒绝，避免摘要被写进
        // URL 日志后复用。媒体端点的 query 鉴权由上面的纯函数用例与
        // novel_cover 的 socket 用例覆盖。
        assert!(send(&format!(
            "GET /node/nope?sw_auth={digest} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
        ))
        .starts_with("HTTP/1.1 401"));
        assert!(
            send("GET /node/nope?sw_auth=deadbeef HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
                .starts_with("HTTP/1.1 401")
        );
        // /health 免鉴权：客户端要靠它区分"不在线"和"码不对"
        assert!(send("GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n").starts_with("HTTP/1.1 200"));
    }

    /// 播放时逐候选探测同级字幕，全靠状态码区分"没有这个字幕文件"与"节点出错了"：
    /// 不存在的媒体必须回 404（早前统一回 500，会让第一个候选就中断，有字幕也挂不上）。
    #[test]
    fn media_missing_file_is_404_and_existing_subtitle_serves_whole_bytes() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        // 用例的临时目录要显式登记进读取白名单（登记只在 cfg(test) 生效）
        path_guard::allow_temp_dir_for_test();
        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        let send = |request: &str| -> String {
            let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
            stream.write_all(request.as_bytes()).expect("write");
            let mut response = Vec::new();
            stream.read_to_end(&mut response).expect("read");
            String::from_utf8_lossy(&response).into_owned()
        };
        let media_get = |path: &str| {
            let mut ser = url::form_urlencoded::Serializer::new(String::new());
            ser.append_pair("path", path);
            ser.append_pair("sw_auth", &digest);
            send(&format!(
                "GET /node/media?{} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n",
                ser.finish()
            ))
        };

        let dir = std::env::temp_dir().join(format!("sw_node_sub_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let srt = dir.join("a.srt");
        let payload = "1\n00:00:01,000 --> 00:00:02,000\n你好\n";
        std::fs::write(&srt, payload).unwrap();

        let ok = media_get(srt.to_str().unwrap());
        assert!(
            ok.starts_with("HTTP/1.1 20"),
            "实际: {}",
            &ok[..ok.len().min(40)]
        );
        // 字幕不是音视频：整文件一次给完，不受 2MB 切片上限约束
        assert!(ok.ends_with(payload), "字幕正文不完整");
        assert!(
            ok.contains(&format!("Content-Length: {}", payload.len())),
            "实际: {ok}"
        );

        let miss = media_get("/tmp/sw_no_such_subtitle_file.srt");
        assert!(
            miss.starts_with("HTTP/1.1 404"),
            "不存在的字幕必须 404，实际: {}",
            &miss[..miss.len().min(40)]
        );

        // 存在但不在库内 → 403，不能被 404 掩盖：那是节点主动拒绝，
        // 与「这个字幕没有」的语义完全不同（前者重试无意义、要报警）。
        #[cfg(unix)]
        let outside = "/etc/hosts";
        #[cfg(windows)]
        let outside = r"C:\Windows\System32\drivers\etc\hosts";
        let denied = media_get(outside);
        assert!(
            denied.starts_with("HTTP/1.1 403"),
            "库外路径必须 403，实际: {}",
            &denied[..denied.len().min(60)]
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// HEAD /node/media 与 GET 同一路由与鉴权口径：只回头部、不回正文。
    /// iOS AVFoundation 拉流前会先探测头部，缺了这条会直接报 NSURLErrorDomain -1。
    #[test]
    fn media_head_returns_headers_without_body() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        path_guard::allow_temp_dir_for_test();
        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        let dir = std::env::temp_dir().join(format!("sw_node_head_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let video = dir.join("clip.mp4");
        let payload = vec![0u8; 1024];
        std::fs::write(&video, &payload).unwrap();

        let mut ser = url::form_urlencoded::Serializer::new(String::new());
        ser.append_pair("path", video.to_str().unwrap());
        ser.append_pair("sw_auth", &digest);
        let request = format!(
            "HEAD /node/media?{} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n",
            ser.finish()
        );
        let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
        stream.write_all(request.as_bytes()).expect("write");
        let mut response = Vec::new();
        stream.read_to_end(&mut response).expect("read");
        let text = String::from_utf8_lossy(&response).into_owned();

        assert!(
            text.starts_with("HTTP/1.1 200") || text.starts_with("HTTP/1.1 206"),
            "HEAD 必须成功，实际: {}",
            &text[..text.len().min(60)]
        );
        assert!(text.contains("Accept-Ranges: bytes"), "实际: {text}");
        // 头部与正文以空行分隔；HEAD 不允许携带正文。
        let body = text.split("\r\n\r\n").nth(1).unwrap_or("");
        assert!(body.is_empty(), "HEAD 不应有正文，实际 {} 字节", body.len());

        let _ = std::fs::remove_dir_all(&dir);
    }

    /// GET /node/novel_cover 的授权判定与 /node/media 同一口径：
    /// 头或 ?sw_auth 摘要任一正确即放行，缺失/错误一律拒绝。
    /// 用纯函数钉住（不触书库 DB；200 命中路径由客户端集成验收覆盖）。
    #[test]
    fn novel_cover_auth_matches_media_semantics() {
        let config = config_with_code("slime-node");
        let digest = config.auth_code_hash.clone().unwrap();
        // 未授权 → 拒绝
        assert!(!is_authorized(
            &config,
            None,
            "GET",
            "/node/novel_cover?novel_id=x"
        ));
        assert!(!is_authorized(
            &config,
            None,
            "GET",
            "/node/novel_cover?novel_id=x&sw_auth=deadbeef"
        ));
        // 请求头摘要 → 放行
        assert!(is_authorized(
            &config,
            Some(&digest),
            "GET",
            "/node/novel_cover?novel_id=x"
        ));
        // 查询参数摘要（Image.network 注不了请求头）→ 放行
        assert!(is_authorized(
            &config,
            None,
            "GET",
            &format!("/node/novel_cover?novel_id=x&sw_auth={digest}")
        ));
    }

    /// GET /node/novel_cover 走真 socket：两道关卡的顺序与状态码语义
    /// （401 未授权 → 400 缺 novel_id → 404 书不存在）。
    /// 不触真实用户库：缺参分支在查库之前短路，错误类型由纯函数单测钉住。
    #[test]
    fn novel_cover_endpoint_enforces_auth_then_param_check() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        let send = |request: &str| -> String {
            let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
            stream.write_all(request.as_bytes()).expect("write");
            let mut response = String::new();
            stream.read_to_string(&mut response).expect("read");
            response
        };

        // 未授权 → 401（与媒体端点同一道关卡，先于任何业务判定）
        assert!(
            send("GET /node/novel_cover?novel_id=x HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
                .starts_with("HTTP/1.1 401")
        );
        assert!(send(
            "GET /node/novel_cover?novel_id=x&sw_auth=deadbeef HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
        )
        .starts_with("HTTP/1.1 401"));
        // 授权通过但缺 novel_id → 400（该分支在查库之前短路，不触库）
        assert!(send(&format!(
            "GET /node/novel_cover HTTP/1.1\r\nHost: 127.0.0.1\r\nX-SW-Auth: {digest}\r\n\r\n"
        ))
        .starts_with("HTTP/1.1 400"));
        assert!(send(&format!(
            "GET /node/novel_cover?sw_auth={digest} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
        ))
        .starts_with("HTTP/1.1 400"));
    }

    /// 通用 body 的体积上限必须卡在**分配之前**。
    ///
    /// 这条只发请求头、不发 body：若上限判断在读体之后，服务端会先按声明值
    /// 分配 `vec![0u8; content_length]` 再阻塞在 read 上直到超时；
    /// 判在读体之前则会立刻回 413 并关连接。测试靠「不发 body 也能收到 413」
    /// 反过来钉住顺序——这是这条修复唯一可观测的行为差异。
    #[test]
    fn oversized_body_rejected_before_allocation() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
        // 只发头，一个 body 字节都不发；声明远超上限的长度
        stream
            .write_all(
                format!(
                    "POST /node/call HTTP/1.1\r\nHost: 127.0.0.1\r\nX-SW-Auth: {digest}\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n",
                    MAX_BODY_BYTES + 1
                )
                .as_bytes(),
            )
            .expect("write");

        let mut response = Vec::new();
        stream.read_to_end(&mut response).expect("read");
        let text = String::from_utf8_lossy(&response);
        assert!(
            text.starts_with("HTTP/1.1 413"),
            "超限必须在读体前回 413，实际: {}",
            &text[..text.len().min(60)]
        );
        assert!(text.contains("请求体过大"), "错误文案应说明原因: {text}");
        // 上限数字要能对上，方便客户端据此调整
        assert!(
            text.contains(&MAX_BODY_BYTES.to_string()),
            "响应里应带出上限值: {text}"
        );
    }

    /// 上限之内的请求仍然正常走完整链路（防止 `>` 写反成 `>=` 把边界值挡掉）。
    ///
    /// 用**恰好等于上限**的请求体：内容故意不是合法 JSON，所以过了体积这道门
    /// 会被解析层拒掉（400/500 都算到达业务层）。只要不是 413，就说明边界值
    /// 没被误挡——这正是 `>` 与 `>=` 的区别所在。
    #[test]
    fn body_at_limit_passes_the_size_gate() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        let body = "x".repeat(MAX_BODY_BYTES);
        let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
        stream
            .write_all(
                format!(
                    "POST /node/call HTTP/1.1\r\nHost: 127.0.0.1\r\nX-SW-Auth: {digest}\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n",
                    body.len()
                )
                .as_bytes(),
            )
            .expect("write");
        stream.write_all(body.as_bytes()).expect("write body");

        let mut response = String::new();
        stream.read_to_string(&mut response).expect("read");
        assert!(
            !response.starts_with("HTTP/1.1 413"),
            "恰好等于上限不该被挡，实际: {}",
            &response[..response.len().min(60)]
        );
        assert!(
            response.starts_with("HTTP/1.1 400") || response.starts_with("HTTP/1.1 500"),
            "应到达解析层并报解析失败，实际: {}",
            &response[..response.len().min(60)]
        );
    }

    /// ping 是连通性探测用的，必须在连接线程就地回答（不进共享 runtime 队列），
    /// 并且照样受授权码保护。
    #[test]
    fn ping_is_answered_inline_and_still_requires_auth() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        let send = |request: &str| -> String {
            let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
            stream.write_all(request.as_bytes()).expect("write");
            let mut response = String::new();
            stream.read_to_string(&mut response).expect("read");
            response
        };

        let body = r#"{"action":"ping","params":{}}"#;
        assert!(send(&format!(
            "POST /node/call HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{}",
            body.len(),
            body
        ))
        .starts_with("HTTP/1.1 401"));

        let response = send(&format!(
            "POST /node/call HTTP/1.1\r\nHost: 127.0.0.1\r\nX-SW-Auth: {}\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{}",
            digest,
            body.len(),
            body
        ));
        assert!(response.starts_with("HTTP/1.1 200"), "响应: {response}");
        assert!(response.contains("\"pong\":true"), "响应: {response}");
    }

    // ── gzip 响应压缩 ────────────────────────────────────────────────────────

    #[test]
    fn accept_encoding_tokens_parsed_correctly() {
        assert!(accepts_gzip("gzip"));
        assert!(accepts_gzip("GZIP"));
        assert!(accepts_gzip("  gzip , deflate"));
        assert!(accepts_gzip("deflate, gzip;q=0.5"));
        assert!(accepts_gzip("gzip;x=1")); // 解析不出的权重按接受处理
        assert!(!accepts_gzip("deflate, br"));
        assert!(!accepts_gzip(""));
        // 明确拒绝，和「客户端没提」不是一回事
        assert!(!accepts_gzip("gzip;q=0"));
        assert!(!accepts_gzip("gzip;q=0.0"));
        // 不认通配：要不要压缩由客户端显式声明 gzip 决定
        assert!(!accepts_gzip("*"));
    }

    /// 走真实的 `write_json_response` 写回，收端按原始字节读（gzip 体过不了 `read_to_string`）
    fn round_trip(body: &str, accept_gzip: bool) -> Vec<u8> {
        use std::io::Read;
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let body_owned = body.to_string();
        let server = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().expect("accept");
            write_json_response(&mut stream, 200, &body_owned, accept_gzip).expect("write");
        });

        let mut client = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
        let mut raw = Vec::new();
        client.read_to_end(&mut raw).expect("read");
        server.join().expect("server 线程");
        raw
    }

    /// 拆成 (头部小写文本, body, gzip 解压后的 body)
    fn split_response(raw: &[u8]) -> (String, Vec<u8>, Vec<u8>) {
        let split_at = raw
            .windows(4)
            .position(|w| w == b"\r\n\r\n")
            .expect("响应应含头尾分隔");
        let head = String::from_utf8_lossy(&raw[..split_at]).to_ascii_lowercase();
        let body = raw[split_at + 4..].to_vec();
        use std::io::Read;
        let mut plain = Vec::new();
        flate2::read::GzDecoder::new(&body[..])
            .read_to_end(&mut plain)
            .ok();
        (head, body, plain)
    }

    /// 与真实集合列表同数量级的样本（3226 条 ≈ 1.6MB），刻意做成每条不同的内容，
    /// 免得全同的字符串把压缩比刷成虚高。
    fn sample_json_body() -> String {
        (0..30_000)
            .map(|i| {
                format!(
                    "[\"media_collection_{i:016x}\",\"素材整理 {i}\",{}]",
                    1759000000 + i
                )
            })
            .collect::<String>()
    }

    #[test]
    fn large_json_response_is_gzipped_when_accepted() {
        let body = sample_json_body();
        let (head, body_bytes, plain) = split_response(&round_trip(&body, true));

        assert!(head.contains("content-encoding: gzip"), "头部: {head}");
        assert!(head.contains("vary: accept-encoding"), "头部: {head}");
        let declared: usize = head
            .lines()
            .find(|l| l.starts_with("content-length:"))
            .unwrap()
            .split(':')
            .nth(1)
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        // 长度必须按压缩后的实际字节声明，声明错了客户端会挂在读上
        assert_eq!(declared, body_bytes.len());
        assert_eq!(plain.len(), body.len(), "解压后应与原文等长");
        assert_eq!(String::from_utf8(plain).unwrap(), body);
        assert!(body_bytes.len() * 2 < body.len(), "压缩没生效，收益不成立");
    }

    #[test]
    fn small_or_non_accepting_client_gets_plain_json() {
        let big_body = sample_json_body();

        // 客户端没声明 gzip（例如 Rust 侧 reqwest 未开 gzip 特性）→ 明文，且能正常解析
        let (head, body_bytes, _) = split_response(&round_trip(&big_body, false));
        assert!(!head.contains("content-encoding"), "头部: {head}");
        assert_eq!(String::from_utf8(body_bytes).unwrap(), big_body);

        // 明文小响应（ping/探测那一路）低于阈值 → 不压缩，快速返回
        let small = r#"{"success":true,"data":{"pong":true}}"#;
        let (head, body_bytes, _) = split_response(&round_trip(small, true));
        assert!(!head.contains("content-encoding"), "头部: {head}");
        assert_eq!(String::from_utf8(body_bytes).unwrap(), small);
    }

    /// 端到端：从真实 socket 发一份带 `Accept-Encoding` 的请求头，走完整的
    /// 头解析 + `/node/call` 路由，确认压缩是加在业务响应上的。
    /// 上面那两条用例直接调 `write_json_response`，绕过了头解析和路由，
    /// 所以「部署后实测没压缩」这一路它们覆盖不到。
    #[test]
    fn node_call_compresses_business_response_end_to_end() {
        use std::io::{Read, Write};
        use std::net::{TcpListener, TcpStream};

        // 用 list_directories 当大块响应来源：不碰数据库，体积靠造目录控制
        let dir = std::env::temp_dir().join("sw_node_gzip_e2e");
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        for i in 0..120 {
            std::fs::create_dir_all(dir.join(format!("素材目录_{i:04}_{}", "x".repeat(40))))
                .unwrap();
        }

        let config = Arc::new(config_with_code("slime-node"));
        let digest = config.auth_code_hash.clone().unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let port = listener.local_addr().unwrap().port();
        let server_cfg = Arc::clone(&config);
        let _server = std::thread::spawn(move || {
            for incoming in listener.incoming() {
                match incoming {
                    Ok(stream) => handle_connection(stream, Arc::clone(&server_cfg)),
                    Err(_) => break,
                }
            }
        });

        let body = format!(
            "{{\"action\":\"list_directories\",\"params\":{{\"path\":\"{}\"}}}}",
            dir.display()
        );
        let send = |accept_encoding: &str| -> Vec<u8> {
            let mut stream = TcpStream::connect(format!("127.0.0.1:{port}")).expect("connect");
            let request = format!(
                "POST /node/call HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nX-SW-Auth: {digest}\r\n{accept_encoding}Content-Length: {}\r\n\r\n{body}",
                body.len()
            );
            stream.write_all(request.as_bytes()).expect("write");
            let mut raw = Vec::new();
            stream.read_to_end(&mut raw).expect("read");
            raw
        };

        // 先取明文：既是对照基线，也用来确认样本确实过了压缩阈值
        let (plain_head, plain_body, _) = split_response(&send(""));
        assert!(plain_head.starts_with("http/1.1 200"), "头部: {plain_head}");
        assert!(
            !plain_head.contains("content-encoding"),
            "头部: {plain_head}"
        );
        assert!(
            plain_body.len() >= GZIP_MIN_BODY_BYTES,
            "样本 {}B 低于阈值，本用例证明不了任何事",
            plain_body.len()
        );

        // dart:io / Dio 实际发的是这种带空格、多 token 的值
        let (gz_head, gz_body, gz_plain) =
            split_response(&send("Accept-Encoding: gzip, deflate, br\r\n"));
        assert!(gz_head.starts_with("http/1.1 200"), "头部: {gz_head}");
        assert!(
            gz_head.contains("content-encoding: gzip"),
            "头部: {gz_head}"
        );
        assert!(gz_head.contains("vary: accept-encoding"), "头部: {gz_head}");
        assert_eq!(gz_plain, plain_body, "解压结果应与明文响应逐字节一致");
        assert!(
            gz_body.len() * 2 < plain_body.len(),
            "压缩比不成立: gz={} plain={}",
            gz_body.len(),
            plain_body.len()
        );

        // 明确拒绝压缩的客户端必须拿明文（老节点/其它语言客户端不受影响）
        let (reject_head, reject_body, _) = split_response(&send("Accept-Encoding: gzip;q=0\r\n"));
        assert!(
            !reject_head.contains("content-encoding"),
            "头部: {reject_head}"
        );
        assert_eq!(reject_body, plain_body);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
