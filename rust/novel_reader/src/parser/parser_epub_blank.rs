//! EPUB 空白章节识别：零拷贝扫描隐藏容器、媒体资源与空白实体。

/// 空白章节不进入阅读列表；含图片等可视资源的章节必须保留。
///
/// 旧实现每章依次跑 5 个隐藏标签正则和 6 次整串实体替换，百章 EPUB 要
/// 分配上百 MB 临时字符串；这里改为零拷贝扫描，遇到第一个可见字符即返回。
pub(super) fn is_blank_chapter_html(html: &str) -> bool {
    let body = extract_blank_body(html);
    let bytes = body.as_bytes();
    let mut index = 0usize;
    while index < bytes.len() {
        let byte = bytes[index];
        if byte == b'<' {
            if body[index..].starts_with("<!--") {
                if let Some(end) = body[index + 4..].find("-->") {
                    index += 4 + end + 3;
                    continue;
                }
            }
            let name_start = index + 1;
            if name_start < bytes.len() && bytes[name_start].is_ascii_alphabetic() {
                let mut name_end = name_start;
                while name_end < bytes.len() && bytes[name_end].is_ascii_alphanumeric() {
                    name_end += 1;
                }
                let name = &body[name_start..name_end];
                if is_hidden_html_tag(name) {
                    let Some(open_end) = body[name_end..].find('>').map(|p| name_end + p) else {
                        return false;
                    };
                    if let Some(close_end) = find_hidden_close_tag(body, name, open_end + 1) {
                        index = close_end + 1;
                        continue;
                    }
                    // 未闭合隐藏标签：旧正则不匹配，仅由通用标签规则移除开标签，正文照常检查。
                    index = open_end + 1;
                    continue;
                }
                if is_media_html_tag(name) {
                    return false;
                }
            }
            let Some(close) = body[index + 1..].find('>') else {
                return false;
            };
            index += 1 + close + 1;
            continue;
        }
        if byte == b'&' {
            if let Some(len) = blank_whitespace_entity_len(&body[index..]) {
                index += len;
                continue;
            }
            return false;
        }
        let Some(ch) = body[index..].chars().next() else {
            break;
        };
        if !ch.is_whitespace() {
            return false;
        }
        index += ch.len_utf8();
    }
    true
}

/// 按 `<body...>...</body>` 截取正文；提取失败时与原逻辑一样回退整份 HTML。
fn extract_blank_body(html: &str) -> &str {
    let mut search_from = 0usize;
    let open = loop {
        let Some(candidate) = find_ascii_ci(html, "<body", search_from) else {
            return html;
        };
        let after = candidate + 5;
        if after < html.len()
            && (html.as_bytes()[after].is_ascii_alphanumeric()
                || html.as_bytes()[after] == b'_')
        {
            search_from = after;
            continue;
        }
        break candidate;
    };
    let after_name = open + 5;
    let Some(open_end) = html[after_name..].find('>').map(|p| after_name + p) else {
        return html;
    };
    let Some(close_start) = find_ascii_ci(html, "</body>", open_end + 1) else {
        return html;
    };
    &html[open_end + 1..close_start]
}

/// ASCII 大小写不敏感子串查找，供正文/标签边界定位使用。
fn find_ascii_ci(haystack: &str, needle: &str, from: usize) -> Option<usize> {
    let hay = haystack.as_bytes();
    let needle_bytes = needle.as_bytes();
    if needle_bytes.is_empty() || from > hay.len() || hay.len() - from < needle_bytes.len() {
        return None;
    }
    let last_start = hay.len() - needle_bytes.len();
    for start in from..=last_start {
        if hay[start..start + needle_bytes.len()]
            .iter()
            .zip(needle_bytes)
            .all(|(left, right)| left.eq_ignore_ascii_case(right))
        {
            return Some(start);
        }
    }
    None
}

