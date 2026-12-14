//! 待发送邮件的 MIME 编码。
//!
//! 这里只处理邮件内容，不接触网络。所有头部值都先拒绝控制字符，
//! 中文主题使用 RFC 2047，中文/长文件名使用 RFC 2231，避免把用户输入
//! 直接拼进 SMTP 命令或邮件头。

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use chrono::Utc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

/// 一封待发送的纯文本邮件，可带多个二进制附件。
///
/// `from` 和 `to` 的每一项都必须是不带显示名、不含空白的 ASCII 邮箱地址；
/// 收件人使用列表而不是逗号字符串，避免一个元素被解释成多个信封收件人。
#[derive(Clone, Default)]
pub struct OutgoingEmail {
    pub from: String,
    pub to: Vec<String>,
    pub subject: String,
    /// 纯文本正文；编码前会统一为 CRLF 换行。
    pub text_body: String,
    pub attachments: Vec<OutgoingAttachment>,
}

/// 一个内存附件。备份分卷通常已经在调用方读入内存，
/// 本实现不负责文件 IO，也不会在错误信息中回显文件名或内容。
#[derive(Clone)]
pub struct OutgoingAttachment {
    /// 仅文件名，不允许目录分隔符。
    pub filename: String,
    /// 只能是 `type/subtype` 形式的 MIME 类型，不能附带参数。
    pub content_type: String,
    pub data: Vec<u8>,
}

impl OutgoingAttachment {
    pub fn new(filename: impl Into<String>, data: Vec<u8>) -> Self {
        Self {
            filename: filename.into(),
            content_type: "application/octet-stream".to_string(),
            data,
        }
    }

    pub fn with_content_type(mut self, content_type: impl Into<String>) -> Self {
        self.content_type = content_type.into();
        self
    }
}

static BOUNDARY_SEQ: AtomicU64 = AtomicU64::new(0);

/// 生成完整 MIME 原文，行尾统一为 CRLF；不做 SMTP DATA 的点转义。
pub fn build_mime(email: &OutgoingEmail) -> Result<Vec<u8>, String> {
    let (from, recipients) = validated_envelope(email)?;
    let subject = encode_rfc2047(&email.subject, "主题")?;
    let body = normalize_newlines(email.text_body.as_bytes());
    let body_base64 = wrap_base64(&B64.encode(&body));
    let date = Utc::now().to_rfc2822();

    let mut out = Vec::with_capacity(estimate_size(email));
    push_header(&mut out, "From", from.as_bytes());
    push_address_header(&mut out, "To", &recipients);
    push_header(&mut out, "Subject", subject.as_bytes());
    push_header(&mut out, "Date", date.as_bytes());
    push_header(&mut out, "MIME-Version", b"1.0");

    if email.attachments.is_empty() {
        push_header(
            &mut out,
            "Content-Type",
            b"text/plain; charset=utf-8",
        );
        push_header(&mut out, "Content-Transfer-Encoding", b"base64");
        out.extend_from_slice(b"\r\n");
        out.extend_from_slice(&body_base64);
        if !body_base64.ends_with(b"\r\n") {
            out.extend_from_slice(b"\r\n");
        }
        return Ok(out);
    }

    let boundary = new_boundary();
    push_header(
        &mut out,
        "Content-Type",
        format!("multipart/mixed; boundary=\"{}\"", boundary).as_bytes(),
    );
    out.extend_from_slice(b"\r\n");

    out.extend_from_slice(format!("--{}\r\n", boundary).as_bytes());
    push_header(
        &mut out,
        "Content-Type",
        b"text/plain; charset=utf-8",
    );
    push_header(&mut out, "Content-Transfer-Encoding", b"base64");
    out.extend_from_slice(b"\r\n");
    out.extend_from_slice(&body_base64);
    out.extend_from_slice(b"\r\n");

    for attachment in &email.attachments {
        let content_type = validate_content_type(&attachment.content_type)?;
        let filename = validate_filename(&attachment.filename)?;
        out.extend_from_slice(format!("--{}\r\n", boundary).as_bytes());
        push_header(&mut out, "Content-Type", content_type.as_bytes());
        push_header(&mut out, "Content-Transfer-Encoding", b"base64");
        out.extend_from_slice(b"Content-Disposition: attachment;\r\n");
        write_filename_parameters(&mut out, filename);
        out.extend_from_slice(b"\r\n");
        let encoded = wrap_base64(&B64.encode(&attachment.data));
        out.extend_from_slice(&encoded);
    }
    out.extend_from_slice(format!("--{}--\r\n", boundary).as_bytes());
    Ok(out)
}

