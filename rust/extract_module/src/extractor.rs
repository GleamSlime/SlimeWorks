use slime_logger::{sw_info, sw_error};
use std::fs::{self, File};
use std::io::BufReader;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Instant;

use anyhow::{Context, Result};

use crate::types::*;

static CANCEL_FLAG: AtomicBool = AtomicBool::new(false);

pub fn request_cancel() {
    CANCEL_FLAG.store(true, Ordering::SeqCst);
}

pub fn reset_cancel() {
    CANCEL_FLAG.store(false, Ordering::SeqCst);
}

pub fn is_cancelled() -> bool {
    CANCEL_FLAG.load(Ordering::SeqCst)
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum ArchiveFormat {
    SevenZ,
    Zip,
    Tar,
    TarGz,
    TarBz2,
    TarXz,
    Gz,
    Bz2,
    Xz,
    Rar,
}

fn detect_format(path: &str) -> Option<ArchiveFormat> {
    let p = Path::new(path);
    let lower = p.to_string_lossy().to_lowercase();
    if lower.ends_with(".7z") {
        Some(ArchiveFormat::SevenZ)
    } else if lower.ends_with(".zip") {
        Some(ArchiveFormat::Zip)
    } else if lower.ends_with(".tar.gz") || lower.ends_with(".tgz") {
        Some(ArchiveFormat::TarGz)
    } else if lower.ends_with(".tar.bz2") || lower.ends_with(".tbz2") {
        Some(ArchiveFormat::TarBz2)
    } else if lower.ends_with(".tar.xz") || lower.ends_with(".txz") {
        Some(ArchiveFormat::TarXz)
    } else if lower.ends_with(".tar") {
        Some(ArchiveFormat::Tar)
    } else if lower.ends_with(".rar") {
        Some(ArchiveFormat::Rar)
    } else if lower.ends_with(".gz") {
        Some(ArchiveFormat::Gz)
    } else if lower.ends_with(".bz2") {
        Some(ArchiveFormat::Bz2)
    } else if lower.ends_with(".xz") {
        Some(ArchiveFormat::Xz)
    } else {
        None
    }
}

fn extract_7z(archive_path: &str, output_dir: &str, password: Option<&str>) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    if let Some(pw) = password {
        if !pw.is_empty() {
            sevenz_rust2::decompress_file_with_password(archive_path, output_dir, pw.into())
                .with_context(|| format!("7z 解压失败: {}", archive_path))?;
            return Ok(());
        }
    }
    sevenz_rust2::decompress_file(archive_path, output_dir)
        .with_context(|| format!("7z 解压失败: {}", archive_path))?;
    Ok(())
}

/// 解压后累计写出体积上限。
///
/// 上传与解压两处都只看压缩体大小（8 GiB），而 zip bomb 一笔 1 MB 的包能解出 TB 级：
/// 没有这个上限，一个压缩包就能写满节点磁盘。
const MAX_EXTRACTED_BYTES: u64 = 64 * 1024 * 1024 * 1024; // 64 GiB

/// 把 zip crate 的错误翻译成中文，并且把「密码错/缺密码」与「文件损坏」区分开。
///
/// AES 条目的密码校验分两处：打开条目时校验 2 字节验证值（→ InvalidPassword），
/// 以及读完数据时校验 HMAC（→ Io(InvalidData)）。只映射前者会让密码错误的 AES 包
/// 被报成「文件损坏」，用户会误以为压缩包本身坏了而反复重下。
fn describe_zip_error(err: &zip::result::ZipError, password_given: bool) -> String {
    match err {
        zip::result::ZipError::InvalidPassword => "密码错误或未提供".to_string(),
        zip::result::ZipError::UnsupportedArchive(msg)
            if *msg == zip::result::ZipError::PASSWORD_REQUIRED =>
        {
            "该压缩包已加密，需要提供密码".to_string()
        }
        zip::result::ZipError::Io(io_err)
            if password_given && io_err.kind() == std::io::ErrorKind::InvalidData =>
        {
            // HMAC 校验失败：密码错或数据被篡改，两者都按密码问题提示
            "密码错误或未提供".to_string()
        }
        other => format!("压缩包读取失败: {}", other),
    }
}

