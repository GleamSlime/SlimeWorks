//! 搜索匹配、HTML 清洗等纯文本处理，供搜索与标签/搜索缓存共用。

use super::api_search::{is_search_cancelled, lowercase_cow, SearchMatch};

/// 不区分大小写查找 ASCII 子串。
fn find_ascii_ci(haystack: &str, needle: &str, from: usize) -> Option<usize> {
    let hay = haystack.as_bytes();
    let target = needle.as_bytes();
    if from > hay.len() || hay.len() - from < target.len() {
        return None;
    }
    let last_start = hay.len() - target.len();
    for start in from..=last_start {
        if hay[start..start + target.len()]
            .iter()
            .zip(target)
            .all(|(left, right)| left.eq_ignore_ascii_case(right))
        {
            return Some(start);
        }
    }
    None
}

/// 匹配 `<script\b[^>]*>` / `<style\b[^>]*>`，返回开标签后的位置。
fn hidden_tag_open_end(html: &str, index: usize, name: &str) -> Option<usize> {
    let start = index + 1;
    let after = start + name.len();
    if after > html.len()
        || !html.as_bytes()[start..after].eq_ignore_ascii_case(name.as_bytes())
    {
        return None;
    }
    if let Some(next) = html[after..].chars().next() {
        if next.is_alphanumeric() || next == '_' {
            return None;
        }
    }
    let end = html[after..].find('>')?;
    Some(after + end + 1)
}

/// 扫描式移除标签、隐藏块与注释；无标签时借用原文，避免正则扫描大段 HTML。
fn strip_html_markup(html: &str) -> std::borrow::Cow<'_, str> {
    let bytes = html.as_bytes();
    let mut output: Option<String> = None;
    let mut last = 0usize;
    let mut index = 0usize;
    while index < bytes.len() {
        if bytes[index] != b'<' {
            index += 1;
            continue;
        }
        if html[index..].starts_with("<!--") {
            if let Some(offset) = html[index + 4..].find("-->") {
                let output = output.get_or_insert_with(|| String::with_capacity(html.len()));
                output.push_str(&html[last..index]);
                index += 4 + offset + 3;
                last = index;
                continue;
            }
        }
        if let Some(open_end) = hidden_tag_open_end(html, index, "script") {
            if let Some(close) = find_ascii_ci(html, "</script>", open_end) {
                let output = output.get_or_insert_with(|| String::with_capacity(html.len()));
                output.push_str(&html[last..index]);
                index = close + "</script>".len();
                last = index;
                continue;
            }
        }
        if let Some(open_end) = hidden_tag_open_end(html, index, "style") {
            if let Some(close) = find_ascii_ci(html, "</style>", open_end) {
                let output = output.get_or_insert_with(|| String::with_capacity(html.len()));
                output.push_str(&html[last..index]);
                index = close + "</style>".len();
                last = index;
                continue;
            }
        }
        // 对应 `<[^>]+>`：尖括号之间至少有一个字符才视为标签。
        if let Some(offset) = html[index + 1..].find('>') {
            if offset > 0 {
                let output = output.get_or_insert_with(|| String::with_capacity(html.len()));
                output.push_str(&html[last..index]);
                index += offset + 2;
                last = index;
                continue;
            }
        }
        index += 1;
    }
    match output {
        Some(mut output) => {
            output.push_str(&html[last..]);
            std::borrow::Cow::Owned(output)
        }
        None => std::borrow::Cow::Borrowed(html),
    }
}

/// 简单地去除所有HTML标签（用于搜索与标签匹配）
///
/// 同步移除 `<script>`/`<style>` 块和注释：只看标签本身会把样式表/脚本内容
/// 当成正文，导致标签规则误命中。标签用线性扫描剥离，实体按原顺序解码。
pub(crate) fn strip_all_html_tags(html: &str) -> String {
    // 纯文本 TXT 占绝大多数：没有标签/实体时直接返回，避免任何扫描后的拷贝。
    if !html.contains('<') && !html.contains('&') {
        return html.to_string();
    }

    let mut result = strip_html_markup(html);

    // 解码常见 HTML 实体：先判断是否存在再替换，避免无实体章节也要整串拷贝 6 次。
    for (from, to) in [
        ("&nbsp;", " "),
        ("&lt;", "<"),
        ("&gt;", ">"),
        ("&amp;", "&"),
        ("&quot;", "\""),
        ("&#39;", "'"),
    ] {
        if result.contains(from) {
            result = std::borrow::Cow::Owned(result.replace(from, to));
        }
    }

    result.into_owned()
}

