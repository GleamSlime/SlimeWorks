//! SMTP 发信的离线 MIME / 输入校验测试。
//!
//! 这里只验证对外可见的邮件原文和错误，不依赖真实邮箱；
//! 协议命令、认证失败脱敏与 DATA 透明性由 smtp 模块内的本地 mock 测试覆盖。

use email_module::mime;
use email_module::smtp::{build_mime, probe, send, OutgoingAttachment, OutgoingEmail};
use email_module::types::EmailAccountConfig;

fn account(username: &str, password: &str) -> EmailAccountConfig {
    EmailAccountConfig {
        protocol: "smtp".to_string(),
        host: "127.0.0.1".to_string(),
        port: 1,
        use_ssl: true,
        username: username.to_string(),
        password: password.to_string(),
        mailbox: String::new(),
        accept_invalid_certs: true,
        timeout_secs: 1,
    }
}

fn email() -> OutgoingEmail {
    OutgoingEmail {
        from: "sender@example.test".to_string(),
        to: vec!["first@example.test".to_string(), "second@example.test".to_string()],
        subject: "备份卷 001".to_string(),
        text_body: "备份已生成。\r\n下一行以点开头：.dot\r\n".to_string(),
        attachments: Vec::new(),
    }
}

fn attachment(filename: &str, data: Vec<u8>) -> OutgoingAttachment {
    OutgoingAttachment::new(filename, data).with_content_type("application/octet-stream")
}

fn header_block(raw: &[u8]) -> &str {
    let pos = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .expect("邮件必须有头部/正文分隔");
    std::str::from_utf8(&raw[..pos]).expect("测试邮件头应为 ASCII/UTF-8")
}

fn header_value(raw: &[u8], name: &str) -> String {
    let block = header_block(raw);
    // parse_headers 按 LF 分行，不能直接吃包含 CRLF 的 &str；测试先统一换行。
    let normalized = block.replace("\r\n", "\n");
    let headers = mime::parse_headers(normalized.as_bytes());
    mime::header_of(&headers, name)
}

fn boundary(raw: &[u8]) -> String {
    let content_type = header_value(raw, "Content-Type");
    content_type
        .split(';')
        .map(str::trim)
        .find_map(|part| part.strip_prefix("boundary="))
        .map(|v| v.trim_matches('"').to_string())
        .expect("multipart 必须带 boundary")
}

/// 取出每个 MIME 段的原始字节（不含 boundary 行）。
fn parts<'a>(raw: &'a [u8], boundary: &str) -> Vec<&'a [u8]> {
    let delimiter = format!("--{}", boundary);
    raw.windows(delimiter.len())
        .enumerate()
        .filter_map(|(i, _)| raw.get(i..i + delimiter.len()).map(|w| (i, w)))
        .filter(|(_, w)| *w == delimiter.as_bytes())
        .map(|(start, _)| start)
        .collect::<Vec<_>>()
        .windows(2)
        .map(|pair| {
            let begin = pair[0] + delimiter.len();
            let end = pair[1];
            let mut part = &raw[begin..end];
            part = part.strip_prefix(b"\r\n").unwrap_or(part);
            part = part.strip_suffix(b"\r\n").unwrap_or(part);
            part
        })
        .collect()
}

fn part_headers(part: &[u8]) -> String {
    let pos = part
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .unwrap_or_else(|| panic!("MIME 段必须有空行，实际: {:?}", String::from_utf8_lossy(part)));
    String::from_utf8_lossy(&part[..pos]).into_owned()
}

fn part_body(part: &[u8]) -> &[u8] {
    let pos = part
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .expect("MIME 段必须有空行");
    &part[pos + 4..]
}

fn decode_base64_lines(bytes: &[u8]) -> Vec<u8> {
    let compact: Vec<u8> = bytes
        .iter()
        .copied()
        .filter(|b| !b.is_ascii_whitespace())
        .collect();
    mime::base64_bytes(std::str::from_utf8(&compact).expect("Base64 应为 ASCII"))
}

fn percent_decode(value: &str) -> String {
    let bytes = value.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let hex = std::str::from_utf8(&bytes[i + 1..i + 3]).unwrap();
            out.push(u8::from_str_radix(hex, 16).unwrap());
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    String::from_utf8(out).expect("RFC2231 文件名应为 UTF-8")
}

