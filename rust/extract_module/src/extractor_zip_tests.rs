use super::*;
use std::io::Write;

/// zip_directory_to_tmp 的落盘名只带毫秒时间戳，同毫秒并发执行的两个打包
/// 测试会互相覆盖同一个 /tmp/sw_upload_*.zip，因此所有调用点必须串行。
static ZIP_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn lock_zip_tmp() -> std::sync::MutexGuard<'static, ()> {
    ZIP_LOCK.lock().unwrap_or_else(|e| e.into_inner())
}

fn write_file(path: &Path, content: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, content).unwrap();
}

fn zip_entry_names(zip_path: &str) -> Vec<String> {
    let file = File::open(zip_path).unwrap();
    let mut archive = zip::ZipArchive::new(file).unwrap();
    (0..archive.len())
        .map(|i| archive.by_index(i).unwrap().name().unwrap().to_string())
        .collect()
}

#[test]
fn zip_directory_skips_cache_and_preserves_structure() {
    let base = tmp_base("sw_zip_rt");
    let src = base.join("src/vol01");
    write_file(&src.join("001.jpg"), "one");
    write_file(&src.join("pages/002.jpg"), "two");
    // 本应用生成的邻近缩略图缓存，绝不能被搬去对端节点
    write_file(&src.join(".SlimeWorks/tmp/001.jpg_w320.jpg"), "cache");
    write_file(&src.join("pages/.SlimeWorks/tmp/002.jpg_w320.jpg"), "cache");
    write_file(&src.join(".DS_Store"), "junk");
    fs::create_dir_all(src.join("empty_dir")).unwrap();

    // 与其他打包测试串行，避免毫秒级时间戳重名互相覆盖
    let _guard = lock_zip_tmp();
    let zip_path = zip_directory_to_tmp(src.to_str().unwrap(), "vol01").unwrap();
    let names = zip_entry_names(&zip_path);
    assert!(names.contains(&"vol01/001.jpg".to_string()), "got: {names:?}");
    assert!(
        names.contains(&"vol01/pages/002.jpg".to_string()),
        "子目录层级必须保留, got: {names:?}"
    );
    assert!(
        names.iter().any(|n| n == "vol01/empty_dir/"),
        "空目录也要进包, got: {names:?}"
    );
    assert!(
        names.iter().all(|n| !n.contains(".SlimeWorks")),
        ".SlimeWorks 不得进包, got: {names:?}"
    );
    assert!(
        names.iter().all(|n| !n.ends_with(".DS_Store")),
        ".DS_Store 不得进包, got: {names:?}"
    );

    // 节点端拿到包后就是走这条路解压，回读一致才说明可以直接导入
    let out = base.join("out");
    extract_archive(&zip_path, out.to_str().unwrap(), None, &|_| {}).unwrap();
    assert_eq!(fs::read_to_string(out.join("vol01/001.jpg")).unwrap(), "one");
    assert_eq!(
        fs::read_to_string(out.join("vol01/pages/002.jpg")).unwrap(),
        "two"
    );
    assert!(out.join("vol01/empty_dir").is_dir());
    assert!(!out.join("vol01/.SlimeWorks").exists());

    let _ = fs::remove_file(&zip_path);
    let _ = fs::remove_dir_all(&base);
}

#[test]
fn zip_directory_rejects_unsafe_arguments() {
    // `..` 段、空段、盘符会分别把条目写到目标目录之外或写出不合法条目名
    assert!(zip_directory_to_tmp("/tmp", "../escape").is_err());
    assert!(zip_directory_to_tmp("/tmp", "a/../b").is_err());
    assert!(zip_directory_to_tmp("/tmp", "a//b").is_err());
    assert!(zip_directory_to_tmp("/tmp", "  ").is_err());
    assert!(zip_directory_to_tmp("/nonexistent_sw_dir_xyz", "ok").is_err());
}

// ── entry_root 逐段校验（P1-1）────────────────────────────────────────

