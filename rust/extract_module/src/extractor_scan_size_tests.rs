use super::*;

fn touch(path: &Path, bytes: &[u8]) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, bytes).unwrap();
}

// ── scan_archives ──────────────────────────────────────────────────────

#[test]
fn scan_archives_finds_nested_archives_and_ignores_others() {
    let base = tmp_base("sw_scan");

    touch(&base.join("a.zip"), b"zip-bytes");
    // 深层嵌套目录里的压缩包必须被递归发现
    touch(&base.join("sub/b.tar.gz"), b"targz");
    touch(&base.join("sub/deep/c.7z"), b"7z7z");
    // 非压缩包文件一律忽略
    touch(&base.join("notes.txt"), b"txt");
    touch(&base.join("sub/photo.jpg"), b"jpg");
    touch(&base.join("archive-backup.rar"), b"rar");

    let found = scan_archives(base.to_str().unwrap()).unwrap();
    let names: Vec<&str> = found.iter().map(|a| a.file_name.as_str()).collect();
    // rar 虽在扫描名单内（后续解压不支持），这里只验证"发现"行为
    assert_eq!(names.len(), 4, "应发现 4 个压缩包（含嵌套目录）, got: {names:?}");
    assert!(names.contains(&"a.zip"), "got: {names:?}");
    assert!(names.contains(&"b.tar.gz"), "got: {names:?}");
    assert!(names.contains(&"c.7z"), "got: {names:?}");
    assert!(names.contains(&"archive-backup.rar"), "got: {names:?}");
    assert!(!names.contains(&"notes.txt"), "非压缩包不得混入: {names:?}");
    assert!(!names.contains(&"photo.jpg"), "非压缩包不得混入: {names:?}");

    // 嵌套目录的完整路径 + 文件大小必须如实上报
    let b = found.iter().find(|a| a.file_name == "b.tar.gz").unwrap();
    assert!(b.path.ends_with("sub/b.tar.gz"), "got: {}", b.path);
    assert_eq!(b.file_size, 5);

    // 结果按路径排序，保证 UI 展示稳定
    let mut sorted = found.iter().map(|a| a.path.clone()).collect::<Vec<_>>();
    sorted.sort();
    assert_eq!(found.iter().map(|a| a.path.clone()).collect::<Vec<_>>(), sorted);

    // 空目录返回空集合而不是报错
    let empty = base.join("empty_dir");
    fs::create_dir_all(&empty).unwrap();
    assert!(scan_archives(empty.to_str().unwrap()).unwrap().is_empty());

    // 目录不存在必须报错
    assert!(scan_archives("/nonexistent_sw_dir_xyz").is_err());

    let _ = fs::remove_dir_all(&base);
}

// ── get_dir_size ───────────────────────────────────────────────────────

#[test]
fn get_dir_size_sums_all_nested_files() {
    let base = tmp_base("sw_dsize");

    touch(&base.join("x.txt"), b"12345"); // 5 字节
    touch(&base.join("sub/y.bin"), &[0u8; 7]); // 7 字节
    touch(&base.join("sub/deep/z.dat"), b"0123456789"); // 10 字节

    assert_eq!(get_dir_size(base.to_str().unwrap()).unwrap(), 22);
}

/// 软链目录环：scan_archives / get_dir_size 曾用 path.is_dir() 无限递归 → 栈溢出。
/// 这里造一个指回父目录的软链，两个函数都必须正常返回且不重复计入。
#[cfg(unix)]
#[test]
fn recursive_scans_skip_symlink_loops() {
    let base = tmp_base("sw_symlink_loop");
    touch(&base.join("sub/a.zip"), b"zipdata");
    // sub/loop -> base：跟随软链就是无限环
    std::os::unix::fs::symlink(&base, base.join("sub/loop")).unwrap();

    let found = scan_archives(base.to_str().unwrap()).unwrap();
    assert_eq!(found.len(), 1, "软链环不得让扫描重复计数: {found:?}");
    // get_dir_size 同样只算真实文件
    assert_eq!(get_dir_size(base.to_str().unwrap()).unwrap(), 7);
    let _ = fs::remove_dir_all(&base);
}

/// copy_with_limit 的累计上限：超过 MAX_EXTRACTED_BYTES 必须报错而不是把磁盘写满。
/// 用已过阈值的计数器模拟「前面已经写了很多」，验证这一笔就被拦下。
#[test]
fn copy_with_limit_stops_on_zip_bomb() {
    let mut src: &[u8] = b"0123456789";
    let mut out: Vec<u8> = Vec::new();
    // 计数已经贴着上限：任何一笔写入都应立刻中止
    let mut total = MAX_EXTRACTED_BYTES;
    let err = copy_with_limit(&mut src, &mut out, &mut total).unwrap_err();
    assert!(err.to_string().contains("压缩炸弹"), "err={err}");
    // 未超限时正常写完并累计
    let mut src2: &[u8] = b"0123456789";
    let mut out2: Vec<u8> = Vec::new();
    let mut total2 = 0u64;
    copy_with_limit(&mut src2, &mut out2, &mut total2).unwrap();
    assert_eq!(out2.len(), 10);
    assert_eq!(total2, 10);
}

#[test]
fn get_dir_size_empty_dir_and_missing_path() {
    let base = tmp_base("sw_dsize_empty");
    // 空目录大小为 0
    assert_eq!(get_dir_size(base.to_str().unwrap()).unwrap(), 0);
    // 不存在的路径按 0 处理（调用方用它做展示，不应因缺目录而失败）
    assert_eq!(get_dir_size("/nonexistent_sw_dir_xyz").unwrap(), 0);
    let _ = fs::remove_dir_all(&base);
}

// ── extract_archive 补充路径 ───────────────────────────────────────────

#[test]
fn extract_archive_rejects_unknown_format_and_rar() {
    // 无法识别的扩展名必须报错，而不是静默产出空目录
    let result = extract_archive("/tmp/whatever.txt", "/tmp", None, &|_| {});
    assert!(result.is_err());
    // RAR 走的是明确的不支持分支
    let rar = extract_archive("/tmp/archive.rar", "/tmp", None, &|_| {});
    assert!(rar.is_err());
    assert!(rar.unwrap_err().to_string().contains("RAR"));
}

#[test]
fn extract_archive_tar_gz_roundtrip() {
    // tar.gz 走 extract_tar_gz 分支：手工构造压缩包再解压比对
    let base = tmp_base("sw_targz");
    let src = base.join("src");
    touch(&src.join("hello.txt"), b"tar-gz-payload");
    touch(&src.join("sub/nested.txt"), b"nested-bytes");

    let archive = base.join("pack.tar.gz");
    {
        let file = File::create(&archive).unwrap();
        let gz = flate2::write::GzEncoder::new(
            file,
            flate2::Compression::default(),
        );
        let mut builder = tar::Builder::new(gz);
        builder.append_dir_all("", &src).unwrap();
        let gz = builder.into_inner().unwrap();
        gz.finish().unwrap();
    }

    let out = base.join("out");
    extract_archive(archive.to_str().unwrap(), out.to_str().unwrap(), None, &|pct| {
        // 成功路径必须以 1.0 收尾
        assert_eq!(pct, 1.0);
    })
    .unwrap();
    assert_eq!(fs::read(out.join("hello.txt")).unwrap(), b"tar-gz-payload");
    assert_eq!(fs::read(out.join("sub/nested.txt")).unwrap(), b"nested-bytes");

    let _ = fs::remove_dir_all(&base);
}
