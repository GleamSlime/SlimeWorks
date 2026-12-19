use anyhow::{Context, Result};
use regex::Regex;
use std::collections::HashMap;
use std::path::Path;

use crate::types::{NovelChapter, NovelContent, NovelFormat, NovelMetadata};

/// 一个排版段落：文本 + 是否带首行缩进（用于跨页续段判断）
#[derive(Debug)]
struct PdfParagraph {
    text: String,
    starts_indented: bool,
    /// 该段落在页序列中的起始页（0 基）
    page: usize,
    /// 该段落实际结束于哪一页，便于连续跨页时逐级接下去
    end_page: usize,
    /// 段落末行是否接近整页宽度（是则说明被分页切断，可跨页续接）
    last_line_full: bool,
}

/// pdf 文件解析器
///
/// 只做**文字层** PDF：pdf-extract（lopdf）按页取出带换行的文本，再用中文排版
/// 习惯（首行缩进 + 行尾写满）重排段落，分章优先用 PDF 书签，其次用标题正则。
/// 扫描版 PDF 没有文字层，抽出来是空的，必须明确报错而不是静默生成一本空书。
pub struct PdfParser;

/// 每页平均少于这个字符数就判定为无文字层（扫描版/纯图集）
const MIN_CHARS_PER_PAGE: f64 = 20.0;