/// 校验并返回信封地址，供 MIME 头与 MAIL/RCPT 命令共用。
pub(crate) fn validated_envelope(
    email: &OutgoingEmail,
) -> Result<(&str, Vec<&str>), String> {
    let from = validate_mailbox(&email.from, "发件人")?;
    if email.to.is_empty() {
        return Err("收件人不能为空".to_string());
    }
    let mut recipients = Vec::with_capacity(email.to.len());
    for recipient in &email.to {
        recipients.push(validate_mailbox(recipient, "收件人")?);
    }
    Ok((from, recipients))
}

/// 信封地址与头字段共用的保守校验：只允许常见 ASCII addr-spec。
/// 不接受显示名、逗号、尖括号或空白，避免一个字段变成多个 RCPT 或额外命令。
fn validate_mailbox<'a>(value: &'a str, field: &str) -> Result<&'a str, String> {
    validate_header_text(value, field)?;
    let value = value.trim();
    if value.is_empty() {
        return Err(format!("{}不能为空", field));
    }
    if !value.is_ascii()
        || value.chars().any(|c| {
            c.is_ascii_whitespace()
                || matches!(
                    c,
                    '<' | '>' | '(' | ')' | '[' | ']' | '\\' | ',' | ';' | ':' | '"'
                )
        })
        || !value.contains('@')
    {
        return Err(format!(
            "{}必须是不含显示名和空白的 ASCII 邮箱地址",
            field
        ));
    }
    Ok(value)
}

fn validate_header_text(value: &str, field: &str) -> Result<(), String> {
    if value.chars().any(|c| c == '\r' || c == '\n') {
        return Err(format!("{}包含非法换行，已拒绝发送", field));
    }
    if value.chars().any(char::is_control) {
        return Err(format!("{}包含非法控制字符，已拒绝发送", field));
    }
    Ok(())
}

fn validate_filename(value: &str) -> Result<&str, String> {
    validate_header_text(value, "附件文件名")?;
    if value.is_empty() || value == "." || value == ".." {
        return Err("附件文件名不能为空或目录占位名".to_string());
    }
    if value.contains('/') || value.contains('\\') {
        return Err("附件文件名只能包含名称，不能包含目录路径".to_string());
    }
    Ok(value)
}

fn validate_content_type(value: &str) -> Result<String, String> {
    validate_header_text(value, "附件 Content-Type")?;
    let mut parts = value.split('/');
    let main = parts.next().unwrap_or("");
    let subtype = parts.next().unwrap_or("");
    if !(is_token(main) && is_token(subtype) && parts.next().is_none()) {
        return Err("附件 Content-Type 必须是不含参数的 type/subtype".to_string());
    }
    Ok(value.to_string())
}

fn is_token(value: &str) -> bool {
    !value.is_empty()
        && value.bytes().all(|b| {
            b.is_ascii_alphanumeric()
                || matches!(b, b'!' | b'#' | b'$' | b'%' | b'&' | b'\'' | b'*' | b'+' | b'-' | b'.' | b'^' | b'_' | b'`' | b'|' | b'~')
        })
}

/// RFC 2047 Base64 编码词。按 UTF-8 字符边界切块，每块编码后不超过 75 字节。
fn encode_rfc2047(value: &str, field: &str) -> Result<String, String> {
    validate_header_text(value, field)?;
    if value.is_empty() {
        return Ok(String::new());
    }
    let mut words = Vec::new();
    let mut chunk = String::new();
    // 45 个 UTF-8 字节经 Base64 后为 60 字符，加上前后缀仍低于 75 字节。
    for ch in value.chars() {
        if !chunk.is_empty() && chunk.len() + ch.len_utf8() > 45 {
            words.push(format!("=?UTF-8?B?{}?=", B64.encode(chunk.as_bytes())));
            chunk.clear();
        }
        chunk.push(ch);
    }
    if !chunk.is_empty() {
        words.push(format!("=?UTF-8?B?{}?=", B64.encode(chunk.as_bytes())));
    }
    // 每个编码词单独一行，避免长主题突破邮件头 998 字节行宽。
    Ok(words.join("\r\n "))
}