/// ASCII 关键词大小写不敏感查找，返回原文字节位置。
///
/// 非 ASCII 字符的小写映射可能产生 ASCII（如 Kelvin 符号），遇到这种字符返回
/// `Err(())` 交回完整小写化路径，保证与旧实现语义一致。
fn ascii_case_insensitive_find(
    haystack: &str,
    needle_lower: &str,
    from: usize,
) -> Result<Option<usize>, ()> {
    if !needle_lower.is_ascii() || from > haystack.len() {
        return Err(());
    }
    let hay = haystack.as_bytes();
    let needle = needle_lower.as_bytes();
    if needle.is_empty() {
        return Ok(Some(from));
    }
    let first = needle[0];
    let mut index = from;
    while index + needle.len() <= hay.len() {
        let byte = hay[index];
        if byte >= 0x80 {
            // Unicode 中仅 U+0130 (C4 B0) 与 U+212A (E2 84 AA) 的小写映射含 ASCII；
            // 其余非 ASCII 字节不可能参与 ASCII 关键词匹配，直接跳过即可。
            if (byte == 0xC4 && hay.get(index + 1) == Some(&0xB0))
                || (byte == 0xE2
                    && hay.get(index + 1) == Some(&0x84)
                    && hay.get(index + 2) == Some(&0xAA))
            {
                return Err(());
            }
            index += 1;
            continue;
        }
        if byte.to_ascii_lowercase() == first {
            let mut matched = true;
            for offset in 1..needle.len() {
                let candidate = hay[index + offset];
                if candidate >= 0x80 || candidate.to_ascii_lowercase() != needle[offset] {
                    matched = false;
                    break;
                }
            }
            if matched {
                return Ok(Some(index));
            }
        }
        index += 1;
    }
    Ok(None)
}

/// 只统计关键词出现次数（不构造片段），供书库全文搜索使用。
pub(super) fn count_matches(clean_text: &str, keyword_lower: &str, caseless_keyword: bool) -> usize {
    if keyword_lower.is_empty() {
        return 0;
    }
    if caseless_keyword {
        return clean_text.match_indices(keyword_lower).count();
    }
    if keyword_lower.is_ascii() {
        let mut count = 0usize;
        let mut from = 0usize;
        loop {
            match ascii_case_insensitive_find(clean_text, keyword_lower, from) {
                Err(()) => break,
                Ok(None) => return count,
                Ok(Some(position)) => {
                    count += 1;
                    from = position + keyword_lower.len();
                    if from >= clean_text.len() {
                        return count;
                    }
                }
            }
        }
    }
    lowercase_cow(clean_text, caseless_keyword)
        .match_indices(keyword_lower)
        .count()
}

/// 从匹配位置向两侧各取 50 个字符构造片段，避免为切片把整章展开成 `Vec<char>`。
fn snippet_around_match(
    text: &str,
    match_start: usize,
    kw_chars: usize,
    char_start: usize,
) -> String {
    let left_needed = char_start.min(50);
    let byte_start = if left_needed == 0 {
        match_start
    } else {
        text[..match_start]
            .char_indices()
            .rev()
            .nth(left_needed - 1)
            .map(|(index, _)| index)
            .unwrap_or(0)
    };
    text[byte_start..]
        .chars()
        .take(left_needed + kw_chars + 50)
        .collect()
}

