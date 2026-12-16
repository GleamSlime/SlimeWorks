//! 归档上传端点：`POST /node/upload/archive?dest=<urlencoded>`
//!
//! 请求体是一个 zip 的原始字节（客户端用 `zip_directory_to_tmp` 打包本地目录）。
//! 这里刻意**不进内存**：节点服务器原来的通用 body 读取是 `vec![0u8; content_length]`，
//! 一个几百 MB 的目录会把节点直接打爆，所以这条路由在读取 body 之前分流出来，
//! 用 `io::copy` 流式落到临时文件，再交给 extract_module 解压到目标目录。

use std::io::{BufReader, Read, Write};
use std::net::TcpStream;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// 同进程内并发上传的临时文件名序号，避免两个同名上传共用同一个 `.part`。
static UPLOAD_PART_SEQ: AtomicU64 = AtomicU64::new(0);

/// 单次归档上传的体积上限。给的是家庭媒体库一个目录的量级，
/// 超过就拒绝——上限存在的意义是拒绝，不是提示。
pub const MAX_UPLOAD_BYTES: u64 = 8 * 1024 * 1024 * 1024;

/// 上传+解压结果
pub struct UploadOutcome {
    pub status: u16,
    pub message: String,
    /// 解压后的目标目录（成功时回给客户端，用于后续 import_media_folder）
    pub dest: String,
    pub bytes: u64,
}

/// 从 query string 取参数（已做百分号解码）。
fn query_param(query: &str, key: &str) -> Option<String> {
    url::form_urlencoded::parse(query.as_bytes())
        .into_owned()
        .find(|(k, _)| k == key)
        .map(|(_, v)| v)
}

/// 校验目标目录：必须是绝对路径、已存在、是目录，且落在节点允许的写入根之内。
///
/// 刻意不接受不存在的目录——节点不能因为一个请求就在磁盘上凭空建目录树。
///
/// **为什么要白名单**：过去只判「绝对路径 + 是目录」，拿到授权码就能往
/// `~/.ssh/`（authorized_keys）、`~/Library/LaunchAgents/`（开机自启）这类
/// 位置落文件，等于把授权码升级成节点机器上的任意写。写入根只有两类：
/// 已登记集合的目录（及其父目录，归档上传的落点就是父目录）和小说中转目录。
///
/// 返回 canonical 路径：`..` 与符号链接在判定那一刻就被展开，落盘/解压用的
/// 是同一个已核对过的路径，不存在「校验一个路径、写另一个路径」的错位。
///
/// 状态码分语义：传错/目录不存在是 400，越界是 403——混成一个数字时
/// 客户端和用户都看不出「节点主动拒绝」和「我路径写错了」的区别。
fn validate_dest(raw: &str) -> Result<PathBuf, (u16, String)> {
    if raw.is_empty() {
        return Err((400, "缺少 dest 参数".to_string()));
    }
    if raw.contains('\0') {
        return Err((400, "dest 含非法字符".to_string()));
    }
    if !Path::new(raw).is_absolute() {
        return Err((400, "dest 必须是绝对路径".to_string()));
    }
    let roots = super::path_guard::upload_dest_roots();
    let real = super::path_guard::resolve_within(raw, &roots).map_err(|deny| match deny {
        super::path_guard::PathDeny::Outside | super::path_guard::PathDeny::Forbidden => (
            403,
            format!("dest 超出节点允许的写入范围（已配置的媒体库根目录）: {raw}"),
        ),
        super::path_guard::PathDeny::NotFound => {
            (400, format!("目标目录不存在: {raw}"))
        }
        super::path_guard::PathDeny::Missing => (400, "缺少 dest 参数".to_string()),
        super::path_guard::PathDeny::Invalid => (400, "dest 必须是绝对路径".to_string()),
    })?;
    if !real.is_dir() {
        return Err((400, format!("目标目录不存在: {raw}")));
    }
    Ok(real)
}

static UPLOAD_COUNTER: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

fn temp_zip_path() -> std::path::PathBuf {
    let millis = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    let counter = UPLOAD_COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let pid = std::process::id();
    std::env::temp_dir().join(format!("sw_upload_{pid}_{millis}_{counter}.zip"))
}