impl PdfParser {
    pub fn parse<P: AsRef<Path>>(path: P) -> Result<NovelContent> {
        let path = path.as_ref();
        // pdf-extract 遇到畸形 PDF 会直接 panic，单本损坏不能拖垮整个扫描进程
        match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| Self::parse_inner(path))) {
            Ok(result) => result,
            Err(payload) => Err(anyhow::anyhow!(
                "PDF 文件结构损坏，解析失败: {}",
                super::panic_detail(payload)
            )),
        }
    }

    fn parse_inner(path: &Path) -> Result<NovelContent> {
        let novel_id = format!("{:x}", md5::compute(path.to_string_lossy().as_bytes()));

        let pages = pdf_extract::extract_text_by_pages(path)
            .map_err(|e| anyhow::anyhow!("Failed to extract pdf text: {:?}", e))?;
        if pages.is_empty() {
            return Err(anyhow::anyhow!("PDF 中没有可解析的页面"));
        }

        let meaningful: usize = pages
            .iter()
            .map(|page| page.chars().filter(|c| !c.is_whitespace()).count())
            .sum();
        let average = meaningful as f64 / pages.len() as f64;
        if average < MIN_CHARS_PER_PAGE {
            return Err(anyhow::anyhow!(
                "该 PDF 没有文字层（每页平均 {:.1} 个字符），疑似扫描版，需先 OCR 再导入",
                average
            ));
        }

        let paragraphs = Self::build_paragraphs(&pages);
        if paragraphs.is_empty() {
            return Err(anyhow::anyhow!("PDF 正文清洗后为空"));
        }
        let chapters = Self::split_chapters(&novel_id, path, &paragraphs).context("PDF 分章失败")?;

        println!(
            "PdfParser: {} pages -> {} paragraphs -> {} chapters",
            pages.len(),
            paragraphs.len(),
            chapters.len()
        );
        Ok(NovelContent { novel_id, chapters })
    }

    /// 提取元数据：PDF 的 /Title 经常是导出路径或 Word 文件名，一律以书名为准更稳
    pub fn extract_metadata<P: AsRef<Path>>(path: P) -> Result<NovelMetadata> {
        let path = path.as_ref();
        let metadata = std::fs::metadata(path).context("Failed to read file metadata")?;
        let title = path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("Unknown")
            .to_string();

        Ok(NovelMetadata {
            id: format!("{:x}", md5::compute(path.to_string_lossy().as_bytes())),
            title,
            author: None,
            file_path: path.to_string_lossy().to_string(),
            format: NovelFormat::Pdf,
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

    // ─── 文本清洗与段落重排 ──────────────────────────────────────────────

    /// 页文本 → 段落列表：去掉页码/页眉页脚，把被硬换行切断的句子重新接回一段
    fn build_paragraphs(pages: &[String]) -> Vec<PdfParagraph> {
        let noise = Self::collect_repeated_lines(pages);
        let mut result: Vec<PdfParagraph> = Vec::new();

        for (page_index, page) in pages.iter().enumerate() {
            // 只去行尾空白：行首缩进是中文段落起点的核心信号，必须保留
            let raw_lines: Vec<&str> = page
                .lines()
                .map(|line| line.trim_end_matches(|c| c == ' ' || c == '\t'))
                .filter(|line| !line.trim().is_empty())
                .collect();
            // 满行阈值以本页最长行为基准，排版宽度是按页统一的
            let widest = raw_lines
                .iter()
                .map(|line| line.trim().chars().count())
                .max()
                .unwrap_or(0);

            // 上一行（未被丢弃的那行）长度；None 表示连续性被打断，下一行按段首处理
            let mut previous_len: Option<usize> = None;
            for raw in raw_lines {
                let text = raw.trim();
                if is_page_number_line(text) || noise.contains(&normalize_key(text)) {
                    previous_len = None;
                    continue;
                }
                let starts_indented = raw.starts_with('\u{3000}') || raw.starts_with("  ");
                let line_len = text.chars().count();
                let line_full = is_full_line(line_len, widest);

                // 续行条件：本行没有段首缩进，且上一行写满了行宽（说明句子被排版切断）
                let continues = !starts_indented
                    && previous_len
                        .map(|len| is_full_line(len, widest))
                        .unwrap_or(false);

                if continues {
                    if let Some(last) = result.last_mut() {
                        last.text.push_str(&join_fragment(&last.text, text));
                        last.end_page = page_index;
                        last.last_line_full = line_full;
                        previous_len = Some(line_len);
                        continue;
                    }
                }
                result.push(PdfParagraph {
                    text: text.to_string(),
                    starts_indented,
                    page: page_index,
                    end_page: page_index,
                    last_line_full: line_full,
                });
                previous_len = Some(line_len);
            }
        }

        Self::merge_across_pages(result)
    }

    /// 段落在分页处被切断时（上段末行写满且无句末标点、下段没有缩进）把它们接起来
    fn merge_across_pages(paragraphs: Vec<PdfParagraph>) -> Vec<PdfParagraph> {
        let mut merged: Vec<PdfParagraph> = Vec::with_capacity(paragraphs.len());
        for paragraph in paragraphs {
            let should_join = merged
                .last()
                .map(|last: &PdfParagraph| {
                    last.last_line_full
                        && paragraph.page == last.end_page + 1
                        && !paragraph.starts_indented
                        && !ends_sentence(&last.text)
                })
                .unwrap_or(false);
            if should_join {
                if let Some(last) = merged.last_mut() {
                    last.text.push_str(&join_fragment(&last.text, &paragraph.text));
                    last.end_page = paragraph.end_page;
                    last.last_line_full = paragraph.last_line_full;
                    continue;
                }
            }
            merged.push(paragraph);
        }
        merged
    }

    /// 出现在多数页面上的短行按页眉/页脚处理（书名、站点水印都属此类）
    fn collect_repeated_lines(pages: &[String]) -> std::collections::HashSet<String> {
        let mut counts: HashMap<String, usize> = HashMap::new();
        let usable = pages
            .iter()
            .filter(|page| !page.trim().is_empty())
            .count()
            .max(1);

        for page in pages {
            let lines: Vec<&str> = page
                .lines()
                .map(|line| line.trim())
                .filter(|line| !line.is_empty())
                .collect();
            let mut page_keys: std::collections::HashSet<&str> = std::collections::HashSet::new();
            // 只看每页首尾各两行，正文里重复出现的句子不该被当成页眉
            for line in lines.iter().take(2).chain(lines.iter().rev().take(2)) {
                if line.chars().count() <= 40 {
                    page_keys.insert(line);
                }
            }
            for key in page_keys {
                *counts.entry(normalize_key(key)).or_insert(0) += 1;
            }
        }

        counts
            .into_iter()
            .filter(|(key, count)| {
                // 至少重复两次、覆盖过半页面，且带句读的长句子不当页眉（那是正文复句）
                *count >= 2
                    && *count * 100 >= usable * 50
                    && !key
                        .chars()
                        .any(|c| matches!(c, '。' | '，' | '！' | '？' | '；' | '、'))
            })
            .map(|(key, _)| key)
            .collect()
    }

    // ─── 分章 ───────────────────────────────────────────────────────────

    fn split_chapters(
        novel_id: &str,
        path: &Path,
        paragraphs: &[PdfParagraph],
    ) -> Result<Vec<NovelChapter>> {
        // 1) PDF 书签最干净；没有书签或书签不可用时退回标题正则
        let marks = Self::marks_from_outline(path, paragraphs)
            .or_else(|| Self::marks_from_titles(paragraphs));

        let Some(marks) = marks else {
            println!("PdfParser: 未识别到章节结构，整本作为单章");
            return Ok(vec![NovelChapter {
                id: format!("{}_chapter_0", novel_id),
                title: "全文".to_string(),
                index: 0,
                content: Some(render_html(paragraphs)),
            }]);
        };

        println!("PdfParser: 识别到 {} 个章节起点", marks.len());
        Ok(Self::chapters_from_marks(novel_id, paragraphs, &marks))
    }

    /// 标题正则 → 段落下标：命中太少（结构不明）或太多（正文短句误判）都视为不可信
    fn marks_from_titles(paragraphs: &[PdfParagraph]) -> Option<Vec<(usize, String)>> {
        let mut marks: Vec<(usize, String)> = Vec::new();
        for (index, paragraph) in paragraphs.iter().enumerate() {
            let title = paragraph.text.trim();
            if title.chars().count() > 60 {
                continue;
            }
            if super::parser_docx::is_chapter_title(title) {
                marks.push((index, title.to_string()));
            }
        }

        let total = paragraphs.len().max(1);
        if marks.len() < 2 || marks.len() * 2 > total {
            return None;
        }
        Some(marks)
    }

    /// 书签 → 段落下标：标题取书签文字，位置取该书签页码落在的第一个段落
    fn marks_from_outline(
        path: &Path,
        paragraphs: &[PdfParagraph],
    ) -> Option<Vec<(usize, String)>> {
        let doc = lopdf::Document::load(path).ok()?;
        let toc = doc.get_toc().ok()?;
        let total_pages = paragraphs.last().map(|p| p.end_page + 1).unwrap_or(0);

        let mut marks: Vec<(usize, String)> = Vec::new();
        let mut last_position = 0usize;
        for entry in toc.toc.iter().filter(|entry| entry.level == 1) {
            let title = entry.title.trim();
            if title.is_empty() {
                continue;
            }
            // 页码 1 基；越界书签钳到最后一页，位置必须严格递增，否则是复制出来的假书签
            let page_index = (entry.page.max(1) as usize - 1).min(total_pages.saturating_sub(1));
            let Some(position) = paragraphs.iter().position(|p| p.end_page >= page_index) else {
                continue;
            };
            if position < last_position {
                continue;
            }
            marks.push((position, title.to_string()));
            last_position = position + 1;
        }

        if marks.len() >= 2 {
            Some(marks)
        } else {
            None
        }
    }

    fn chapters_from_marks(
        novel_id: &str,
        paragraphs: &[PdfParagraph],
        marks: &[(usize, String)],
    ) -> Vec<NovelChapter> {
        let mut chapters: Vec<NovelChapter> = Vec::new();
        if marks[0].0 > 0 {
            let head = render_html(&paragraphs[..marks[0].0]);
            if !head.trim().is_empty() {
                chapters.push(NovelChapter {
                    id: format!("{}_chapter_{}", novel_id, chapters.len()),
                    title: "序言/前言".to_string(),
                    index: chapters.len(),
                    content: Some(head),
                });
            }
        }
        for (i, (start, title)) in marks.iter().enumerate() {
            let end = marks
                .get(i + 1)
                .map(|(next, _)| *next)
                .unwrap_or(paragraphs.len());
            chapters.push(NovelChapter {
                id: format!("{}_chapter_{}", novel_id, chapters.len()),
                title: title.clone(),
                index: chapters.len(),
                content: Some(render_html(&paragraphs[*start..end])),
            });
        }
        chapters
    }
}

fn render_html(paragraphs: &[PdfParagraph]) -> String {
    let mut out = String::new();
    for paragraph in paragraphs {
        let text = paragraph.text.trim();
        if text.is_empty() {
            continue;
        }
        out.push_str("<p>");
        out.push_str(&escape_html(text));
        out.push_str("</p>\n");
    }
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

/// 归一化后再比较，避免行内空格数不同导致页眉漏判
fn normalize_key(line: &str) -> String {
    line.chars()
        .filter(|c| !c.is_whitespace())
        .flat_map(|c| c.to_lowercase())
        .collect()
}

fn is_page_number_line(line: &str) -> bool {
    static PATTERNS: [&str; 3] = [
        r"^[\s\-–—·~]*\d{1,4}[\s\-–—·~]*$",
        r"^[\s\-–—·~]*第\s*\d{1,4}\s*页[\s\-–—·~]*$",
        r"^[-–—]\s*\d{1,4}\s*[-–—]$",
    ];
    PATTERNS.iter().any(|pattern| {
        Regex::new(pattern)
            .map(|re| re.is_match(line))
            .unwrap_or(false)
    })
}

fn ends_sentence(text: &str) -> bool {
    text.ends_with('。')
        || text.ends_with('？')
        || text.ends_with('！')
        || text.ends_with('”')
        || text.ends_with('』')
        || text.ends_with('…')
        || text.ends_with('.')
        || text.ends_with('!')
        || text.ends_with('?')
}

/// 是否接近整页行宽（说明句子被排版切断，而非段落结束）
fn is_full_line(line_len: usize, widest: usize) -> bool {
    widest > 0 && line_len * 100 >= widest * 85
}

/// 中文直接相连，英文之间补空格
fn join_fragment(previous: &str, next: &str) -> String {
    let prev_char = previous.chars().next_back();
    let next_char = next.chars().next();
    let needs_space = prev_char
        .zip(next_char)
        .map(|(a, b)| a.is_ascii_alphanumeric() && b.is_ascii_alphanumeric())
        .unwrap_or(false);
    if needs_space {
        format!(" {}", next)
    } else {
        next.to_string()
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// 用 pdfium/外部工具生成真实 PDF 不适合单测，这里手搓最小 PDF：
    /// 若干 A4 页面 + 文字层，够验证「文字层 → 清洗 → 分章」全链路。
    /// 注意：内嵌字体是 Helvetica，只能写 ASCII，中文排版逻辑走 build_paragraphs 单测。
    pub(crate) fn minimal_pdf(pages_text: &[Vec<&str>]) -> Vec<u8> {
        minimal_pdf_with_mediabox(pages_text, true)
    }

    fn minimal_pdf_with_mediabox(pages_text: &[Vec<&str>], with_mediabox: bool) -> Vec<u8> {
        let mut objects: Vec<String> = Vec::new();
        let page_count = pages_text.len();
        // 1 catalog, 2 pages, 3..: page objects + content streams, last: font
        let first_page_id = 3usize;
        let font_id = first_page_id + page_count * 2;
        let kids: Vec<String> = (0..page_count)
            .map(|i| format!("{} 0 R", first_page_id + i * 2))
            .collect();

        objects.push("<< /Type /Catalog /Pages 2 0 R >>".to_string());
        objects.push(format!(
            "<< /Type /Pages /Kids [{}] /Count {} >>",
            kids.join(" "),
            page_count
        ));

        let media_box = if with_mediabox { "/MediaBox [0 0 595 842] " } else { "" };
        for (index, lines) in pages_text.iter().enumerate() {
            let page_id = first_page_id + index * 2;
            let content_id = page_id + 1;
            objects.push(format!(
                "<< /Type /Page /Parent 2 0 R {} /Contents {} 0 R /Resources << /Font << /F1 {} 0 R >> >> >>",
                media_box, content_id, font_id
            ));
            let mut stream = String::from("BT\n/F1 12 Tf\n");
            let mut y = 800i32;
            for line in lines {
                let escaped = line
                    .replace('\\', "\\\\")
                    .replace('(', "\\(")
                    .replace(')', "\\)");
                stream.push_str(&format!("1 0 0 1 50 {} Tm\n({}) Tj\n", y, escaped));
                y -= 16;
            }
            stream.push_str("ET");
            objects.push(format!(
                "<< /Length {} >>\nstream\n{}\nendstream",
                stream.len(),
                stream
            ));
        }

        objects.push(
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>".to_string(),
        );

        let mut out = String::from("%PDF-1.4\n");
        let mut offsets: Vec<usize> = Vec::new();
        for (index, body) in objects.iter().enumerate() {
            offsets.push(out.len());
            out.push_str(&format!("{} 0 obj\n{}\nendobj\n", index + 1, body));
        }
        let xref_at = out.len();
        out.push_str(&format!("xref\n0 {}\n", objects.len() + 1));
        out.push_str("0000000000 65535 f \n");
        for offset in &offsets {
            out.push_str(&format!("{:010} 00000 n \n", offset));
        }
        out.push_str(&format!(
            "trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{}\n%%EOF",
            objects.len() + 1,
            xref_at
        ));
        out.into_bytes()
    }

    fn tmp_dir(tag: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("novel_pdf_{}_{}", tag, uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    pub(crate) fn write_pdf(dir: &Path, name: &str, pages: &[Vec<&str>]) -> std::path::PathBuf {
        let path = dir.join(name);
        std::fs::write(&path, minimal_pdf(pages)).unwrap();
        path
    }

    /// 构造段落（跳过文本清洗，直接测分章逻辑）
    fn para(text: &str, page: usize) -> PdfParagraph {
        PdfParagraph {
            text: text.to_string(),
            starts_indented: true,
            page,
            end_page: page,
            last_line_full: false,
        }
    }

    fn pages(lines: &[&str]) -> String {
        lines.join("\n")
    }

    #[test]
    fn reflows_hard_wrapped_chinese_lines_into_paragraphs() {
        let page = pages(&[
            "   第一段的前半句被排版切断了，这里应当被自动接成一整段中文，",
            "因为上一行已经写满，所以解析器要把两行合并回同一个段落里面来。",
            "   第二段另起，开头同样带首行缩进，所以它必须独立成段。",
        ]);
        let result = PdfParser::build_paragraphs(&[page]);
        assert_eq!(result.len(), 2, "写满的行应续接，缩进的行应另起一段: {result:?}");
        assert!(
            result[0]
                .text
                .contains("中文，因为上一行已经写满，所以解析器要把两行合并回同一个段落里面来。"),
            "被硬换行切断的句子应接成一整段: {}",
            result[0].text
        );
        assert!(result[1].text.starts_with("第二段另起"));

        // 未写满的行之后不应续接
        let short = pages(&["   这一行很短。", "后面另起一句，跟前面并不连续。"]);
        let result2 = PdfParser::build_paragraphs(&[short]);
        assert_eq!(result2.len(), 2, "上一行没写满就不该拼接: {result2:?}");
    }

    #[test]
    fn drops_page_numbers_and_repeated_footers() {
        let build = |body: &str, number: &str| {
            pages(&[
                body,
                "某小说网站 www.example.com",
                number,
            ])
        };
        let input = vec![
            build(
                "   第一段正文内容足够长，用来确认页脚水印和页码都不会进入最终的段落列表里面。",
                "1",
            ),
            build(
                "   第二段正文内容同样足够长，这样重复出现的站点水印才会被判定为页脚噪声。",
                "2",
            ),
            build(
                "   第三段正文内容继续维持长度，避免整本因为字符数过少被当成没有文字层的扫描版。",
                "3",
            ),
        ];
        let result = PdfParser::build_paragraphs(&input);
        assert_eq!(result.len(), 3, "只应留下三段正文: {result:?}");
        assert!(
            result.iter().all(|p| !p.text.contains("example.com")),
            "重复页脚应被清除: {result:?}"
        );
        assert!(
            result.iter().all(|p| !is_page_number_line(&p.text)),
            "页码应被清除: {result:?}"
        );
    }

    #[test]
    fn splits_chapters_from_titles_and_keeps_prologue() {
        let paragraphs = vec![
            para("内容简介", 0),
            para("这是一段足够长的前言文字，用来确认标题之前的内容会被归入序言章节。", 0),
            para("第一章 起风", 0),
            para("那是个动荡的年代，风从海面吹来，带着咸湿的气息扑在他脸上。", 1),
            para("第二章 过客", 1),
            para("他在小镇停留了三日，结识了许多有趣的人，随后继续北上。", 2),
        ];
        let path = Path::new("/tmp/不存在的书签.pdf");
        let chapters = PdfParser::split_chapters("nid", path, &paragraphs).unwrap();

        let titles: Vec<&str> = chapters.iter().map(|c| c.title.as_str()).collect();
        assert_eq!(titles, vec!["序言/前言", "第一章 起风", "第二章 过客"]);
        assert!(chapters[0]
            .content
            .as_ref()
            .unwrap()
            .contains("用来确认标题之前"));
        assert!(chapters[1]
            .content
            .as_ref()
            .unwrap()
            .contains("风从海面吹来"));
        assert!(!chapters[1]
            .content
            .as_ref()
            .unwrap()
            .contains("继续北上"));
    }

    #[test]
    fn rejects_unreliable_title_marks() {
        // 只有一个标题：结构信息不足，整本作为单章
        let single = vec![
            para("第一章 起风", 0),
            para("那天下着很大的雨，他撑伞走过三条街，还是没有等到那封信回来。", 0),
            para("雨停以后，镇上的石板路反光刺眼，他索性把伞收起来放进包里。", 0),
        ];
        let chapters = PdfParser::split_chapters("nid1", Path::new("/tmp/missing.pdf"), &single).unwrap();
        assert_eq!(chapters.len(), 1);
        assert_eq!(chapters[0].title, "全文");

        // 标题命中占比过高：正文短句被误判，同样退回单章
        let noisy = vec![
            para("1. 苹果", 0),
            para("2. 香蕉", 0),
            para("3. 橙子", 0),
            para("这段是正文内容，不应该被当成目录列表处理掉，所以整体仍应保留为一段。", 0),
        ];
        let chapters = PdfParser::split_chapters("nid2", Path::new("/tmp/missing.pdf"), &noisy).unwrap();
        assert_eq!(chapters.len(), 1, "误判过多的标题不可信: {chapters:?}");
        assert!(chapters[0].content.as_ref().unwrap().contains("苹果"));
    }

    /// 畸形 PDF 触发 pdf-extract panic 时必须转成错误，不能拖垮进程
    #[test]
    fn malformed_pdf_panic_is_isolated() {
        let dir = tmp_dir("panic");
        let path = dir.join("broken.pdf");
        std::fs::write(&path, minimal_pdf_with_mediabox(&[vec!["正文"]], false)).unwrap();
        let err = PdfParser::parse(&path).expect_err("缺少 MediaBox 的 PDF 应返回错误");
        assert!(err.to_string().contains("结构损坏"), "{err}");
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn parses_a_real_pdf_text_layer_end_to_end() {
        let dir = tmp_dir("e2e");
        let page_a = vec![
            "Chapter 1 The Wind",
            "That was a restless era and the wind came off the sea, carrying salt and",
            "wet air against his face. He stood there for a long time before leaving.",
            "Small Town Notes www.example.com",
        ];
        let page_b = vec![
            "Chapter 2 The Traveler",
            "He stayed in the town for three days and met many interesting people",
            "before heading north; he never looked back after that winter.",
            "Small Town Notes www.example.com",
        ];
        let path = write_pdf(&dir, "book.pdf", &[page_a, page_b]);

        let meta = PdfParser::extract_metadata(&path).expect("元数据提取应成功");
        assert_eq!(meta.title, "book", "标题应取文件名");
        assert_eq!(meta.format, NovelFormat::Pdf);

        let content = PdfParser::parse(&path).expect("带文字层的 PDF 应解析成功");
        let titles: Vec<&str> = content.chapters.iter().map(|c| c.title.as_str()).collect();
        assert_eq!(titles, vec!["Chapter 1 The Wind", "Chapter 2 The Traveler"]);

        let first = content.chapters[0].content.as_ref().unwrap();
        assert!(
            first.contains("carrying salt and wet air against his face"),
            "被硬换行切断的英文句子应重排成一段: {first}"
        );
        assert!(!first.contains("example.com"), "重复页眉应被清除: {first}");
        assert_eq!(first.matches("<p>").count(), 2, "标题与正文各成一段: {first}");

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn rejects_pdf_without_text_layer() {
        let dir = tmp_dir("scan");
        // 每页只有一个页码：清洗后没有正文，等价于扫描版
        let path = write_pdf(&dir, "scan.pdf", &[vec!["1"], vec!["2"], vec!["3"]]);
        let err = PdfParser::parse(&path).expect_err("无文字层应报错");
        assert!(
            err.to_string().contains("文字层") || err.to_string().contains("OCR"),
            "错误信息应提示扫描版，实际: {}",
            err
        );
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn helpers_behave_as_documented() {
        assert!(is_page_number_line("- 12 -"));
        assert!(is_page_number_line("第 3 页"));
        assert!(!is_page_number_line("12 章 风云"));
        assert!(ends_sentence("他说完了。"));
        assert!(!ends_sentence("然后他转身走"));
        assert_eq!(join_fragment("前半", "后半"), "后半");
        assert_eq!(join_fragment("half", "a sentence"), " a sentence");
        assert_eq!(normalize_key(" 风 物 志 "), "风物志");
        assert!(is_full_line(30, 32), "接近行宽应视为满行");
        assert!(!is_full_line(20, 32), "明显短于行宽不是满行");
        assert!(!is_full_line(10, 0), "无基准宽度时不判定");
    }
}
