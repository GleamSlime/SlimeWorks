use anyhow::{Context, Result};
use base64::Engine;
use regex::Regex;
use std::collections::HashMap;
use std::fs::File;
use std::io::Read;
use std::path::Path;
use zip::ZipArchive;

use crate::types::{NovelChapter, NovelContent, NovelFormat, NovelMetadata};

/// 段落内的一段内容：纯文本、换行或图片引用
enum Part {
    Text(String),
    Break,
    /// word/_rels/document.xml.rels 里的关系 Id
    Image(String),
}

struct DocxParagraph {
    parts: Vec<Part>,
    style: String,
    outline: Option<usize>,
}

/// docx 文件解析器
///
/// docx 本质是 zip + Office Open XML：正文只在 `word/document.xml` 一个文件里，
/// 图片在 `word/media/*`，关系表把 `rId` 映射到图片条目。这里不引入 XML 库，
/// 用一次线性扫描把 `<w:p>` 切成段落，避免为阅读器再加一层依赖。
pub struct DocxParser;

/// 单张图片内联上限：超过就不塞 base64，防止异常文档把内存打爆
const MAX_INLINE_IMAGE_BYTES: u64 = 12 * 1024 * 1024;
/// 整本内联图片总量上限：docx 是即时解析，正文整本进内容缓存，
/// 只限制单张图仍然允许几十张图叠出几百 MB，所以再给整本设一道预算。
const MAX_BOOK_INLINE_IMAGE_BYTES: usize = 24 * 1024 * 1024;

impl DocxParser {
    /// 解析 docx，返回按章节拆好的正文（内容与 EPUB 一样是净化后的 HTML）
    pub fn parse<P: AsRef<Path>>(path: P) -> Result<NovelContent> {
        let path = path.as_ref();
        let novel_id = format!("{:x}", md5::compute(path.to_string_lossy().as_bytes()));
        let mut archive = ZipArchive::new(File::open(path).context("Failed to open docx file")?)
            .context("Failed to read docx as zip")?;

        let xml = Self::read_entry(&mut archive, "word/document.xml")
            .context("word/document.xml not found in docx")?;
        let rels = Self::load_rels(&mut archive);
        let paragraphs = Self::scan_paragraphs(&xml);
        let chapters = Self::split_chapters(&novel_id, &paragraphs, &mut archive, &rels)?;

        if chapters.is_empty() {
            return Err(anyhow::anyhow!("DOCX 文档没有可读正文"));
        }

        println!(
            "DocxParser: Parsed {} paragraphs into {} chapters",
            paragraphs.len(),
            chapters.len()
        );
        Ok(NovelContent { novel_id, chapters })
    }

    /// 提取元数据：标题/作者优先取 docProps/core.xml，缺失时回退到文件名
    pub fn extract_metadata<P: AsRef<Path>>(path: P) -> Result<NovelMetadata> {
        let path = path.as_ref();
        let metadata = std::fs::metadata(path).context("Failed to read file metadata")?;
        let fallback_title = path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("Unknown")
            .to_string();

        let mut title = None;
        let mut author = None;
        if let Ok(mut archive) = ZipArchive::new(File::open(path)?) {
            if let Ok(core) = Self::read_entry(&mut archive, "docProps/core.xml") {
                title = Self::first_dc_value(&core, "title").filter(|s| !s.trim().is_empty());
                author = Self::first_dc_value(&core, "creator").filter(|s| !s.trim().is_empty());
            }
        }

        Ok(NovelMetadata {
            id: format!("{:x}", md5::compute(path.to_string_lossy().as_bytes())),
            title: title.unwrap_or(fallback_title),
            author,
            file_path: path.to_string_lossy().to_string(),
            format: NovelFormat::Docx,
            file_size: metadata.len(),
            is_favorite: false,
            tags: Vec::new(),
            modified_at: chrono::DateTime::from(
                metadata.modified().unwrap_or(std::time::SystemTime::now()),
            ),
            added_at: chrono::Utc::now(),
            progress: 0.0,
            current_chapter_id: None,
            last_read_at: None,
            cover_path: None,
            folder_id: None,
            custom_order: None,
            notes: None,
        })
    }

