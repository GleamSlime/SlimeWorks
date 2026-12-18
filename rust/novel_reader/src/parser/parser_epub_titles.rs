use regex::Regex;
use std::collections::HashMap;
use std::fs::File;
use std::io::{BufReader, Read};
use std::path::Path;
use zip::ZipArchive;

use super::parser_epub::EpubParser;

/// 规范化 EPUB 内部路径（统一 `/`、折叠 `.`/`..`）。
pub(super) fn normalize_epub_path(path: &str) -> String {
    let cleaned = path.replace('\\', "/");
    let mut parts: Vec<&str> = Vec::new();
    for segment in cleaned.split('/') {
        match segment {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            other => parts.push(other),
        }
    }
    parts.join("/")
}

/// 相对 EPUB 文档路径解析 `href`，去掉 `#fragment` 与 `?query`。
fn resolve_epub_relative(base_document_path: &str, href: &str) -> String {
    let plain = href.split('#').next().unwrap_or(href);
    let plain = plain.split('?').next().unwrap_or(plain);
    if plain.is_empty() {
        return String::new();
    }
    if plain.starts_with('/') {
        return normalize_epub_path(plain);
    }
    let base_dir = base_document_path
        .rsplit_once('/')
        .map(|(dir, _)| dir)
        .unwrap_or("");
    if base_dir.is_empty() {
        normalize_epub_path(plain)
    } else {
        normalize_epub_path(&format!("{}/{}", base_dir, plain))
    }
}

/// 去除标签/实体并压缩空白，得到目录标签或 `<title>` 文本。
fn clean_epub_text(raw: &str) -> String {
    use std::sync::OnceLock;
    static TAG: OnceLock<Regex> = OnceLock::new();
    static NUMERIC_ENTITY: OnceLock<Regex> = OnceLock::new();
    let without_tags = TAG
        .get_or_init(|| Regex::new(r"(?s)<[^>]*>").unwrap())
        .replace_all(raw, "")
        .into_owned();
    let named = without_tags
        .replace("&nbsp;", " ")
        .replace("&emsp;", " ")
        .replace("&ensp;", " ")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&#39;", "'");
    let entity_re = NUMERIC_ENTITY
        .get_or_init(|| Regex::new(r"(?i)&#(?:x([0-9a-f]+)|([0-9]+));").unwrap());
    let decoded = entity_re.replace_all(&named, |caps: &regex::Captures<'_>| {
        let hex = caps
            .get(1)
            .and_then(|m| u32::from_str_radix(m.as_str(), 16).ok());
        let decimal = caps.get(2).and_then(|m| m.as_str().parse::<u32>().ok());
        match hex.or(decimal).and_then(char::from_u32) {
            Some(ch) => ch.to_string(),
            None => caps[0].to_string(),
        }
    });
    decoded.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// 从章节 XHTML 的 `<title>` 提取原始标题。
pub(super) fn extract_xhtml_title(html: &str) -> Option<String> {
    use std::sync::OnceLock;
    static TITLE: OnceLock<Regex> = OnceLock::new();
    let regex = TITLE.get_or_init(|| {
        Regex::new(r"(?is)<title\b[^>]*>(.*?)</title\s*>").unwrap()
    });
    let caps = regex.captures(html)?;
    let title = clean_epub_text(caps.get(1).map(|m| m.as_str()).unwrap_or(""));
    if title.is_empty() {
        None
    } else {
        Some(title)
    }
}

/// 写入 TOC 标题候选：完整路径、规范化路径、文件名，先到先得（NCX 优先于 nav）。
fn insert_epub_toc_entry(map: &mut HashMap<String, String>, raw_path: &str, label: &str) {
    let label = clean_epub_text(label);
    if label.is_empty() {
        return;
    }
    let without_fragment = raw_path.split('#').next().unwrap_or(raw_path);
    let normalized = normalize_epub_path(without_fragment);
    if normalized.is_empty() {
        return;
    }
    let raw_key = without_fragment.replace('\\', "/");
    let filename = normalized
        .rsplit('/')
        .next()
        .unwrap_or(&normalized)
        .to_string();
    for key in [raw_key, normalized, filename] {
        if key.is_empty() {
            continue;
        }
        map.entry(key).or_insert_with(|| label.clone());
    }
}

/// 读取章节 XHTML 文本；缺失/读失败返回 None（保持旧行为：保留章节不误删）。
pub(super) fn read_chapter_html_archive(
    archive: &mut ZipArchive<File>,
    resource_path: &Path,
) -> Option<String> {
    let raw_name = resource_path.to_string_lossy().replace('\\', "/");
    // 用中央目录索引探测，避免先 by_name 打开一次再重复打开同一条目。
    let entry_name = if archive.index_for_name(&raw_name).is_some() {
        raw_name
    } else {
        let normalized = normalize_epub_path(&raw_name);
        if normalized == raw_name || archive.index_for_name(&normalized).is_none() {
            return None;
        }
        normalized
    };
    let Ok(mut entry) = archive.by_name(&entry_name) else {
        return None;
    };
    if entry.is_dir() {
        return None;
    }
    let mut bytes = Vec::with_capacity(entry.size().min(16 * 1024 * 1024) as usize);
    if entry.read_to_end(&mut bytes).is_err() {
        return None;
    }
    Some(EpubParser::decode_chapter_bytes_owned(bytes))
}