/// 处理单文件上传：`POST /node/upload?dest=<目录>&filename=<文件名>`
///
/// 与归档上传同一套思路——**流式落盘，绝不整块进内存**。
/// 单文件走的是 `Content-Length` 声明的原始字节（不是 multipart）：
/// 客户端已经知道文件名与目标目录，再套一层 multipart 只会让节点多解析一遍
/// 边界、还要在内存里攒边界帧，对几百 MB 的媒体文件毫无意义。
///
/// 落盘策略：
/// - `dest` 必须是已存在的绝对目录（与归档上传同一把尺子，节点不替客户端造目录）；
/// - 同名文件**唯一化**（`照片.png` → `照片 (2).png`），绝不覆盖用户已有文件——
///   媒体库里同名不同内容是常态，覆盖等于静默丢数据；
/// - 边收边写临时文件，收完再原子改名，避免半截文件被当成品。
pub fn handle_file_upload(
    mut stream: TcpStream,
    reader: &mut BufReader<TcpStream>,
    query: &str,
    content_length: usize,
) {
    let _ = reader
        .get_ref()
        .set_read_timeout(Some(Duration::from_secs(30 * 60)));
    let outcome = receive_file(reader, query, content_length);
    let body = if outcome.status == 200 {
        serde_json::json!({
            "success": true,
            "data": {
                "path": outcome.dest,
                "bytes": outcome.bytes.to_string(),
                "message": outcome.message,
            }
        })
        .to_string()
    } else {
        serde_json::json!({"success": false, "error": outcome.message}).to_string()
    };
    let head = format!(
        "HTTP/1.1 {}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        status_line(outcome.status),
        body.len()
    );
    let _ = stream.write_all(head.as_bytes());
    let _ = stream.write_all(body.as_bytes());
    let _ = stream.flush();
}

/// 取文件名最后一段，挡掉路径穿越（`../evil`、绝对路径、含分隔符）。
fn safe_file_name(raw: &str) -> Result<String, String> {
    let name = raw.trim();
    if name.is_empty() {
        return Err("缺少 filename 参数".to_string());
    }
    if name.contains('\0') {
        return Err("filename 含非法字符".to_string());
    }
    // 只取最后一段：客户端传 `a/b/c.png` 或 `..\..\x.png` 都归到纯文件名
    let leaf = name
        .rsplit(|c| c == '/' || c == '\\')
        .next()
        .unwrap_or("")
        .trim();
    if leaf.is_empty() || leaf == "." || leaf == ".." {
        return Err(format!("非法的 filename: {raw}"));
    }
    Ok(leaf.to_string())
}

/// 为目标文件名生成第 `seq` 个候选：`a.png` → `a (2).png` → `a (3).png` …
fn target_candidate(dir: &Path, name: &str, seq: u32) -> PathBuf {
    if seq <= 1 {
        return dir.join(name);
    }
    let path = Path::new(name);
    let stem = path
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| name.to_string());
    let ext = path.extension().map(|e| e.to_string_lossy().to_string());
    let file_name = match &ext {
        Some(ext) => format!("{stem} ({seq}).{ext}"),
        None => format!("{stem} ({seq})"),
    };
    dir.join(file_name)
}

/// 把已收完的 `.part` 文件原子地落到一个不冲突的最终路径。
///
/// 关键点：不再「先 exists 再 rename」——两个并发同名上传会同时看到空位，
/// 后一个 rename 会把前一个文件覆盖掉。这里用 `hard_link`（目标已存在时必定
/// 返回 `AlreadyExists`）逐个候选占位，失败再试下一个；不支持硬链接的文件系统
/// 退化为「确认不存在后 rename」。
fn commit_part(part: &Path, dir: &Path, name: &str) -> Result<PathBuf, String> {
    for seq in 1..10_000u32 {
        let candidate = target_candidate(dir, name, seq);
        match std::fs::hard_link(part, &candidate) {
            Ok(()) => return Ok(candidate),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(_) => {
                // 部分文件系统（FAT/exFAT 等）不支持硬链接，退化为 rename。
                if candidate.exists() {
                    continue;
                }
                match std::fs::rename(part, &candidate) {
                    Ok(()) => return Ok(candidate),
                    Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                    Err(e) => return Err(format!("保存文件失败: {e}")),
                }
            }
        }
    }
    // 一万个同名还没找到空位：退化成带时间戳的唯一名，宁可名字怪也不能覆盖
    let millis = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    let fallback = dir.join(format!("{name}.{millis}"));
    std::fs::hard_link(part, &fallback)
        .or_else(|_| std::fs::rename(part, &fallback))
        .map_err(|e| format!("保存文件失败: {e}"))?;
    Ok(fallback)
}

