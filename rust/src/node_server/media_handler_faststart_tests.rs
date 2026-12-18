use super::*;
use super::test_support::*;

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
