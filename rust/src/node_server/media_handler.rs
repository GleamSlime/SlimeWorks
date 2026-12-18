use hyper::{Body, Request, Response, StatusCode};
use media_collection::api as media_api;
use std::collections::HashSet;
use std::convert::Infallible;
use std::fs;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{LazyLock, Mutex};
use std::time::Instant;

/// 视频/音频流式传输的单次切片上限（2MB）
const VIDEO_CHUNK_SIZE: u64 = 2 * 1024 * 1024;

/// 节点端缩略图生成统计（供客户端轮询展示生成进度）。
static THUMB_TOTAL: AtomicU64 = AtomicU64::new(0);
static THUMB_COMPLETED: AtomicU64 = AtomicU64::new(0);

/// 返回节点端缩略图生成进度 (已开始总数, 已完成数)。
pub fn thumb_generation_progress() -> (u64, u64) {
    (
        THUMB_TOTAL.load(Ordering::Relaxed),
        THUMB_COMPLETED.load(Ordering::Relaxed),
    )
}

/// 按需生成节点缩略图：只走内存缓存（1 小时 TTL），不落盘、不污染本地邻近缓存。
///
/// 不计入批量进度：浏览时每个封面请求都会走到这里，若一并计数，
/// 客户端状态栏会长期显示「节点封面生成中」且数字只增不减。
fn generate_thumbnail_bytes_on_demand(file_path: &str, width: u32) -> Option<Vec<u8>> {
    media_api::generate_thumbnail_bytes(file_path.to_string(), width)
}

/// 开始一批批量生成任务：上一批已全部完成时先清零，再累加本批总数。
///
/// 节点进度计数器是进程级累计值；不复位的话客户端看到的永远是
/// 「已完成数与历史总数的比例」，比如新一批 10 个任务却显示 400/500。
fn begin_bulk_batch(count: u64) {
    static BATCH_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = BATCH_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let completed = THUMB_COMPLETED.load(Ordering::Relaxed);
    let total = THUMB_TOTAL.load(Ordering::Relaxed);
    if completed >= total {
        THUMB_TOTAL.store(0, Ordering::Relaxed);
        THUMB_COMPLETED.store(0, Ordering::Relaxed);
    }
    THUMB_TOTAL.fetch_add(count, Ordering::Relaxed);
}

/// 后台为一批媒体文件生成缩略图并计入进度统计（导入后全量生成用）。
///
/// [width] 必须与客户端封面请求的实际宽度一致：内存缓存 key 含宽度，
/// 预热用别的宽度会导致客户端请求仍然未命中、只能现场重新生成。
///
/// 并发度取 CPU 逻辑核数：缩略图生成是 CPU 密集（解码+缩放）而非纯 IO 等待，
/// 单线程串行时 N 张图的总耗时就是 N 倍。ffmpeg 子进程另有全局信号量限流，
/// 因此并行的是「常规位图的纯 Rust 缩放」这条大头路径。
pub fn spawn_bulk_thumbnail_generation(files: Vec<String>, width: u32) {
    // 原图档（width=0）无需预生成；空列表直接返回，不白起线程、不动计数器
    if files.is_empty() || width == 0 {
        return;
    }
    begin_bulk_batch(files.len() as u64);

    let workers = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(4)
        .min(files.len());
    let pending = std::sync::Arc::new(std::sync::Mutex::new(
        files.into_iter().collect::<std::collections::VecDeque<String>>(),
    ));

    // 保持原有的「立即返回、后台跑完」语义：scope 会等待 worker 结束，
    // 因此整块并行放到一个后台线程里执行。
    std::thread::spawn(move || {
        std::thread::scope(|scope| {
            for _ in 0..workers {
                let pending = std::sync::Arc::clone(&pending);
                scope.spawn(move || loop {
                    // 每个 worker 取一个再做，避免静态切片在文件耗时不均时出现长尾
                    let Some(file_path) =
                        pending.lock().unwrap_or_else(|e| e.into_inner()).pop_back()
                    else {
                        break;
                    };
                    media_api::generate_thumbnail_bytes(file_path, width);
                    THUMB_COMPLETED.fetch_add(1, Ordering::Relaxed);
                });
            }
        });
    });
}