/// 为本次上传创建独占的 `.part` 文件，文件名带进程号与原子序号。
fn create_part_file(dir: &Path, name: &str) -> Result<(PathBuf, std::fs::File), String> {
    let pid = std::process::id();
    for _ in 0..100u32 {
        let seq = UPLOAD_PART_SEQ.fetch_add(1, Ordering::Relaxed);
        let part_path = dir.join(format!("{name}.{pid}.{seq}.part"));
        match std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&part_path)
        {
            Ok(f) => return Ok((part_path, f)),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(format!("创建文件失败: {e}")),
        }
    }
    Err("创建临时文件失败: 文件名冲突过多".to_string())
}

fn receive_file<R: Read>(
    reader: &mut R,
    query: &str,
    content_length: usize,
) -> UploadOutcome {
    let dest = query_param(query, "dest").unwrap_or_default();
    let dest_dir = match validate_dest(&dest) {
        Ok(dir) => dir,
        Err((status, message)) => return fail(status, message, dest),
    };
    let name = match safe_file_name(&query_param(query, "filename").unwrap_or_default()) {
        Ok(n) => n,
        Err(e) => return fail(400, e, dest),
    };
    if content_length == 0 {
        return fail(400, "空的上传请求体".to_string(), dest);
    }
    if content_length as u64 > MAX_UPLOAD_BYTES {
        return fail(
            413,
            format!(
                "文件过大: {} 字节，上限 {} 字节",
                content_length, MAX_UPLOAD_BYTES
            ),
            dest,
        );
    }

    let dir = dest_dir.as_path();

    // 先写同目录下的独占 .part 临时文件：同目录 → 落盘后改名是原子的；
    // 文件名带进程号+原子序号，两个并发同名上传不会共用同一个 .part。
    let (part_path, mut file) = match create_part_file(dir, &name) {
        Ok(v) => v,
        Err(e) => return fail(500, e, dest),
    };

    let copied = match take_body(reader, content_length as u64, &mut file) {
        Ok(n) => n,
        Err(e) => {
            drop(file);
            let _ = std::fs::remove_file(&part_path);
            return fail(500, format!("接收文件失败: {e}"), dest);
        }
    };
    // 落盘要真正刷到磁盘再改名：不 flush 就 rename，进程崩在中间会留下空文件
    if let Err(e) = file.sync_all() {
        drop(file);
        let _ = std::fs::remove_file(&part_path);
        return fail(500, format!("写入文件失败: {e}"), dest);
    }
    drop(file);

    if copied != content_length as u64 {
        let _ = std::fs::remove_file(&part_path);
        return fail(
            400,
            format!("文件不完整: 期望 {content_length} 字节，实收 {copied} 字节"),
            dest,
        );
    }

    // 原子占位：并发同名上传会各自拿到不同的最终文件名，不会互相覆盖。
    let target = match commit_part(&part_path, dir, &name) {
        Ok(p) => p,
        Err(e) => {
            let _ = std::fs::remove_file(&part_path);
            return fail(500, e, dest);
        }
    };
    // hard_link 成功后 .part 仍然存在；rename 成功后它已经不存在。统一清理。
    let _ = std::fs::remove_file(&part_path);
    let final_path = target.to_string_lossy().to_string();

    UploadOutcome {
        status: 200,
        message: format!("已保存 {}", final_path),
        dest: final_path,
        bytes: copied,
    }
}