/// 解析 EPUB3 nav 文档（properties="nav"）里的目录链接。
///
/// epub crate 2.1.6 只把 NCX 放进 doc.toc，不解析 EPUB3 nav；
/// 很多 XHTML 章节名因此退回 resource_id/文件名。
pub(super) fn collect_epub3_nav_titles(
    archive: &mut ZipArchive<File>,
    doc: &epub::doc::EpubDoc<BufReader<File>>,
    map: &mut HashMap<String, String>,
) {
    let Some(nav_id) = doc.get_nav_id() else {
        return;
    };
    let Some(nav_resource) = doc.resources.get(&nav_id) else {
        return;
    };
    let nav_path = normalize_epub_path(&nav_resource.path.to_string_lossy());
    let Ok(mut entry) = archive.by_name(&nav_path) else {
        return;
    };
    let mut bytes = Vec::new();
    if entry.read_to_end(&mut bytes).is_err() {
        return;
    }
    drop(entry);
    let html = EpubParser::decode_chapter_bytes_owned(bytes);
    use std::sync::OnceLock;
    static NAV: OnceLock<Regex> = OnceLock::new();
    static TOC_TYPE: OnceLock<Regex> = OnceLock::new();
    static LINK: OnceLock<Regex> = OnceLock::new();
    static HREF: OnceLock<Regex> = OnceLock::new();
    let nav_re = NAV.get_or_init(|| Regex::new(r"(?is)<nav\b([^>]*)>(.*?)</nav\s*>").unwrap());
    let toc_type_re = TOC_TYPE.get_or_init(|| {
        Regex::new(r#"(?i)\btype\s*=\s*["'][^"']*\btoc\b[^"']*["']"#).unwrap()
    });
    let mut toc_body: Option<String> = None;
    for caps in nav_re.captures_iter(&html) {
        let attrs = &caps[1];
        let body = caps.get(2).map(|m| m.as_str()).unwrap_or("");
        let is_toc = toc_type_re.is_match(attrs) || attrs.to_lowercase().contains("toc");
        if is_toc {
            toc_body = Some(body.to_string());
            break;
        }
        if toc_body.is_none() {
            toc_body = Some(body.to_string());
        }
    }
    let Some(body) = toc_body else {
        return;
    };
    let link_re = LINK.get_or_init(|| Regex::new(r"(?is)<a\b([^>]*)>(.*?)</a\s*>").unwrap());
    let href_re = HREF.get_or_init(|| {
        Regex::new(r#"(?is)\bhref\s*=\s*["']([^"']+)["']"#).unwrap()
    });
    for caps in link_re.captures_iter(&body) {
        let Some(href_cap) = href_re.captures(&caps[1]) else {
            continue;
        };
        let href = href_cap[1].trim();
        if href.is_empty()
            || href.starts_with("http:")
            || href.starts_with("https:")
            || href.starts_with("mailto:")
        {
            continue;
        }
        let label = clean_epub_text(&caps[2]);
        if label.is_empty() {
            continue;
        }
        let resolved = resolve_epub_relative(&nav_path, href);
        insert_epub_toc_entry(map, &resolved, &label);
        insert_epub_toc_entry(map, href, &label);
    }
}

/// 原始 NCX 兜底解析：epub crate 的 build_toc 在缺少 playOrder 时会丢弃 navPoint。
pub(super) fn collect_raw_ncx_titles(
    archive: &mut ZipArchive<File>,
    doc: &epub::doc::EpubDoc<BufReader<File>>,
    map: &mut HashMap<String, String>,
) {
    let ncx_resource = doc.resources.values().find(|resource| {
        let mime = resource.mime.to_lowercase();
        let path = resource.path.to_string_lossy().to_lowercase();
        mime.contains("dtbncx") || path.ends_with(".ncx")
    });
    let Some(ncx_resource) = ncx_resource else {
        return;
    };
    let ncx_path = normalize_epub_path(&ncx_resource.path.to_string_lossy());
    let Ok(mut entry) = archive.by_name(&ncx_path) else {
        return;
    };
    let mut bytes = Vec::new();
    if entry.read_to_end(&mut bytes).is_err() {
        return;
    }
    drop(entry);
    let xml = EpubParser::decode_chapter_bytes_owned(bytes);
    use std::sync::OnceLock;
    static POINT: OnceLock<Regex> = OnceLock::new();
    static LABEL: OnceLock<Regex> = OnceLock::new();
    static CONTENT: OnceLock<Regex> = OnceLock::new();
    let point_re = POINT.get_or_init(|| Regex::new(r"(?is)<navPoint\b[^>]*>(.*?)</navPoint\s*>").unwrap());
    let label_re = LABEL.get_or_init(|| Regex::new(r"(?is)<text\b[^>]*>(.*?)</text\s*>").unwrap());
    let content_re = CONTENT.get_or_init(|| {
        Regex::new(r#"(?is)<content\b[^>]*\bsrc\s*=\s*["']([^"']+)["']"#).unwrap()
    });
    for caps in point_re.captures_iter(&xml) {
        let block = caps.get(1).map(|m| m.as_str()).unwrap_or("");
        let Some(label_cap) = label_re.captures(block) else {
            continue;
        };
        let Some(content_cap) = content_re.captures(block) else {
            continue;
        };
        let label = clean_epub_text(&label_cap[1]);
        if label.is_empty() {
            continue;
        }
        let href = content_cap[1].trim();
        let resolved = resolve_epub_relative(&ncx_path, href);
        insert_epub_toc_entry(map, &resolved, &label);
        insert_epub_toc_entry(map, href, &label);
    }
}
