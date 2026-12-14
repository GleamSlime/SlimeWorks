//! 手写同步 SMTP 客户端：EHLO / STARTTLS / AUTH 与 MIME 邮件发送。
//!
//! SMTP 是发信协议，不能“收”邮件，所以这里不提供取信能力。
//! 认证和发送都必须运行在 TLS 之上；错误只保留命令名与状态码，
//! 不拼接服务器响应、认证串、正文或附件，避免秘密进入日志和异常文案。

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;

use crate::net::Conn;
use crate::types::{ConnectionReport, EmailAccountConfig};

pub use crate::outgoing::{OutgoingAttachment, OutgoingEmail};

/// 生成 MIME 原文，供发送前校验和离线测试使用。
pub fn build_mime(email: &OutgoingEmail) -> Result<Vec<u8>, String> {
    crate::outgoing::build_mime(email)
}

/// 建立一次性会话，强制完成账号密码认证后发送一封邮件。
///
/// 多封分卷应优先复用 [`SmtpSession::open`] + [`SmtpSession::authenticate`]，
/// 避免每卷重复建连和认证。
pub fn send(cfg: &EmailAccountConfig, email: &OutgoingEmail) -> Result<(), String> {
    // 先在本地完成全部内容校验，避免注入输入触发任何网络命令。
    let raw = build_mime(email)?;
    validate_credentials(&cfg.username, &cfg.password)?;
    let cfg = &cfg.normalized();
    let mut session = SmtpSession::open(cfg)?;
    if let Err(error) = session.authenticate(&cfg.username, &cfg.password) {
        session.quit();
        return Err(error);
    }
    if let Err(error) = session.send_raw(email, &raw) {
        session.quit();
        return Err(error);
    }
    session.quit();
    Ok(())
}

pub struct SmtpSession {
    conn: Conn,
    capabilities: Vec<String>,
    tls: bool,
    authenticated: bool,
}

impl SmtpSession {
    pub fn open(cfg: &EmailAccountConfig) -> Result<SmtpSession, String> {
        let cfg = &cfg.normalized();
        let mut conn = Conn::connect(cfg)?;
        let (code, _) = read_reply(&mut conn)?;
        if code != 220 {
            return Err(smtp_status_error("问候", code));
        }
        let mut session = SmtpSession {
            conn,
            capabilities: Vec::new(),
            tls: cfg.use_ssl,
            authenticated: false,
        };
        session.ehlo()?;
        // 非隐式 TLS 端口必须先完成 STARTTLS，不允许任何明文认证/发送分支。
        if !session.tls {
            if !session.has("STARTTLS") {
                return Err("服务器未宣告 STARTTLS，拒绝在明文连接上认证或发信".to_string());
            }
            let (code, _) = session.command("STARTTLS", &[220])?;
            if code != 220 {
                return Err(smtp_status_error("STARTTLS", code));
            }
            session.conn.upgrade_tls()?;
            session.tls = true;
            session.ehlo()?;
        }
        Ok(session)
    }

    fn ehlo(&mut self) -> Result<(), String> {
        // EHLO 的参数只是标识，服务器不校验；本机不必伪造域名
        let (code, lines) = self.command("EHLO localhost", &[250])?;
        if code != 250 {
            return Err(smtp_status_error("EHLO", code));
        }
        // 整行留着：`AUTH PLAIN LOGIN` 拆成单词会把机制列表丢掉
        self.capabilities = lines.into_iter().map(|l| l.to_ascii_uppercase()).collect();
        Ok(())
    }

    fn has(&self, keyword: &str) -> bool {
        let want = keyword.to_ascii_uppercase();
        self.capabilities.iter().any(|c| c.split_ascii_whitespace().any(|w| w == want))
    }

    fn auth_methods(&self) -> Vec<String> {
        // EHLO 的 AUTH 行可能已经在 capabilities 里
        self.capabilities
            .iter()
            .filter(|c| c.starts_with("AUTH"))
            .cloned()
            .collect()
    }