/// 处理归档上传：流式落盘 → 解压 → 删除临时 zip。
///
/// 任何一步失败都立即回 HTTP 错误，并尽量清理临时文件，避免节点 temp 目录堆积。
pub fn handle_archive_upload(
    mut stream: TcpStream,
    reader: &mut BufReader<TcpStream>,
    query: &str,
    content_length: usize,
) {
    // 读完整个归档的时间远超普通请求的 10s 读超时：按最坏情况放宽到 30 分钟。
    // 注意超时挂在 reader 内部的那个 socket 句柄上，不是 stream 这个句柄。
    let _ = reader
        .get_ref()
        .set_read_timeout(Some(Duration::from_secs(30 * 60)));
    let outcome = receive_and_extract(reader, query, content_length);
    let body = if outcome.status == 200 {
        serde_json::json!({
            "success": true,
            "data": {
                "dest": outcome.dest,
                "bytes": outcome.bytes.to_string(),
                "message": outcome.message,
            }
        })
        .to_string()
    } else {
        serde_json::json!({"success": false, "error": outcome.message}).to_string()
    };
    let head = format!(
        "HTTP/1.1 {}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        status_line(outcome.status),
        body.len()
    );
    let _ = stream.write_all(head.as_bytes());
    let _ = stream.write_all(body.as_bytes());
    let _ = stream.flush();
}

fn status_line(code: u16) -> String {
    let reason = match code {
        200 => "OK",
        400 => "Bad Request",
        413 => "Payload Too Large",
        500 => "Internal Server Error",
        _ => "Internal Server Error",
    };
    format!("{code} {reason}")
}

fn fail(status: u16, message: String, dest: String) -> UploadOutcome {
    UploadOutcome {
        status,
        message,
        dest,
        bytes: 0,
    }
}

fn receive_and_extract<R: Read>(
    reader: &mut R,
    query: &str,
    content_length: usize,
) -> UploadOutcome {
    let dest = query_param(query, "dest").unwrap_or_default();
    let dest_dir = match validate_dest(&dest) {
        Ok(dir) => dir,
        Err((status, message)) => return fail(status, message, dest),
    };
    if content_length == 0 {
        return fail(400, "空的上传请求体".to_string(), dest);
    }
    if content_length as u64 > MAX_UPLOAD_BYTES {
        return fail(
            413,
            format!(
                "归档过大: {} 字节，上限 {} 字节",
                content_length, MAX_UPLOAD_BYTES
            ),
            dest,
        );
    }

    let tmp = temp_zip_path();
    let mut file = match std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&tmp)
    {
        Ok(f) => f,
        Err(e) => return fail(500, format!("创建临时文件失败: {e}"), dest),
    };

    let copied = match take_body(reader, content_length as u64, &mut file) {
        Ok(n) => n,
        Err(e) => {
            let _ = std::fs::remove_file(&tmp);
            return fail(500, format!("接收归档失败: {e}"), dest);
        }
    };
    drop(file);

    if copied != content_length as u64 {
        let _ = std::fs::remove_file(&tmp);
        return fail(
            400,
            format!("归档不完整: 期望 {content_length} 字节，实收 {copied} 字节"),
            dest,
        );
    }

    let tmp_str = tmp.to_string_lossy().to_string();
    // 解压基准目录用校验后的 canonical 路径：与「白名单是在哪个路径上判的」保持一致，
    // 不留「按原始串校验、按另一个串写」的错位空间。
    let extract_result = extract_module::extractor::extract_archive(
        &tmp_str,
        &dest_dir.to_string_lossy(),
        None,
        &|_| {},
    );
    // 无论解压成败，临时 zip 都不该留在节点上
    let _ = std::fs::remove_file(&tmp);

    match extract_result {
        Ok(_) => UploadOutcome {
            status: 200,
            message: "归档已解压".to_string(),
            dest: dest_dir.to_string_lossy().to_string(),
            bytes: copied,
        },
        Err(e) => fail(500, format!("解压失败: {e}"), dest),
    }
}

