//! 节点小说原文件下载（GET /node/novel_file 的实现体）。
//!
//! 只按 novel_id 反查已入库书籍并校验路径，不接受任意文件路径；供客户端
//! 把远程书籍缓存到本机，离线时仍保留原始书籍文件。

use super::novel_image::NovelCoverError;
use novel_reader::api as novel_api;
use std::fs;
use std::path::Path;

/// 读取已入库小说的原始文件字节与 Content-Type。
pub fn read_novel_file_bytes(novel_id: &str) -> Result<(Vec<u8>, String), NovelCoverError> {
    if novel_id.is_empty() {
        return Err(NovelCoverError::MissingId);
    }
    let novel = novel_api::get_novel_by_id(novel_id)
        .map_err(|_| NovelCoverError::NotFound)?
        .ok_or(NovelCoverError::NotFound)?;
    let validated = super::handlers::validate_registered_novel_file(&novel.file_path)
        .map_err(|_| NovelCoverError::NotFound)?;
    let content_type = content_type_for_path(&validated);
    let bytes = fs::read(&validated).map_err(|_| NovelCoverError::NotFound)?;
    Ok((bytes, content_type.to_string()))
}

/// 按扩展名给出书籍文件 MIME 类型。
pub fn content_type_for_path(path: &str) -> &'static str {
    let ext = Path::new(path)
        .extension()
        .and_then(|value| value.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    match ext.as_str() {
        "txt" => "text/plain; charset=utf-8",
        "epub" => "application/epub+zip",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "pdf" => "application/pdf",
        _ => "application/octet-stream",
    }
}

#[cfg(test)]
mod tests {
    use super::content_type_for_path;

    #[test]
    fn maps_supported_novel_extensions_to_content_types() {
        assert_eq!(
            content_type_for_path("/books/a.TXT"),
            "text/plain; charset=utf-8"
        );
        assert_eq!(
            content_type_for_path("/books/a.epub"),
            "application/epub+zip"
        );
        assert_eq!(content_type_for_path("/books/a.pdf"), "application/pdf");
        assert_eq!(
            content_type_for_path("/books/a.bin"),
            "application/octet-stream"
        );
    }
}