/// 兼容 `filename*=UTF-8''...` 与长文件名的 `filename*0*` 续段。
fn rfc2231_filename(headers: &str) -> Option<String> {
    let unfolded = headers.replace("\r\n ", " ");
    let mut segments: Vec<(u32, String)> = unfolded
        .split(';')
        .filter_map(|item| {
            let item = item.trim();
            let value = item.strip_prefix("filename*")?;
            let (index, value) = if let Some(rest) = value.strip_prefix("0*=") {
                (0, rest)
            } else if let Some((index, rest)) = value.split_once("*=") {
                (index.parse().ok()?, rest)
            } else if let Some(rest) = value.strip_prefix('=') {
                return Some((0, rest.to_string()));
            } else {
                return None;
            };
            Some((index, value.trim_matches('"').to_string()))
        })
        .collect();
    if segments.is_empty() {
        return None;
    }
    segments.sort_by_key(|(i, _)| *i);
    let joined = segments
        .into_iter()
        .map(|(_, value)| value)
        .collect::<String>();
    let encoded = joined.strip_prefix("UTF-8''").unwrap_or(&joined);
    Some(percent_decode(encoded))
}

#[test]
fn multipart_mime_preserves_chinese_and_binary_attachments() {
    let mut mail = email();
    let first_bytes = vec![0, 1, 13, 10, 46, 255, 128, 65];
    let second_bytes = b"second attachment\r\nwith bytes".to_vec();
    mail.attachments.push(attachment("备份 卷 001.7z", first_bytes.clone()));
    mail.attachments.push(attachment("raw.bin", second_bytes.clone()));

    let raw = build_mime(&mail).expect("MIME 应生成成功");
    let headers = header_block(&raw);
    assert!(headers.contains("=?UTF-8?B?"), "中文主题必须使用 RFC2047: {headers}");
    assert_eq!(header_value(&raw, "Subject"), "备份卷 001");
    assert!(header_value(&raw, "From").contains("sender@example.test"));
    assert!(header_value(&raw, "To").contains("first@example.test"));
    assert!(header_value(&raw, "To").contains("second@example.test"));
    assert!(header_value(&raw, "MIME-Version").contains("1.0"));

    let boundary = boundary(&raw);
    let parts = parts(&raw, &boundary);
    assert_eq!(parts.len(), 3, "一个正文段加两个附件段");

    let body = decode_base64_lines(part_body(parts[0]));
    assert_eq!(String::from_utf8(body).unwrap(), mail.text_body);

    let mut found = Vec::new();
    for part in &parts[1..] {
        let headers = part_headers(part);
        assert!(headers.contains("Content-Transfer-Encoding: base64"));
        assert!(headers.contains("Content-Disposition: attachment"));
        let filename = rfc2231_filename(&headers).expect("附件必须有 RFC2231 文件名");
        found.push((filename, decode_base64_lines(part_body(part))));
    }
    assert!(found.contains(&("备份 卷 001.7z".to_string(), first_bytes)));
    assert!(found.contains(&("raw.bin".to_string(), second_bytes)));
}

#[test]
fn mail_without_attachments_is_text_only() {
    let raw = build_mime(&email()).unwrap();
    assert!(header_value(&raw, "Content-Type").starts_with("text/plain"));
    assert!(!header_block(&raw).to_ascii_lowercase().contains("multipart/"));
    // 裸 LF 或裸 CR 都不允许出现；所有换行必须由一对 CRLF 组成。
    let mut i = 0;
    while i < raw.len() {
        if raw[i] == b'\r' {
            assert_eq!(raw.get(i + 1), Some(&b'\n'), "CR 后必须紧跟 LF");
            i += 2;
        } else {
            assert_ne!(raw[i], b'\n', "发现裸 LF");
            i += 1;
        }
    }
}