    /// 发一条命令并把响应收干净
    fn command(&mut self, line: &str, expect: &[u16]) -> Result<(u16, Vec<String>), String> {
        self.conn.write_line(line)?;
        let (code, lines) = read_reply(&mut self.conn)?;
        if !expect.is_empty() && !expect.contains(&code) {
            let command = line.split_whitespace().next().unwrap_or("SMTP");
            return Err(smtp_status_error(command, code));
        }
        Ok((code, lines))
    }

    /// 先尝试 AUTH PLAIN；服务器明确不支持/拒绝该机制时退回 AUTH LOGIN。
    /// 认证失败后会话状态不可信，调用方应 QUIT 并重新建连，不要反复重试。
    pub fn authenticate(&mut self, user: &str, pass: &str) -> Result<String, String> {
        self.authenticated = false;
        validate_credentials(user, pass)?;
        if !self.tls {
            return Err("连接未启用 TLS，拒绝提交账号或授权码".to_string());
        }

        let plain = format!("\0{}\0{}", user, pass);
        self.conn
            .write_line(&format!("AUTH PLAIN {}", B64.encode(plain.as_bytes())))?;
        let (code, _) = read_reply(&mut self.conn)?;
        if code == 235 {
            self.authenticated = true;
            return Ok("AUTH PLAIN 通过".to_string());
        }
        // 504/500/502 通常表示机制不可用；535 是凭据错误，不能换机制掩盖失败。
        if !matches!(code, 500 | 502 | 504) {
            return Err(smtp_status_error("AUTH PLAIN", code));
        }

        let (code, _) = self.command("AUTH LOGIN", &[334, 235])?;
        if code == 235 {
            self.authenticated = true;
            return Ok("AUTH LOGIN 通过".to_string());
        }
        self.conn.write_line(&B64.encode(user.as_bytes()))?;
        let (code, _) = read_reply(&mut self.conn)?;
        if code != 334 {
            return Err(smtp_status_error("AUTH LOGIN 账号阶段", code));
        }
        self.conn.write_line(&B64.encode(pass.as_bytes()))?;
        let (code, _) = read_reply(&mut self.conn)?;
        if code == 235 {
            self.authenticated = true;
            return Ok("AUTH LOGIN 通过".to_string());
        }
        Err(smtp_status_error("AUTH LOGIN 授权码阶段", code))
    }

    /// 发送一封已经完成 MIME 编码的邮件。
    /// 调用前必须认证成功；同一认证会话可连续发送多个备份分卷。
    pub fn send(&mut self, email: &OutgoingEmail) -> Result<(), String> {
        let raw = build_mime(email)?;
        self.send_raw(email, &raw)
    }

    fn send_raw(&mut self, email: &OutgoingEmail, raw: &[u8]) -> Result<(), String> {
        if !self.tls {
            return Err("连接未启用 TLS，拒绝发送邮件".to_string());
        }
        if !self.authenticated {
            return Err("SMTP 尚未完成账号密码认证，拒绝发送邮件".to_string());
        }
        // 复用 MIME 校验得到的地址，但不再次构造正文。
        let (from, recipients) = crate::outgoing::validated_envelope(email)?;

        let (code, _) = self.command(&format!("MAIL FROM:<{}>", from), &[250])?;
        if code != 250 {
            return Err(smtp_status_error("MAIL FROM", code));
        }
        for recipient in recipients {
            let (code, _) = self.command(&format!("RCPT TO:<{}>", recipient), &[250, 251])?;
            if !matches!(code, 250 | 251) {
                return Err(smtp_status_error("RCPT TO", code));
            }
        }
        let (code, _) = self.command("DATA", &[354])?;
        if code != 354 {
            return Err(smtp_status_error("DATA", code));
        }
        self.conn.write_all(&dot_stuff(raw))?;
        let (code, _) = read_reply(&mut self.conn)?;
        if code != 250 {
            return Err(smtp_status_error("邮件正文结束", code));
        }
        Ok(())
    }

    /// 礼貌关闭连接；发送失败时也可调用，忽略 QUIT 错误。
    pub fn quit(&mut self) {
        self.authenticated = false;
        let _ = self.command("QUIT", &[221]);
    }
}