#[path = "media_path.rs"]
mod media_path;
pub use media_path::*;

/// 处理媒体文件请求 GET /node/media
pub async fn handle_media_request(req: Request<Body>) -> Result<Response<Body>, Infallible> {
    let query = req.uri().query().unwrap_or("");
    let params: std::collections::HashMap<String, String> =
        url::form_urlencoded::parse(query.as_bytes())
            .into_owned()
            .collect();

    let file_path = match resolve_media_param_path(&params) {
        Ok(path) => path,
        Err(e) => {
            let status = match e {
                MediaPathError::Missing | MediaPathError::Invalid => StatusCode::BAD_REQUEST,
                MediaPathError::NotFound => StatusCode::NOT_FOUND,
                MediaPathError::Denied => StatusCode::FORBIDDEN,
                MediaPathError::UnsupportedType => StatusCode::UNSUPPORTED_MEDIA_TYPE,
            };
            return Ok(error_plain(status, &e.message()));
        }
    };

    let roots = super::path_guard::read_roots();
    let path = match validate_media_path(&file_path, &roots) {
        Ok(p) => p,
        Err(e) => {
            let status = match e {
                MediaPathError::Missing | MediaPathError::Invalid => StatusCode::BAD_REQUEST,
                MediaPathError::NotFound => StatusCode::NOT_FOUND,
                MediaPathError::Denied => StatusCode::FORBIDDEN,
                MediaPathError::UnsupportedType => StatusCode::UNSUPPORTED_MEDIA_TYPE,
            };
            return Ok(error_plain(status, &e.message()));
        }
    };

    let metadata = match fs::metadata(&path) {
        Ok(m) => m,
        Err(_) => {
            return Ok(error_plain(
                StatusCode::INTERNAL_SERVER_ERROR,
                "cannot read file metadata",
            ));
        }
    };

    let total_length = metadata.len();
    let content_type = guess_media_content_type(&file_path);

    // 检查是否需要缩略图
    let requested_width = params.get("width").and_then(|s| s.parse::<u32>().ok());
    let is_cover_mode = params.get("mode").map(|m| m == "cover").unwrap_or(false);

    // 检查 Range 请求头
    let range_header = req
        .headers()
        .get("range")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_string());
    let is_range_request = range_header.is_some();

    // 如果是图片或封面请求且不是 Range 请求，尝试返回缩略图
    if !is_range_request && (is_image_file(&file_path) || (is_cover_mode && is_av_file(&file_path)))
    {
        let final_width = requested_width.unwrap_or(if is_cover_mode { 240 } else { 0 });
        if final_width > 0 {
            return serve_resized_cover(&file_path, final_width).await;
        }
    }

    // 处理 Range 请求（视频/音频流式切片）
    if let Some(ref range) = range_header {
        return serve_range_request(
            &path,
            range,
            total_length,
            &content_type,
            is_video_file(&file_path) || is_audio_file(&file_path),
        )
        .await;
    }

    // 视频/音频的普通 GET 必须是完整 200：206 只能用于响应 Range 请求。
    // 用 tokio 文件流按块发送，不能为了修正状态码把整部电影读进内存。
    if is_video_file(&file_path) || is_audio_file(&file_path) {
        let file = match tokio::fs::File::open(&path).await {
            Ok(file) => file,
            Err(_) => {
                return Ok(error_plain(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "failed to open file",
                ));
            }
        };
        let stream = tokio_util::io::ReaderStream::with_capacity(file, 256 * 1024);
        return Ok(Response::builder()
            .status(StatusCode::OK)
            .header("Content-Type", &content_type)
            .header("Content-Length", total_length.to_string())
            .header("Accept-Ranges", "bytes")
            .body(Body::wrap_stream(stream))
            .unwrap());
    }

    // 图片/普通文件：在后台线程异步读取，避免阻塞 tokio worker，并限制单次内存读取上限
    if total_length > MAX_DIRECT_READ_BYTES {
        return Ok(error_plain(
            StatusCode::PAYLOAD_TOO_LARGE,
            "file too large for direct read, please use range request",
        ));
    }
    let path_buf = path.to_path_buf();
    let read_result = tokio::task::spawn_blocking(move || fs::read(&path_buf))
        .await
        .unwrap_or_else(|e| Err(std::io::Error::new(std::io::ErrorKind::Other, e)));

    match read_result {
        Ok(bytes) => Ok(Response::builder()
            .status(StatusCode::OK)
            .header("Content-Type", &content_type)
            .header("Content-Length", total_length.to_string())
            .header("Accept-Ranges", "bytes")
            .body(Body::from(bytes))
            .unwrap()),
        Err(_) => Ok(error_plain(
            StatusCode::INTERNAL_SERVER_ERROR,
            "failed to read file",
        )),
    }
}

