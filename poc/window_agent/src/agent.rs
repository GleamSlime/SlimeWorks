//! 阶段 B 被控端：配对握手 → 启动 Swift helper 流式捕获 → 加密转发 H.264 帧 →
//! 接收控制端输入事件并转交 helper 注入 → 按发送拥塞/接收反馈自适应码率与帧率。

use crate::helper_stream::{
    decode_helper_item, read_helper_record, HelperCommand, HelperEvent, HelperItem,
};
use crate::input::InputEvent;
use crate::model::{EncoderInfo, WindowInfo};
use crate::protocol::{
    encode_control_record, encode_frame_record, validate_pair_code, validate_session_id, ControlMessage,
    HandshakeMessage, KeyExchange, Record, Role, SecureChannel, WindowState, PROTOCOL_VERSION,
};
use crate::qos::{QosConfig, QosController};
use crate::relay::relay_url;
use anyhow::{anyhow, bail, Context, Result};
use base64::Engine as _;
use futures_util::stream::SplitSink;
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use std::io::Write;
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};

type WsSink = SplitSink<WebSocketStream<MaybeTlsStream<tokio::net::TcpStream>>, Message>;

/// 被控端启动参数。
#[derive(Clone, Debug)]
pub struct AgentOptions {
    /// 中继 WebSocket 基地址，如 `ws://127.0.0.1:8787`。
    pub relay: String,
    pub session: String,
    pub pair_code: String,
    pub window: WindowInfo,
    pub fps: u32,
    pub bitrate_kbps: u32,
    /// QoS 允许升到的码率上限。
    pub max_bitrate_kbps: u32,
    /// 是否跳过交互确认直接接受配对（仅限本机测试/自动化）。
    pub auto_approve: bool,
}

/// 一次 QoS 调整记录（写入会话摘要/审计）。
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct QosChange {
    pub at_ms: u64,
    pub direction: String,
    pub bitrate_kbps: u32,
    pub fps: u32,
    pub reason: String,
}

/// 被控端会话摘要（`serve --report` 落盘，同时打印到 CLI）。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct AgentSummary {
    pub session: String,
    pub window: WindowInfo,
    pub duration_ms: u64,
    pub frames_sent: u64,
    pub keyframes_sent: u64,
    pub bytes_sent: u64,
    pub frames_dropped_before_send: u64,
    pub input_events_received: u64,
    pub input_events_forwarded: u64,
    pub input_events_injected: u64,
    pub input_events_dry_run: u64,
    pub input_mode: String,
    pub qos_changes: Vec<QosChange>,
    pub close_reason: String,
    pub warnings: Vec<String>,
}

struct InputStats {
    injected: AtomicU64,
    dry_run: AtomicU64,
    errors: AtomicU64,
}

struct InputInjector {
    child: Child,
    stdin: Option<ChildStdin>,
    mode: &'static str,
    events_forwarded: u64,
    stats: Arc<InputStats>,
    pending_errors: Arc<Mutex<Vec<String>>>,
}

impl InputInjector {
    fn send(&mut self, event: &InputEvent) -> Result<()> {
        let mut line = serde_json::to_string(event)?;
        line.push('\n');
        let stdin = self
            .stdin
            .as_mut()
            .ok_or_else(|| anyhow!("input helper stdin is closed"))?;
        stdin
            .write_all(line.as_bytes())
            .context("write input event to helper")?;
        stdin.flush().ok();
        self.events_forwarded += 1;
        Ok(())
    }

    fn drain_errors(&self) -> Vec<String> {
        let mut guard = self.pending_errors.lock().expect("input errors lock poisoned");
        std::mem::take(&mut *guard)
    }

