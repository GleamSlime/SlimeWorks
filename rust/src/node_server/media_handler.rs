use hyper::{Body, Request, Response, StatusCode};
use media_collection::api as media_api;
use std::collections::HashSet;
use std::convert::Infallible;
use std::fs;
use std::path::{Path, PathBuf};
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

/// 媒体路径校验的失败类别。
///
/// 只给语义、不绑状态码：两个调用方对状态码的映射不同——
/// hyper 分支能直接回 400/404，原生 TCP 分支只能返回错误字符串再由
/// `mod.rs` 拼响应，所以判定逻辑放在这里共用，映射各自处理。
#[derive(Debug, PartialEq, Eq)]
pub enum MediaPathError {
    /// 缺 `path` 参数
    Missing,
    /// 含 NUL 或不是绝对路径
    Invalid,
    /// 路径不存在，或存在但不是普通文件
    NotFound,
    /// 存在，但不在节点登记的库目录之内
    Denied,
}

impl MediaPathError {
    pub fn message(&self) -> String {
        match self {
            MediaPathError::Missing => "missing path".to_string(),
            MediaPathError::Invalid => "path must be absolute without NUL".to_string(),
            MediaPathError::NotFound => "file not found".to_string(),
            MediaPathError::Denied => OUTSIDE_ROOTS_MESSAGE.to_string(),
        }
    }
}

/// 「路径落在库外」的错误文案。
///
/// 原生 TCP 分支只拿得到错误字符串，`mod.rs` 靠这个常量把它映射成 403：
/// 越界是**节点主动拒绝**，和「文件不存在」的 404 混成一个码，客户端就会
/// 对着一堆本可成功的请求做无意义的重试与降级。
const OUTSIDE_ROOTS_MESSAGE: &str = "path is outside the registered library roots";

/// 错误文案是否属于「路径越界」。
pub fn is_outside_roots_error(message: &str) -> bool {
    message == OUTSIDE_ROOTS_MESSAGE
}

/// 媒体路径的唯一校验口。
///
/// **为什么必须共用**：这段逻辑原先只写在 hyper 分支
/// （`handle_media_request`）里，而生产跑的是原生 TCP 分支
/// （`handle_media_query_blocking`）——两套实现各写一份的结果就是
/// 「修在了没人走的路上，真在跑的路径照样不校验」。
///
/// 四道检查缺一不可：
/// 1. NUL——`Path::new` 收 NUL 后到系统调用才报错，报错位置更靠近 IO 层，
///    不利于回一个干净 400；
/// 2. 绝对路径——相对路径会按节点进程的 CWD 解析，等于让调用方借节点的工作目录
///    猜文件位置；
/// 3. 落在库目录内——授权码只回答「你是谁」，不回答「你能碰哪些路径」。
///    缺这一条时拿到授权码等于能读走节点机器上的任意文件（`~/.ssh/id_rsa`）；
/// 4. 存在且是普通文件——目录也能通过 `exists()`，但后续 `fs::read` 会失败，
///    提前判掉能让错误语义准确（404 而不是 500）。
///
/// 返回 canonical 路径：后续 IO 走它，调用方不必再担心 `..`/软链被改写。
/// `roots` 由调用方从 `path_guard::read_roots()` 取一次快照传入，让同一请求内
/// 的多次判定口径一致，也让单测能注入目录而不必造全局状态。
pub fn validate_media_path(raw: &str, roots: &[PathBuf]) -> Result<PathBuf, MediaPathError> {
    if raw.is_empty() {
        return Err(MediaPathError::Missing);
    }
    if raw.contains('\0') {
        return Err(MediaPathError::Invalid);
    }
    if !Path::new(raw).is_absolute() {
        return Err(MediaPathError::Invalid);
    }
    let real = super::path_guard::resolve_within(raw, roots).map_err(|deny| match deny {
        super::path_guard::PathDeny::Missing => MediaPathError::Missing,
        super::path_guard::PathDeny::Invalid => MediaPathError::Invalid,
        super::path_guard::PathDeny::NotFound => MediaPathError::NotFound,
        super::path_guard::PathDeny::Outside => MediaPathError::Denied,
    })?;
    if !real.is_file() {
        return Err(MediaPathError::NotFound);
    }
    Ok(real)
}