    /// 从 docProps/core.xml 取 `<dc:title>` / `<dc:creator>` 一类的首个值
    fn first_dc_value(xml: &str, local: &str) -> Option<String> {
        let pattern = format!(
            r"(?s)<(?:[A-Za-z0-9_]+:)?{0}[^>]*>(.*?)</(?:[A-Za-z0-9_]+:)?{0}>",
            local
        );
        let captures = Regex::new(&pattern).ok()?.captures(xml)?;
        let raw = captures.get(1)?.as_str();
        Some(unescape_xml(raw).trim().to_string())
    }

    // ─── zip 读取 ────────────────────────────────────────────────────────

    fn read_entry(archive: &mut ZipArchive<File>, name: &str) -> Result<String> {
        let mut file = archive
            .by_name(name)
            .map_err(|e| anyhow::anyhow!("zip entry {} missing: {:?}", name, e))?;
        let mut buf = Vec::new();
        file.read_to_end(&mut buf)?;
        // OOXML 规定部件为 UTF-8；异常导出偶尔带 BOM
        if buf.starts_with(&[0xEF, 0xBB, 0xBF]) {
            buf.drain(..3);
        }
        Ok(String::from_utf8_lossy(&buf).to_string())
    }

    /// 读取 `rId → zip 条目名`，只保留内嵌图片关系（外链 TargetMode 忽略）
    fn load_rels(archive: &mut ZipArchive<File>) -> HashMap<String, String> {
        let mut map = HashMap::new();
        let Ok(xml) = Self::read_entry(archive, "word/_rels/document.xml.rels") else {
            return map;
        };
        for caps in Regex::new(r#"(?s)<Relationship\b([^>]*)>"#)
            .map(|re| re.captures_iter(&xml).collect::<Vec<_>>())
            .unwrap_or_default()
        {
            let attrs = caps.get(1).map(|m| m.as_str()).unwrap_or("");
            let Some(id) = attribute_value(attrs, "Id") else {
                continue;
            };
            let Some(target) = attribute_value(attrs, "Target") else {
                continue;
            };
            if attribute_value(attrs, "TargetMode")
                .map(|m| m.eq_ignore_ascii_case("External"))
                .unwrap_or(false)
            {
                continue;
            }
            map.insert(id.to_string(), resolve_rel_target(target.trim()));
        }
        map
    }

    // ─── document.xml 扫描 ──────────────────────────────────────────────

    /// 线性扫描正文 XML，把 `<w:p>` 还原成段落序列
    fn scan_paragraphs(xml: &str) -> Vec<DocxParagraph> {
        let mut paragraphs: Vec<DocxParagraph> = Vec::new();
        let mut current: Option<DocxParagraph> = None;
        let mut in_text = false;
        let mut i = 0usize;
        let bytes = xml.as_bytes();

        while i < bytes.len() {
            if bytes[i] != b'<' {
                // 标签之外的文本：只有 <w:t> 内部的才是正文
                let next = match xml[i..].find('<') {
                    Some(offset) => i + offset,
                    None => bytes.len(),
                };
                if in_text {
                    let raw = &xml[i..next];
                    if !raw.is_empty() {
                        if let Some(paragraph) = current.as_mut() {
                            push_text(paragraph, raw);
                        }
                    }
                }
                i = next;
                continue;
            }

            let Some((tag, next)) = Self::read_tag(xml, i) else {
                break;
            };
            i = next;
            if tag.is_comment_or_decl {
                continue;
            }

            let name = tag.local.as_str();
            match (name, tag.is_close, tag.is_self_closing) {
                ("t", false, false) => in_text = true,
                ("t", true, _) => in_text = false,
                ("p", false, _) => {
                    // 文本框里的 <w:p> 会嵌套，先把外层 flush 掉，避免段落互相吞并
                    if let Some(paragraph) = current.take() {
                        paragraphs.push(paragraph);
                    }
                    current = Some(DocxParagraph {
                        parts: Vec::new(),
                        style: String::new(),
                        outline: None,
                    });
                }
                ("p", true, _) => {
                    if let Some(paragraph) = current.take() {
                        paragraphs.push(paragraph);
                    }
                }
                ("pStyle", false, _) => {
                    if let (Some(value), Some(paragraph)) =
                        (attribute_value(&tag.attrs, "val"), current.as_mut())
                    {
                        if paragraph.style.is_empty() {
                            paragraph.style = value.to_string();
                        }
                    }
                }
                ("outlineLvl", false, _) => {
                    if let (Some(value), Some(paragraph)) =
                        (attribute_value(&tag.attrs, "val"), current.as_mut())
                    {
                        paragraph.outline = value.trim().parse::<usize>().ok().map(|v| v + 1);
                    }
                }
                ("br", false, true) | ("cr", false, true) => {
                    if let Some(paragraph) = current.as_mut() {
                        paragraph.parts.push(Part::Break);
                    }
                }
                ("tab", false, true) => {
                    if let Some(paragraph) = current.as_mut() {
                        push_text(paragraph, " ");
                    }
                }
                // DrawingML 与旧式 VML 两种图片引用写法
                ("blip", false, true) => {
                    if let (Some(id), Some(paragraph)) =
                        (attribute_value(&tag.attrs, "embed"), current.as_mut())
                    {
                        paragraph.parts.push(Part::Image(id.to_string()));
                    }
                }
                ("imagedata", false, true) => {
                    if let (Some(id), Some(paragraph)) =
                        (attribute_value(&tag.attrs, "id"), current.as_mut())
                    {
                        paragraph.parts.push(Part::Image(id.to_string()));
                    }
                }
                _ => {}
            }
        }

        if let Some(paragraph) = current.take() {
            paragraphs.push(paragraph);
        }
        paragraphs
    }

    /// 从 `<` 处取出完整标签体，返回（标签信息，下一个扫描位置）
    fn read_tag(xml: &str, start: usize) -> Option<(TagInfo, usize)> {
        let bytes = xml.as_bytes();
        let mut i = start + 1;
        // 注释 / CDATA / 处理指令里的 '>' 不算标签结束
        if xml[start..].starts_with("<!--") {
            let close = xml[start..].find("-->")?;
            return Some((
                TagInfo {
                    local: String::new(),
                    attrs: String::new(),
                    is_close: false,
                    is_self_closing: false,
                    is_comment_or_decl: true,
                },
                start + close + 3,
            ));
        }
        if xml[start..].starts_with("<!") || xml[start..].starts_with("<?") {
            let close = xml[start..].find('>')?;
            return Some((
                TagInfo {
                    local: String::new(),
                    attrs: String::new(),
                    is_close: false,
                    is_self_closing: false,
                    is_comment_or_decl: true,
                },
                start + close + 1,
            ));
        }

        // 属性值里可能出现 '>'（如 w:val="a>b"），引号内不定界
        let mut quote: Option<u8> = None;
        while i < bytes.len() {
            match bytes[i] {
                b'"' | b'\'' => {
                    if quote == Some(bytes[i]) {
                        quote = None;
                    } else if quote.is_none() {
                        quote = Some(bytes[i]);
                    }
                }
                b'>' if quote.is_none() => break,
                _ => {}
            }
            i += 1;
        }
        if i >= bytes.len() {
            return None;
        }

        let raw = xml[start + 1..i].trim();
        let mut is_close = false;
        let mut body = raw;
        if let Some(stripped) = body.strip_prefix('/') {
            is_close = true;
            body = stripped.trim();
        }
        let is_self_closing = body.ends_with('/');
        if is_self_closing {
            body = body[..body.len() - 1].trim_end();
        }
        let (name, attrs) = match body.find(char::is_whitespace) {
            Some(offset) => (&body[..offset], body[offset..].trim().to_string()),
            None => (body, String::new()),
        };
        // 取本地名：w:p / t 都按 p / t 处理
        let local = match name.rfind(':') {
            Some(colon) => name[colon + 1..].to_string(),
            None => name.to_string(),
        };
        Some((
            TagInfo {
                local,
                attrs,
                is_close,
                is_self_closing,
                is_comment_or_decl: false,
            },
            i + 1,
        ))
    }

    // ─── 分章与渲染 ─────────────────────────────────────────────────────

    fn split_chapters(
        novel_id: &str,
        paragraphs: &[DocxParagraph],
        archive: &mut ZipArchive<File>,
        rels: &HashMap<String, String>,
    ) -> Result<Vec<NovelChapter>> {
        // 整本共用一份图片额度，避免分章渲染时各章都塞满 base64
        let mut image_budget = MAX_BOOK_INLINE_IMAGE_BYTES;
        // 1) 优先用样式分章；标题太少说明样式不可靠（例如整本只有一级标题）
        let mut marks: Vec<(usize, String)> = Vec::new();
        let mut best_level: Option<usize> = None;
        for paragraph in paragraphs {
            if let Some(level) = heading_level(paragraph) {
                best_level = Some(match best_level {
                    Some(current) => current.min(level),
                    None => level,
                });
            }
        }
        if let Some(level) = best_level {
            for (index, paragraph) in paragraphs.iter().enumerate() {
                if heading_level(paragraph) == Some(level) {
                    let title = paragraph_text(paragraph).trim().to_string();
                    if !title.is_empty() && title.chars().count() <= 60 {
                        marks.push((index, title));
                    }
                }
            }
        }

        // 2) 样式不可用时退回正文标题正则（与 TXT 同一套标题习惯）
        if marks.len() < 2 {
            marks.clear();
            for (index, paragraph) in paragraphs.iter().enumerate() {
                let text = paragraph_text(paragraph).trim().to_string();
                if is_chapter_title(&text) {
                    marks.push((index, text));
                }
            }
        }

        // 3) 都不成立：整本一章
        if marks.is_empty() {
            let html = Self::render_html(&paragraphs[..], archive, rels, &mut image_budget);
            if html.trim().is_empty() {
                return Ok(Vec::new());
            }
            return Ok(vec![NovelChapter {
                id: format!("{}_chapter_0", novel_id),
                title: "全文".to_string(),
                index: 0,
                content: Some(html),
            }]);
        }

        let mut chapters: Vec<NovelChapter> = Vec::new();
        // 首个标题之前的内容（扉页、简介）不能丢
        if marks[0].0 > 0 {
            let prologue = Self::render_html(&paragraphs[..marks[0].0], archive, rels, &mut image_budget);
            if !prologue.trim().is_empty() {
                chapters.push(NovelChapter {
                    id: format!("{}_chapter_{}", novel_id, chapters.len()),
                    title: "序言/前言".to_string(),
                    index: chapters.len(),
                    content: Some(prologue),
                });
            }
        }
        for (i, (start, title)) in marks.iter().enumerate() {
            let end = marks.get(i + 1).map(|(next, _)| *next).unwrap_or(paragraphs.len());
            let html = Self::render_html(&paragraphs[*start..end], archive, rels, &mut image_budget);
            chapters.push(NovelChapter {
                id: format!("{}_chapter_{}", novel_id, chapters.len()),
                title: title.clone(),
                index: chapters.len(),
                content: Some(html),
            });
        }
        Ok(chapters)
    }

    /// 段落区间 → HTML（`<p>` 段落 + 内联图片）
    ///
    /// `image_budget` 是整本剩余的内联图片字节额度，跨章节递减，超额度后只保留文字。
    fn render_html(
        paragraphs: &[DocxParagraph],
        archive: &mut ZipArchive<File>,
        rels: &HashMap<String, String>,
        image_budget: &mut usize,
    ) -> String {
        let mut out = String::new();
        for paragraph in paragraphs {
            let mut body = String::new();
            for part in &paragraph.parts {
                match part {
                    Part::Text(text) => body.push_str(&escape_html(text)),
                    Part::Break => body.push_str("<br/>"),
                    Part::Image(rel_id) => {
                        if let Some(tag) = image_tag(archive, rels, rel_id, image_budget) {
                            body.push_str(&tag);
                        }
                    }
                }
            }
            if body.trim().is_empty() {
                continue;
            }
            out.push_str("<p>");
            out.push_str(body.trim());
            out.push_str("</p>\n");
        }
        out
    }
}

struct TagInfo {
    local: String,
    attrs: String,
    is_close: bool,
    is_self_closing: bool,
    is_comment_or_decl: bool,
}

fn push_text(paragraph: &mut DocxParagraph, raw: &str) {
    let text = unescape_xml(raw);
    if text.is_empty() {
        return;
    }
    match paragraph.parts.last_mut() {
        Some(Part::Text(existing)) => existing.push_str(&text),
        _ => paragraph.parts.push(Part::Text(text)),
    }
}

fn paragraph_text(paragraph: &DocxParagraph) -> String {
    let mut out = String::new();
    for part in &paragraph.parts {
        match part {
            Part::Text(text) => out.push_str(text),
            Part::Break => out.push('\n'),
            Part::Image(_) => out.push('\u{FFFC}'),
        }
    }
    out
}

/// 段落样式/大纲级别 → 标题层级（1 最高）
fn heading_level(paragraph: &DocxParagraph) -> Option<usize> {
    if let Some(level) = paragraph.outline {
        if (1..=3).contains(&level) {
            return Some(level);
        }
    }
    let style = paragraph.style.trim();
    if style.is_empty() {
        return None;
    }
    let lower = style.to_lowercase();
    for prefix in ["heading", "标题", "head", "h"] {
        if let Some(rest) = lower.strip_prefix(prefix) {
            let digits: String = rest.chars().filter(|c| c.is_ascii_digit()).collect();
            if let Ok(level) = digits.parse::<usize>() {
                if (1..=6).contains(&level) {
                    return Some(level);
                }
            }
        }
    }
    // WPS 导出的中文文档常把样式 id 直接写成 "1"/"2"
    if let Ok(level) = lower.parse::<usize>() {
        if (1..=3).contains(&level) {
            return Some(level);
        }
    }
    None
}

/// 正文标题判定：整段就是一个章节名才成立，避免把正文里的「第三年」当成标题
/// （PDF 复用同一套习惯，保证两种格式的分章口径一致）
pub(crate) fn is_chapter_title(text: &str) -> bool {
    let chars: Vec<char> = text.chars().collect();
    if chars.is_empty() || chars.len() > 40 || text.contains('\u{FFFC}') {
        return false;
    }
    let patterns = [
        r"(?i)^第[零一二三四五六七八九十百千万0-9]{1,10}[章节卷回篇集](\s|、|:|：|\.|$).{0,30}$",
        r"(?i)^chapter\s+[0-9ivxlcm]{1,10}(\s|$).{0,30}$",
        r"(?i)^(序章|楔子|引子|前言|后记|尾声|番外)(\s|、|:|：|$).{0,20}$",
        r"^[0-9]{1,4}[\s.、]{1,3}\S{1,20}$",
    ];
    patterns.iter().any(|pattern| {
        Regex::new(pattern)
            .map(|re| re.is_match(text))
            .unwrap_or(false)
    })
}

/// 关系 Target → zip 条目名（相对 word/，并处理 ../）
fn resolve_rel_target(target: &str) -> String {
    let normalized = target.replace('\\', "/");
    let joined = if let Some(absolute) = normalized.strip_prefix('/') {
        absolute.to_string()
    } else {
        format!("word/{}", normalized)
    };
    let mut stack: Vec<&str> = Vec::new();
    for segment in joined.split('/') {
        match segment {
            "" | "." => continue,
            ".." => {
                stack.pop();
            }
            other => stack.push(other),
        }
    }
    stack.join("/")
}

/// 从属性串里取值，属性名可带命名空间前缀（r:embed / w:val）
fn attribute_value<'a>(attrs: &'a str, name: &str) -> Option<&'a str> {
    let mut rest = attrs;
    while let Some(offset) = rest.find(name) {
        let before_ok = offset == 0
            || {
                let prev = rest.as_bytes()[offset - 1];
                // 命名空间前缀（r:embed）也要按本地名取到
                prev.is_ascii_whitespace() || prev == b':'
            };
        let after = &rest[offset + name.len()..];
        let mut chars = after.chars();
        let next_ok = chars
            .next()
            .map(|c| c == '=')
            .unwrap_or(false);
        if before_ok && next_ok {
            let value_start = offset + name.len() + 1;
            let value_part = &rest[value_start..];
            let quote = value_part.trim_start().chars().next()?;
            if quote == '"' || quote == '\'' {
                let trimmed = value_part.trim_start();
                let end = trimmed[1..].find(quote)?;
                return Some(&trimmed[1..1 + end]);
            }
        }
        rest = &rest[offset + name.len()..];
    }
    None
}