    fn shutdown(&mut self) {
        drop(self.stdin.take());
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// 交互式配对确认（默认拒绝，需用户输入 y/yes）。
fn prompt_approval(client_name: &str, window: &WindowInfo) -> bool {
    use std::io::BufRead;
    println!(
        "\n[agent] 配对请求：客户端 \"{}\" 请求查看/控制窗口 [{}] \"{}\" ({}x{}, app={})",
        client_name, window.id, window.title, window.width, window.height, window.app_name
    );
    print!("[agent] 允许该客户端查看并操作此窗口？[y/N] ");
    let _ = std::io::stdout().flush();
    let mut line = String::new();
    if std::io::stdin().lock().read_line(&mut line).is_err() {
        return false;
    }
    matches!(line.trim().to_ascii_lowercase().as_str(), "y" | "yes")
}

#[cfg(target_os = "macos")]
fn helper_program() -> Result<PathBuf> {
    crate::platform::macos::helper_path()
}

#[cfg(not(target_os = "macos"))]
fn helper_program() -> Result<PathBuf> {
    bail!("window agent helper 目前仅支持 macOS（ScreenCaptureKit + VideoToolbox）")
}

fn input_permission_granted() -> bool {
    let Ok(program) = helper_program() else {
        return false;
    };
    let output = match Command::new(program).arg("permission").output() {
        Ok(o) => o,
        Err(_) => return false,
    };
    if !output.status.success() {
        return false;
    }
    serde_json::from_slice::<serde_json::Value>(&output.stdout)
        .ok()
        .and_then(|v| v.get("input_granted").and_then(|b| b.as_bool()))
        .unwrap_or(false)
}

fn write_helper_command(stdin: &mut ChildStdin, command: &HelperCommand) -> Result<()> {
    stdin
        .write_all(command.to_line().as_bytes())
        .context("write helper command")?;
    stdin.flush().context("flush helper command")?;
    Ok(())
}

struct CaptureHelper {
    child: Child,
    stdin: Option<ChildStdin>,
    rx: mpsc::Receiver<HelperItem>,
    dropped_before_send: Arc<AtomicU64>,
}

impl CaptureHelper {
    fn send_command(&mut self, command: &HelperCommand) {
        if let Some(stdin) = self.stdin.as_mut() {
            if let Err(err) = write_helper_command(stdin, command) {
                eprintln!("[agent] 向捕获 helper 发送命令失败: {err:#}");
            }
        }
    }

    fn shutdown(&mut self) {
        if let Some(mut stdin) = self.stdin.take() {
            let _ = write_helper_command(&mut stdin, &HelperCommand::Stop);
        }
        let deadline = Instant::now() + Duration::from_millis(1200);
        loop {
            match self.child.try_wait() {
                Ok(Some(_)) => return,
                Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(30)),
                _ => break,
            }
        }
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn spawn_capture_helper(window_id: u64, fps: u32, bitrate_kbps: u32) -> Result<CaptureHelper> {
    let program = helper_program()?;
    let mut child = Command::new(&program)
        .args([
            "stream",
            "--window-id",
            &window_id.to_string(),
            "--fps",
            &fps.to_string(),
            "--bitrate",
            &bitrate_kbps.to_string(),
        ])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("spawn {} stream", program.display()))?;
    let stdout = child.stdout.take().ok_or_else(|| anyhow!("helper stdout unavailable"))?;
    let stderr = child.stderr.take();
    let stdin = child.stdin.take().ok_or_else(|| anyhow!("helper stdin unavailable"))?;
    if let Some(stderr) = stderr {
        std::thread::spawn(move || {
            use std::io::BufRead;
            for line in std::io::BufReader::new(stderr).lines().map_while(|l| l.ok()) {
                if !line.trim().is_empty() {
                    eprintln!("[helper] {line}");
                }
            }
        });
    }
    let (tx, rx) = mpsc::channel::<HelperItem>(16);
    let dropped_before_send = Arc::new(AtomicU64::new(0));
    let dropped_clone = dropped_before_send.clone();
    std::thread::spawn(move || {
        let mut reader = std::io::BufReader::new(stdout);
        loop {
            match read_helper_record(&mut reader) {
                Ok(None) => break,
                Ok(Some((kind, payload))) => match decode_helper_item(kind, &payload) {
                    Ok(item) => {
                        if matches!(item, HelperItem::Frame(_)) {
                            // 帧队列满时丢弃最旧/当前帧（最新帧优先），不阻塞 helper 读取。
                            if tx.try_send(item).is_err() {
                                dropped_clone.fetch_add(1, Ordering::Relaxed);
                            }
                        } else if tx.blocking_send(item).is_err() {
                            break;
                        }
                    }
                    Err(err) => eprintln!("[agent] helper 记录解析失败: {err:#}"),
                },
                Err(err) => {
                    eprintln!("[agent] 读取 helper 输出失败: {err:#}");
                    break;
                }
            }
        }
    });
    Ok(CaptureHelper {
        child,
        stdin: Some(stdin),
        rx,
        dropped_before_send,
    })
}

fn spawn_input_injector(window_id: u64, warnings: &mut Vec<String>) -> Result<InputInjector> {
    let program = helper_program()?;
    let granted = input_permission_granted();
    let mut args = vec!["input".to_string(), "--window-id".to_string(), window_id.to_string()];
    if !granted {
        args.push("--dry-run".to_string());
        warnings.push(
            "input injection disabled: accessibility permission not granted; events are validated in dry-run mode"
                .to_string(),
        );
    }
    let mode = if granted { "injected" } else { "dry_run" };
    let mut child = Command::new(&program)
        .args(&args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("spawn {} input", program.display()))?;
    let stdout = child.stdout.take().ok_or_else(|| anyhow!("input helper stdout unavailable"))?;
    let stderr = child.stderr.take();
    let stdin = child.stdin.take().ok_or_else(|| anyhow!("input helper stdin unavailable"))?;
    if let Some(stderr) = stderr {
        std::thread::spawn(move || {
            use std::io::BufRead;
            for line in std::io::BufReader::new(stderr).lines().map_while(|l| l.ok()) {
                if !line.trim().is_empty() {
                    eprintln!("[input-helper] {line}");
                }
            }
        });
    }
    let stats = Arc::new(InputStats {
        injected: AtomicU64::new(0),
        dry_run: AtomicU64::new(0),
        errors: AtomicU64::new(0),
    });
    let pending_errors: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));
    let stats_clone = stats.clone();
    let errors_clone = pending_errors.clone();
    std::thread::spawn(move || {
        use std::io::BufRead;
        for line in std::io::BufReader::new(stdout).lines().map_while(|l| l.ok()) {
            let trimmed = line.trim();
            if trimmed.is_empty() {
                continue;
            }
            let Ok(value) = serde_json::from_str::<serde_json::Value>(trimmed) else {
                continue;
            };
            match value.get("event").and_then(|v| v.as_str()).unwrap_or("") {
                "injected" => {
                    stats_clone.injected.fetch_add(1, Ordering::Relaxed);
                }
                "dry_run" => {
                    stats_clone.dry_run.fetch_add(1, Ordering::Relaxed);
                }
                "error" => {
                    stats_clone.errors.fetch_add(1, Ordering::Relaxed);
                    let code = value.get("code").and_then(|v| v.as_str()).unwrap_or("unknown");
                    let message = value.get("message").and_then(|v| v.as_str()).unwrap_or("");
                    let text = format!("input injector error [{code}] {message}").trim().to_string();
                    if let Ok(mut guard) = errors_clone.lock() {
                        if guard.len() < 16 && !guard.contains(&text) {
                            guard.push(text);
                        }
                    }
                }
                _ => {}
            }
        }
    });
    Ok(InputInjector {
        child,
        stdin: Some(stdin),
        mode,
        events_forwarded: 0,
        stats,
        pending_errors,
    })
}