fn extract_zip(archive_path: &str, output_dir: &str, password: Option<&str>) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    let file =
        File::open(archive_path).with_context(|| format!("无法打开 zip 文件: {}", archive_path))?;
    let mut archive = zip::ZipArchive::new(BufReader::new(file))
        .with_context(|| format!("无法读取 zip 文件: {}", archive_path))?;

    // 空串按「未提供密码」处理：UI 上密码框留空与不填语义相同
    let password = password.filter(|p| !p.is_empty());
    let password_given = password.is_some();

    let mut written_total: u64 = 0;
    for i in 0..archive.len() {
        if is_cancelled() {
            anyhow::bail!("用户取消");
        }
        // 加密条目必须走 decrypt 分支：by_index 对加密条目会返回 PASSWORD_REQUIRED
        let opened = match password {
            Some(pwd) => archive.by_index_decrypt(i, pwd.as_bytes()),
            None => archive.by_index(i),
        };
        let mut entry = match opened {
            Ok(entry) => entry,
            Err(e) => return Err(anyhow::anyhow!(describe_zip_error(&e, password_given))),
        };
        let outpath = match entry.enclosed_name() {
            Some(path) => output.join(path),
            None => continue,
        };

        if entry.is_dir() {
            crate::zip_safety::ensure_no_symlink_dir(output, &outpath)?;
        } else {
            if let Some(parent) = outpath.parent() {
                crate::zip_safety::ensure_no_symlink_dir(output, parent)?;
            }
            // 默认禁止覆盖：目标已存在就跳过。用 create_new 原子判定，
            // 避免「先 exists 再 create」并发下仍把已有文件清空。
            let mut outfile = match fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&outpath)
            {
                Ok(f) => f,
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(e) => {
                    return Err(anyhow::anyhow!(
                        "无法创建文件 {}: {}",
                        outpath.display(),
                        e
                    ))
                }
            };
            // 防 zip bomb：累计写出量超限立即中止（已解出的部分由调用方清理）
            match copy_with_limit(&mut entry, &mut outfile, &mut written_total) {
                Ok(_) => {}
                // 读取期错误（AES HMAC、坏块）同样要区分密码问题与损坏
                Err(e) => return Err(anyhow::anyhow!(describe_zip_error_anyhow(&e, password_given))),
            }
        }
    }
    Ok(())
}

/// copy_with_limit 返回的是 anyhow 错误，这里只在能判定「密码相关」时才改写文案。
fn describe_zip_error_anyhow(err: &anyhow::Error, password_given: bool) -> String {
    for cause in err.chain() {
        if let Some(zip_err) = cause.downcast_ref::<zip::result::ZipError>() {
            return describe_zip_error(zip_err, password_given);
        }
    }
    // 读取期 AES HMAC 失败是 zip 直接 new 出来的裸 io::Error，链里没有 ZipError，
    // 只 downcast ZipError 会让上面那条 Io(InvalidData) 映射永远命中不了
    if password_given {
        for cause in err.chain() {
            if let Some(io_err) = cause.downcast_ref::<std::io::Error>() {
                if io_err.kind() == std::io::ErrorKind::InvalidData {
                    return "密码错误或未提供".to_string();
                }
            }
        }
    }
    format!("{}", err)
}


/// 边读边写并累计体积，超过 [MAX_EXTRACTED_BYTES] 立即中止。
/// 单文件解压（gz/bz2/xz）与 zip 条目共用这一个卡口。
fn copy_with_limit<R: std::io::Read, W: std::io::Write>(
    reader: &mut R,
    writer: &mut W,
    total: &mut u64,
) -> Result<u64> {
    use std::io::{Read, Write};
    let mut buf = vec![0u8; 64 * 1024];
    let mut copied = 0u64;
    loop {
        let n = reader.read(&mut buf)?;
        if n == 0 {
            break;
        }
        writer.write_all(&buf[..n])?;
        copied += n as u64;
        *total = total.saturating_add(n as u64);
        if *total > MAX_EXTRACTED_BYTES {
            anyhow::bail!(
                "解压后体积超过上限 {} GiB，疑似压缩炸弹，已中止",
                MAX_EXTRACTED_BYTES / 1024 / 1024 / 1024
            );
        }
    }
    Ok(copied)
}