#[test]
fn entry_root_accepts_nested_root() {
    // 漫画推送恒传「漫画名/话名」两级路径，旧实现一律拒掉 → 每章必失败
    assert_eq!(validate_entry_root("漫画/第1话").unwrap(), "漫画/第1话");
    // 单段仍照常可用（其他调用方兼容）
    assert_eq!(validate_entry_root("vol01").unwrap(), "vol01");
    // 末尾斜杠只是目录收尾，剥掉后仍合法
    assert_eq!(validate_entry_root("漫画/第1话/").unwrap(), "漫画/第1话");
    assert_eq!(validate_entry_root("  漫画/第1话  ").unwrap(), "漫画/第1话");
}

#[test]
fn entry_root_rejects_path_traversal_and_absolute() {
    assert!(validate_entry_root("../evil").is_err());
    assert!(validate_entry_root("漫画/../../evil").is_err());
    assert!(validate_entry_root("漫画/./第1话").is_err());
    // 前导斜杠 = 绝对路径，拆分出的首段为空，必须拒
    assert!(validate_entry_root("/abs").is_err());
    assert!(validate_entry_root("a//b").is_err());
    assert_eq!(validate_entry_root("a/").unwrap(), "a", "末尾斜杠剥掉后合法");
    // Windows 路径形态：反斜杠与盘符都不得出现在嵌套根系里
    assert!(validate_entry_root("C:\\x").is_err());
    assert!(validate_entry_root("a\\b").is_err());
    assert!(validate_entry_root("C:/x").is_err());
    assert!(validate_entry_root("").is_err());
    assert!(validate_entry_root("   ").is_err());
}

// ── 加密 zip（P1-2）───────────────────────────────────────────────────

/// 造一个 AES-256 加密的 zip：extract_module 已启用 aes-crypto，
/// 与用户实际拿到的压缩包走同一条解密路径。
fn write_aes_zip(path: &Path, password: &str, entries: &[(&str, &str)]) {
    let file = File::create(path).unwrap();
    let mut writer = zip::ZipWriter::new(file);
    for (name, content) in entries {
        let options = zip::write::SimpleFileOptions::default()
            .compression_method(zip::CompressionMethod::Deflated)
            .with_aes_encryption(zip::AesMode::Aes256, password);
        writer.start_file(*name, options).unwrap();
        writer.write_all(content.as_bytes()).unwrap();
    }
    writer.finish().unwrap();
}

fn write_plain_zip(path: &Path, entries: &[(&str, &str)]) {
    let file = File::create(path).unwrap();
    let mut writer = zip::ZipWriter::new(file);
    for (name, content) in entries {
        let options = zip::write::SimpleFileOptions::default()
                .compression_method(zip::CompressionMethod::Deflated);
        writer.start_file(*name, options).unwrap();
        writer.write_all(content.as_bytes()).unwrap();
    }
    writer.finish().unwrap();
}

/// 密码错误经 run_extract 汇总后，UI 拿到的 error_message 必须包含「密码」，
/// 否则用户只会看到「1 个压缩包解压失败」而不知道要补/改密码。
#[test]
fn run_extract_surfaces_password_error_in_message() {
    let base = tmp_base("sw_run_pw");
    let src = base.join("src");
    fs::create_dir_all(&src).unwrap();
    let archive = src.join("secret.zip");
    write_aes_zip(&archive, "正确密码", &[("a.txt", "x")]);

    let config = ExtractConfig {
        source_dir: src.to_string_lossy().into_owned(),
        output_dir: base.join("out").to_string_lossy().into_owned(),
        output_mode: ExtractOutputMode::FlatToOutput,
        password: Some("错误密码".to_string()),
        parallel_count: 1,
        delete_after_extract: false,
    };
    let result = run_extract(&config, &|_| {});
    assert!(!result.success, "密码错必须整体失败");
    assert_eq!(result.failed_archives, vec!["secret.zip".to_string()]);
    let msg = result.error_message.unwrap_or_default();
    assert!(msg.contains("密码"), "汇总信息应带出密码问题, got: {msg}");
}