/// 服务缩略图
async fn serve_resized_cover(file_path: &str, width: u32) -> Result<Response<Body>, Infallible> {
    // 同 handle_media_query：生成与读取都阻塞，移入 spawn_blocking 以免占住 worker
    let file_path = file_path.to_string();
    let result = tokio::task::spawn_blocking(move || {
        read_cover_bytes_blocking(&file_path, width)
    })
    .await
    .unwrap_or(None);

    match result {
        Some((bytes, content_type)) => Ok(Response::builder()
            .status(StatusCode::OK)
            .header("Content-Type", content_type)
            .header("Content-Length", bytes.len().to_string())
            .body(Body::from(bytes))
            .unwrap()),
        None => Ok(error_plain(StatusCode::NOT_FOUND, "no cover available")),
    }
}

/// 读取（必要时生成）封面缩略图字节。返回 None 表示音视频无内嵌封面。
fn read_cover_bytes_blocking(file_path: &str, width: u32) -> Option<(Vec<u8>, String)> {
    // 节点服务期缩略图只走内存缓存（1 小时 TTL），不写资源旁邻近缓存，避免污染本地资源缩略图
    if let Some(bytes) = generate_thumbnail_bytes_on_demand(file_path, width) {
        return Some((bytes, "image/jpeg".to_string()));
    }

    // 如果是音频/视频文件且无法生成封面，返回 404
    if is_av_file(file_path) {
        return None;
    }

    // 对于图片文件，回退到原图
    fs::read(file_path)
        .ok()
        .map(|bytes| (bytes, guess_media_content_type(file_path)))
}

/// Range 头解析用正则，只编译一次。
/// 原先 `Regex::new` 写在每个媒体请求的处理路径上，模式编译+堆分配是纯浪费。
static RANGE_RE: std::sync::OnceLock<regex::Regex> = std::sync::OnceLock::new();

fn range_regex() -> &'static regex::Regex {
    RANGE_RE.get_or_init(|| {
        regex::Regex::new(r"bytes=(\d*)-(\d*)").expect("固定的 Range 正则应可编译")
    })
}

/// 把请求的 `[start, requested_end]` 裁剪到文件实际范围内，并套用单次传输上限。
///
/// 关键是不变式 `start <= capped_end`：两个调用方都用 `capped_end - start + 1`
/// 求长度，起点越界时这个 u64 减法会回绕成天文数字（release 下变成超大分配、
/// debug 下直接 panic），远程反复触发即可拖垮服务。
fn clamp_range(
    start: u64,
    requested_end: u64,
    total_length: u64,
    limit_chunk: bool,
) -> (u64, u64) {
    let bounded_end = requested_end.min(total_length.saturating_sub(1));
    let start = start.min(bounded_end);
    let capped_end = if limit_chunk {
        bounded_end.min(start.saturating_add(VIDEO_CHUNK_SIZE - 1))
    } else {
        bounded_end
    };
    (start, capped_end)
}

