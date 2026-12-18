//! 书库全文搜索索引的分词规则（cjk-unigram-v1）。
//!
//! 每个 Unicode 字母/数字字符转小写后作为单个 token；空白、标点与章节边界
//! 统一落成哨兵 token `zzsepzz`，保证短语查询不会跨标点/章节误命中。

/// 逗号等分隔符统一落成的哨兵 token，查询永远只会由字母数字组成。
pub const SENTINEL_TOKEN: &str = "zzsepzz";
/// 索引/分词规则版本；变更后旧索引必须重建。
pub const TOKENIZER_VERSION: &str = "cjk-unigram-v1";
/// 查询关键词字符上限，超长直接走逐本扫描。
pub const MAX_QUERY_CHARS: usize = 128;

/// 判断关键词是否适合走索引：非空、长度受限且全部为字母/数字。
pub fn is_indexable_keyword(keyword: &str) -> bool {
    if keyword.is_empty() || keyword.chars().count() > MAX_QUERY_CHARS {
        return false;
    }
    keyword.chars().all(|c| c.is_alphanumeric())
}

/// 把一段正文追加为空格分隔的单字 token 流；`last_was_sep` 跨章节保持状态。
pub fn append_text_tokens(out: &mut String, text: &str, last_was_sep: &mut bool) {
    for ch in text.chars() {
        if ch.is_alphanumeric() {
            for lower in ch.to_lowercase() {
                if out.len() > 0 {
                    out.push(' ');
                }
                out.push(lower);
            }
            *last_was_sep = false;
        } else if !*last_was_sep {
            if out.len() > 0 {
                out.push(' ');
            }
            out.push_str(SENTINEL_TOKEN);
            *last_was_sep = true;
        }
    }
}

/// 章节边界强制输出哨兵，避免上一章末尾与下一章开头拼成子串命中。
pub fn append_chapter_separator(out: &mut String, last_was_sep: &mut bool) {
    if out.is_empty() {
        return;
    }
    if !*last_was_sep {
        out.push(' ');
        out.push_str(SENTINEL_TOKEN);
        *last_was_sep = true;
    }
}

/// 把多章文本预切分为 FTS5 写入用的 token 串。
pub fn tokenize_chapters<'a, I>(chapters: I) -> String
where
    I: IntoIterator<Item = &'a str>,
{
    let mut out = String::new();
    let mut last_was_sep = true;
    let mut has_chapter = false;
    for chapter in chapters {
        if has_chapter {
            append_chapter_separator(&mut out, &mut last_was_sep);
        }
        append_text_tokens(&mut out, chapter, &mut last_was_sep);
        has_chapter = true;
    }
    out
}

/// 把可索引关键词转成 FTS5 短语查询参数（含双引号，作为绑定参数传入）。
pub fn build_match_phrase(keyword: &str) -> Option<String> {
    if !is_indexable_keyword(keyword) {
        return None;
    }
    let mut tokens: Vec<String> = Vec::new();
    for ch in keyword.chars() {
        for lower in ch.to_lowercase() {
            if lower.is_alphanumeric() {
                tokens.push(lower.to_string());
            } else {
                return None;
            }
        }
    }
    if tokens.is_empty() {
        return None;
    }
    Some(format!("\"{}\"", tokens.join(" ")))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tokenize_basic_cjk_and_case() {
        let text = tokenize_chapters(["他提起长剑，剑光如霜。", "Abc 123"]);
        assert_eq!(
            text,
            format!(
                "他 提 起 长 剑 {} 剑 光 如 霜 {} a b c {} 1 2 3",
                SENTINEL_TOKEN, SENTINEL_TOKEN, SENTINEL_TOKEN
            )
        );
    }

    #[test]
    fn chapter_boundary_blocks_phrase_crossing() {
        let text = tokenize_chapters(["末尾星", "辰开头"]);
        assert!(!text.contains("星 辰"));
        let phrase = build_match_phrase("星辰").unwrap();
        assert_eq!(phrase, "\"星 辰\"");
    }

    #[test]
    fn keyword_indexable_rules() {
        assert!(is_indexable_keyword("剑"));
        assert!(is_indexable_keyword("星辰大海"));
        assert!(is_indexable_keyword("ABC123"));
        assert!(!is_indexable_keyword(""));
        assert!(!is_indexable_keyword("长 剑"));
        assert!(!is_indexable_keyword("长剑，"));
        assert!(!is_indexable_keyword("*"));
        assert!(!is_indexable_keyword(&"字".repeat(MAX_QUERY_CHARS + 1)));
        assert!(is_indexable_keyword(&"字".repeat(MAX_QUERY_CHARS)));
        assert_eq!(build_match_phrase("Shadow"), Some("\"s h a d o w\"".to_string()));
        assert_eq!(build_match_phrase("剑 光"), None);
    }
}