#[test]
fn encrypted_zip_extracts_with_correct_password() {
    let base = tmp_base("sw_zip_pw_ok");
    let archive = base.join("secret.zip");
    write_aes_zip(&archive, "正确密码", &[("a.txt", "机密内容"), ("sub/b.txt", "第二层")]);

    let out = base.join("out");
    extract_archive(
        archive.to_str().unwrap(),
        out.to_str().unwrap(),
        Some("正确密码"),
        &|_| {},
    )
    .expect("正确密码应能解开加密 zip");

    assert_eq!(
        fs::read_to_string(out.join("a.txt")).unwrap(),
        "机密内容"
    );
    assert_eq!(
        fs::read_to_string(out.join("sub/b.txt")).unwrap(),
        "第二层"
    );
}

#[test]
fn encrypted_zip_reports_password_error_for_wrong_password() {
    let base = tmp_base("sw_zip_pw_bad");
    let archive = base.join("secret.zip");
    write_aes_zip(&archive, "正确密码", &[("a.txt", "机密内容")]);

    let out = base.join("out_bad");
    let err = extract_archive(
        archive.to_str().unwrap(),
        out.to_str().unwrap(),
        Some("错误密码"),
        &|_| {},
    )
    .unwrap_err()
    .to_string();
    // 必须明确指向密码问题，不能报成「文件损坏」让用户反复重下
    assert!(err.contains("密码"), "错误密码应报密码问题, got: {err}");
    assert!(!err.contains("损坏"), "密码错不得报成损坏, got: {err}");
}

#[test]
fn encrypted_zip_without_password_reports_need_password() {
    let base = tmp_base("sw_zip_pw_none");
    let archive = base.join("secret.zip");
    write_aes_zip(&archive, "正确密码", &[("a.txt", "机密内容")]);

    let out = base.join("out_none");
    let err = extract_archive(
        archive.to_str().unwrap(),
        out.to_str().unwrap(),
        None,
        &|_| {},
    )
    .unwrap_err()
    .to_string();
    assert!(err.contains("密码"), "缺密码应提示需要密码, got: {err}");
}

// 读取期 HMAC 失败是裸 io::Error（链里没有 ZipError），旧实现只 downcast ZipError
// 时这条映射是死代码；这里直接打真实入口证明它已激活
#[test]
fn hmac_io_error_maps_to_password_error() {
    let e = anyhow::Error::from(std::io::Error::new(
        std::io::ErrorKind::InvalidData,
        "Invalid authentication code, this could be due to an invalid password or errors in the data",
    ));
    assert_eq!(describe_zip_error_anyhow(&e, true), "密码错误或未提供");
}

// 没给密码时同样的 HMAC 错误不得被误判成「密码错」，否则用户会去改一个根本不存在的密码
#[test]
fn hmac_io_error_without_password_is_not_blamed_on_password() {
    let e = anyhow::Error::from(std::io::Error::new(
        std::io::ErrorKind::InvalidData,
        "Invalid authentication code, this could be due to an invalid password or errors in the data",
    ));
    let msg = describe_zip_error_anyhow(&e, false);
    assert_ne!(msg, "密码错误或未提供");
    assert!(!msg.contains("密码"), "got: {msg}");
}

// 真实调用链上 io::Error 常被 anyhow context 包一层，必须遍历 chain 才认得出来
#[test]
fn hmac_io_error_survives_context_wrapping() {
    let e = anyhow::Error::from(std::io::Error::new(
        std::io::ErrorKind::InvalidData,
        "Invalid authentication code",
    ))
    .context("读取压缩包条目失败");
    assert_eq!(describe_zip_error_anyhow(&e, true), "密码错误或未提供");
}

// 只有 InvalidData 才是 HMAC 语义；其它 IO 错误（磁盘满/提前 EOF）不得冒充密码问题
#[test]
fn other_io_errors_are_not_rewritten_as_password_error() {
    for kind in [
        std::io::ErrorKind::UnexpectedEof,
        std::io::ErrorKind::PermissionDenied,
        std::io::ErrorKind::ConnectionReset,
    ] {
        let e = anyhow::Error::from(std::io::Error::new(kind, "io failure"));
        let msg = describe_zip_error_anyhow(&e, true);
        assert!(!msg.contains("密码"), "kind={kind:?} 被误判, got: {msg}");
    }
}

