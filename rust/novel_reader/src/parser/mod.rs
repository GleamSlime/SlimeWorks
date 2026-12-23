pub(crate) mod parser_docx;
mod parser_epub;
mod parser_epub_css;
mod parser_epub_images;
mod parser_epub_titles;
#[cfg(test)]
mod parser_epub_titles_tests;
pub(crate) mod parser_pdf;
mod parser_txt;

pub use parser_docx::DocxParser;
pub use parser_epub::EpubParser;
pub use parser_pdf::PdfParser;
pub use parser_txt::TxtParser;

use anyhow::Result;
use std::path::Path;

use crate::types::{NovelContent, NovelFormat, NovelMetadata};

/// 第三方解析库遇到畸形文件时的 panic 文案提取
pub(crate) fn panic_detail(payload: Box<dyn std::any::Any + Send>) -> String {
    if let Some(text) = payload.downcast_ref::<&str>() {
        (*text).to_string()
    } else if let Some(text) = payload.downcast_ref::<String>() {
        text.clone()
    } else {
        "未知 panic 载荷".to_string()
    }
}

/// 隔离单本解析中的 panic，避免拖垮整批扫描
fn guard_parse<T>(path: &Path, f: impl FnOnce() -> Result<T>) -> Result<T> {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(result) => result,
        Err(payload) => Err(anyhow::anyhow!(
            "解析 {} 时发生内部错误: {}",
            path.display(),
            panic_detail(payload)
        )),
    }
}

/// 通用解析器
pub struct NovelParser;

impl NovelParser {
    /// 根据文件格式自动选择解析器
    pub fn parse<P: AsRef<Path>>(path: P) -> Result<NovelContent> {
        let path = path.as_ref();
        let ext = path
            .extension()
            .and_then(|s| s.to_str())
            .ok_or_else(|| anyhow::anyhow!("No file extension"))?;
        let format = NovelFormat::from_extension(ext)
            .ok_or_else(|| anyhow::anyhow!("Unsupported file format: {}", ext))?;

        guard_parse(path, || match format {
            NovelFormat::Txt => TxtParser::parse(path),
            NovelFormat::Epub => EpubParser::parse(path),
            NovelFormat::Docx => DocxParser::parse(path),
            NovelFormat::Pdf => PdfParser::parse(path),
        })
    }

    /// 只统计章节数，不返回章节正文。
    pub fn count_chapters<P: AsRef<Path>>(path: P) -> Result<i32> {
        let path = path.as_ref();
        let ext = path
            .extension()
            .and_then(|s| s.to_str())
            .ok_or_else(|| anyhow::anyhow!("No file extension"))?;
        let format = NovelFormat::from_extension(ext)
            .ok_or_else(|| anyhow::anyhow!("Unsupported file format: {}", ext))?;

        guard_parse(path, || match format {
            NovelFormat::Txt => TxtParser::count_chapters(path),
            NovelFormat::Epub => Ok(EpubParser::parse(path)?.chapters.len() as i32),
            NovelFormat::Docx => Ok(DocxParser::parse(path)?.chapters.len() as i32),
            NovelFormat::Pdf => Ok(PdfParser::parse(path)?.chapters.len() as i32),
        })
    }

    /// 提取元数据
    pub fn extract_metadata<P: AsRef<Path>>(path: P) -> Result<NovelMetadata> {
        let path = path.as_ref();
        let ext = path
            .extension()
            .and_then(|s| s.to_str())
            .ok_or_else(|| anyhow::anyhow!("No file extension"))?;

        match NovelFormat::from_extension(ext) {
            Some(NovelFormat::Txt) => TxtParser::extract_metadata(path),
            Some(NovelFormat::Epub) => EpubParser::extract_metadata(path),
            Some(NovelFormat::Docx) => DocxParser::extract_metadata(path),
            Some(NovelFormat::Pdf) => PdfParser::extract_metadata(path),
            None => Err(anyhow::anyhow!("Unsupported file format: {}", ext)),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_html_strip() {
        // strip_html_tags preserves p/b/div/span/img/br/hr/h1-h6/style tags
        let html = "<html><body><p>Hello <b>World</b>!</p></body></html>";
        let text = EpubParser::strip_html_tags(html);
        assert_eq!(text, "<p>Hello <b>World</b>!</p>");

        // Unknown tags like <nav> get stripped
        let html2 = "<nav>Menu</nav><p>Content</p>";
        let text2 = EpubParser::strip_html_tags(html2);
        assert_eq!(text2, "Menu<p>Content</p>");
    }
}