/// 解析 `Range: bytes=start-end` 并裁剪；格式不合法时返回 None。
fn resolve_range(
    range: &str,
    total_length: u64,
    limit_chunk: bool,
) -> Option<(u64, u64)> {
    if total_length == 0 {
        // 空文件由调用方走既有的 200 + Content-Length: 0 分支，避免 total-1 下溢。
        return Some((0, 0));
    }
    let captures = range_regex().captures(range)?;
    let first = captures.get(1)?.as_str();
    let last = captures.get(2)?.as_str();

    // RFC 7233 suffix-range：bytes=-N 表示最后 N 字节。
    // N=0 或空文件没有可返回的内容；不能回退成 bytes=0- 从头发送。
    if first.is_empty() {
        let suffix_length: u64 = last.parse().ok()?;
        if suffix_length == 0 {
            return None;
        }
        let bounded_suffix = if limit_chunk {
            suffix_length.min(VIDEO_CHUNK_SIZE)
        } else {
            suffix_length
        };
        let start = total_length.saturating_sub(bounded_suffix);
        return Some(clamp_range(
            start,
            total_length - 1,
            total_length,
            limit_chunk,
        ));
    }

    let start: u64 = first.parse().ok()?;
    let requested_end: u64 = if last.is_empty() {
        total_length - 1
    } else {
        last.parse().ok()?
    };
    Some(clamp_range(start, requested_end, total_length, limit_chunk))
}

/// 处理 Range 请求：使用文件 seek 只读取所需字节范围，避免将整个大文件载入内存。
/// 非音视频限制单次响应体积；音视频严格遵守请求区间并分块流式发送，
/// 不能截断开放区间后仍返回与实际长度不符的 206。
async fn serve_range_request(
    path: &Path,
    range: &str,
    total_length: u64,
    content_type: &str,
    is_av: bool,
) -> Result<Response<Body>, Infallible> {
    use std::io::{Read, Seek, SeekFrom};

    // 解析 Range: bytes=start-end
    // 非 AV 的切片上限必须保留：vec![0u8; range_length] 按请求长度直接分配，
    // 不限长会让一个 Range 请求把 10GB 文件整块拉进内存。AV 走文件流，
    // 可以按播放器请求返回完整区间，不需要这个内存保护上限。
    let limit_chunk = !is_av;
    if let Some((start, capped_end)) = resolve_range(range, total_length, limit_chunk) {
        let range_length = capped_end - start + 1;
        let builder = Response::builder()
            .status(StatusCode::PARTIAL_CONTENT)
            .header("Content-Type", content_type)
            .header("Content-Length", range_length.to_string())
            .header(
                "Content-Range",
                format!("bytes {}-{}/{}", start, capped_end, total_length),
            )
            .header("Accept-Ranges", "bytes");

        if is_av {
            // AVPlayer 的 bytes=start- 会一直请求到 EOF，不能再按 2MiB 截断。
            // 长响应必须流式发送，不能为遵守 Range 把整部电影读进内存。
            use tokio::io::{AsyncReadExt, AsyncSeekExt};
            let mut file = match tokio::fs::File::open(path).await {
                Ok(f) => f,
                Err(_) => {
                    return Ok(error_plain(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        "failed to open file",
                    ));
                }
            };
            if file.seek(SeekFrom::Start(start)).await.is_err() {
                return Ok(error_plain(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "failed to seek in file",
                ));
            }
            let stream = tokio_util::io::ReaderStream::with_capacity(
                file.take(range_length),
                256 * 1024,
            );
            return Ok(builder.body(Body::wrap_stream(stream)).unwrap());
        }

        let range_length = range_length as usize;
        // 非 AV 的 Range 已由 limit_chunk 限制在 2MiB 内，可以继续使用同步读。
        let mut file = match fs::File::open(path) {
            Ok(f) => f,
            Err(_) => {
                return Ok(error_plain(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "failed to open file",
                ));
            }
        };

        if file.seek(SeekFrom::Start(start)).is_err() {
            return Ok(error_plain(
                StatusCode::INTERNAL_SERVER_ERROR,
                "failed to seek in file",
            ));
        }

        let mut buffer = vec![0u8; range_length];
        if file.read_exact(&mut buffer).is_err() {
            return Ok(error_plain(
                StatusCode::INTERNAL_SERVER_ERROR,
                "failed to read file range",
            ));
        }

        Ok(builder.body(Body::from(buffer)).unwrap())
    } else {
        Ok(error_plain(StatusCode::BAD_REQUEST, "invalid range header"))
    }
}