/// RFC 2231：非 ASCII 字节与空格统一百分号编码，长文件名按完整 `%XX` 单元分段。
fn write_filename_parameters(out: &mut Vec<u8>, filename: &str) {
    let mut encoded = String::new();
    for byte in filename.as_bytes() {
        if byte.is_ascii_alphanumeric()
            || matches!(byte, b'!' | b'#' | b'$' | b'&' | b'+' | b'-' | b'.' | b'^' | b'_' | b'`' | b'|' | b'~')
        {
            encoded.push(*byte as char);
        } else {
            encoded.push_str(&format!("%{:02X}", byte));
        }
    }

    let mut units = Vec::new();
    let mut offset = 0;
    while offset < encoded.len() {
        let width = if encoded.as_bytes()[offset] == b'%' { 3 } else { 1 };
        units.push(&encoded[offset..offset + width]);
        offset += width;
    }
    let mut segments = Vec::new();
    let mut current = String::from("UTF-8''");
    let mut start = 0usize;
    for unit in units {
        let capacity = if start == 0 { 52 } else { 60 };
        if current.len() + unit.len() > capacity && current != "UTF-8''" {
            segments.push(current);
            current = String::new();
            start += 1;
        }
        current.push_str(unit);
    }
    segments.push(current);

    let segment_count = segments.len();
    for (index, segment) in segments.iter().enumerate() {
        let ending = if index + 1 == segment_count { "\r\n" } else { ";\r\n" };
        if segment_count == 1 {
            out.extend_from_slice(format!(" filename*={}{}", segment, ending).as_bytes());
        } else {
            out.extend_from_slice(
                format!(" filename*{}*={}{}", index, segment, ending).as_bytes(),
            );
        }
    }
    // 文件名是最后一个头，额外空行分隔 MIME 头与 Base64 正文。
    out.extend_from_slice(b"\r\n");
}

fn push_header(out: &mut Vec<u8>, name: &str, value: &[u8]) {
    out.extend_from_slice(name.as_bytes());
    out.extend_from_slice(b": ");
    out.extend_from_slice(value);
    out.extend_from_slice(b"\r\n");
}

fn push_address_header(out: &mut Vec<u8>, name: &str, addresses: &[&str]) {
    out.extend_from_slice(name.as_bytes());
    out.extend_from_slice(b": ");
    for (index, address) in addresses.iter().enumerate() {
        if index > 0 {
            out.extend_from_slice(b",\r\n ");
        }
        out.extend_from_slice(address.as_bytes());
    }
    out.extend_from_slice(b"\r\n");
}

fn normalize_newlines(input: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(input.len() + input.len() / 20);
    let mut i = 0;
    while i < input.len() {
        match input[i] {
            b'\r' => {
                out.extend_from_slice(b"\r\n");
                if input.get(i + 1) == Some(&b'\n') {
                    i += 2;
                } else {
                    i += 1;
                }
            }
            b'\n' => {
                out.extend_from_slice(b"\r\n");
                i += 1;
            }
            other => {
                out.push(other);
                i += 1;
            }
        }
    }
    out
}

/// Base64 按 MIME 惯例每 76 字节折行，末尾带 CRLF。
fn wrap_base64(encoded: &str) -> Vec<u8> {
    let bytes = encoded.as_bytes();
    let mut out = Vec::with_capacity(bytes.len() + bytes.len() / 76 * 2 + 2);
    for chunk in bytes.chunks(76) {
        out.extend_from_slice(chunk);
        out.extend_from_slice(b"\r\n");
    }
    if out.is_empty() {
        out.extend_from_slice(b"\r\n");
    }
    out
}

fn new_boundary() -> String {
    let seq = BOUNDARY_SEQ.fetch_add(1, Ordering::Relaxed);
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("----=_SlimeWorks_{:x}_{:x}_{:x}", std::process::id(), nanos, seq)
}

fn estimate_size(email: &OutgoingEmail) -> usize {
    let attachments = email
        .attachments
        .iter()
        .map(|a| a.data.len())
        .sum::<usize>();
    email.text_body.len() + attachments * 4 / 3 + 16 * 1024
}