async fn send_control(sink: &mut WsSink, channel: &mut SecureChannel, message: &ControlMessage) -> Result<()> {
    let plain = encode_control_record(message)?;
    let wire = channel.seal(&plain)?;
    sink.send(Message::Binary(wire.into()))
        .await
        .map_err(|e| anyhow!("websocket send failed: {e}"))
}

async fn send_text(sink: &mut WsSink, message: &HandshakeMessage) -> Result<()> {
    let text = serde_json::to_string(message)?;
    sink.send(Message::Text(text.into()))
        .await
        .map_err(|e| anyhow!("websocket send failed: {e}"))
}

fn decode_b64_key(text: &str) -> Result<[u8; 32]> {
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(text.trim())
        .context("decode base64 key")?;
    if bytes.len() != 32 {
        bail!("public key must be 32 bytes, got {}", bytes.len());
    }
    let mut key = [0u8; 32];
    key.copy_from_slice(&bytes);
    Ok(key)
}

/// 等待客户端握手（hello_client），超时 120 秒。
async fn wait_for_hello(
    stream: &mut futures_util::stream::SplitStream<WebSocketStream<MaybeTlsStream<tokio::net::TcpStream>>>,
    sink: &mut WsSink,
    expected_session: &str,
    expected_code: &str,
) -> Result<(String, [u8; 32])> {
    let deadline = Instant::now() + Duration::from_secs(120);
    loop {
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            bail!("timed out waiting 120s for a client to pair");
        }
        let next = match tokio::time::timeout(remaining, stream.next()).await {
            Err(_) => bail!("timed out waiting 120s for a client to pair"),
            Ok(next) => next,
        };
        match next {
            None => bail!("relay closed connection before a client paired"),
            Some(Err(err)) => bail!("websocket error while waiting for client: {err}"),
            Some(Ok(Message::Text(text))) => {
                let message: HandshakeMessage =
                    serde_json::from_str(&text).context("parse handshake message")?;
                match message {
                    HandshakeMessage::HelloClient {
                        v,
                        session,
                        client_name,
                        pub_key,
                        pair_code,
                    } => {
                        if v != PROTOCOL_VERSION {
                            bail!("unsupported protocol version {v} (expected {PROTOCOL_VERSION})");
                        }
                        if session != expected_session {
                            bail!("session mismatch in hello_client");
                        }
                        if pair_code != expected_code {
                            bail!("pair code mismatch in hello_client");
                        }
                        let name = client_name.trim().to_string();
                        if name.is_empty() || name.chars().count() > 64 {
                            bail!("client_name must be 1..=64 characters");
                        }
                        let key = decode_b64_key(&pub_key)?;
                        return Ok((name, key));
                    }
                    other => bail!("unexpected handshake message before hello_client: {other:?}"),
                }
            }
            Some(Ok(Message::Ping(payload))) => {
                let _ = sink.send(Message::Pong(payload)).await;
            }
            Some(Ok(_)) => continue,
        }
    }
}