/// 创建纯文本错误响应
fn error_plain(status: StatusCode, message: &str) -> Response<Body> {
    Response::builder()
        .status(status)
        .header("Content-Type", "text/plain; charset=utf-8")
        .body(Body::from(message.to_string()))
        .unwrap()
}

#[path = "media_types.rs"]
mod media_types;
pub use media_types::*;

/// 简单媒体请求处理器（不依赖 hyper Request）。
/// query 为 URL query string，例如 "path=/foo.jpg&width=240"。
/// 返回原始字节或错误字符串。
pub async fn handle_media_query(query: &str) -> Result<Vec<u8>, String> {
    let params: std::collections::HashMap<String, String> =
        url::form_urlencoded::parse(query.as_bytes())
            .into_owned()
            .collect();

    let file_path = resolve_media_param_path(&params).map_err(|e| e.message())?;

    let requested_width = params.get("width").and_then(|s| s.parse::<u32>().ok());
    let is_cover_mode = params.get("mode").map(|m| m == "cover").unwrap_or(false);

    // stat + 缩略图生成（解码/缩放，内部还要同步等待 ffmpeg 子进程）+ 文件读取
    // 全是阻塞操作。跑在 runtime worker 上会让本可并发的其它请求排队等待，
    // 因此整体移入 spawn_blocking。
    tokio::task::spawn_blocking(move || {
        handle_media_query_blocking(&file_path, requested_width, is_cover_mode)
    })
    .await
    .map_err(|e| format!("媒体任务 join 失败: {}", e))?
}

fn handle_media_query_blocking(
    file_path: &str,
    requested_width: Option<u32>,
    is_cover_mode: bool,
) -> Result<Vec<u8>, String> {
    // 生产路径的入口校验：与 hyper 分支共用同一个判定函数。
    // 历史上这段逻辑只写在 hyper 分支，而真实请求走的是这里，
    // 等于「校验写在没人走的路上」——详见 validate_media_path 的注释。
    let roots = super::path_guard::read_roots();
    let path = validate_media_path(file_path, &roots).map_err(|e| e.message())?;

    if is_cover_mode || is_image_file(file_path) {
        let width = requested_width.unwrap_or(if is_cover_mode { 240 } else { 0 });
        if width > 0 {
            // 节点服务期缩略图只走内存缓存，不落盘、不污染本地邻近缓存
            if let Some(bytes) = generate_thumbnail_bytes_on_demand(file_path, width) {
                return Ok(bytes);
            }
        }
        if is_av_file(file_path) {
            return Err("no cover available".to_string());
        }
    }

    // 回退读原图前先卡体积：整文件读进内存是这条路径唯一的无界分配点。
    // 超限交给调用方回 413（mod.rs 按错误文案前缀分流），
    // 与 hyper 分支的 MAX_DIRECT_READ_BYTES 保持同一个阈值。
    let file_size = std::fs::metadata(&path)
        .map_err(|e| format!("metadata error: {}", e))?
        .len();
    if file_size > MAX_DIRECT_READ_BYTES {
        return Err(payload_too_large_message(file_size));
    }

    std::fs::read(&path).map_err(|e| format!("read file failed: {}", e))
}

/// 内部整文件读取的体积上限（50 MiB）。
///
/// 这条路径是「不带 width 的图片/普通文件直读」，超限后不回退到整读，
/// 而是让调用方回 413 提示改用缩略图或 Range。50 MiB 的依据：
/// 走这条路径的是原图预览（最大一般是相机 RAW 转出的 30 MiB 级 JPG/PNG），
/// 再大的文件客户端本就该带 width 参数走缩略图分支。
const MAX_DIRECT_READ_BYTES: u64 = 50 * 1024 * 1024;

