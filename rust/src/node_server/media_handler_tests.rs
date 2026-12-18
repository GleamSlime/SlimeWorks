use super::*;
use super::test_support::*;
use hyper::{Body, Request};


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
    let file = dir.join("e.jpg");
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
    let iso = dir.join("big.png");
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
    let file = dir.join("ok.jpg");
    fs::write(&file, b"hi").unwrap();
    let roots = vec![dir.canonicalize().unwrap()];

    // 正常绝对路径 + 普通媒体文件
    assert_eq!(
        validate_media_path(file.to_str().unwrap(), &roots).ok(),
        Some(file.canonicalize().unwrap())
    );

    // 非媒体扩展名（配置/密钥等）必须按类型白名单拒绝
    let txt = dir.join("secret.txt");
    fs::write(&txt, b"secret").unwrap();
    assert_eq!(
        validate_media_path(txt.to_str().unwrap(), &roots).unwrap_err(),
        MediaPathError::UnsupportedType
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
    let file = dir.join("huge.jpg");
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