/// 在文本中搜索关键词并添加到匹配列表
///
/// 旧实现把正文转成 `Vec<char>` 后按字符滑窗逐个比较，长章节是 O(n·m) 的
/// 逐位比较；这里改成对 `str::find` 的循环匹配，标准库内部走 memchr，
/// 顺序扫描一遍即可。
pub(super) fn search_in_text(
    clean_text: &str,
    keyword_lower: &str,
    caseless_keyword: bool,
    chapter_index: usize,
    chapter_title: &str,
    matches: &mut Vec<SearchMatch>,
) {
    if keyword_lower.is_empty() {
        return;
    }
    if clean_text.len() < keyword_lower.len() {
        return;
    }

    let kw_chars = keyword_lower.chars().count();
    let chapter_start = matches.len();
    let mut search_from = 0usize;
    // search_from 对应的原文字符偏移；CJK/ASCII 路径小写化不改变字符数
    let mut char_offset = 0usize;
    let mut scanned = 0usize;

    if caseless_keyword {
        // CJK 等无大小写关键词直接借用原文，片段按字符窗口截取，零整章分配。
        while search_from < clean_text.len() {
            scanned += 1;
            if scanned % 64 == 0 && is_search_cancelled() {
                return;
            }
            let Some(found) = clean_text[search_from..].find(keyword_lower) else {
                break;
            };
            let match_start = search_from + found;
            char_offset += clean_text[search_from..match_start].chars().count();
            let char_start = char_offset;
            let snippet = snippet_around_match(clean_text, match_start, kw_chars, char_start);
            matches.push(SearchMatch {
                chapter_index,
                chapter_title: chapter_title.to_string(),
                position: char_start,
                snippet,
            });
            search_from = match_start + keyword_lower.len();
            char_offset += kw_chars;
        }
        return;
    }

    // ASCII 关键词走零分配字节扫描；遇到特殊 Unicode 字符再整体回退到小写副本。
    if keyword_lower.is_ascii() {
        let mut fast_ok = true;
        while search_from < clean_text.len() {
            scanned += 1;
            if scanned % 64 == 0 && is_search_cancelled() {
                return;
            }
            let match_start =
                match ascii_case_insensitive_find(clean_text, keyword_lower, search_from) {
                    Err(()) => {
                        fast_ok = false;
                        break;
                    }
                    Ok(None) => break,
                    Ok(Some(position)) => position,
                };
            char_offset += clean_text[search_from..match_start].chars().count();
            let char_start = char_offset;
            let snippet = snippet_around_match(clean_text, match_start, kw_chars, char_start);
            matches.push(SearchMatch {
                chapter_index,
                chapter_title: chapter_title.to_string(),
                position: char_start,
                snippet,
            });
            search_from = match_start + keyword_lower.len();
            char_offset += kw_chars;
        }
        if fast_ok {
            return;
        }
        // 特殊字符出现在前若干命中之后：丢弃试算结果，按完整小写化路径重跑本章。
        matches.truncate(chapter_start);
        search_from = 0;
        char_offset = 0;
        scanned = 0;
    }

    // 非 ASCII 带大小写关键词回退：小写化可能改变字符数，仍按原逻辑用字符表切片。
    let text_lower = lowercase_cow(clean_text, caseless_keyword);
    if text_lower.len() < keyword_lower.len() {
        return;
    }
    let mut text_chars: Option<Vec<char>> = None;
    while search_from < text_lower.len() {
        // 单次搜索要能被「取消」及时打断，避免整本书扫完才返回。
        scanned += 1;
        if scanned % 64 == 0 && is_search_cancelled() {
            return;
        }
        let Some(found) = text_lower[search_from..].find(keyword_lower) else {
            break;
        };
        let match_start = search_from + found;
        char_offset += text_lower[search_from..match_start].chars().count();
        let char_start = char_offset;
        let chars = text_chars.get_or_insert_with(|| clean_text.chars().collect());
        let start_char = char_start.saturating_sub(50);
        let end_char = (char_start + kw_chars + 50).min(chars.len());
        let snippet: String = chars[start_char..end_char].iter().collect();

        matches.push(SearchMatch {
            chapter_index,
            chapter_title: chapter_title.to_string(),
            position: char_start, // 以字符为单位的位置
            snippet,
        });
        search_from = match_start + keyword_lower.len();
        char_offset += text_lower[match_start..search_from].chars().count();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strip_all_html_tags_removes_hidden_blocks_and_keeps_entity_order() {
        // 隐藏块/注释整段剔除，实体按既有顺序解码
        let html = "<html><head><style>.x{}</style></head><body>\
                    <p>A&nbsp;B &amp; C</p><script>var x = '&lt;';</script>\
                    <!-- gone --></body></html>";
        assert_eq!(strip_all_html_tags(html), "A B & C");
        assert_eq!(strip_all_html_tags("plain <b>bold</b>"), "plain bold");
        // 顺序替换语义：amp 解码后生成的 quot 仍应继续解码
        assert_eq!(strip_all_html_tags("<p>&amp;quot;</p>"), "\"");
        // 未闭合 script 与普通尖括号文本保持与旧正则一致
        assert_eq!(strip_all_html_tags("<script>x"), "x");
        assert_eq!(strip_all_html_tags("a <> b"), "a <> b");
        assert_eq!(strip_all_html_tags("<SCRIPT>x</SCRIPT>y"), "y");
    }

    #[test]
    fn ascii_keyword_search_handles_unicode_lowercase_specials() {
        // 普通 ASCII 混合中文章节：位置按原文字符计算
        let mut matches = Vec::new();
        search_in_text("SHADOW 与 shadow", "shadow", false, 0, "t", &mut matches);
        assert_eq!(
            matches.iter().map(|m| m.position).collect::<Vec<_>>(),
            vec![0, 9]
        );

        // U+212A Kelvin 符号小写为 k，U+0130 小写为 i + 组合点，须与旧实现同样命中
        let mut kelvin = Vec::new();
        search_in_text("a \u{212A} b", "k", false, 0, "t", &mut kelvin);
        assert_eq!(kelvin.len(), 1);
        assert_eq!(kelvin[0].position, 2);

        let mut dotted = Vec::new();
        search_in_text("\u{0130}x", "i", false, 0, "t", &mut dotted);
        assert_eq!(dotted.len(), 1);
        assert_eq!(dotted[0].position, 0);

        // 无大小写关键词（CJK）路径与 ASCII 大小写路径都不能漏掉重叠后的下一处
        let mut cjk = Vec::new();
        search_in_text("星辰与星辰", "星辰", true, 0, "t", &mut cjk);
        assert_eq!(cjk.len(), 2);
        assert_eq!(cjk[1].position, 3);
    }}
