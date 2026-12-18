use super::*;

// ── detect_format ──────────────────────────────────────────────────────

#[test]
fn detect_format_7z() {
    assert_eq!(detect_format("archive.7z"), Some(ArchiveFormat::SevenZ));
}

#[test]
fn detect_format_zip() {
    assert_eq!(detect_format("archive.zip"), Some(ArchiveFormat::Zip));
}

#[test]
fn detect_format_tar() {
    assert_eq!(detect_format("archive.tar"), Some(ArchiveFormat::Tar));
}

#[test]
fn detect_format_tar_gz() {
    assert_eq!(detect_format("archive.tar.gz"), Some(ArchiveFormat::TarGz));
    assert_eq!(detect_format("archive.tgz"), Some(ArchiveFormat::TarGz));
}

#[test]
fn detect_format_tar_bz2() {
    assert_eq!(
        detect_format("archive.tar.bz2"),
        Some(ArchiveFormat::TarBz2)
    );
    assert_eq!(detect_format("archive.tbz2"), Some(ArchiveFormat::TarBz2));
}

#[test]
fn detect_format_tar_xz() {
    assert_eq!(detect_format("archive.tar.xz"), Some(ArchiveFormat::TarXz));
    assert_eq!(detect_format("archive.txz"), Some(ArchiveFormat::TarXz));
}

#[test]
fn detect_format_gz() {
    assert_eq!(detect_format("file.gz"), Some(ArchiveFormat::Gz));
}

#[test]
fn detect_format_bz2() {
    assert_eq!(detect_format("file.bz2"), Some(ArchiveFormat::Bz2));
}

#[test]
fn detect_format_xz() {
    assert_eq!(detect_format("file.xz"), Some(ArchiveFormat::Xz));
}

#[test]
fn detect_format_rar() {
    assert_eq!(detect_format("archive.rar"), Some(ArchiveFormat::Rar));
}

#[test]
fn detect_format_unknown() {
    assert_eq!(detect_format("file.txt"), None);
    assert_eq!(detect_format("file.pdf"), None);
    assert_eq!(detect_format("archive.abc"), None);
}

#[test]
fn detect_format_case_insensitive() {
    assert_eq!(detect_format("archive.ZIP"), Some(ArchiveFormat::Zip));
    assert_eq!(detect_format("archive.7Z"), Some(ArchiveFormat::SevenZ));
    assert_eq!(detect_format("archive.Rar"), Some(ArchiveFormat::Rar));
}

#[test]
fn detect_format_path_with_dirs() {
    assert_eq!(
        detect_format("/some/path/to/archive.zip"),
        Some(ArchiveFormat::Zip)
    );
    assert_eq!(
        detect_format("C:\\Users\\test\\file.7z"),
        Some(ArchiveFormat::SevenZ)
    );
}

// ── calculate_output_dir ───────────────────────────────────────────────

#[test]
fn calculate_output_dir_same_directory() {
    let result = calculate_output_dir(
        "/source/sub/archive.zip",
        "/output",
        "/source",
        &ExtractOutputMode::SameDirectory,
    );
    // 期望值用 Path 构造，避免硬编码分隔符导致跨平台（Windows）失败
    let expected = Path::new("/source/sub").to_string_lossy().to_string();
    assert_eq!(result, expected);
}

#[test]
fn calculate_output_dir_flat_to_output() {
    let result = calculate_output_dir(
        "/source/sub/archive.zip",
        "/output",
        "/source",
        &ExtractOutputMode::FlatToOutput,
    );
    assert_eq!(result, "/output");
}

#[test]
fn calculate_output_dir_by_archive_name() {
    let result = calculate_output_dir(
        "/source/archive.zip",
        "/output",
        "/source",
        &ExtractOutputMode::ByArchiveName,
    );
    let expected = Path::new("/output")
        .join("archive")
        .to_string_lossy()
        .to_string();
    assert_eq!(result, expected);
}

#[test]
fn calculate_output_dir_preserve_structure() {
    let result = calculate_output_dir(
        "/source/sub/deep/archive.zip",
        "/output",
        "/source",
        &ExtractOutputMode::PreserveStructure,
    );
    let expected = Path::new("/output")
        .join("sub/deep")
        .to_string_lossy()
        .to_string();
    assert_eq!(result, expected);
}

#[test]
fn calculate_output_dir_preserve_structure_top_level() {
    let result = calculate_output_dir(
        "/source/archive.zip",
        "/output",
        "/source",
        &ExtractOutputMode::PreserveStructure,
    );
    // 顶层压缩包相对父目录为空，输出即 base_output 本身（经 Path 规整）
    let expected = Path::new("/output")
        .join("")
        .to_string_lossy()
        .to_string();
    assert_eq!(result, expected);
}

// ── cancel flag ────────────────────────────────────────────────────────

#[test]
fn cancel_flag_reset_and_check() {
    reset_cancel();
    assert!(!is_cancelled());
    request_cancel();
    assert!(is_cancelled());
    reset_cancel();
    assert!(!is_cancelled());
}
