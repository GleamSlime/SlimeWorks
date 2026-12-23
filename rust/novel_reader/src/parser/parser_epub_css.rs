use std::fs;
use std::fs::File;
use std::path::Path;

use zip::ZipArchive;

use super::parser_epub::EpubParser;

/// 按 EPUB 版本缓存合并后的 CSS；命中时不再遍历 zip 与重写 CSS 文件。
pub(super) fn load_or_extract_css(
    archive: &mut ZipArchive<File>,
    css_dir: &Path,
    book_path: &Path,
) -> String {
    let stamp = fs::metadata(book_path)
        .ok()
        .map(|meta| {
            let modified = meta
                .modified()
                .ok()
                .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|duration| duration.as_millis())
                .unwrap_or(0);
            format!("{}:{}", modified, meta.len())
        })
        .unwrap_or_default();
    let combined = css_dir.join("_combined.css");
    let meta_file = css_dir.join("_combined.meta");
    if let (Ok(cached), Ok(meta)) = (
        fs::read_to_string(&combined),
        fs::read_to_string(&meta_file),
    ) {
        if meta == stamp {
            return cached;
        }
    }
    let css = match EpubParser::extract_css(archive, css_dir) {
        Ok(css) => {
            println!("EpubParser: CSS loaded, {} bytes", css.len());
            css
        }
        Err(_) => String::new(),
    };
    let _ = fs::write(&combined, &css);
    let _ = fs::write(&meta_file, stamp);
    css
}
