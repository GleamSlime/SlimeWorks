use super::EpubParser;
use std::fs::File;
use std::io::Write;
use std::path::{Path, PathBuf};
use zip::write::SimpleFileOptions;
use zip::{CompressionMethod, ZipWriter};

/// 构造 EPUB3（使用 nav 文档而非 NCX）测试目录标题。
fn build_epub3_nav_epub(dir: &Path, file_name: &str) -> PathBuf {
    let path = dir.join(file_name);
    let file = File::create(&path).expect("创建 epub3 文件失败");
    let mut writer = ZipWriter::new(file);
    let stored = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
    writer.start_file("mimetype", stored).unwrap();
    writer.write_all(b"application/epub+zip").unwrap();
    writer.start_file("META-INF/container.xml", stored).unwrap();
    writer
        .write_all(
            br#"<?xml version="1.0" encoding="UTF-8"?>
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>"#,
        )
        .unwrap();
    writer.start_file("OEBPS/content.opf", stored).unwrap();
    writer
        .write_all(
            r#"<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>EPUB3 导航书</dc:title>
    <dc:identifier id="bookid">urn:uuid:1a2b3c4d-0000-4000-8000-000000000010</dc:identifier>
    <dc:language>zh-CN</dc:language>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="text/chapter1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="text/chapter2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="c1"/>
    <itemref idref="c2"/>
  </spine>
</package>"#
                .as_bytes(),
        )
        .unwrap();
    writer.start_file("OEBPS/nav.xhtml", stored).unwrap();
    writer
        .write_all(
            r#"<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>目录</title></head>
<body>
<nav epub:type="toc">
  <ol>
    <li><a href="text/chapter1.xhtml">导航第一章</a></li>
    <li><a href="text/chapter2.xhtml">导航第二章</a></li>
  </ol>
</nav>
</body></html>"#
                .as_bytes(),
        )
        .unwrap();
    for (index, title) in [(1, "内页标题一"), (2, "内页标题二")] {
        let chapter = format!(
            r#"<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>{title}</title></head>
<body><p>正文{index}</p></body></html>"#
        );
        writer
            .start_file(format!("OEBPS/text/chapter{index}.xhtml"), stored)
            .unwrap();
        writer.write_all(chapter.as_bytes()).unwrap();
    }
    writer.finish().expect("写入 epub3 zip 失败");
    path
}

#[test]
fn test_parse_uses_epub3_nav_titles_before_xhtml_title() {
    crate::api::test_env::db_test_env();
    let dir = std::env::temp_dir().join(format!(
        "novel_reader_epub_epub3nav_{}",
        uuid::Uuid::new_v4()
    ));
    std::fs::create_dir_all(&dir).expect("创建临时目录失败");
    let path = build_epub3_nav_epub(&dir, "nav.epub");
    let content = EpubParser::parse(&path).expect("EPUB3 nav 应能解析");
    assert_eq!(content.chapters.len(), 2);
    assert_eq!(content.chapters[0].title, "导航第一章");
    assert_eq!(content.chapters[1].title, "导航第二章");
    std::fs::remove_dir_all(&dir).ok();
}