fn validate_credentials(user: &str, pass: &str) -> Result<(), String> {
    if user.trim().is_empty() || pass.is_empty() {
        return Err("SMTP 账号和授权码均为必填项".to_string());
    }
    if user.chars().any(|c| c == '\r' || c == '\n' || c == '\0')
        || pass.chars().any(|c| c == '\r' || c == '\n' || c == '\0')
    {
        return Err("SMTP 账号或授权码包含非法控制字符".to_string());
    }
    Ok(())
}

fn smtp_status_error(command: &str, code: u16) -> String {
    format!("SMTP {command} 失败（状态码 {code}），请检查服务器响应、账号授权码或收件限制")
}

/// SMTP DATA 透明性：每一行开头的 `.` 都要再加一个点，末尾补 `<CRLF>.<CRLF>`。
/// MIME 已保证全部换行是 CRLF，因此只需按 CRLF 边界处理。
fn dot_stuff(raw: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(raw.len() + raw.len() / 40 + 8);
    let mut at_line_start = true;
    for byte in raw {
        if at_line_start && *byte == b'.' {
            out.push(b'.');
        }
        out.push(*byte);
        at_line_start = *byte == b'\n';
    }
    if !out.ends_with(b"\r\n") {
        out.extend_from_slice(b"\r\n");
    }
    out.extend_from_slice(b".\r\n");
    out
}

/// SMTP 是逐行 3 位状态码，`250-` 表示还有后续行
fn read_reply(conn: &mut Conn) -> Result<(u16, Vec<String>), String> {
    let mut lines = Vec::new();
    loop {
        let line = conn.read_line()?;
        let trimmed = line.trim_end_matches(['\r', '\n']);
        let bytes = trimmed.as_bytes();
        if bytes.len() < 4 || !bytes[..3].iter().all(|b| b.is_ascii_digit()) {
            // 服务器文本可能回显 AUTH 参数或正文，不能原样进入错误/日志。
            return Err("SMTP 响应格式异常（已隐藏服务器原文）".to_string());
        }
        let code: u16 = trimmed[..3]
            .parse()
            .map_err(|_| "SMTP 响应状态码无效（已隐藏服务器原文）".to_string())?;
        lines.push(trimmed[4..].to_string());
        // 第 4 个字符是空格说明这是最后一行
        if bytes[3] == b' ' {
            return Ok((code, lines));
        }
    }
}

pub fn probe(cfg: &EmailAccountConfig, _want_folders: bool) -> Result<ConnectionReport, String> {
    let cfg = cfg.normalized();
    if let Err(e) = validate_credentials(&cfg.username, &cfg.password) {
        return Ok(ConnectionReport::fail("smtp", &e));
    }
    let mut session = match SmtpSession::open(&cfg) {
        Ok(s) => s,
        Err(e) => return Ok(ConnectionReport::fail("smtp", &e)),
    };
    let detail = match session.authenticate(&cfg.username, &cfg.password) {
        Ok(ok) => ok,
        Err(e) => {
            let report = ConnectionReport {
                ok: false,
                protocol: "smtp".to_string(),
                detail: e,
                capabilities: session.auth_methods(),
                folders: Vec::new(),
            };
            session.quit();
            return Ok(report);
        }
    };
    let report = ConnectionReport {
        ok: true,
        protocol: "smtp".to_string(),
        detail: format!(
            "{}；TLS: {}；能力: {}",
            detail,
            if session.tls { "已启用" } else { "未启用" },
            session.capabilities.join(" ")
        ),
        capabilities: session.auth_methods(),
        // SMTP 没有信箱目录概念
        folders: Vec::new(),
    };
    session.quit();
    Ok(report)
}

#[cfg(test)]
mod send_tests {
    use super::*;
    use std::io::{BufRead, BufReader, Read, Write};
    use std::net::TcpListener;
    use std::time::Duration;

    struct Capture {
        commands: Vec<String>,
        data: Vec<u8>,
    }

    fn test_config(port: u16) -> EmailAccountConfig {
        EmailAccountConfig {
            protocol: "smtp".into(),
            host: "127.0.0.1".into(),
            port,
            use_ssl: false,
            username: "sender@example.test".into(),
            password: "mock-authorization-code".into(),
            mailbox: String::new(),
            accept_invalid_certs: true,
            timeout_secs: 2,
        }
    }