/// tar 系列统一走这里：`Archive::unpack` 无法卡体积，
/// 改为逐条目读取并累计写出量，超限中止（软链/设备文件照常由 unpack_in 处理）。
fn unpack_tar_limited<R: std::io::Read>(archive: &mut tar::Archive<R>, output: &Path) -> Result<()> {
    let mut total: u64 = 0;
    for entry in archive.entries()? {
        if is_cancelled() {
            anyhow::bail!("用户取消");
        }
        let mut entry = entry?;
        // header 声明的大小即可判定炸弹：真实写出量不会超过它
        total = total.saturating_add(entry.size());
        if total > MAX_EXTRACTED_BYTES {
            anyhow::bail!(
                "解压后体积超过上限 {} GiB，疑似压缩炸弹，已中止",
                MAX_EXTRACTED_BYTES / 1024 / 1024 / 1024
            );
        }
        entry.unpack_in(output)?;
    }
    Ok(())
}

fn extract_tar(archive_path: &str, output_dir: &str) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    let file =
        File::open(archive_path).with_context(|| format!("无法打开 tar 文件: {}", archive_path))?;
    let mut archive = tar::Archive::new(file);
    unpack_tar_limited(&mut archive, output)
        .with_context(|| format!("tar 解压失败: {}", archive_path))?;
    Ok(())
}

fn extract_tar_gz(archive_path: &str, output_dir: &str) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    let file = File::open(archive_path)
        .with_context(|| format!("无法打开 tar.gz 文件: {}", archive_path))?;
    let gz = flate2::read::GzDecoder::new(file);
    let mut archive = tar::Archive::new(gz);
    unpack_tar_limited(&mut archive, output)
        .with_context(|| format!("tar.gz 解压失败: {}", archive_path))?;
    Ok(())
}

fn extract_tar_bz2(archive_path: &str, output_dir: &str) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    let file = File::open(archive_path)
        .with_context(|| format!("无法打开 tar.bz2 文件: {}", archive_path))?;
    let bz2 = bzip2::read::BzDecoder::new(file);
    let mut archive = tar::Archive::new(bz2);
    unpack_tar_limited(&mut archive, output)
        .with_context(|| format!("tar.bz2 解压失败: {}", archive_path))?;
    Ok(())
}

fn extract_tar_xz(archive_path: &str, output_dir: &str) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    let file = File::open(archive_path)
        .with_context(|| format!("无法打开 tar.xz 文件: {}", archive_path))?;
    let xz = liblzma::read::XzDecoder::new(file);
    let mut archive = tar::Archive::new(xz);
    unpack_tar_limited(&mut archive, output)
        .with_context(|| format!("tar.xz 解压失败: {}", archive_path))?;
    Ok(())
}

/// 单文件解压的目标路径：已存在时改名为 `stem (2)` 等，绝不覆盖原文件。
fn create_single_output(output: &Path, stem: &str) -> Result<(std::path::PathBuf, File)> {
    for seq in 1..10_000u32 {
        let name = if seq <= 1 {
            stem.to_string()
        } else {
            format!("{stem} ({seq})")
        };
        let path = output.join(&name);
        match fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&path)
        {
            Ok(f) => return Ok((path, f)),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => {
                return Err(anyhow::anyhow!(
                    "无法创建文件 {}: {}",
                    path.display(),
                    e
                ))
            }
        }
    }
    anyhow::bail!("同名文件过多，无法为 {} 生成唯一文件名", stem)
}