/// 运行被控端会话，直到客户端结束/断开、窗口停止或出错。
pub async fn serve(opts: AgentOptions) -> Result<AgentSummary> {
    validate_session_id(&opts.session)?;
    validate_pair_code(&opts.pair_code)?;
    if opts.fps == 0 || opts.fps > 120 {
        bail!("fps must be in 1..=120");
    }
    if opts.bitrate_kbps == 0 {
        bail!("bitrate must be greater than zero");
    }
    if opts.max_bitrate_kbps < opts.bitrate_kbps {
        bail!("max bitrate must be >= initial bitrate");
    }
    let started = Instant::now();
    let mut warnings: Vec<String> = Vec::new();

    let url = relay_url(&opts.relay, "agent", &opts.session, &opts.pair_code);
    let (ws, _) = tokio_tungstenite::connect_async(&url)
        .await
        .with_context(|| format!("connect relay {url}"))?;
    let (mut sink, mut stream) = ws.split();
    println!("[agent] 已连接中继，等待客户端输入配对码 {}…", opts.pair_code);

    let (client_name, client_pub) =
        wait_for_hello(&mut stream, &mut sink, &opts.session, &opts.pair_code).await?;
    println!("[agent] 客户端 \"{client_name}\" 请求接入会话 {}", opts.session);

    let approved = if opts.auto_approve {
        true
    } else {
        let name = client_name.clone();
        let window = opts.window.clone();
        tokio::task::spawn_blocking(move || prompt_approval(&name, &window))
            .await
            .unwrap_or(false)
    };
    if !approved {
        let _ = send_text(
            &mut sink,
            &HandshakeMessage::Reject {
                v: PROTOCOL_VERSION,
                reason: "declined by agent user".to_string(),
            },
        )
        .await;
        let _ = sink.close().await;
        return Ok(AgentSummary {
            session: opts.session,
            window: opts.window,
            duration_ms: started.elapsed().as_millis() as u64,
            frames_sent: 0,
            keyframes_sent: 0,
            bytes_sent: 0,
            frames_dropped_before_send: 0,
            input_events_received: 0,
            input_events_forwarded: 0,
            input_events_injected: 0,
            input_events_dry_run: 0,
            input_mode: "none".to_string(),
            qos_changes: Vec::new(),
            close_reason: "pairing rejected by agent user".to_string(),
            warnings,
        });
    }

    // 握手应答 + 派生端到端会话密钥。
    let kx = KeyExchange::generate()?;
    let agent_pub = kx.public_bytes();
    send_text(
        &mut sink,
        &HandshakeMessage::Accept {
            v: PROTOCOL_VERSION,
            pub_key: base64::engine::general_purpose::STANDARD.encode(agent_pub),
        },
    )
    .await?;
    let key = kx.derive_session_key(&client_pub, &opts.session, &agent_pub, &client_pub)?;
    let mut channel = SecureChannel::new(key, Role::Agent)?;

    // 启动流式捕获 helper 并等待 ready。
    let mut helper = spawn_capture_helper(opts.window.id, opts.fps, opts.bitrate_kbps)?;
    let encoder_info: Option<EncoderInfo>;
    let ready_deadline = Instant::now() + Duration::from_secs(15);
    loop {
        let remaining = ready_deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            helper.shutdown();
            bail!("capture helper did not become ready within 15s");
        }
        let item = match tokio::time::timeout(remaining, helper.rx.recv()).await {
            Err(_) => {
                helper.shutdown();
                bail!("capture helper did not become ready within 15s");
            }
            Ok(item) => item,
        };
        match item {
            None => {
                helper.shutdown();
                bail!("capture helper exited before signalling ready");
            }
            Some(HelperItem::Event(HelperEvent::Ready {
                width: _,
                height: _,
                fps,
                bitrate_kbps,
                encoder_implementation,
                encoder_hardware,
                encoder_software_fallback,
                encoder_fallback_reason,
                encoder_note,
            })) => {
                let info = EncoderInfo {
                    implementation: encoder_implementation,
                    codec: "h264".to_string(),
                    hardware: encoder_hardware,
                    software_fallback: encoder_software_fallback,
                    fallback_reason: encoder_fallback_reason,
                    note: encoder_note,
                };
                if let Some(w) = info.fallback_warning() {
                    warnings.push(w);
                }
                encoder_info = Some(info);
                let _ = (fps, bitrate_kbps);
                break;
            }
            Some(HelperItem::Event(HelperEvent::Warning { text })) => {
                if !warnings.contains(&text) {
                    warnings.push(text);
                }
            }
            Some(HelperItem::Event(HelperEvent::Note { text })) => {
                println!("[agent] helper: {text}");
            }
            Some(HelperItem::Event(HelperEvent::Status { status, .. })) => {
                helper.shutdown();
                bail!("capture helper ended before ready (status={status})");
            }
            Some(HelperItem::Frame(_)) => continue,
        }
    }

    let qos_config = QosConfig {
        min_fps: opts.fps.min(5).max(1),
        max_fps: opts.fps,
        max_bitrate_kbps: opts.max_bitrate_kbps,
        ..QosConfig::default()
    };
    let mut qos = QosController::new(qos_config, opts.bitrate_kbps, opts.fps);
    let initial_target = qos.target();

    send_control(
        &mut sink,
        &mut channel,
        &ControlMessage::SessionReady {
            window: opts.window.clone(),
            encoder: encoder_info.clone(),
            target_fps: initial_target.fps,
            target_bitrate_kbps: initial_target.bitrate_kbps,
        },
    )
    .await?;
    let mut sent_warnings: Vec<String> = Vec::new();
    for w in &warnings {
        let _ = send_control(
            &mut sink,
            &mut channel,
            &ControlMessage::Warning { text: w.clone() },
        )
        .await;
        sent_warnings.push(w.clone());
    }

    // 输入注入 helper（无辅助功能权限时降级 dry-run，并向控制端告警）。
    let mut injector = spawn_input_injector(opts.window.id, &mut warnings)?;
    for text in injector.drain_errors() {
        if !warnings.contains(&text) {
            warnings.push(text);
        }
    }
    for w in &warnings {
        if !sent_warnings.contains(w) {
            let _ = send_control(
                &mut sink,
                &mut channel,
                &ControlMessage::Warning { text: w.clone() },
            )
            .await;
            sent_warnings.push(w.clone());
        }
    }

    let mut frames_sent = 0u64;
    let mut keyframes_sent = 0u64;
    let mut bytes_sent = 0u64;
    let mut input_events_received = 0u64;
    let mut qos_changes: Vec<QosChange> = Vec::new();
    let close_reason: String;
    let mut last_target = initial_target;

    'main: loop {
        tokio::select! {
            helper_item = helper.rx.recv() => {
                match helper_item {
                    None => {
                        close_reason = "capture helper exited".to_string();
                        break 'main;
                    }
                    Some(HelperItem::Event(event)) => match event {
                        HelperEvent::Ready { .. } => {}
                        HelperEvent::Warning { text } => {
                            let _ = send_control(&mut sink, &mut channel, &ControlMessage::Warning { text }).await;
                        }
                        HelperEvent::Note { text } => println!("[agent] helper: {text}"),
                        HelperEvent::Status { status, frames_captured, frames_dropped, idle_frames, .. } => {
                            let state = match status.as_str() {
                                "ok" => WindowState::Ok,
                                "no_frames" => WindowState::NoFrames,
                                _ => WindowState::EncoderError,
                            };
                            let detail = format!(
                                "capture finished: status={status} captured={frames_captured} dropped={frames_dropped} idle={idle_frames}"
                            );
                            let _ = send_control(
                                &mut sink,
                                &mut channel,
                                &ControlMessage::WindowStatus { state, detail: Some(detail.clone()) },
                            ).await;
                            close_reason = format!("capture ended ({status})");
                            break 'main;
                        }
                    },
                    Some(HelperItem::Frame(packet)) => {
                        let plain = encode_frame_record(&packet);
                        let wire = match channel.seal(&plain) {
                            Ok(w) => w,
                            Err(err) => { close_reason = format!("encrypt frame failed: {err:#}"); break 'main; }
                        };
                        let send_start = Instant::now();
                        match tokio::time::timeout(Duration::from_secs(5), sink.send(Message::Binary(wire.into()))).await {
                            Ok(Ok(())) => {
                                let delay_ms = send_start.elapsed().as_secs_f64() * 1000.0;
                                frames_sent += 1;
                                if packet.keyframe { keyframes_sent += 1; }
                                bytes_sent += packet.data.len() as u64;
                                if let Some(target) = qos.observe_send_delay_ms(delay_ms) {
                                    let direction = if target.bitrate_kbps < last_target.bitrate_kbps || target.fps < last_target.fps {
                                        "degrade"
                                    } else {
                                        "upgrade"
                                    };
                                    helper.send_command(&HelperCommand::Bitrate { kbps: target.bitrate_kbps });
                                    if target.fps != last_target.fps {
                                        helper.send_command(&HelperCommand::Fps { fps: target.fps });
                                    }
                                    qos_changes.push(QosChange {
                                        at_ms: started.elapsed().as_millis() as u64,
                                        direction: direction.to_string(),
                                        bitrate_kbps: target.bitrate_kbps,
                                        fps: target.fps,
                                        reason: format!("send_delay {delay_ms:.1}ms"),
                                    });
                                    last_target = target;
                                }
                            }
                            Ok(Err(err)) => { close_reason = format!("websocket send failed: {err}"); break 'main; }
                            Err(_) => { close_reason = "websocket send timed out (congested)".to_string(); break 'main; }
                        }
                    }
                }
            }
            ws_message = stream.next() => {
                match ws_message {
                    None => { close_reason = "relay closed connection".to_string(); break 'main; }
                    Some(Err(err)) => { close_reason = format!("websocket error: {err}"); break 'main; }
                    Some(Ok(Message::Binary(data))) => {
                        match channel.open(&data) {
                            Ok(plain) => match crate::protocol::decode_record(&plain) {
                                Ok(Record::Control(message)) => match message {
                                    ControlMessage::Input { event } => {
                                        let event = match event.sanitized() {
                                            Ok(e) => e,
                                            Err(err) => {
                                                let _ = send_control(&mut sink, &mut channel, &ControlMessage::Warning {
                                                    text: format!("rejected invalid input event: {err:#}"),
                                                }).await;
                                                continue;
                                            }
                                        };
                                        input_events_received += 1;
                                        if let Err(err) = injector.send(&event) {
                                            if !warnings.contains(&format!("input injector unavailable: {err:#}")) {
                                                warnings.push(format!("input injector unavailable: {err:#}"));
                                                let _ = send_control(&mut sink, &mut channel, &ControlMessage::Warning {
                                                    text: format!("input injector unavailable: {err:#}"),
                                                }).await;
                                            }
                                        }
                                    }
                                    ControlMessage::RequestKeyframe => {
                                        helper.send_command(&HelperCommand::Keyframe);
                                    }
                                    ControlMessage::Feedback { recv_fps, .. } => {
                                        qos.observe_feedback(recv_fps);
                                    }
                                    ControlMessage::Close { reason } => {
                                        close_reason = format!("client closed: {reason}");
                                        break 'main;
                                    }
                                    _ => {}
                                },
                                Ok(Record::Frame(_)) => {
                                    let _ = send_control(&mut sink, &mut channel, &ControlMessage::Warning {
                                        text: "agent received an unexpected frame record from client".to_string(),
                                    }).await;
                                }
                                Err(err) => {
                                    let _ = send_control(&mut sink, &mut channel, &ControlMessage::Warning {
                                        text: format!("agent failed to decode record: {err:#}"),
                                    }).await;
                                }
                            },
                            Err(err) => {
                                // 认证失败：不中断会话，但记录告警，供安全审计。
                                warnings.push(format!("dropped unauthenticated record: {err:#}"));
                            }
                        }
                    }
                    Some(Ok(Message::Close(_))) => { close_reason = "relay sent close frame".to_string(); break 'main; }
                    Some(Ok(_)) => {}
                }
            }
            _ = tokio::signal::ctrl_c() => {
                close_reason = "agent interrupted by ctrl-c".to_string();
                break 'main;
            }
        }

        // 把输入 helper 的报错异步转成告警发给客户端。
        for text in injector.drain_errors() {
            if !warnings.contains(&text) {
                warnings.push(text.clone());
                let _ = send_control(&mut sink, &mut channel, &ControlMessage::Warning { text }).await;
            }
        }
    }

    // 收尾：通知客户端、停止 helper、写摘要。
    if !close_reason.is_empty() {
        let _ = send_control(
            &mut sink,
            &mut channel,
            &ControlMessage::Bye {
                reason: close_reason.clone(),
            },
        )
        .await;
    }
    let _ = sink.close().await;
    helper.shutdown();
    injector.shutdown();

    let stats_injected = injector.stats.injected.load(Ordering::Relaxed);
    let stats_dry_run = injector.stats.dry_run.load(Ordering::Relaxed);
    let summary = AgentSummary {
        session: opts.session,
        window: opts.window,
        duration_ms: started.elapsed().as_millis() as u64,
        frames_sent,
        keyframes_sent,
        bytes_sent,
        frames_dropped_before_send: helper.dropped_before_send.load(Ordering::Relaxed),
        input_events_received,
        input_events_forwarded: injector.events_forwarded,
        input_events_injected: stats_injected,
        input_events_dry_run: stats_dry_run,
        input_mode: injector.mode.to_string(),
        qos_changes,
        close_reason,
        warnings,
    };
    Ok(summary)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn qos_change_serializes() {
        let change = QosChange {
            at_ms: 1500,
            direction: "degrade".into(),
            bitrate_kbps: 1600,
            fps: 15,
            reason: "send_delay 120.0ms".into(),
        };
        let json = serde_json::to_string(&change).unwrap();
        let back: QosChange = serde_json::from_str(&json).unwrap();
        assert_eq!(back, change);
    }

    #[test]
    fn base64_key_validation() {
        let ok = base64::engine::general_purpose::STANDARD.encode([7u8; 32]);
        assert_eq!(decode_b64_key(&ok).unwrap(), [7u8; 32]);
        assert!(decode_b64_key("not-base64!!").is_err());
        assert!(decode_b64_key(&base64::engine::general_purpose::STANDARD.encode([1u8; 16])).is_err());
    }

    #[test]
    fn agent_options_validation_is_rejected_early() {
        // 仅验证参数校验发生在连接中继之前（不触发网络）。
        let rt = tokio::runtime::Builder::new_current_thread().build().unwrap();
        let opts = AgentOptions {
            relay: "ws://127.0.0.1:1".into(),
            session: "bad session".into(),
            pair_code: "ABC234".into(),
            window: WindowInfo {
                id: 1,
                pid: 1,
                app_name: "a".into(),
                title: "t".into(),
                width: 100,
                height: 100,
                is_minimized: false,
                is_on_screen: true,
                backend: "test".into(),
            },
            fps: 15,
            bitrate_kbps: 1000,
            max_bitrate_kbps: 2000,
            auto_approve: true,
        };
        let err = rt.block_on(serve(opts)).unwrap_err();
        assert!(err.to_string().contains("session id"));
    }
}