fn unescape_xml(raw: &str) -> String {
    if !raw.contains('&') {
        return raw.to_string();
    }
    let mut out = String::with_capacity(raw.len());
    let mut rest = raw;
    while let Some(offset) = rest.find('&') {
        out.push_str(&rest[..offset]);
        let tail = &rest[offset..];
        let Some(end) = tail.find(';') else {
            // 没有分号：这就是一个字面 &，不能把候选区间再往后缩
            out.push('&');
            rest = &tail[1..];
            continue;
        };
        let entity = &tail[1..end];
        let decoded = match entity {
            "amp" => Some("&"),
            "lt" => Some("<"),
            "gt" => Some(">"),
            "quot" => Some("\""),
            "apos" => Some("'"),
            "nbsp" => Some(" "),
            _ => None,
        };
        if let Some(text) = decoded {
            out.push_str(text);
            rest = &tail[end + 1..];
            continue;
        }
        // 数字实体：&#38; / &#x4E2D;
        if let Some(digits) = entity.strip_prefix('#') {
            let code = digits
                .strip_prefix("x")
                .or_else(|| digits.strip_prefix('X'))
                .and_then(|hex| u32::from_str_radix(hex, 16).ok())
                .or_else(|| digits.parse::<u32>().ok());
            if let Some(value) = code.and_then(char::from_u32) {
                out.push(value);
                rest = &tail[end + 1..];
                continue;
            }
        }
        // 无法识别的实体原样保留（连 & 一起），避免把正文里的 & 吃掉
        out.push('&');
        rest = &tail[1..];
    }
    out.push_str(rest);
    out
}