fn extract_gz(archive_path: &str, output_dir: &str) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    let file =
        File::open(archive_path).with_context(|| format!("无法打开 gz 文件: {}", archive_path))?;
    let mut gz = flate2::read::GzDecoder::new(file);

    let p = Path::new(archive_path);
    let stem = p
        .file_stem()
        .unwrap_or_default()
        .to_string_lossy()
        .to_string();
    let (_outpath, mut outfile) = create_single_output(output, &stem)?;
    let mut total = 0u64;
    copy_with_limit(&mut gz, &mut outfile, &mut total)?;
    Ok(())
}

fn extract_bz2(archive_path: &str, output_dir: &str) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    let file =
        File::open(archive_path).with_context(|| format!("无法打开 bz2 文件: {}", archive_path))?;
    let mut bz2 = bzip2::read::BzDecoder::new(file);

    let p = Path::new(archive_path);
    let stem = p
        .file_stem()
        .unwrap_or_default()
        .to_string_lossy()
        .to_string();
    let (_outpath, mut outfile) = create_single_output(output, &stem)?;
    let mut total = 0u64;
    copy_with_limit(&mut bz2, &mut outfile, &mut total)?;
    Ok(())
}

fn extract_xz(archive_path: &str, output_dir: &str) -> Result<()> {
    let output = Path::new(output_dir);
    fs::create_dir_all(output)?;

    let file =
        File::open(archive_path).with_context(|| format!("无法打开 xz 文件: {}", archive_path))?;
    let mut xz = liblzma::read::XzDecoder::new(file);

    let p = Path::new(archive_path);
    let stem = p
        .file_stem()
        .unwrap_or_default()
        .to_string_lossy()
        .to_string();
    let (_outpath, mut outfile) = create_single_output(output, &stem)?;
    let mut total = 0u64;
    copy_with_limit(&mut xz, &mut outfile, &mut total)?;
    Ok(())
}

pub fn scan_archives(dir: &str) -> Result<Vec<ArchiveInfo>> {
    let path = Path::new(dir);
    if !path.exists() {
        anyhow::bail!("目录不存在: {}", dir);
    }
    let extensions = [
        "zip", "7z", "rar", "tar", "gz", "bz2", "xz", "tar.gz", "tgz",
    ];
    let mut archives = Vec::new();
    scan_archives_recursive(path, path, &extensions, &mut archives)?;
    archives.sort_by(|a, b| a.path.cmp(&b.path));
    Ok(archives)
}

fn scan_archives_recursive(
    base: &Path,
    current: &Path,
    extensions: &[&str],
    results: &mut Vec<ArchiveInfo>,
) -> Result<()> {
    scan_archives_inner(base, current, extensions, results, 0)
}

/// 与 zip_tree 同口径的防御：限深 + 跳过软链。
/// path.is_dir() 会跟随软链，用户目录里一个指向祖先的软链就会无限递归栈溢出。
fn scan_archives_inner(
    base: &Path,
    current: &Path,
    extensions: &[&str],
    results: &mut Vec<ArchiveInfo>,
    depth: usize,
) -> Result<()> {
    const MAX_DEPTH: usize = 32;
    if depth >= MAX_DEPTH || !current.exists() {
        return Ok(());
    }
    for entry in std::fs::read_dir(current)? {
        let entry = entry?;
        let path = entry.path();
        // file_type() 不跟随软链；拿不到类型的条目（并发删除/权限变化）直接跳过
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        if file_type.is_symlink() {
            continue;
        }
        if file_type.is_dir() {
            scan_archives_inner(base, &path, extensions, results, depth + 1)?;
            continue;
        }
        let file_name = path
            .file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .to_string();
        let lower = file_name.to_lowercase();
        let is_archive = extensions.iter().any(|ext| {
            if ext.contains('.') {
                lower.ends_with(ext)
            } else {
                let parts: Vec<&str> = lower.rsplitn(2, '.').collect();
                parts.first().map(|p| *p == *ext).unwrap_or(false)
            }
        });
        if is_archive {
            // 扫描期间文件被并发删除/权限变化时跳过该条目，不能 panic 炸掉整个扫描
            let Ok(metadata) = std::fs::metadata(&path)
                .or_else(|_| std::fs::symlink_metadata(&path))
            else {
                continue;
            };
            results.push(ArchiveInfo {
                path: path.to_string_lossy().to_string(),
                file_name,
                file_size: metadata.len(),
                is_password_protected: false,
            });
        }
    }
    Ok(())
}