// 原有 ZipError 分支必须保持优先级，新增的 io 识别不能把它挤掉
#[test]
fn zip_error_branch_still_takes_precedence() {
    let e = anyhow::Error::from(zip::result::ZipError::InvalidPassword);
    assert_eq!(describe_zip_error_anyhow(&e, false), "密码错误或未提供");

    let e = anyhow::Error::from(zip::result::ZipError::UnsupportedArchive(
        zip::result::ZipError::PASSWORD_REQUIRED,
    ));
    assert_eq!(
        describe_zip_error_anyhow(&e, false),
        "该压缩包已加密，需要提供密码"
    );
}

#[test]
fn plain_zip_still_extracts_with_password_supplied() {
    // 用户给密码库留了密码、但压缩包其实没加密：不能因此失败
    let base = tmp_base("sw_zip_pw_unneeded");
    let archive = base.join("plain.zip");
    write_plain_zip(&archive, &[("c.txt", "明文")]);

    let out = base.join("out_plain");
    extract_archive(
        archive.to_str().unwrap(),
        out.to_str().unwrap(),
        Some("多余密码"),
        &|_| {},
    )
    .expect("未加密包不应因多给密码而失败");
    assert_eq!(fs::read_to_string(out.join("c.txt")).unwrap(), "明文");
}

/// P1-1 端到端：漫画章节推送恒传「漫画名/话名」两级根，
/// 打包 → 节点端解压后必须还原成 目标目录/漫画名/话名/页图。
#[test]
fn zip_directory_accepts_nested_entry_root_end_to_end() {
    let base = tmp_base("sw_zip_nested");
    let src = base.join("src");
    write_file(&src.join("001.jpg"), "page-one");
    write_file(&src.join("002.jpg"), "page-two");

    let _guard = lock_zip_tmp();
    let zip_path =
        zip_directory_to_tmp(src.to_str().unwrap(), "漫画/第1话").expect("两级根必须允许");
    let names = zip_entry_names(&zip_path);
    assert!(
        names.contains(&"漫画/第1话/001.jpg".to_string()),
        "条目应带完整两级前缀, got: {names:?}"
    );

    // 节点端走同一条解压路径
    let out = base.join("out");
    extract_archive(&zip_path, out.to_str().unwrap(), None, &|_| {}).expect("解压失败");
    assert_eq!(
        fs::read_to_string(out.join("漫画/第1话/002.jpg")).unwrap(),
        "page-two"
    );

    let _ = fs::remove_file(&zip_path);
}

/// 端到端字节级往返：多文件目录 → 打包 → 解压 → 逐文件内容比对。
/// 文本 + 二进制 + 深层嵌套目录都要覆盖，证明上传链路不丢任何字节。
#[test]
fn zip_extract_roundtrip_preserves_every_byte() {
    let base = tmp_base("sw_zip_rt2");
    let src = base.join("src");

    write_file(&src.join("note.txt"), "你好，SlimeWorks");
    // 二进制载荷：0x00~0xFF 全字节点，压缩/解压任何一处丢字节都会暴露
    let binary: Vec<u8> = (0u16..256).map(|i| i as u8).collect();
    fs::create_dir_all(src.join("sub/deep")).unwrap();
    fs::write(src.join("sub/data.bin"), &binary).unwrap();
    write_file(&src.join("sub/deep/deeper.txt"), "deep-content");

    // 与其他打包测试串行，避免毫秒级时间戳重名互相覆盖
    let _guard = lock_zip_tmp();
    let zip_path = zip_directory_to_tmp(src.to_str().unwrap(), "pkg").unwrap();
    // 走节点端同一条解压路径
    let out = base.join("out");
    extract_archive(&zip_path, out.to_str().unwrap(), None, &|_| {}).unwrap();

    assert_eq!(
        fs::read(out.join("pkg/note.txt")).unwrap(),
        "你好，SlimeWorks".as_bytes()
    );
    assert_eq!(fs::read(out.join("pkg/sub/data.bin")).unwrap(), binary);
    assert_eq!(
        fs::read(out.join("pkg/sub/deep/deeper.txt")).unwrap(),
        b"deep-content"
    );

    let _ = fs::remove_file(&zip_path);
    let _ = fs::remove_dir_all(&base);
}