/// 体积超限的错误文案前缀。
///
/// `mod.rs` 靠它把错误映射成 413 而不是 404：字符串错误在两个进程内模块之间
/// 流转，只能靠前缀区分语义，改前缀时两处必须同改（有测试钉住）。
const PAYLOAD_TOO_LARGE_PREFIX: &str = "payload too large";

fn payload_too_large_message(size: u64) -> String {
    format!(
        "{}: {} bytes exceeds limit {} bytes",
        PAYLOAD_TOO_LARGE_PREFIX, size, MAX_DIRECT_READ_BYTES
    )
}

/// 错误文案是否属于「体积超限」。
pub fn is_payload_too_large_error(message: &str) -> bool {
    message.starts_with(PAYLOAD_TOO_LARGE_PREFIX)
}

/// 判断文件路径是否为图片（公开，供 mod.rs 调用）。
pub fn is_image_path(path: &str) -> bool {
    is_image_file(path)
}

/// 流式媒体响应：已完成路径/Range 校验与文件打开，调用方先把响应头写出去，
/// 再用 [MediaStream::write_to] 分块发送文件内容。
///
/// 为什么不再整块读入 `Vec<u8>`：单次 Range 最大 2MiB，旧实现必须先把这 2MiB
/// 读完才写响应头。机械盘/网络盘或多连接并发时，首字节会被一次完整 IO 延迟；
/// 而且每个连接都额外持有一份 2MiB 缓冲。分块 64KiB 写出后，首字节更快，
/// 内存占用也与连接数无关。
pub struct MediaStream {
    file: fs::File,
    remaining: u64,
    status: &'static str,
    headers: Vec<(String, String)>,
}

impl MediaStream {
    pub fn status_line(&self) -> &'static str {
        self.status
    }

    pub fn headers(&self) -> &[(String, String)] {
        &self.headers
    }

    pub fn length(&self) -> u64 {
        self.remaining
    }

    /// 分块复制到 writer。
    ///
    /// `deadline` 是整个响应的总发送时限（不是单次 write 的超时）：
    /// `set_write_timeout` 只约束「一次 write 阻塞多久」，对端每次只读几个字节时，
    /// 每次 write 都能在超时前完成，连接仍可能被长期占用。总时限到点立即返回
    /// `TimedOut`，避免 trickle 客户端把 128 个连接上限慢慢吃光。
    pub fn write_to<W: std::io::Write>(
        mut self,
        writer: &mut W,
        deadline: Option<Instant>,
    ) -> std::io::Result<u64> {
        use std::io::Read;
        let mut buf = [0u8; 64 * 1024];
        let mut sent = 0u64;
        while self.remaining > 0 {
            if let Some(deadline) = deadline {
                if Instant::now() >= deadline {
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::TimedOut,
                        "媒体响应超过总发送时限",
                    ));
                }
            }
            let want = (self.remaining as usize).min(buf.len());
            self.file.read_exact(&mut buf[..want])?;
            writer.write_all(&buf[..want])?;
            self.remaining -= want as u64;
            sent += want as u64;
        }
        writer.flush()?;
        Ok(sent)
    }
}