pub fn extract_archive(
    archive_path: &str,
    output_dir: &str,
    password: Option<&str>,
    progress_callback: &dyn Fn(f64),
) -> Result<()> {
    let format = detect_format(archive_path)
        .with_context(|| format!("无法识别压缩格式: {}", archive_path))?;

    match format {
        ArchiveFormat::SevenZ => extract_7z(archive_path, output_dir, password)?,
        ArchiveFormat::Zip => extract_zip(archive_path, output_dir, password)?,
        ArchiveFormat::Tar => extract_tar(archive_path, output_dir)?,
        ArchiveFormat::TarGz => extract_tar_gz(archive_path, output_dir)?,
        ArchiveFormat::TarBz2 => extract_tar_bz2(archive_path, output_dir)?,
        ArchiveFormat::TarXz => extract_tar_xz(archive_path, output_dir)?,
        ArchiveFormat::Gz => extract_gz(archive_path, output_dir)?,
        ArchiveFormat::Bz2 => extract_bz2(archive_path, output_dir)?,
        ArchiveFormat::Xz => extract_xz(archive_path, output_dir)?,
        ArchiveFormat::Rar => {
            anyhow::bail!("RAR 格式暂不支持纯 Rust 解压，请使用 7z 或 zip 格式");
        }
    }

    progress_callback(1.0);
    Ok(())
}

pub fn calculate_output_dir(
    archive_path: &str,
    base_output: &str,
    source_dir: &str,
    mode: &ExtractOutputMode,
) -> String {
    let archive = Path::new(archive_path);
    match mode {
        ExtractOutputMode::SameDirectory => archive
            .parent()
            .unwrap_or(Path::new("."))
            .to_string_lossy()
            .to_string(),
        ExtractOutputMode::FlatToOutput => base_output.to_string(),
        ExtractOutputMode::ByArchiveName => {
            let stem = archive.file_stem().unwrap_or_default().to_string_lossy();
            let out = Path::new(base_output).join(stem.as_ref());
            out.to_string_lossy().to_string()
        }
        ExtractOutputMode::PreserveStructure => {
            let rel = Path::new(archive_path)
                .strip_prefix(source_dir)
                .unwrap_or(Path::new(archive_path));
            let parent = rel.parent().unwrap_or(Path::new("."));
            let out = Path::new(base_output).join(parent);
            out.to_string_lossy().to_string()
        }
    }
}