/// 查找隐藏容器的闭合标签结尾位置（对应旧正则 `</name\s*>`）。
fn find_hidden_close_tag(html: &str, name: &str, from: usize) -> Option<usize> {
    let bytes = html.as_bytes();
    let name_bytes = name.as_bytes();
    let mut index = from;
    while index + 2 + name_bytes.len() <= bytes.len() {
        if bytes[index] == b'<'
            && bytes[index + 1] == b'/'
            && bytes[index + 2..index + 2 + name_bytes.len()]
                .eq_ignore_ascii_case(name_bytes)
        {
            let mut cursor = index + 2 + name_bytes.len();
            while cursor < bytes.len() && bytes[cursor].is_ascii_whitespace() {
                cursor += 1;
            }
            if cursor < bytes.len() && bytes[cursor] == b'>' {
                return Some(cursor);
            }
        }
        index += 1;
    }
    None
}

/// 旧实现中会被整段剔除的隐藏容器标签名。
fn is_hidden_html_tag(name: &str) -> bool {
    name.eq_ignore_ascii_case("script")
        || name.eq_ignore_ascii_case("style")
        || name.eq_ignore_ascii_case("noscript")
        || name.eq_ignore_ascii_case("template")
        || name.eq_ignore_ascii_case("head")
}

/// 旧实现中视为可视资源的媒体标签名。
fn is_media_html_tag(name: &str) -> bool {
    [
        "img", "image", "svg", "video", "audio", "canvas", "iframe", "object", "embed",
        "input", "textarea", "table", "hr", "math",
    ]
    .iter()
    .any(|tag| name.eq_ignore_ascii_case(tag))
}

/// 识别只产生空白/零宽字符的实体会；其它内容均按可见文本处理。
fn blank_whitespace_entity_len(text: &str) -> Option<usize> {
    for entity in ["&nbsp;", "&emsp;", "&ensp;", "&thinsp;", "&zwsp;"] {
        if text.starts_with(entity) {
            return Some(entity.len());
        }
    }
    if !text.starts_with("&#") {
        return None;
    }
    let bytes = text.as_bytes();
    let mut cursor = 2;
    let mut radix = 10u32;
    if cursor < bytes.len() && (bytes[cursor] == b'x' || bytes[cursor] == b'X') {
        radix = 16;
        cursor += 1;
    }
    let digits_start = cursor;
    while cursor < bytes.len() {
        let byte = bytes[cursor];
        let valid = if radix == 16 {
            byte.is_ascii_hexdigit()
        } else {
            byte.is_ascii_digit()
        };
        if !valid {
            break;
        }
        cursor += 1;
    }
    if cursor == digits_start || cursor >= bytes.len() || bytes[cursor] != b';' {
        return None;
    }
    let value = u32::from_str_radix(&text[digits_start..cursor], radix).ok()?;
    match char::from_u32(value) {
        Some('\u{200b}' | '\u{200c}' | '\u{200d}' | '\u{feff}') => Some(cursor + 1),
        Some(ch) if ch.is_whitespace() => Some(cursor + 1),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

#[test]
fn test_blank_chapter_detection_matches_scan_rules() {
    // 纯空白/隐藏块/空白实体均视为空白章
    assert!(is_blank_chapter_html("<html><body> \n\t </body></html>"));
    assert!(is_blank_chapter_html(
        "<body><p>&nbsp;&emsp;&#12288;&#x200b;&#8203;</p></body>"
    ));
    assert!(is_blank_chapter_html(
        "<body><script>visible()</script><style>.a{}</style><!-- 注释 --><p> &#xFEFF;</p></body>"
    ));
    // 正文、媒体标签、未闭合隐藏块里的正文都不能当空白页丢掉
    assert!(!is_blank_chapter_html("<body><p>正文</p></body>"));
    assert!(!is_blank_chapter_html(
        "<body><p><img src=\"a.png\"/></p></body>"
    ));
    assert!(!is_blank_chapter_html(
        "<body><svg viewBox=\"0 0 1 1\"></svg></body>"
    ));
    assert!(!is_blank_chapter_html(
        "<body><script>var x = 1; 正文</body>"
    ));
    // 无 body 标签时沿用整份 HTML；大小写与换行不敏感
    assert!(is_blank_chapter_html("<DIV>\n</DIV>"));
    assert!(!is_blank_chapter_html("<BODY><P>X</P></BODY>"));
}
}