#[test]
fn crlf_and_control_characters_in_headers_are_rejected_without_echoing_payload() {
    let mut cases = Vec::new();

    let mut subject = email();
    subject.subject = "正常\r\nBcc: injected@example.test".to_string();
    cases.push(subject);

    let mut bare_cr = email();
    bare_cr.subject = "正常\rX-Injected: yes".to_string();
    cases.push(bare_cr);

    let mut from = email();
    from.from = "sender@example.test\nBcc: injected@example.test".to_string();
    cases.push(from);

    let mut recipient = email();
    recipient.to = vec!["rcpt@example.test\r\nX-Injected: yes".to_string()];
    cases.push(recipient);

    let mut filename = email();
    filename.attachments.push(attachment("bad\r\nX-Injected: yes", Vec::new()));
    cases.push(filename);

    let mut content_type = email();
    content_type.attachments.push(OutgoingAttachment {
        filename: "bad.bin".to_string(),
        content_type: "application/octet-stream\r\nX-Injected: yes".to_string(),
        data: Vec::new(),
    });
    cases.push(content_type);

    for mail in cases {
        let err = build_mime(&mail).expect_err("头部控制字符必须拒绝");
        assert!(err.contains("换行") || err.contains("控制字符"), "错误说明应明确: {err}");
        assert!(!err.contains("X-Injected"), "错误不得回显注入内容: {err}");
        assert!(!err.contains("injected@example.test"), "错误不得回显地址: {err}");
    }
}

#[test]
fn long_utf8_subject_encoded_words_stay_within_rfc2047_limit() {
    let subject = format!("{}📦", "中文主题".repeat(30));
    let mut mail = email();
    mail.subject = subject.clone();
    let raw = build_mime(&mail).unwrap();
    assert_eq!(header_value(&raw, "Subject"), subject);

    let header = header_block(&raw);
    for line in header.split("\r\n").filter(|line| line.contains("=?UTF-8?B?")) {
        if let Some(start) = line.find("=?") {
            let end = line[start..].find("?=").map(|i| start + i + 2).unwrap();
            assert!(end - start <= 75, "编码词超过 75 字节: {}", &line[start..end]);
        }
    }
}

#[test]
fn long_utf8_filename_uses_rfc2231_continuations_and_roundtrips() {
    let long_name = format!("{}.7z", "备份文件名".repeat(20));
    let mut mail = email();
    mail.attachments.push(attachment(&long_name, vec![42]));

    let raw = build_mime(&mail).unwrap();
    let boundary = boundary(&raw);
    let parts = parts(&raw, &boundary);
    let headers = part_headers(parts[1]);
    assert!(headers.contains("filename*0*="), "超长 RFC2231 应分段: {headers}");
    assert_eq!(rfc2231_filename(&headers).as_deref(), Some(long_name.as_str()));
}

#[test]
fn empty_subject_and_body_have_valid_headers_and_empty_base64_body() {
    let mut mail = email();
    mail.subject.clear();
    mail.text_body.clear();
    let raw = build_mime(&mail).unwrap();
    assert!(header_block(&raw).contains("Subject: \r\n"));
    let separator = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .expect("必须有头部结束空行");
    assert_eq!(&raw[separator + 4..], b"\r\n");
}

#[test]
fn send_requires_account_and_password_before_connecting() {
    for (user, pass) in [("", "secret"), ("user@example.test", ""), (" ", "secret")] {
        let err = send(&account(user, pass), &email()).expect_err("缺少账号或授权码必须拒绝");
        assert!(err.contains("账号") && err.contains("授权码"), "err = {err}");
    }
}

#[test]
fn probe_requires_username_and_password() {
    for (user, pass) in [("", "secret"), ("user@example.test", "")] {
        let report = probe(&account(user, pass), false).expect("probe 应返回脱敏报告");
        assert!(!report.ok);
        assert!(report.detail.contains("必填"));
        assert!(!report.detail.contains("secret"));
    }
}

#[test]
fn send_validates_mime_before_opening_socket() {
    let mut mail = email();
    mail.subject = "bad\r\nX-Injected: yes".to_string();
    // 端口 1 即使有服务也不应被触碰：邮件必须先在本地完成校验。
    let err = send(&account("user@example.test", "mock-secret"), &mail).unwrap_err();
    assert!(err.contains("换行"), "err = {err}");
    assert!(!err.contains("X-Injected"));
}