pub fn run_extract(
    config: &ExtractConfig,
    progress_callback: &dyn Fn(ExtractProgress),
) -> ExtractResult {
    reset_cancel();
    let start = Instant::now();

    let archives = match scan_archives(&config.source_dir) {
        Ok(a) => a,
        Err(e) => {
            return ExtractResult {
                success: false,
                total_archives: 0,
                total_file_size: 0,
                extracted_size: 0,
                elapsed_seconds: 0.0,
                failed_archives: vec![],
                error_message: Some(format!("扫描压缩包失败: {}", e)),
            };
        }
    };

    if archives.is_empty() {
        return ExtractResult {
            success: true,
            total_archives: 0,
            total_file_size: 0,
            extracted_size: 0,
            elapsed_seconds: start.elapsed().as_secs_f64(),
            failed_archives: vec![],
            error_message: Some("未找到压缩包".to_string()),
        };
    }

    let total_count = archives.len() as u32;
    let total_size: u64 = archives.iter().map(|a| a.file_size).sum();
    let mut extracted_size: u64 = 0;
    let mut failed_archives: Vec<String> = Vec::new();
    // 首个失败原因：加密包密码错时，调用方需要看到「密码错误或未提供」而不是只有文件名
    let mut first_failure_reason: Option<String> = None;
    let mut completed_count: u32 = 0;

    sw_info!(
        "开始解压: 共 {} 个压缩包, 总大小 {} 字节",
        total_count, total_size
    );

    progress_callback(ExtractProgress {
        total_archives: total_count,
        current_archive_index: 0,
        current_archive_name: String::new(),
        current_archive_progress: 0.0,
        total_progress: 0.0,
        total_file_size: total_size,
        extracted_file_size: 0,
        elapsed_seconds: 0.0,
        estimated_remaining_seconds: 0.0,
        status: ExtractStatus::Extracting,
    });

    for (idx, archive) in archives.iter().enumerate() {
        if is_cancelled() {
            sw_info!("解压已取消");
            return ExtractResult {
                success: false,
                total_archives: total_count,
                total_file_size: total_size,
                extracted_size,
                elapsed_seconds: start.elapsed().as_secs_f64(),
                failed_archives,
                error_message: Some("用户取消".to_string()),
            };
        }

        let output_dir = calculate_output_dir(
            &archive.path,
            &config.output_dir,
            &config.source_dir,
            &config.output_mode,
        );

        progress_callback(ExtractProgress {
            total_archives: total_count,
            current_archive_index: idx as u32,
            current_archive_name: archive.file_name.clone(),
            current_archive_progress: 0.0,
            total_progress: completed_count as f64 / total_count as f64,
            total_file_size: total_size,
            extracted_file_size: extracted_size,
            elapsed_seconds: start.elapsed().as_secs_f64(),
            estimated_remaining_seconds: 0.0,
            status: ExtractStatus::Extracting,
        });

        match extract_archive(
            &archive.path,
            &output_dir,
            config.password.as_deref(),
            &|pct| {
                let elapsed = start.elapsed().as_secs_f64();
                let base_progress = completed_count as f64 / total_count as f64;
                let archive_weight = 1.0 / total_count as f64;
                let total_progress = base_progress + pct * archive_weight;
                let estimated_remaining = if total_progress > 0.0 && elapsed > 0.0 {
                    elapsed / total_progress - elapsed
                } else {
                    0.0
                };
                progress_callback(ExtractProgress {
                    total_archives: total_count,
                    current_archive_index: idx as u32,
                    current_archive_name: archive.file_name.clone(),
                    current_archive_progress: pct,
                    total_progress,
                    total_file_size: total_size,
                    extracted_file_size: extracted_size,
                    elapsed_seconds: elapsed,
                    estimated_remaining_seconds: estimated_remaining,
                    status: ExtractStatus::Extracting,
                });
            },
        ) {
            Ok(()) => {
                extracted_size += archive.file_size;
                sw_info!("解压成功: {}", archive.file_name);
            }
            Err(e) => {
                sw_error!("解压失败: {} - {}", archive.file_name, e);
                failed_archives.push(archive.file_name.clone());
                // 只留第一条原因：UI 只展示一句汇总，逐条堆叠反而看不清
                if first_failure_reason.is_none() {
                    first_failure_reason = Some(e.to_string());
                }
            }
        }

        completed_count += 1;
        let elapsed = start.elapsed().as_secs_f64();
        let progress = completed_count as f64 / total_count as f64;
        let estimated_remaining = if progress > 0.0 && elapsed > 0.0 {
            elapsed / progress - elapsed
        } else {
            0.0
        };

        progress_callback(ExtractProgress {
            total_archives: total_count,
            current_archive_index: idx as u32,
            current_archive_name: archive.file_name.clone(),
            current_archive_progress: 1.0,
            total_progress: progress,
            total_file_size: total_size,
            extracted_file_size: extracted_size,
            elapsed_seconds: elapsed,
            estimated_remaining_seconds: estimated_remaining,
            status: ExtractStatus::Extracting,
        });
    }

    let elapsed = start.elapsed().as_secs_f64();
    let success = failed_archives.is_empty();

    progress_callback(ExtractProgress {
        total_archives: total_count,
        current_archive_index: total_count,
        current_archive_name: String::new(),
        current_archive_progress: 1.0,
        total_progress: 1.0,
        total_file_size: total_size,
        extracted_file_size: extracted_size,
        elapsed_seconds: elapsed,
        estimated_remaining_seconds: 0.0,
        status: if success {
            ExtractStatus::Completed
        } else {
            ExtractStatus::Failed
        },
    });

    let has_failures = !failed_archives.is_empty();
    let failed_count = failed_archives.len();
    ExtractResult {
        success,
        total_archives: total_count,
        total_file_size: total_size,
        extracted_size,
        elapsed_seconds: elapsed,
        failed_archives,
        error_message: if has_failures {
            match first_failure_reason {
                Some(reason) => Some(format!("{} 个压缩包解压失败：{}", failed_count, reason)),
                None => Some(format!("{} 个压缩包解压失败", failed_count)),
            }
        } else {
            None
        },
    }
}