/// 处理媒体文件请求 GET /node/media
pub async fn handle_media_request(req: Request<Body>) -> Result<Response<Body>, Infallible> {
    let query = req.uri().query().unwrap_or("");
    let params: std::collections::HashMap<String, String> =
        url::form_urlencoded::parse(query.as_bytes())
            .into_owned()
            .collect();

    let file_path = params.get("path").cloned().unwrap_or_default();

    let roots = super::path_guard::read_roots();
    let path = match validate_media_path(&file_path, &roots) {
        Ok(p) => p,
        Err(e) => {
            let status = match e {
                MediaPathError::Missing | MediaPathError::Invalid => StatusCode::BAD_REQUEST,
                MediaPathError::NotFound => StatusCode::NOT_FOUND,
                MediaPathError::Denied => StatusCode::FORBIDDEN,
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

/// 判断 MP4/MOV 的 `moov` 是否在 `mdat` 之前（即已 faststart）。
///
/// 为什么这条判定值钱：`moov` 在文件末尾时，播放器必须先跳到文件尾部读索引
/// 才能开始解码。本地读无所谓，但远程访问每一次跳转都是一趟网络往返，
/// 叠加本服务端「一个连接只服务一个请求」（`Connection: close`）的约定，
/// 表现为「打开要等半天、之后播放还断续」。
///
/// 实测同一目录 16 个同编码（h264 High/720p/AAC）的视频，卡顿的 5 个全是
/// `ftyp,free,mdat,moov`，流畅的 11 个全是 `ftyp,moov,...`——与编码无关，
/// 纯粹是容器布局。
///
/// 只看文件头部若干字节的顶层 atom 头，不解码、不整读文件：
/// 遇到 mdat 就说明 moov 在后面（返回 false），遇到 moov 返回 true。
pub fn mp4_is_faststart(path: &Path) -> Option<bool> {
    use std::io::{BufReader, Read, Seek, SeekFrom};
    let file = fs::File::open(path).ok()?;
    let total = file.metadata().ok()?.len();
    let mut reader = BufReader::new(file);
    let mut offset: u64 = 0;
    // 顶层 atom 一般不超过十几个，扫 32 个足够，也防异常文件死循环
    for _ in 0..32 {
        if offset + 8 > total {
            return None;
        }
        reader.seek(SeekFrom::Start(offset)).ok()?;
        let mut header = [0u8; 8];
        reader.read_exact(&mut header).ok()?;
        let size32 = u32::from_be_bytes([header[0], header[1], header[2], header[3]]);
        let kind = &header[4..8];
        let size = match size32 {
            0 => total - offset, // 延伸到文件尾
            1 => {
                // 64 位扩展长度
                let mut ext = [0u8; 8];
                reader.read_exact(&mut ext).ok()?;
                u64::from_be_bytes(ext)
            }
            s => s as u64,
        };
        if size < 8 {
            return None; // 结构损坏，别乱判
        }
        match kind {
            b"moov" => return Some(true),
            b"mdat" => return Some(false),
            _ => {}
        }
        offset = offset.checked_add(size)?;
    }
    None
}

/// 猜测媒体文件的 Content-Type
pub fn guess_media_content_type(path: &str) -> String {
    let lower = path.to_lowercase();
    if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "image/jpeg"
    } else if lower.ends_with(".png") {
        "image/png"
    } else if lower.ends_with(".gif") {
        "image/gif"
    } else if lower.ends_with(".webp") {
        "image/webp"
    } else if lower.ends_with(".bmp") {
        "image/bmp"
    } else if lower.ends_with(".heic") || lower.ends_with(".heif") {
        "image/heic"
    } else if lower.ends_with(".avif") {
        "image/avif"
    } else if lower.ends_with(".mp4") || lower.ends_with(".m4v") {
        "video/mp4"
    } else if lower.ends_with(".mov") {
        "video/quicktime"
    } else if lower.ends_with(".mkv") {
        "video/x-matroska"
    } else if lower.ends_with(".avi") {
        "video/x-msvideo"
    } else if lower.ends_with(".webm") {
        "video/webm"
    } else if lower.ends_with(".mp3") {
        "audio/mpeg"
    } else if lower.ends_with(".flac") {
        "audio/flac"
    } else if lower.ends_with(".m4a") || lower.ends_with(".aac") {
        "audio/mp4"
    } else if lower.ends_with(".ogg") || lower.ends_with(".opus") {
        "audio/ogg"
    } else if lower.ends_with(".wav") {
        "audio/wav"
    } else {
        "application/octet-stream"
    }
    .to_string()
}

/// 判断是否是图片文件
fn is_image_file(path: &str) -> bool {
    const IMAGE_EXTS: [&str; 9] = [
        "jpg", "jpeg", "png", "webp", "bmp", "gif", "heic", "heif", "avif",
    ];
    let lower = path.to_lowercase();
    IMAGE_EXTS.iter().any(|ext| lower.ends_with(ext))
}

/// 判断是否是视频文件
fn is_video_file(path: &str) -> bool {
    const VIDEO_EXTS: [&str; 9] = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "wmv", "flv", "ts",
    ];
    let lower = path.to_lowercase();
    VIDEO_EXTS.iter().any(|ext| lower.ends_with(*ext))
}

/// 判断是否是音频文件
fn is_audio_file(path: &str) -> bool {
    const AUDIO_EXTS: [&str; 11] = [
        "mp3", "flac", "aac", "m4a", "ogg", "opus", "wav", "wma", "ape", "aiff", "alac",
    ];
    let lower = path.to_lowercase();
    AUDIO_EXTS.iter().any(|ext| lower.ends_with(*ext))
}

/// 判断是否是音频/视频文件（统一判断）
fn is_av_file(path: &str) -> bool {
    is_video_file(path) || is_audio_file(path)
}

/// 供发送层判断是否应对长音视频响应套用总发送时限。
pub fn is_av_path(path: &str) -> bool {
    is_av_file(path)
}

/// 简单媒体请求处理器（不依赖 hyper Request）。
/// query 为 URL query string，例如 "path=/foo.jpg&width=240"。
/// 返回原始字节或错误字符串。
pub async fn handle_media_query(query: &str) -> Result<Vec<u8>, String> {
    let params: std::collections::HashMap<String, String> =
        url::form_urlencoded::parse(query.as_bytes())
            .into_owned()
            .collect();

    let file_path = params
        .get("path")
        .filter(|p| !p.is_empty())
        .cloned()
        .ok_or_else(|| "missing path".to_string())?;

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
mod tests {
    use super::*;
    use hyper::{Body, Request};

    /// FASTSTART_INFLIGHT 是进程级全局表，而 cargo 默认多线程并发跑用例。
    /// 凡是要断言「在途计数」的用例都必须拿这把锁串行执行，
    /// 否则别的用例起/停的重封装任务会串进来，计数断言随机飘。
    static INFLIGHT_TEST_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

    fn lock_inflight_serial() -> std::sync::MutexGuard<'static, ()> {
        INFLIGHT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// 构造带唯一后缀的临时媒体目录（与 handlers.rs 测试同一套路：
    /// 纯文件级依赖，不碰 db_module 全局绑定）
    fn test_dir(label: &str) -> std::path::PathBuf {
        // 生产白名单只认集合目录与数据目录，用例的临时目录必须显式登记进来
        // （登记函数只在 cfg(test) 里存在，发布产物不受影响）。
        super::super::path_guard::allow_temp_dir_for_test();
        let dir = std::env::temp_dir().join(format!(
            "sw_media_{}_{}",
            std::process::id(),
            label
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    /// query 参数值走 form 解码，用官方 Serializer 做百分号编码最稳妥
    fn media_uri(path: &str) -> String {
        let mut ser = url::form_urlencoded::Serializer::new(String::new());
        ser.append_pair("path", path);
        format!("/node/media?{}", ser.finish())
    }

    fn path_query(path: &str) -> String {
        let mut ser = url::form_urlencoded::Serializer::new(String::new());
        ser.append_pair("path", path);
        ser.finish()
    }

    fn block_on<F: std::future::Future<Output = R>, R>(f: F) -> R {
        // 复用节点服务器全局 runtime（spawn_blocking 需要它）
        super::super::shared_runtime().block_on(f)
    }

    /// handle_media_request 返回 Result<_, Infallible>，测试里统一拆掉
    fn media_request(uri: &str, range: Option<&str>) -> Response<Body> {
        let mut builder = Request::builder().method("GET").uri(uri);
        if let Some(r) = range {
            builder = builder.header("range", r);
        }
        let req = builder.body(Body::empty()).unwrap();
        block_on(handle_media_request(req)).unwrap()
    }

    fn body_bytes(resp: Response<Body>) -> Vec<u8> {
        block_on(hyper::body::to_bytes(resp.into_body()))
            .unwrap()
            .to_vec()
    }

    fn sample_payload() -> Vec<u8> {
        (0u32..300).map(|i| (i % 251) as u8).collect()
    }

    // ── handle_media_request：hyper 全路径 ────────────────────────────────

    #[test]
    fn media_request_hit_returns_full_content() {
        let dir = test_dir("hit");
        let file = dir.join("a.jpg");
        let payload = sample_payload();
        fs::write(&file, &payload).unwrap();

        let resp = media_request(&media_uri(file.to_str().unwrap()), None);

        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(
            resp.headers().get("Content-Type").unwrap().to_str().unwrap(),
            "image/jpeg"
        );
        assert_eq!(body_bytes(resp), payload);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn media_request_miss_returns_404() {
        // 不存在的文件必须 404，而不是 500 或空 200
        let resp = media_request(&media_uri("/tmp/sw_no_such_media_file.jpg"), None);
        assert_eq!(resp.status(), StatusCode::NOT_FOUND);
        assert_eq!(body_bytes(resp), b"file not found".to_vec());
    }

    #[test]
    fn media_request_missing_path_param_returns_400() {
        let resp = media_request("/node/media?width=100", None);
        assert_eq!(resp.status(), StatusCode::BAD_REQUEST);
        let resp2 = media_request("/node/media?path=", None);
        assert_eq!(resp2.status(), StatusCode::BAD_REQUEST);
    }

    #[test]
    fn media_request_range_returns_partial_slice() {
        let dir = test_dir("range");
        let file = dir.join("b.jpg");
        let payload = sample_payload();
        fs::write(&file, &payload).unwrap();

        let resp = media_request(&media_uri(file.to_str().unwrap()), Some("bytes=10-19"));
        assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            resp.headers()
                .get("Content-Range")
                .unwrap()
                .to_str()
                .unwrap(),
            "bytes 10-19/300"
        );
        assert_eq!(body_bytes(resp), payload[10..20].to_vec());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn media_request_av_without_range_returns_complete_200() {
        // 206 只能用于带 Range 的请求。普通 GET 必须是完整 200，
        // 否则 AVFoundation 的首个探测请求会把截断的响应当成无效媒体。
        let dir = test_dir("av_first");
        let file = dir.join("c.mp4");
        let payload = vec![42u8; 100];
        fs::write(&file, &payload).unwrap();

        let resp = media_request(&media_uri(file.to_str().unwrap()), None);
        assert_eq!(resp.status(), StatusCode::OK);
        assert!(resp.headers().get("Content-Range").is_none());
        assert_eq!(
            resp.headers()
                .get("Content-Length")
                .unwrap()
                .to_str()
                .unwrap(),
            "100"
        );
        assert_eq!(body_bytes(resp), payload);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn av_open_ended_range_returns_through_eof_without_truncation() {
        // AVFoundation 把 bytes=0- 解释为到 EOF。若只回 2MiB 却仍使用 206，
        // 真机报 CoreMediaErrorDomain -12939 content range mismatch。
        let dir = test_dir("open_ended");
        let file = dir.join("large.mp4");
        let payload = vec![7u8; 3 * 1024 * 1024];
        fs::write(&file, &payload).unwrap();

        let resp = media_request(&media_uri(file.to_str().unwrap()), Some("bytes=0-"));
        assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            resp.headers().get("Content-Range").unwrap().to_str().unwrap(),
            format!("bytes 0-{}/{}", payload.len() - 1, payload.len())
        );
        assert_eq!(
            resp.headers().get("Content-Length").unwrap().to_str().unwrap(),
            payload.len().to_string()
        );
        assert_eq!(body_bytes(resp), payload);

        let stream = prepare_media_file(file.to_str().unwrap(), Some("bytes=1048576-"))
            .expect("原生 TCP 媒体流");
        assert_eq!(stream.length(), (payload.len() - 1048576) as u64);
        let mut out = Vec::new();
        stream.write_to(&mut out, None).unwrap();
        assert_eq!(out, payload[1048576..]);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn suffix_range_returns_file_tail() {
        // moov 在文件尾的 MP4 常请求 bytes=-N；必须按 RFC 7233 解释成
        // “最后 N 字节”，而不是把空前缀解析成 0 后从头返回。
        let dir = test_dir("suffix");
        let file = dir.join("tail.mp4");
        let payload: Vec<u8> = (0..300u16).map(|i| (i % 251) as u8).collect();
        fs::write(&file, &payload).unwrap();

        let resp = media_request(&media_uri(file.to_str().unwrap()), Some("bytes=-128"));
        assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            resp.headers()
                .get("Content-Range")
                .unwrap()
                .to_str()
                .unwrap(),
            "bytes 172-299/300"
        );
        assert_eq!(body_bytes(resp), payload[172..].to_vec());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn media_request_out_of_bounds_range_is_clamped_not_panicked() {
        // clamp_range 的不变式回归：起点越界曾被 u64 减法回绕成超大分配
        let dir = test_dir("clamp");
        let file = dir.join("d.jpg");
        let payload = sample_payload();
        fs::write(&file, &payload).unwrap();

        let resp = media_request(&media_uri(file.to_str().unwrap()), Some("bytes=1000-2000"));
        assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            resp.headers()
                .get("Content-Range")
                .unwrap()
                .to_str()
                .unwrap(),
            "bytes 299-299/300"
        );
        assert_eq!(body_bytes(resp).len(), 1);
        let _ = fs::remove_dir_all(&dir);
    }

    // ── handle_media_query：query-string 轻量入口 ─────────────────────────

    #[test]
    fn media_query_hit_and_miss() {
        let dir = test_dir("q");
        let file = dir.join("e.bin");
        let payload = b"query-payload-bytes".to_vec();
        fs::write(&file, &payload).unwrap();

        // 命中：返回完整文件字节
        let got = block_on(handle_media_query(&path_query(file.to_str().unwrap()))).unwrap();
        assert_eq!(got, payload);

        // 未命中：报 file not found（上层据此回 404）
        let err = block_on(handle_media_query(&path_query("/tmp/sw_no_such_media_query.jpg")))
            .expect_err("未命中必须报错");
        assert!(err.contains("file not found"), "got: {err}");

        // 缺 path 参数
        assert_eq!(
            block_on(handle_media_query("width=100")).unwrap_err(),
            "missing path"
        );
        let _ = fs::remove_dir_all(&dir);
    }

    // ── serve_media_file_with_range：无 hyper 的原生 TCP 路径 ─────────────

    #[test]
    fn media_stream_writes_exact_range_in_small_chunks() {
        let dir = test_dir("stream");
        let file = dir.join("f.mp4");
        let payload = vec![0x5Au8; 3 * 1024 * 1024];
        fs::write(&file, &payload).unwrap();
        let path = file.to_str().unwrap();

        // 音视频 bytes=0- 必须到 EOF，不能停在历史 2MiB 分片边界。
        let stream = prepare_media_file(path, Some("bytes=0-")).expect("准备媒体流");
        assert_eq!(stream.length(), payload.len() as u64);
        let mut out = Vec::new();
        let sent = stream
            .write_to(&mut out, None)
            .expect("流式写出不应失败");
        assert_eq!(sent, payload.len() as u64);
        assert_eq!(out.len(), payload.len());

        // 带起点的 Range 也必须一字节不差
        let stream = prepare_media_file(path, Some("bytes=5-14")).expect("准备范围流");
        let mut out = Vec::new();
        stream.write_to(&mut out, None).unwrap();
        assert_eq!(out, payload[5..15].to_vec());

        // 总发送时限已过时必须中止，避免 trickle 客户端长期占用连接
        let stream = prepare_media_file(path, Some("bytes=0-")).unwrap();
        let mut out = Vec::new();
        let err = stream
            .write_to(&mut out, Some(Instant::now()))
            .expect_err("零时限应立即超时");
        assert_eq!(err.kind(), std::io::ErrorKind::TimedOut);
        assert!(out.is_empty(), "超时后不应写出数据");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn faststart_worker_gate_allows_only_one_global_task() {
        let gate = SingleWorkerGate::new();
        let first = gate.try_acquire().expect("空闲时应允许一个任务");
        assert!(
            gate.try_acquire().is_none(),
            "已有重封装任务时必须拒绝新的 ffmpeg，避免多路视频同时抢 CPU/IO"
        );
        drop(first);
        let second = gate.try_acquire();
        assert!(second.is_some(), "任务结束后应恢复名额");
    }

    #[test]
    fn serve_with_range_hit_miss_and_bad_header() {
        let dir = test_dir("served");
        let file = dir.join("f.mp3");
        let payload = sample_payload();
        fs::write(&file, &payload).unwrap();
        let path = file.to_str().unwrap();

        // 命中 + Range：状态行/头部/字节三处都必须对齐
        let (status, headers, body) = serve_media_file_with_range(path, Some("bytes=5-14")).unwrap();
        assert_eq!(status, "206 Partial Content");
        let get = |k: &str| {
            headers
                .iter()
                .find(|(name, _)| name == k)
                .map(|(_, v)| v.clone())
        };
        assert_eq!(get("Content-Type").as_deref(), Some("audio/mpeg"));
        assert_eq!(get("Content-Range").as_deref(), Some("bytes 5-14/300"));
        assert_eq!(get("Content-Length").as_deref(), Some("10"));
        assert_eq!(body, payload[5..15].to_vec());

        // 命中无 Range：完整 200，不应出现 Content-Range
        let (status2, headers2, body2) = serve_media_file_with_range(path, None).unwrap();
        assert_eq!(status2, "200 OK");
        assert!(headers2.iter().all(|(n, _)| n != "Content-Range"));
        assert_eq!(body2, payload);

        // 未命中：Err(file not found)，对应连接层 404
        let miss = serve_media_file_with_range("/tmp/sw_no_such_served_file.mp3", None)
            .expect_err("未命中必须报错");
        assert!(miss.contains("file not found"), "got: {miss}");

        // 非法 Range 头：明确报错而不是静默回全文件
        assert!(serve_media_file_with_range(path, Some("garbage")).is_err());
        let _ = fs::remove_dir_all(&dir);
    }

    /// 非音视频大文件：无 Range 时必须回 413（payload too large）而不是按文件全长
    /// 一次性分配内存；带 Range 时也要按切片上限截断，否则一个请求就能把节点打爆。
    #[test]
    fn non_av_large_file_is_capped_not_read_whole() {
        let dir = test_dir("cap");
        let iso = dir.join("big.iso");
        // 稀疏文件：只改长度，不真写 60 MiB
        let f = fs::File::create(&iso).unwrap();
        f.set_len(MAX_DIRECT_READ_BYTES + 1).unwrap();
        drop(f);
        let path = iso.to_str().unwrap();

        let err = serve_media_file_with_range(path, None).expect_err("超限必须拒绝整读");
        assert!(is_payload_too_large_error(&err), "got: {err}");

        // 带 Range：返回的是被切片上限截断的一小段，而不是整文件
        let (status, headers, body) =
            serve_media_file_with_range(path, Some("bytes=0-")).unwrap();
        assert_eq!(status, "206 Partial Content");
        assert_eq!(body.len() as u64, VIDEO_CHUNK_SIZE);
        let content_range = headers
            .iter()
            .find(|(n, _)| n == "Content-Range")
            .map(|(_, v)| v.clone())
            .unwrap();
        assert!(
            content_range.ends_with(&format!("/{}", MAX_DIRECT_READ_BYTES + 1)),
            "got: {content_range}"
        );
        let _ = fs::remove_dir_all(&dir);
    }

    // ── validate_media_path：生产路径与 hyper 路径共用的唯一入口 ──────────

    #[test]
    fn validate_media_path_rejects_missing_relative_nul_and_dir() {
        let dir = test_dir("validate");
        let file = dir.join("ok.txt");
        fs::write(&file, b"hi").unwrap();
        let roots = vec![dir.canonicalize().unwrap()];

        // 正常绝对路径 + 普通文件
        assert_eq!(
            validate_media_path(file.to_str().unwrap(), &roots).ok(),
            Some(file.canonicalize().unwrap())
        );

        // 缺参数
        assert_eq!(
            validate_media_path("", &roots).unwrap_err(),
            MediaPathError::Missing
        );

        // 相对路径：会按节点进程 CWD 解析，必须拒绝
        assert_eq!(
            validate_media_path("a.txt", &roots).unwrap_err(),
            MediaPathError::Invalid
        );
        assert_eq!(
            validate_media_path("./a.txt", &roots).unwrap_err(),
            MediaPathError::Invalid
        );

        // 含 NUL：到系统调用才报错，提前拦下换干净的 400
        let nul = format!("{}\0hack", dir.display());
        assert_eq!(
            validate_media_path(&nul, &roots).unwrap_err(),
            MediaPathError::Invalid
        );

        // 目录能过 exists() 但不是普通文件：要判 404 而不是让后面 fs::read 报 500
        assert_eq!(
            validate_media_path(dir.to_str().unwrap(), &roots).unwrap_err(),
            MediaPathError::NotFound
        );

        // 不存在的绝对路径
        assert_eq!(
            validate_media_path("/tmp/sw_no_such_validate_file.txt", &roots).unwrap_err(),
            MediaPathError::NotFound
        );

        // 存在、但不在允许根之内 → 越界（403 语义，不能和 404 混）
        let outside = test_dir("validate_outside");
        let secret = outside.join("id_rsa");
        fs::write(&secret, b"secret").unwrap();
        assert_eq!(
            validate_media_path(secret.to_str().unwrap(), &roots).unwrap_err(),
            MediaPathError::Denied
        );
        // 空允许根时一切都算越界，绝不退化成「谁都能读」
        assert_eq!(
            validate_media_path(file.to_str().unwrap(), &[]).unwrap_err(),
            MediaPathError::Denied
        );

        let _ = fs::remove_dir_all(&dir);
        let _ = fs::remove_dir_all(&outside);
    }

    /// 生产路径（handle_media_query / serve_media_file_with_range）必须同享校验，
    /// 否则等于「校验写在没人走的 hyper 分支上」，这一条就是钉住那件事。
    #[test]
    fn production_paths_reject_relative_path() {
        let err = block_on(handle_media_query(&path_query("relative/a.jpg"))).unwrap_err();
        assert!(err.contains("must be absolute"), "got: {err}");

        let err = serve_media_file_with_range("relative/a.srt", None).unwrap_err();
        assert!(err.contains("must be absolute"), "got: {err}");

        // 目录同样要拒绝（不是「能打开就往下走」）
        let dir = test_dir("prod_dir");
        let err = block_on(handle_media_query(&path_query(dir.to_str().unwrap()))).unwrap_err();
        assert!(err.contains("file not found"), "got: {err}");
        let _ = fs::remove_dir_all(&dir);
    }

    /// 库外的绝对路径必须判「越界」而不是放行：这条白名单存在的理由就是
    /// 过去「绝对路径 + 存在」一律接受，拿到授权码等于能读走节点机器上任意文件。
    #[cfg(unix)]
    #[test]
    fn path_outside_library_roots_is_denied() {
        let root = test_dir("outside_check").canonicalize().unwrap();
        let err = validate_media_path("/etc/hosts", &[root]).unwrap_err();
        assert_eq!(err, MediaPathError::Denied);
        assert!(is_outside_roots_error(&err.message()));

        // 生产两条出流路径共用同一个拒绝，不只是 hyper 分支
        let query_err = block_on(handle_media_query(&path_query("/etc/hosts"))).unwrap_err();
        assert!(is_outside_roots_error(&query_err), "got: {query_err}");
        let range_err = serve_media_file_with_range("/etc/hosts", None).unwrap_err();
        assert!(is_outside_roots_error(&range_err), "got: {range_err}");
    }

    // ── 非音视频文件不带 Range 时整份返回，不再被截到 2MB ─────────────────

    #[test]
    fn non_av_without_range_returns_whole_file_not_2mb_chunk() {
        let dir = test_dir("whole");
        // 3 MiB：超过 VIDEO_CHUNK_SIZE（2 MiB），历史上会被静默截断
        let file = dir.join("big.srt");
        let payload = vec![b'a'; 3 * 1024 * 1024];
        fs::write(&file, &payload).unwrap();

        let (status, headers, body) = serve_media_file_with_range(file.to_str().unwrap(), None).unwrap();
        // 整份语义要回 200，回 206 会让分片下载器反复重拉同一段
        assert_eq!(status, "200 OK");
        let content_length = headers
            .iter()
            .find(|(k, _)| k == "Content-Length")
            .map(|(_, v)| v.clone())
            .expect("必须有 Content-Length");
        assert_eq!(content_length, payload.len().to_string());
        assert_eq!(body.len(), payload.len(), "非音视频文件被截断了");

        // 音视频普通 GET 也必须完整 200；发送过程仍是分块流式，不会整块进内存。
        let av = dir.join("clip.mp4");
        fs::write(&av, vec![0u8; 3 * 1024 * 1024]).unwrap();
        let (av_status, av_headers, av_body) =
            serve_media_file_with_range(av.to_str().unwrap(), None).unwrap();
        assert_eq!(av_status, "200 OK");
        assert_eq!(av_body.len(), 3 * 1024 * 1024);
        assert_eq!(
            av_headers
                .iter()
                .find(|(k, _)| k == "Content-Length")
                .unwrap()
                .1,
            (3 * 1024 * 1024).to_string()
        );

        let _ = fs::remove_dir_all(&dir);
    }

    // ── 直读原图：超 50 MiB 时报 payload too large 供上层映射 413 ─────────

    #[test]
    fn oversized_direct_read_reports_payload_too_large() {
        let dir = test_dir("oversize");
        let file = dir.join("huge.bin");
        // 稀疏文件：只声明长度，不真写 50 MiB，避免测试变慢吃磁盘
        {
            let f = fs::File::create(&file).unwrap();
            f.set_len(MAX_DIRECT_READ_BYTES + 1).unwrap();
        }

        let err = block_on(handle_media_query(&path_query(file.to_str().unwrap())))
            .expect_err("超限必须报错");
        assert!(is_payload_too_large_error(&err), "got: {err}");

        // 前缀与判定函数必须同源：改文案忘了改判定会让上层错回 404
        assert!(err.starts_with(PAYLOAD_TOO_LARGE_PREFIX));

        let _ = fs::remove_dir_all(&dir);
    }

    // ── 纯函数：内容类型猜测 ──────────────────────────────────────────────
    #[test]
    fn guess_content_type_basics() {
        assert_eq!(guess_media_content_type("/x/a.JPG"), "image/jpeg");
        assert_eq!(guess_media_content_type("/x/a.png"), "image/png");
        assert_eq!(guess_media_content_type("/x/a.mkv"), "video/x-matroska");
        assert_eq!(guess_media_content_type("/x/a.flac"), "audio/flac");
        assert_eq!(guess_media_content_type("/x/a.unknown_ext"), "application/octet-stream");
    }

    // ── faststart 探测：moov 在 mdat 之前才判 true ────────────────────────

    /// 造一个合成 MP4：按给定顺序写 ftyp/atom，用于测容器布局判定。
    fn write_fake_mp4(path: &Path, order: &[(&str, u32)]) {
        use std::io::Write;
        let mut f = fs::File::create(path).unwrap();
        for (kind, payload) in order {
            let size = 8 + payload;
            f.write_all(&size.to_be_bytes()).unwrap();
            f.write_all(kind.as_bytes()).unwrap();
            f.write_all(&vec![0u8; *payload as usize]).unwrap();
        }
        f.flush().unwrap();
    }

    #[test]
    fn faststart_detection_matches_atom_order() {
        let dir = std::env::temp_dir().join(format!("sw_faststart_{}", std::process::id()));
        let _ = fs::create_dir_all(&dir);

        // faststart：ftyp, moov, mdat
        let fast = dir.join("fast.mp4");
        write_fake_mp4(&fast, &[("ftyp", 16), ("moov", 64), ("mdat", 128)]);
        assert_eq!(mp4_is_faststart(&fast), Some(true), "moov 在 mdat 之前应判 faststart");

        // 非 faststart：ftyp, free, mdat, moov（用户实测卡顿的那一组就是这个形状）
        let slow = dir.join("slow.mp4");
        write_fake_mp4(&slow, &[("ftyp", 16), ("free", 8), ("mdat", 128), ("moov", 64)]);
        assert_eq!(mp4_is_faststart(&slow), Some(false), "moov 在 mdat 之后应判非 faststart");

        // 结构异常：长度字段小于 8 时不做判断（返回 None，别误判成卡顿组）
        let broken = dir.join("broken.mp4");
        fs::write(&broken, [0u8, 0, 0, 1, b'f', b't', b'y', b'p']).unwrap();
        assert_eq!(mp4_is_faststart(&broken), None, "损坏结构应返回 None");

        let _ = fs::remove_dir_all(&dir);
    }

    // ── faststart 副本可用性判定：只看 mtime 会漏掉「新但坏」的副本 ─────────

    #[test]
    fn faststart_copy_usability_rejects_corrupt_and_empty() {
        let dir = std::env::temp_dir().join(format!("sw_fastcopy_{}", std::process::id()));
        let _ = fs::create_dir_all(&dir);

        // 合法 faststart 副本（ftyp, moov, mdat）
        let good = dir.join("good.mp4");
        write_fake_mp4(&good, &[("ftyp", 16), ("moov", 64), ("mdat", 128)]);
        assert!(faststart_copy_is_usable(&good), "合法 faststart 副本应可用");

        // 并发写坏留下的副本：先完成者 rename，其余继续写已改名文件，
        // 于是内容停在 mdat 中间（moov 在尾部）——mtime 却比源新。
        let broken = dir.join("broken.mp4");
        write_fake_mp4(&broken, &[("ftyp", 16), ("free", 8), ("mdat", 128), ("moov", 64)]);
        assert!(
            !faststart_copy_is_usable(&broken),
            "结构非 faststart 的副本必须判为不可用（这正是并发写坏的形状）"
        );

        // 空文件 / 不存在
        let empty = dir.join("empty.mp4");
        fs::write(&empty, b"").unwrap();
        assert!(!faststart_copy_is_usable(&empty), "空副本不可用");
        assert!(!faststart_copy_is_usable(&dir.join("nope.mp4")), "不存在的副本不可用");

        let _ = fs::remove_dir_all(&dir);
    }

    /// 已损坏（mtime 更新但内容不可用）的副本要被删掉并重新排队重建
    #[test]
    fn corrupt_fresh_copy_is_discarded_and_requeued() {
        let _serial = lock_inflight_serial();
        let dir = std::env::temp_dir().join(format!("sw_fastrequeue_{}", std::process::id()));
        let _ = fs::create_dir_all(&dir);
        let src = dir.join("movie.mp4");
        // 源本身非 faststart（mdat 在前），副本目录里放一份 mtime 更新的坏副本
        write_fake_mp4(&src, &[("ftyp", 16), ("mdat", 128), ("moov", 64)]);
        let copy_dir = dir.join(".SlimeWorks").join("faststart");
        fs::create_dir_all(&copy_dir).unwrap();
        let dst = copy_dir.join("movie.mp4");
        write_fake_mp4(&dst, &[("ftyp", 16), ("mdat", 128), ("moov", 64)]);
        // 保证副本 mtime 不早于源：坏副本常带更新 mtime，这是它被误当 fresh 的原因
        let newer = std::time::SystemTime::now() + std::time::Duration::from_secs(60);
        fs::File::options()
            .write(true)
            .open(&dst)
            .unwrap()
            .set_modified(newer)
            .unwrap();

        // 本次请求仍返回源路径（不阻塞），但坏副本必须已被删除，
        // 且重建任务已被登记为在途
        let served = prefer_faststart_variant(src.to_str().unwrap());
        assert_eq!(served, src.to_string_lossy(), "本次仍发源文件");
        assert!(!dst.exists(), "损坏副本必须被删除，否则会被永久当成 fresh 下发");

        // 等在途线程收尾，避免与本目录后续用例串味
        for _ in 0..100 {
            if faststart_inflight_count() == 0 {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        let _ = fs::remove_dir_all(&dir);
    }

    /// 并发场景端到端：多个请求同时进来，重封装任务只被登记一次。
    ///
    /// 这是 P0-2 的验收。注意不能依赖真实 ffmpeg 的耗时：重封装一秒内就跑完，
    /// 用「峰值在途数」断言会随机飘（线程可能早就收尾了）。所以这里直接盯住
    /// 行为契约——每个请求都立即返回源路径、绝不阻塞；重复起任务这件事由
    /// faststart_inflight_dedup 用例在 register 层原子地钉住。
    #[test]
    fn concurrent_requests_never_block_and_always_fall_back_to_source() {
        let _serial = lock_inflight_serial();
        let dir = std::env::temp_dir().join(format!("sw_fastconc_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let src = dir.join("concurrent.mp4");
        write_fake_mp4(&src, &[("ftyp", 16), ("free", 8), ("mdat", 128), ("moov", 64)]);

        let path = src.to_string_lossy().into_owned();
        // 16 个调用同时读同一源文件：等价于 16 个 Range 请求同时到达
        let barrier = std::sync::Arc::new(std::sync::Barrier::new(16));
        let mut handles = Vec::new();
        for _ in 0..16 {
            let path = path.clone();
            let barrier = barrier.clone();
            handles.push(std::thread::spawn(move || {
                barrier.wait();
                // 请求线程绝不能被重封装拖住：这条断言就是「不阻塞」本身
                prefer_faststart_variant(&path)
            }));
        }
        for handle in handles {
            let served = handle.join().expect("请求线程不应 panic");
            // 副本还没生成好，本次一律落回源文件
            assert_eq!(served, path, "首次请求必须仍发源文件");
        }

        // 收尾：等在途线程彻底退出，别影响后续用例的计数断言
        for _ in 0..500 {
            if faststart_inflight_count() == 0 {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        assert_eq!(faststart_inflight_count(), 0, "任务结束后必须摘干净 key");
        let _ = fs::remove_dir_all(&dir);
    }

    // ── 0 字节文件：必须 200 而不是撞 EOF 变 500 ──────────────────────────

    #[test]
    fn empty_file_served_as_200_with_zero_length() {
        let dir = test_dir("empty");
        let file = dir.join("empty.srt");
        fs::write(&file, b"").unwrap();

        // 无水 Range：历史实现会算出 (0, total-1) = (0, 0)，即长度 1，
        // read_exact 立刻 EOF → Err → 连接层 500，客户端把空文件当节点故障。
        let (status, headers, body) =
            serve_media_file_with_range(file.to_str().unwrap(), None).unwrap();
        assert_eq!(status, "200 OK");
        assert!(body.is_empty());
        let content_length = headers
            .iter()
            .find(|(k, _)| k == "Content-Length")
            .map(|(_, v)| v.clone())
            .expect("必须有 Content-Length");
        assert_eq!(content_length, "0");

        // 带 Range 的空文件同样不能报错（客户端可能先探测大小）
        let (status, _, body) =
            serve_media_file_with_range(file.to_str().unwrap(), Some("bytes=0-")).unwrap();
        assert_eq!(status, "200 OK");
        assert!(body.is_empty());

        let _ = fs::remove_dir_all(&dir);
    }

    // ── faststart 在途去重：同一源文件同时只允许一条重封装线程 ─────────────

    #[test]
    fn faststart_inflight_dedup_allows_single_owner() {
        let _serial = lock_inflight_serial();
        let key = format!("/tmp/sw_inflight_dedup_{}.mp4", std::process::id());

        // 首次登记成功
        let guard = try_register_faststart_inflight(&key).expect("首次应登记成功");
        assert_eq!(faststart_inflight_count(), 1);

        // 第二次登记失败：这就是「几十个 Range 请求只起一条线程」的那道闸
        assert!(
            try_register_faststart_inflight(&key).is_none(),
            "同一源文件不得重复登记"
        );
        assert_eq!(faststart_inflight_count(), 1, "失败登记不得污染在途表");

        // 不同源文件互不影响
        let other = format!("/tmp/sw_inflight_other_{}.mp4", std::process::id());
        let other_guard = try_register_faststart_inflight(&other).expect("不同 key 应能登记");
        assert_eq!(faststart_inflight_count(), 2);

        // guard drop 后 key 被摘掉，可再次登记（RAII 覆盖提前返回/panic 展开）
        drop(guard);
        assert_eq!(faststart_inflight_count(), 1);
        let again = try_register_faststart_inflight(&key).expect("摘除后应可重新登记");
        drop(again);
        drop(other_guard);
        assert_eq!(faststart_inflight_count(), 0);
    }

    // ── 缩略图进度计数：不触媒体生成也要成对 ─────────────────────────────

    #[test]
    fn bulk_thumbnail_empty_input_is_noop() {
        // 空列表必须直接返回，不给 runtime 白起线程、不动计数器
        let (before_total, before_completed) = thumb_generation_progress();
        spawn_bulk_thumbnail_generation(vec![], 480);
        let (after_total, after_completed) = thumb_generation_progress();
        assert_eq!((before_total, before_completed), (after_total, after_completed));
    }
}

/// 全局在途重封装任务表（key = 源文件路径）。
///
/// 触发条件要点：本函数有两条早返回（副本新鲜可用、源已 faststart/判不了），
/// 所以**不是每个请求都起线程**；真正会起线程的是「副本缺失或过期」那一刻。
/// 而那一刻往往被并发撞上——播放一个视频就是几十上百次 Range 请求，
/// 首个请求排上重封装后，后续请求在副本落盘前仍会走到同一分支，
/// 各自再起一条线程写**同一个**目标文件：先完成者 rename、其余继续写已改名文件
/// → 副本内容错乱；而坏副本 mtime 比源新，于是被永久当 fresh 下发，
/// 用户侧表现为「这个视频永远打不开」。所以登记点必须在这里（确认要 spawn 之后），
/// 放在函数入口会误伤「副本已可直发」的绝大多数正常请求。
static FASTSTART_INFLIGHT: LazyLock<Mutex<HashSet<String>>> =
    LazyLock::new(|| Mutex::new(HashSet::new()));

/// 在途表的 RAII 守卫：线程无论正常结束还是提前返回，drop 时都会摘掉 key。
struct FaststartInflightGuard(String);

impl Drop for FaststartInflightGuard {
    fn drop(&mut self) {
        if let Ok(mut set) = FASTSTART_INFLIGHT.lock() {
            set.remove(&self.0);
        }
    }
}

/// 尝试把源路径登记为「重封装在途」；已有同名在途任务时返回 None。
fn try_register_faststart_inflight(key: &str) -> Option<FaststartInflightGuard> {
    let mut set = FASTSTART_INFLIGHT
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    if !set.insert(key.to_string()) {
        return None;
    }
    Some(FaststartInflightGuard(key.to_string()))
}

/// 判断已有副本是否真的能播：非空 + 顶层 atom 顺序确实是 faststart。
///
/// 只读文件头几十字节，成本可以忽略；不信任 mtime —— 并发写坏的那批副本
/// 恰恰 mtime 比源新，光看时间戳永远发现不了。
fn faststart_copy_is_usable(dst: &Path) -> bool {
    match fs::metadata(dst) {
        Ok(meta) if meta.is_file() && meta.len() > 0 => mp4_is_faststart(dst) == Some(true),
        _ => false,
    }
}

/// 当前在途的重封装任务数（测试与排查用）。
pub fn faststart_inflight_count() -> usize {
    FASTSTART_INFLIGHT
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .len()
}

/// 单任务闸门：同一时刻最多放行一个后台任务。
///
/// 守卫持有引用；静态实例得到的是 `'static` 借用，可以直接 move 进工作线程。
/// 用原子变量而不是 `MutexGuard`，正是因为 guard 需要跨线程转移。
pub struct SingleWorkerGate {
    busy: AtomicBool,
}

pub struct SingleWorkerPermit<'a> {
    gate: &'a SingleWorkerGate,
}

impl SingleWorkerGate {
    pub const fn new() -> Self {
        Self {
            busy: AtomicBool::new(false),
        }
    }

    /// 尝试占用唯一名额；已被占用时返回 None（不等待、不阻塞请求线程）。
    pub fn try_acquire(&self) -> Option<SingleWorkerPermit<'_>> {
        if self
            .busy
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return None;
        }
        Some(SingleWorkerPermit { gate: self })
    }
}

impl Drop for SingleWorkerPermit<'_> {
    fn drop(&mut self) {
        self.gate.busy.store(false, Ordering::Release);
    }
}

/// 全局 ffmpeg 重封装闸门。
///
/// 按源文件去重只解决「同一个视频被上百次 Range 请求重复起线程」；不同视频
/// 同时首次播放时，旧逻辑仍会并行起多个 ffmpeg。`-c copy` 虽不做重编码，
/// 但要持续读写整段文件，机械盘/NAS 上多个并发任务会把磁盘 IO 打满，
/// 正在播放的视频分片反而拿不到带宽。这里限制为全局同时最多 1 个任务：
/// 重封装是后台优化，不该和播放抢 IO；没拿到名额的视频本次仍走原文件，
/// 下次请求再尝试排队。
static FASTSTART_WORKER_GATE: SingleWorkerGate = SingleWorkerGate::new();

/// 非 faststart 的 MP4 优先发送 `.SlimeWorks/faststart/<文件名>` 重封装副本。
///
/// 行为约定（**绝不阻塞本次请求**）：
/// - 副本已存在且不旧于源文件 → 直接返回副本路径；
/// - 没有副本且源确实非 faststart → 后台线程排一个重封装任务，本次仍返回源路径；
/// - 非 MP4/已 faststart/判不了 → 原样返回源路径。
///
/// 为什么不在请求里同步等：重封装是分钟级（613MB/118min 实测 236s），
/// 请求线程等它等于把远程播放卡死；复制是纯 `-c copy`，生成期间原文件照常可播。
pub fn prefer_faststart_variant(file_path: &str) -> String {
    let lower = file_path.to_lowercase();
    if !(lower.ends_with(".mp4") || lower.ends_with(".m4v") || lower.ends_with(".mov")) {
        return file_path.to_string();
    }
    let src = Path::new(file_path);
    let Some(parent) = src.parent() else {
        return file_path.to_string();
    };
    let Some(name) = src.file_name() else {
        return file_path.to_string();
    };
    let dst = parent.join(".SlimeWorks").join("faststart").join(name);
    if let Ok(meta) = dst.metadata() {
        // 副本比源新（或不旧）才敢用：源被替换后 mtime 会变新，此时走重建
        let fresh = match (meta.modified(), src.metadata().and_then(|m| m.modified())) {
            (Ok(dm), Ok(sm)) => dm >= sm,
            _ => false,
        };
        if fresh && faststart_copy_is_usable(&dst) {
            return dst.to_string_lossy().into_owned();
        }
        if fresh {
            // mtime 新但内容不可用 ⇒ 这是历史并发写坏留下的损坏副本。
            // 删掉它再重建：不然 ensure 那里也会把「mtime 新」当成 fresh 直接跳过，
            // 用户磁盘上那份坏副本会被永久下发（视频永远打不开）。
            let _ = fs::remove_file(&dst);
        }
    }
    // 没有可用副本：确认它确实需要重封装，再排后台任务（不阻塞本次请求）
    if mp4_is_faststart(src) == Some(false) {
        // 在途去重：同一个源文件同时只允许一条重封装线程。
        // 登记失败说明已有任务在跑，本次请求直接返回源路径即可——
        // 那个正在跑的任务完成后的下一次请求就会命中副本。
        if let Some(guard) = try_register_faststart_inflight(file_path) {
            // 不同源文件之间也要限流：全局同时只跑一个 ffmpeg，避免多路视频
            // 首次播放时后台重封装把磁盘 IO 抢光。拿不到名额就不登记在途，
            // 本次直接发原文件；后续 Range 请求会再次尝试。
            let Some(worker_permit) = FASTSTART_WORKER_GATE.try_acquire() else {
                return file_path.to_string();
            };
            let owned = file_path.to_string();
            let spawn_result = std::thread::Builder::new()
                .name("faststart-ensure".into())
                .spawn(move || {
                    // guard 必须 move 进线程：线程退出（含 panic 展开）时才摘 key
                    let _guard = guard;
                    let _permit = worker_permit;
                    let _ = crate::api::media_collection::ensure_faststart_copy_blocking(&owned);
                });
            // 线程起不来时 guard 已随 spawn 的 Err 一起被 drop（不进闭包），此处无需额外处理
            let _ = spawn_result;
        }
    }
    file_path.to_string()
}