    fn connected_session() -> (SmtpSession, std::thread::JoinHandle<Capture>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            stream
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut writer = stream;
            let mut commands = Vec::new();
            let mut data = Vec::new();
            loop {
                let mut line = Vec::new();
                if reader.read_until(b'\n', &mut line).unwrap() == 0 {
                    break;
                }
                let text = String::from_utf8_lossy(&line).trim().to_string();
                let verb = text.split_whitespace().next().unwrap_or("").to_ascii_uppercase();
                match verb.as_str() {
                    "DATA" => {
                        commands.push("DATA".into());
                        writer.write_all(b"354 Go ahead\r\n").unwrap();
                        writer.flush().unwrap();
                        loop {
                            let mut content_line = Vec::new();
                            reader.read_until(b'\n', &mut content_line).unwrap();
                            let finished = content_line == b".\r\n";
                            data.extend_from_slice(&content_line);
                            if finished {
                                break;
                            }
                        }
                        writer.write_all(b"250 Accepted\r\n").unwrap();
                        writer.flush().unwrap();
                    }
                    "QUIT" => {
                        commands.push("QUIT".into());
                        writer.write_all(b"221 Bye\r\n").unwrap();
                        writer.flush().unwrap();
                        break;
                    }
                    _ => {
                        commands.push(text.clone());
                        let response = if verb == "AUTH" {
                            b"235 Accepted\r\n".as_slice()
                        } else {
                            b"250 OK\r\n".as_slice()
                        };
                        let _ = text;
                        writer.write_all(response).unwrap();
                        writer.flush().unwrap();
                    }
                }
            }
            Capture { commands, data }
        });
        let conn = Conn::connect(&test_config(port)).unwrap();
        let session = SmtpSession {
            conn,
            capabilities: vec!["AUTH PLAIN LOGIN".into()],
            // 仅测试夹具跳过 TLS 握手；认证与发信状态机仍走真实 socket。
            tls: true,
            authenticated: false,
        };
        (session, server)
    }

    fn outgoing() -> OutgoingEmail {
        OutgoingEmail {
            from: "sender@example.test".into(),
            to: vec!["one@example.test".into(), "two@example.test".into()],
            subject: "中文备份主题".into(),
            text_body: "正文".into(),
            attachments: vec![OutgoingAttachment::new("分卷 001.bin", vec![0, 1, 2, 255])],
        }
    }

    #[test]
    fn session_authenticates_and_sends_to_each_envelope_recipient() {
        let (mut session, server) = connected_session();
        session
            .authenticate("sender@example.test", "mock-authorization-code")
            .unwrap();
        session.send(&outgoing()).unwrap();
        session.quit();
        let capture = server.join().unwrap();

        assert!(capture.commands.iter().any(|c| c.starts_with("AUTH PLAIN ")));
        assert!(capture
            .commands
            .contains(&"MAIL FROM:<sender@example.test>".into()));
        assert!(capture
            .commands
            .contains(&"RCPT TO:<one@example.test>".into()));
        assert!(capture
            .commands
            .contains(&"RCPT TO:<two@example.test>".into()));
        assert_eq!(capture.commands.iter().filter(|c| **c == "DATA").count(), 1);
        assert!(capture.data.ends_with(b"\r\n.\r\n"));
        let message = String::from_utf8_lossy(&capture.data);
        assert!(message.contains("Subject: =?UTF-8?B?"));
        assert!(message.contains("multipart/mixed"));
        assert!(message.contains("Content-Transfer-Encoding: base64"));
    }

    #[test]
    fn auth_failure_and_server_echo_are_redacted() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let secret = "mock-super-secret";
        let echoed = format!("535 denied: {}\r\n", secret);
        let server = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut line = String::new();
            reader.read_line(&mut line).unwrap();
            stream.write_all(echoed.as_bytes()).unwrap();
            stream.flush().unwrap();
        });
        let conn = Conn::connect(&test_config(port)).unwrap();
        let mut session = SmtpSession {
            conn,
            capabilities: vec!["AUTH PLAIN".into()],
            tls: true,
            authenticated: false,
        };
        let err = session.authenticate("sender@example.test", secret).unwrap_err();
        server.join().unwrap();
        assert!(!err.contains(secret), "错误不得包含授权码: {err}");
        assert!(!err.contains("ZGVuaWVk"), "错误不得携带服务器原文: {err}");
        assert!(err.contains("535"), "应保留状态码便于定位: {err}");
    }

    #[test]
    fn plain_unsupported_falls_back_to_login() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut actual = String::new();
            reader.read_line(&mut actual).unwrap();
            assert!(actual.starts_with("AUTH PLAIN "));
            stream.write_all(b"504 unsupported\r\n").unwrap();
            stream.flush().unwrap();

            actual.clear();
            reader.read_line(&mut actual).unwrap();
            assert_eq!(actual, "AUTH LOGIN\r\n");
            stream.write_all(b"334 username:\r\n").unwrap();
            stream.flush().unwrap();

            actual.clear();
            reader.read_line(&mut actual).unwrap();
            assert!(!actual.contains("mock-authorization-code"));
            stream.write_all(b"334 password:\r\n").unwrap();
            stream.flush().unwrap();

            actual.clear();
            reader.read_line(&mut actual).unwrap();
            assert!(!actual.contains("mock-authorization-code"));
            stream.write_all(b"235 accepted\r\n").unwrap();
            stream.flush().unwrap();
        });
        let conn = Conn::connect(&test_config(port)).unwrap();
        let mut session = SmtpSession {
            conn,
            capabilities: vec!["AUTH LOGIN".into()],
            tls: true,
            authenticated: false,
        };
        session
            .authenticate("sender@example.test", "mock-authorization-code")
            .unwrap();
        server.join().unwrap();
    }

    #[test]
    fn open_refuses_loopback_without_starttls_even_for_mock() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            stream.write_all(b"220 mock\r\n").unwrap();
            stream.flush().unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut ehlo = String::new();
            reader.read_line(&mut ehlo).unwrap();
            assert!(ehlo.starts_with("EHLO "));
            stream
                .write_all(b"250-mock\r\n250-AUTH PLAIN LOGIN\r\n250 OK\r\n")
                .unwrap();
            stream.flush().unwrap();
        });
        let err = match SmtpSession::open(&test_config(port)) {
            Ok(_) => panic!("无 STARTTLS 的回环连接也必须拒绝"),
            Err(error) => error,
        };
        server.join().unwrap();
        assert!(err.contains("STARTTLS"), "err = {err}");
    }

    #[test]
    fn unencrypted_session_refuses_authentication() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let _server = std::thread::spawn(move || {
            if let Ok((mut stream, _)) = listener.accept() {
                let mut buf = [0u8; 16];
                let _ = stream.read(&mut buf);
            }
        });
        let conn = Conn::connect(&test_config(port)).unwrap();
        let mut session = SmtpSession {
            conn,
            capabilities: Vec::new(),
            tls: false,
            authenticated: false,
        };
        let err = session.authenticate("sender@example.test", "secret").unwrap_err();
        assert!(err.contains("TLS"));
    }

    #[test]
    fn unauthenticated_session_cannot_send() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            // 客户端必须在发命令前拒绝；接受后立刻关闭，避免 mock 等待不存在的数据。
            let _ = listener.accept();
        });
        let conn = Conn::connect(&test_config(port)).unwrap();
        let mut session = SmtpSession {
            conn,
            capabilities: Vec::new(),
            tls: true,
            authenticated: false,
        };
        let err = session.send(&outgoing()).unwrap_err();
        assert!(err.contains("尚未完成"));
        server.join().unwrap();
    }

    #[test]
    fn smtp_data_stuffs_every_leading_dot() {
        let raw = b"Subject: test\r\n\r\n.dot\r\n..two\r\nnormal\r\n";
        let stuffed = dot_stuff(raw);
        assert_eq!(
            stuffed,
            b"Subject: test\r\n\r\n..dot\r\n...two\r\nnormal\r\n.\r\n"
        );
    }
}