/// 校验打包用的顶层目录名，返回去掉首尾空白的可写入版本。
///
/// 允许嵌套根（漫画推送恒传 `漫画名/话名` 两级），但必须**逐段**校验：
/// 旧实现一律拒掉含 `/` 的值，导致每一章推送都在打包阶段失败。
/// 逐段规则与 zip-slip 防护同口径——某一段是空串、`.`、`..`、带盘符冒号或反斜杠时，
/// 拼出的条目名就可能落到目标目录之外，或根本不是合法 zip 条目名。
fn validate_entry_root(entry_root: &str) -> Result<&str> {
    // 末尾斜杠只是目录层级收尾，对条目名无影响，先剥掉；
    // 前导斜杠代表绝对路径，必须原样保留下来被下面的空段规则拒掉。
    let trimmed = entry_root.trim().trim_end_matches('/');
    anyhow::ensure!(!trimmed.is_empty(), "压缩包顶层目录名不合法: {}", entry_root);
    for seg in trimmed.split('/') {
        anyhow::ensure!(
            !seg.is_empty(),
            "压缩包顶层目录名含空路径段: {}",
            entry_root
        );
        anyhow::ensure!(
            seg != "." && seg != "..",
            "压缩包顶层目录名不得包含 . 或 ..: {}",
            entry_root
        );
        // 反斜杠在 zip 条目名里不是分隔符，出现即说明调用方传了 Windows 路径
        anyhow::ensure!(
            !seg.contains('\\'),
            "压缩包顶层目录名不得包含反斜杠: {}",
            entry_root
        );
        // 盘符（C:）与 NTFS 备用流都带冒号，嵌套根里不应出现
        anyhow::ensure!(
            !seg.contains(':'),
            "压缩包顶层目录名不得包含盘符或冒号: {}",
            entry_root
        );
        anyhow::ensure!(
            !seg.chars().any(|c| c.is_control()),
            "压缩包顶层目录名不得包含控制字符: {}",
            entry_root
        );
    }
    Ok(trimmed)
}

#[path = "extractor_zip.rs"]
mod extractor_zip;
pub use extractor_zip::*;

#[cfg(test)]
#[path = "extractor_tests.rs"]
mod tests;
#[cfg(test)]
#[path = "extractor_zip_tests.rs"]
mod zip_tests;
#[cfg(test)]
#[path = "extractor_scan_size_tests.rs"]
mod scan_size_tests;
#[cfg(test)]
#[path = "extractor_tmp_guard.rs"]
mod tmp_guard;

/// 便捷入口：在系统临时目录创建（先清旧）固定名用例目录，结束自动删除
#[cfg(test)]
pub(crate) fn tmp_base(name: &str) -> tmp_guard::TmpBase {
    assert!(
        !name.contains(std::path::MAIN_SEPARATOR),
        "用例目录名必须是不含路径分隔符的单段名"
    );
    let dir = std::env::temp_dir().join(name);
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("创建用例临时目录失败");
    tmp_guard::TmpBase(dir)
}