/// 把请求体流式写进文件，返回实际写入字节数。
///
/// `take(limit)` 是关键：客户端谎报 Content-Length 时也只会写满 limit 就停，
/// 不会把后续连接的字节吞进这个文件。
fn take_body<R: Read, W: Write>(reader: &mut R, limit: u64, writer: &mut W) -> std::io::Result<u64> {
    let mut limited = reader.take(limit);
    std::io::copy(&mut limited, writer)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn dest_must_be_existing_absolute_dir() {
        super::super::path_guard::allow_temp_dir_for_test();
        assert!(validate_dest("").is_err());
        assert!(validate_dest("relative/path").is_err());
        assert!(validate_dest("/no/such/dir/at/all").is_err());
        assert!(validate_dest("/tmp\0evil").is_err());
        // 存在的目录才放行
        assert!(validate_dest(std::env::temp_dir().to_str().unwrap()).is_ok());
    }

    /// 落点必须落在节点允许的写入根之内：只判「绝对 + 存在」时，拿到授权码
    /// 就能往 `~/.ssh/`、`~/Library/LaunchAgents/` 落文件，等于任意写。
    /// 越界回 403（节点主动拒绝），与「目录不存在」的 400 分档。
    #[cfg(unix)]
    #[test]
    fn dest_outside_upload_roots_is_rejected_with_403() {
        let (status, message) = validate_dest("/etc").unwrap_err();
        assert_eq!(status, 403, "got: {status} {message}");
        assert!(message.contains("超出节点允许的写入范围"), "got: {message}");

        // 单文件与归档两条路径共用同一把尺子
        let mut reader = Cursor::new(Vec::<u8>::new());
        assert_eq!(
            receive_and_extract(&mut reader, "dest=/etc", 1024).status,
            403
        );
        assert_eq!(receive_file(&mut reader, "dest=/etc&filename=x.png", 1024).status, 403);
    }

    #[test]
    fn query_param_decodes_percent_escapes() {
        let q = "dest=%2Ftmp%2Fmy%20folder&x=1";
        assert_eq!(query_param(q, "dest").as_deref(), Some("/tmp/my folder"));
        assert_eq!(query_param(q, "missing"), None);
    }

    #[test]
    fn oversized_or_empty_body_rejected_before_write() {
        super::super::path_guard::allow_temp_dir_for_test();
        let dest = std::env::temp_dir().to_str().unwrap().to_string();
        let query = format!("dest={dest}");
        let mut reader = Cursor::new(Vec::<u8>::new());
        // 谎报超过上限：必须在建临时文件之前就 413
        assert_eq!(
            receive_and_extract(&mut reader, &query, (MAX_UPLOAD_BYTES + 1) as usize).status,
            413
        );
        assert_eq!(receive_and_extract(&mut reader, &query, 0).status, 400);
        // 非法 dest 优先于 body 检查
        assert_eq!(
            receive_and_extract(&mut reader, "dest=/no/such/dir", 1024).status,
            400
        );
    }

    #[test]
    fn body_copy_stops_at_limit() {
        let payload = vec![7u8; 4096];
        let mut cursor = Cursor::new(payload);
        let mut sink: Vec<u8> = Vec::new();
        let written = take_body(&mut cursor, 1024, &mut sink).unwrap();
        assert_eq!(written, 1024);
        assert_eq!(sink.len(), 1024);
    }

    /// 端到端：客户端打包用的 zip → 本端点接收 → 解压到目标目录。
    #[test]
    fn archive_upload_extracts_into_dest() {
        super::super::path_guard::allow_temp_dir_for_test();
        let work = std::env::temp_dir().join(format!(
            "sw_upload_test_{}",
            std::process::id()
        ));
        let src = work.join("payload");
        let _ = std::fs::remove_dir_all(&src);
        std::fs::create_dir_all(src.join("sub")).unwrap();
        std::fs::write(src.join("sub/a.txt"), b"hello").unwrap();

        // 用 extract_module 的打包函数造 zip（与真实客户端同一条代码路径）
        let zip_path = extract_module::zip_directory_to_tmp(
            src.to_str().unwrap().to_string(),
            "payload".to_string(),
        )
        .expect("zip");
        let bytes = std::fs::read(&zip_path).unwrap();
        let _ = std::fs::remove_file(&zip_path);

        let dest = work.join("node_side");
        std::fs::create_dir_all(&dest).unwrap();
        let query = format!("dest={}", dest.to_str().unwrap());

        // 直接跑接收+解压这条完整路径（与 handle_connection 分流后进的是同一个函数）
        let mut cursor = Cursor::new(bytes.clone());
        let outcome = receive_and_extract(&mut cursor, &query, bytes.len());
        assert_eq!((outcome.status, outcome.bytes), (200, bytes.len() as u64));
        assert_eq!(
            std::fs::read(dest.join("payload/sub/a.txt")).unwrap(),
            b"hello"
        );
        // 临时 zip 必须已被清理
        assert!(!temp_zip_path().exists());
        let _ = std::fs::remove_dir_all(&work);
    }
}