fn escape_html(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            _ => out.push(ch),
        }
    }
    out
}

/// 只有浏览器能直接显示的图片才内联，emf/wmf/tif 这类跳过
fn is_web_image(name_lower: &str) -> bool {
    [".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg"]
        .iter()
        .any(|suffix| name_lower.ends_with(suffix))
}

fn image_tag(
    archive: &mut ZipArchive<File>,
    rels: &HashMap<String, String>,
    rel_id: &str,
    image_budget: &mut usize,
) -> Option<String> {
    let entry_name = rels.get(rel_id)?;
    let lower = entry_name.to_lowercase();
    if !is_web_image(&lower) {
        return None;
    }
    let mut entry = archive.by_name(entry_name).ok()?;
    if entry.size() > MAX_INLINE_IMAGE_BYTES {
        println!("DocxParser: 跳过超大图片 {} ({} bytes)", entry_name, entry.size());
        return None;
    }
    let mut bytes = Vec::new();
    entry.read_to_end(&mut bytes).ok()?;
    let mime = super::parser_epub_images::guess_image_mime(&lower);
    let encoded = base64::engine::general_purpose::STANDARD.encode(&bytes);
    let tag = format!("<img src=\"data:{};base64,{}\"/>", mime, encoded);
    if tag.len() > *image_budget {
        println!("DocxParser: 整本图片额度已用尽，跳过 {} ({} bytes)", entry_name, tag.len());
        return None;
    }
    *image_budget -= tag.len();
    Some(tag)
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use std::io::Write;
    use std::path::PathBuf;
    use zip::write::SimpleFileOptions;
    use zip::CompressionMethod;

    fn tmp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("novel_docx_{}_{}", tag, uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    /// 用给定的段落 XML 片段拼一个最小 docx
    pub(crate) fn build_docx(dir: &Path, file_name: &str, body: &str, rels: Option<&str>) -> PathBuf {
        let path = dir.join(file_name);
        let file = File::create(&path).unwrap();
        let mut writer = zip::ZipWriter::new(file);
        let options =
            SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);

        writer.start_file("word/document.xml", options).unwrap();
        write!(
            writer,
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\
             <w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">\
             <w:body>{}</w:body></w:document>",
            body
        )
        .unwrap();

        if let Some(rels) = rels {
            writer
                .start_file("word/_rels/document.xml.rels", options)
                .unwrap();
            write!(
                writer,
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\
                 <Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">{}</Relationships>",
                rels
            )
            .unwrap();
        }

        writer.start_file("docProps/core.xml", options).unwrap();
        write!(
            writer,
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\
             <cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" \
             xmlns:dc=\"http://purl.org/dc/elements/1.1/\">\
             <dc:title>元数据标题</dc:title><dc:creator>某作者</dc:creator></cp:coreProperties>"
        )
        .unwrap();

        writer.finish().unwrap();
        path
    }

    pub(crate) fn para(text: &str) -> String {
        format!("<w:p><w:r><w:t xml:space=\"preserve\">{}</w:t></w:r></w:p>", text)
    }

    pub(crate) fn styled_para(style: &str, text: &str) -> String {
        format!(
            "<w:p><w:pPr><w:pStyle w:val=\"{}\"/></w:pPr><w:r><w:t>{}</w:t></w:r></w:p>",
            style, text
        )
    }

    /// 1x1 PNG，用于验证图片内联
    fn tiny_png() -> Vec<u8> {
        base64::engine::general_purpose::STANDARD
            .decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
            .unwrap()
    }

    /// 引用了 word/media/image1.png 的图片段落
    pub(crate) const IMAGE_PARA: &str = "<w:p><w:r><w:drawing><wp:inline><a:graphic xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">\
             <a:graphicData><pic xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">\
             <a:blip r:embed=\"rId7\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"/></pic>\
             </a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>";

    /// 拼一个真带图片条目的最小 docx（api 层的样本剥离测试要用 zip 里的 media）
    pub(crate) fn build_docx_with_image(dir: &Path, file_name: &str, body: &str) -> PathBuf {
        let path = dir.join(file_name);
        let file = File::create(&path).unwrap();
        let mut writer = zip::ZipWriter::new(file);
        let options =
            SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);
        writer.start_file("word/document.xml", options).unwrap();
        write!(writer, "<w:document><w:body>{}</w:body></w:document>", body).unwrap();
        writer
            .start_file("word/_rels/document.xml.rels", options)
            .unwrap();
        write!(writer, "<Relationships><Relationship Id=\"rId7\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/image1.png\"/></Relationships>").unwrap();
        writer.start_file("word/media/image1.png", options).unwrap();
        writer.write_all(&tiny_png()).unwrap();
        writer.finish().unwrap();
        path
    }

    #[test]
    fn splits_chapters_by_heading_style() {
        let dir = tmp_dir("heading");
        let body = format!(
            "{}{}{}{}",
            styled_para("Heading1", "第一章 起风"),
            para("那是个动荡的年代。"),
            styled_para("Heading1", "第二章 过客"),
            para("他在小镇停留了三日。"),
        );
        let path = build_docx(&dir, "样式分章.docx", &body, None);

        let content = DocxParser::parse(&path).expect("docx 解析应成功");
        assert_eq!(content.chapters.len(), 2, "两个一级标题应切成两章");
        assert_eq!(content.chapters[0].title, "第一章 起风");
        assert_eq!(content.chapters[1].title, "第二章 过客");
        let ch0 = content.chapters[0].content.as_ref().unwrap();
        assert!(ch0.contains("<p>第一章 起风</p>"), "标题段应保留在正文首段");
        assert!(ch0.contains("动荡的年代"));
        assert!(!ch0.contains("小镇"), "第二章正文不应串进第一章");

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn falls_back_to_title_pattern_when_no_styles() {
        let dir = tmp_dir("fallback");
        let body = format!(
            "{}{}{}{}",
            para("简介：一本书。"),
            para("第一章 序幕"),
            para("正文甲。"),
            para("第二章 结局"),
        );
        let path = build_docx(&dir, "无样式.docx", &body, None);

        let content = DocxParser::parse(&path).expect("docx 解析应成功");
        assert_eq!(content.chapters.len(), 3, "序言 + 两章");
        assert_eq!(content.chapters[0].title, "序言/前言");
        assert!(content.chapters[0]
            .content
            .as_ref()
            .unwrap()
            .contains("简介：一本书"));
        assert_eq!(content.chapters[1].title, "第一章 序幕");
        assert_eq!(content.chapters[2].title, "第二章 结局");

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn unescapes_entities_and_ignores_deleted_text() {
        let dir = tmp_dir("entity");
        let body = "<w:p><w:r><w:t>甲 &amp; 乙 &lt;丙&gt; &#x4E2D;</w:t></w:r>\
                    <w:del><w:r><w:delText>删掉的字</w:delText></w:r></w:del>\
                    <w:r><w:tab/><w:br/><w:t>丁</w:t></w:r></w:p>";
        let path = build_docx(&dir, "转义.docx", body, None);

        let content = DocxParser::parse(&path).expect("docx 解析应成功");
        let html = content.chapters[0].content.as_ref().unwrap();
        assert!(html.contains("甲 &amp; 乙 &lt;丙&gt; 中"), "实体应解码后再转义: {}", html);
        assert!(html.contains("<br/>"), "w:br 应转成换行标记");
        assert!(!html.contains("删掉的字"), "修订删除的文字不应出现");

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn inlines_media_images_as_data_uri() {
        let dir = tmp_dir("image");
        let path = build_docx_with_image(
            &dir,
            "插图.docx",
            &format!(
                "{}{}{}",
                styled_para("Heading1", "第一章"),
                para("插图前。"),
                IMAGE_PARA
            ),
        );

        let content = DocxParser::parse(&path).expect("带插图 docx 解析应成功");
        let html = content.chapters[0].content.as_ref().unwrap();
        assert!(
            html.contains("data:image/png;base64,"),
            "引用到的图片应内联成 data URI"
        );

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn extracts_metadata_and_rejects_missing_document() {
        let dir = tmp_dir("meta");
        let path = build_docx(&dir, "元数据.docx", &para("正文"), None);
        let meta = DocxParser::extract_metadata(&path).expect("元数据提取应成功");
        assert_eq!(meta.title, "元数据标题", "标题优先取 dc:title");
        assert_eq!(meta.author.as_deref(), Some("某作者"));
        assert_eq!(meta.format, NovelFormat::Docx);
        assert_eq!(meta.file_size, std::fs::metadata(&path).unwrap().len());
        assert_eq!(meta.id.len(), 32);

        // 缺 word/document.xml 的伪 docx 必须报错而不是 panic
        let broken = dir.join("坏文件.docx");
        let file = File::create(&broken).unwrap();
        let mut writer = zip::ZipWriter::new(file);
        writer
            .start_file("word/settings.xml", SimpleFileOptions::default())
            .unwrap();
        writer.write_all(b"<w:settings/>").unwrap();
        writer.finish().unwrap();
        assert!(DocxParser::parse(&broken).is_err(), "缺正文部件应报错");

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn resolves_relative_targets_and_skips_external_rels() {
        assert_eq!(resolve_rel_target("media/image1.png"), "word/media/image1.png");
        assert_eq!(resolve_rel_target("/word/media/a.png"), "word/media/a.png");
        assert_eq!(
            resolve_rel_target("../docProps/core.xml"),
            "docProps/core.xml"
        );
        let attrs = "Id=\"rId1\" Type=\"image\" Target=\"media/1.png\" TargetMode=\"External\"";
        assert_eq!(attribute_value(attrs, "TargetMode"), Some("External"));
        assert_eq!(attribute_value(attrs, "Target"), Some("media/1.png"));
        assert_eq!(attribute_value(attrs, "Id"), Some("rId1"));
        // 前缀属性名（r:embed）按本地名取值
        assert_eq!(
            attribute_value("r:embed=\"rId9\" cstate=\"print\"", "embed"),
            Some("rId9")
        );
        assert_eq!(attribute_value("Id=\"rId1\"", "Target"), None);
    }

    #[test]
    fn chapter_title_guard_rejects_body_sentences() {
        assert!(is_chapter_title("第一章 起风"));
        assert!(is_chapter_title("Chapter 12"));
        assert!(is_chapter_title("12. 方法"));
        assert!(is_chapter_title("番外 若云传"));
        // 正文里的时间/数量表达不能被当成分章标题
        assert!(!is_chapter_title("那是第三章里提到的场景，风从海面吹来。"));
        assert!(!is_chapter_title("2020 年春天他回到了故乡，此后再也没有离开过这座小城。"));
    }

    #[test]
    fn unescape_xml_handles_broken_entities() {
        assert_eq!(unescape_xml("a & b"), "a & b");
        assert_eq!(unescape_xml("&unknown"), "&unknown");
        assert_eq!(unescape_xml("&#38;&#60;"), "&<");
        assert_eq!(unescape_xml("&amp;amp;"), "&amp;");
    }
}
