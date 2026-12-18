use super::*;
use image::{DynamicImage, Rgb, RgbImage};
use std::sync::atomic::AtomicU64 as TestAtomicU64;

fn temp_root(tag: &str) -> PathBuf {
    static SEQ: TestAtomicU64 = TestAtomicU64::new(1);
    let dir = std::env::temp_dir().join(format!(
        "sw_novel_cover_cache_{}_{}_{}",
        tag,
        std::process::id(),
        SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    dir
}

fn write_jpeg(path: &Path, w: u32, h: u32) {
    let img = DynamicImage::ImageRgb8(RgbImage::from_pixel(w, h, Rgb([200, 60, 60])));
    let mut bytes = Vec::new();
    let mut enc = JpegEncoder::new_with_quality(&mut bytes, 85);
    enc.encode_image(&img).unwrap();
    fs::write(path, bytes).unwrap();
}

#[test]
fn cover_version_uses_mtime_ns_and_size_and_rejects_missing() {
    let root = temp_root("version");
    let cover = root.join("cover.png");
    assert_eq!(cover_version(None), None);
    assert_eq!(cover_version(Some("")), None);
    assert_eq!(cover_version(Some(&cover.to_string_lossy())), None);
    let img = DynamicImage::ImageRgb8(RgbImage::from_pixel(8, 8, Rgb([1, 2, 3])));
    img.save(&cover).unwrap();
    let v1 = cover_version(Some(&cover.to_string_lossy())).expect("应有版本");
    let (mtime_part, size_part) = v1.split_once('-').expect("版本形如 mtime_ns-size");
    assert!(mtime_part.parse::<i64>().unwrap() > 0);
    assert_eq!(size_part.parse::<u64>().unwrap(), fs::metadata(&cover).unwrap().len());

    // 同尺寸重写后版本必须变化（测试里主动推进 mtime 纳秒不依赖 FS 精度，改用换图改大小）
    let img2 = DynamicImage::ImageRgb8(RgbImage::from_pixel(12, 8, Rgb([9, 9, 9])));
    img2.save(&cover).unwrap();
    let v2 = cover_version(Some(&cover.to_string_lossy())).unwrap();
    assert_ne!(v1, v2, "封面文件变化后版本必须变化");
    drop(root);
}

#[cfg(unix)]
#[test]
fn cover_version_rejects_symlink() {
    use std::os::unix::fs::symlink;
    let root = temp_root("symlink_version");
    let real = root.join("real.jpg");
    write_jpeg(&real, 10, 10);
    let link = root.join("link.jpg");
    symlink(&real, &link).unwrap();
    assert_eq!(cover_version(Some(&link.to_string_lossy())), None);
    drop(root);
}

#[test]
fn thumbnail_path_is_sharded_and_rejects_traversal_and_bad_tokens() {
    let root = temp_root("path");
    let p = thumbnail_path_in_root(&root, "novel_abc-1", "1700000000000000000-12345", 240)
        .expect("合法路径");
    let shard = shard_name("novel_abc-1");
    assert_eq!(shard.len(), 2);
    assert_eq!(
        p.file_name().unwrap().to_str().unwrap(),
        "novel_abc-1_1700000000000000000-12345_w240.jpg"
    );
    assert_eq!(p.parent().unwrap().file_name().unwrap().to_str().unwrap(), shard);
    // 相同 ID 总是落到同一分片
    let p2 = thumbnail_path_in_root(&root, "novel_abc-1", "2-3", 480).unwrap();
    assert_eq!(p2.parent(), p.parent());
    // 非法 ID / 版本 / 宽度
    assert!(thumbnail_path_in_root(&root, "../escape", "1-2", 240).is_none());
    assert!(thumbnail_path_in_root(&root, "a/b", "1-2", 240).is_none());
    assert!(thumbnail_path_in_root(&root, "ok", "../x", 240).is_none());
    assert!(thumbnail_path_in_root(&root, "ok", "1-2", 0).is_none());
    // 宽度夹紧到上限
    let clamped = thumbnail_path_in_root(&root, "ok", "1-2", 99999).unwrap();
    assert_eq!(
        clamped.file_name().unwrap().to_str().unwrap(),
        format!("ok_1-2_w{}.jpg", MAX_COVER_WIDTH)
    );
    drop(root);
}

#[test]
fn atomic_write_replaces_and_prune_removes_ttl_and_lru_overflow() {
    let root = temp_root("prune");
    let shard = root.join("ab");
    fs::create_dir_all(&shard).unwrap();
    let files: Vec<PathBuf> = (0..4)
        .map(|i| shard.join(format!("n{}_{}-{}_w240.jpg", i, i, 100)))
        .collect();
    let mut total = 0u64;
    for path in &files {
        let img = DynamicImage::ImageRgb8(RgbImage::from_pixel(16, 16, Rgb([10, 20, 30])));
        let mut bytes = Vec::new();
        let mut enc = JpegEncoder::new_with_quality(&mut bytes, 85);
        enc.encode_image(&img).unwrap();
        fs::write(path, &bytes).unwrap();
        total += bytes.len() as u64;
    }
    // TTL 清理：把文件 mtime 往前挪（用修改时间不依赖写入等待）
    let now = SystemTime::now();
    // 访问第 0 个文件让它成为最新访问者
    touch_cache_file(&files[0]);
    let max_age = Duration::from_secs(3600);
    // 四张都还在且总大小未超配额：不删
    let (removed, remaining) = prune_cache_with_limits(&root, total, max_age, now);
    assert_eq!(removed, 0);
    assert_eq!(remaining, total);
    // 配额设为只够放 2 张：按 LRU 淘汰最久未访问的（priority 小的）
    let one = total / 4;
    let (removed, _) = prune_cache_with_limits(&root, one * 2 + 1, max_age, now);
    assert!(removed >= 2, "超配额必须淘汰: removed={}", removed);
    assert!(files[0].exists(), "刚访问过的条目应优先保留");
    // TTL 清理：now 推到很久以后，剩余全部过期
    let future = now + Duration::from_secs(7200);
    let (removed_all, remaining) = prune_cache_with_limits(&root, total, max_age, future);
    assert!(removed_all >= 1);
    assert_eq!(remaining, 0);
    drop(root);
}

#[cfg(unix)]
#[test]
fn atomic_write_rejects_symlink_target_and_parent() {
    use std::os::unix::fs::symlink;
    let root = temp_root("symlink_write");
    let real_dir = root.join("real");
    fs::create_dir_all(&real_dir).unwrap();
    let link_dir = root.join("linkdir");
    symlink(&real_dir, &link_dir).unwrap();
    // 父目录是符号链接：拒绝（write_cache_atomic 用全局 cache_root，这里直接测 ensure_real_dir）
    assert!(ensure_real_dir(&link_dir).is_err());
    let target = root.join("target.jpg");
    write_jpeg(&target, 4, 4);
    let link_file = root.join("link.jpg");
    symlink(&target, &link_file).unwrap();
    assert!(!is_valid_cache_file(&link_file), "符号链接缓存文件必须拒绝");
    drop(root);
}

#[cfg(unix)]
#[test]
fn thumbnail_lifecycle_in_isolated_home() {
    // 覆盖 ready/ensure/负缓存/删书清理的完整链路（走隔离 HOME）
    let _serial = crate::api::test_env::lock_db_test_serial();
    crate::api::test_env::assert_db_isolated();
    crate::api::test_env::reset_library_state();
    reset_runtime_state_for_tests();
    let dir = crate::api::test_env::case_dir("cover_cache_lifecycle");
    let txt = crate::api::test_env::write_plain_txt(&dir, "缓存封面书", "正文。");
    let novel = crate::api::test_env::add_single_novel(&txt);
    let cover = dir.join("src.png");
    write_jpeg(&cover, 800, 600);
    crate::api::update_novel_cover(novel.id.clone(), cover.to_string_lossy().into_owned())
        .unwrap();

    // 首次 ready 为空，ensure 生成缩略图，宽度不超过请求档位
    assert_eq!(ready_thumbnail_path(&novel.id, 240).unwrap(), None);
    let path = ensure_thumbnail(&novel.id, 240)
        .unwrap()
        .expect("应生成缩略图");
    assert!(path.starts_with(cache_root()));
    let file_name = path.file_name().unwrap().to_str().unwrap().to_string();
    assert!(file_name.starts_with(&format!("{}_", novel.id)));
    assert!(file_name.ends_with("_w240.jpg"));
    let (w, _) = image::image_dimensions(&path).unwrap();
    assert!(w <= 240);
    // 第二次 ready 命中同一路径，ensure 也直接复用
    assert_eq!(
        ready_thumbnail_path(&novel.id, 240).unwrap(),
        Some(path.to_string_lossy().into_owned())
    );
    assert_eq!(
        ensure_thumbnail(&novel.id, 240).unwrap(),
        Some(path.clone())
    );

    // 换封面后旧版本缩略图被清理，新版本重新生成到新文件
    let old_version = cover_version(
        crate::api::get_novel_by_id(&novel.id)
            .unwrap()
            .unwrap()
            .cover_path
            .as_deref(),
    )
    .unwrap();
    // 改动源封面文件内容（换一张更大的图）触发版本变化
    let bigger = dir.join("src_big.png");
    write_jpeg(&bigger, 900, 700);
    crate::api::update_novel_cover(
        novel.id.clone(),
        bigger.to_string_lossy().into_owned(),
    )
    .unwrap();
    assert!(!path.exists(), "换封面后旧缩略图应被清理");
    let new_version = cover_version(
        crate::api::get_novel_by_id(&novel.id)
            .unwrap()
            .unwrap()
            .cover_path
            .as_deref(),
    )
    .unwrap();
    assert_ne!(old_version, new_version);
    assert_eq!(ready_thumbnail_path(&novel.id, 240).unwrap(), None);

    // 非法 ID 直接报错
    assert!(ready_thumbnail_path("../evil", 240).is_err());
    assert!(ensure_thumbnail("..", 240).is_err());

    // 同尺寸重写封面：封面版本必须变化（同秒内也不得复用旧版本）
    let same_size = dir.join("src_same.png");
    write_jpeg(&same_size, 900, 700);
    crate::api::update_novel_cover(
        novel.id.clone(),
        same_size.to_string_lossy().into_owned(),
    )
    .unwrap();
    let v3 = cover_version(
        crate::api::get_novel_by_id(&novel.id)
            .unwrap()
            .unwrap()
            .cover_path
            .as_deref(),
    )
    .unwrap();
    assert!(v3 != new_version, "同尺寸重写封面也必须改变版本");

    // 清空书库清理全部封面缓存
    let new_path = ensure_thumbnail(&novel.id, 240).unwrap().unwrap();
    assert!(new_path.exists());
    clear_all_cover_caches();
    assert!(!new_path.exists(), "清空书库应清理封面缩略图缓存");

    // 删书清理缓存
    let new_path = ensure_thumbnail(&novel.id, 240).unwrap().unwrap();
    assert!(new_path.exists());
    assert!(crate::api::remove_novel(novel.id.clone()).unwrap());
    assert!(!new_path.exists(), "删书应清理封面缩略图缓存");
}