/// 准备一次原生 TCP 媒体请求（校验路径、解析 Range、打开并 seek 文件）。
///
/// 路径校验与错误文案必须与 [serve_media_file_with_range] 完全一致，
/// 调用方按返回的错误字符串映射 403/404/500。
pub fn prepare_media_file(file_path: &str, range: Option<&str>) -> Result<MediaStream, String> {
    use std::io::{Seek, SeekFrom};

    let roots = super::path_guard::read_roots();
    let path = validate_media_path(file_path, &roots).map_err(|e| e.message())?;
    let metadata = std::fs::metadata(&path).map_err(|e| format!("metadata error: {}", e))?;
    let total_length = metadata.len();
    let content_type = guess_media_content_type(file_path);

    // 0 字节文件（空字幕/空附件是常见情形）必须提前回 200 + Content-Length: 0。
    if total_length == 0 {
        let headers = vec![
            ("Content-Type".to_string(), content_type),
            ("Content-Length".to_string(), "0".to_string()),
            ("Accept-Ranges".to_string(), "bytes".to_string()),
        ];
        return Ok(MediaStream {
            file: std::fs::File::open(&path)
                .map_err(|e| format!("open file failed: {}", e))?,
            remaining: 0,
            status: "200 OK",
            headers,
        });
    }

    // 音视频按请求区间流式发送；非音视频保留单次 2MiB 上限，避免整块分配。
    let is_av = is_video_file(file_path) || is_audio_file(file_path);
    let (start, capped_end) = match range {
        // 非 AV 不限长时一个 Range 请求即可让节点按 10GB 级分配内存（远程 OOM）。
        Some(range_str) => resolve_range(range_str, total_length, !is_av)
            .ok_or_else(|| "invalid range header".to_string())?,
        // 无 Range 时的分档：
        // - 音视频：返回完整文件。历史上这里只回首个切片并搭配 206，
        //   严格播放器会认为响应异常；完整传输仍按块读写，不整片载入内存；
        // - 其它文件（字幕、文档、小图）：**整份给完**。历史上这里不分档，
        //   一律截到 2 MB，结果超过 2 MB 的非音视频文件被静默截断——
        //   客户端拿到的是一份残缺文件却仍然 206，属于静默数据损坏。
        //   但整读必须先卡 MAX_DIRECT_READ_BYTES（与 hyper 分支同阈值），
        //   超限回 413 让客户端改用 Range 分片拉取，而不是按文件全长分配。
        None if is_av => (0, total_length - 1),
        None => {
            if total_length > MAX_DIRECT_READ_BYTES {
                return Err(payload_too_large_message(total_length));
            }
            (0, total_length.saturating_sub(1))
        }
    };
    let range_length = capped_end - start + 1;

    let mut file = std::fs::File::open(&path).map_err(|e| format!("open file failed: {}", e))?;
    file.seek(SeekFrom::Start(start))
        .map_err(|e| format!("seek failed: {}", e))?;

    // 没有 Range 时一律是完整 200（音视频也一样）；206 + Content-Range
    // 只属于真实的范围请求。普通 GET 若收到 206，严格的播放器会认为响应异常。
    let is_range = range.is_some();
    let status = if is_range {
        "206 Partial Content"
    } else {
        "200 OK"
    };
    let mut headers = vec![
        ("Content-Type".to_string(), content_type),
        ("Content-Length".to_string(), range_length.to_string()),
        ("Accept-Ranges".to_string(), "bytes".to_string()),
    ];
    if is_range {
        headers.push((
            "Content-Range".to_string(),
            format!("bytes {}-{}/{}", start, capped_end, total_length),
        ));
    }
    Ok(MediaStream {
        file,
        remaining: range_length,
        status,
        headers,
    })
}

/// 支持 Range 请求的文件服务（供无 hyper 的原生 TCP 服务器与测试使用）。
/// 返回 (状态行, 头部 key-value 列表, 响应体字节)。
/// 单次最大返回 VIDEO_CHUNK_SIZE，视频播放器通过多次 Range 请求流式拉取。
pub fn serve_media_file_with_range(
    file_path: &str,
    range: Option<&str>,
) -> Result<(String, Vec<(String, String)>, Vec<u8>), String> {
    let stream = prepare_media_file(file_path, range)?;
    let status = stream.status_line().to_string();
    let headers = stream.headers().to_vec();
    let mut body = Vec::with_capacity(stream.length() as usize);
    stream
        .write_to(&mut body, None)
        .map_err(|e| format!("read failed: {}", e))?;
    Ok((status, headers, body))
}

#[cfg(test)]
#[path = "media_handler_test_support.rs"]
mod test_support;
#[cfg(test)]
#[path = "media_handler_tests.rs"]
mod tests;
#[cfg(test)]
#[path = "media_handler_faststart_tests.rs"]
mod faststart_tests;

#[path = "media_faststart.rs"]
mod media_faststart;
pub use media_faststart::*;
