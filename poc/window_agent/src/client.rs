//! 阶段 B 控制端：配对 → 端到端解密 → 帧统计/送往查看器 → 把输入事件加密回传。
//!
//! - `viewer=true`：拉起 Swift `view` helper 做 H.264 解码渲染并采集本机输入事件；
//! - `viewer=false`（headless）：只统计收流与往返延迟，配合 `input_script` 做自动化验证。

use crate::helper_stream::{write_helper_record, HELPER_KIND_FRAME};
use crate::input::InputEvent;
use crate::model::{EncoderInfo, LatencyStats, WindowInfo};
use crate::protocol::{
    encode_control_record, encode_frame_body, validate_pair_code, validate_session_id, ControlMessage,
    FramePacket, HandshakeMessage, KeyExchange, Record, Role, SecureChannel, WindowState,
    PROTOCOL_VERSION,
};
use crate::relay::relay_url;
use crate::stats::latency_stats;
use anyhow::{anyhow, bail, Context, Result};
use base64::Engine as _;
use futures_util::stream::SplitSink;
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{mpsc as std_mpsc, Arc};
use std::time::{Duration, Instant};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};

type WsSink = SplitSink<WebSocketStream<MaybeTlsStream<tokio::net::TcpStream>>, Message>;

/// 脚本化的输入事件（用于无查看器时的自动化端到端验证）。
#[derive(Clone, Debug, Deserialize)]
pub struct ScriptedInput {
    pub at_ms: u64,
    pub event: InputEvent,
}

/// 控制端启动参数。
#[derive(Clone, Debug)]
pub struct ClientOptions {
    pub relay: String,
    pub session: String,
    pub pair_code: String,
    pub client_name: String,
    /// 是否拉起 Swift 查看器；false 为 headless 模式。
    pub viewer: bool,
    pub viewer_title: String,
    /// 0 表示等到远端结束或手动中断。
    pub duration: Duration,
    pub input_script: Vec<ScriptedInput>,
    /// 可选：把会话摘要 JSON 写到该路径。
    pub report_path: Option<PathBuf>,
}

/// 控制端会话摘要。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ClientSummary {
    pub session: String,
    pub client_name: String,
    pub window: Option<WindowInfo>,
    pub encoder: Option<EncoderInfo>,
    pub duration_ms: u64,
    pub frames_received: u64,
    pub keyframes_received: u64,
    pub frames_dropped_before_keyframe: u64,
    pub frames_skipped_no_viewer: u64,
    pub bytes_received: u64,
    pub recv_fps: f64,
    pub frame_interval_ms: LatencyStats,
    pub input_events_sent: u64,
    pub viewer_frames_written: u64,
    pub viewer_events_received: u64,
    pub window_state: String,
    pub close_reason: String,
    pub warnings: Vec<String>,
}

enum ViewerEvent {
    Lifecycle(String),
    Input(InputEvent),
}

struct ViewerHandle {
    child: Child,
    input_tx: Option<std_mpsc::SyncSender<Vec<u8>>>,
    events_rx: mpsc::UnboundedReceiver<ViewerEvent>,
    frames_written: Arc<AtomicU64>,
}

impl ViewerHandle {
    fn spawn(title: &str, width: u32, height: u32) -> Result<Self> {
        #[cfg(target_os = "macos")]
        let program = crate::platform::macos::helper_path()?;
        #[cfg(not(target_os = "macos"))]
        bail!("viewer helper is only available on macOS in this PoC");

        let mut child = Command::new(&program)
            .args([
                "view",
                "--title",
                title,
                "--width",
                &width.to_string(),
                "--height",
                &height.to_string(),
            ])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .with_context(|| format!("spawn {} view", program.display()))?;
        let stdout = child.stdout.take().ok_or_else(|| anyhow!("viewer stdout unavailable"))?;
        let stdin = child.stdin.take().ok_or_else(|| anyhow!("viewer stdin unavailable"))?;
        if let Some(stderr) = child.stderr.take() {
            std::thread::spawn(move || {
                for line in BufReader::new(stderr).lines().map_while(|l| l.ok()) {
                    if !line.trim().is_empty() {
                        eprintln!("[viewer] {line}");
                    }
                }
            });
        }

        // 帧写入线程：有界队列满时丢弃旧帧（最新画面优先），不阻塞网络接收。
        let (input_tx, input_rx) = std_mpsc::sync_channel::<Vec<u8>>(4);
        let frames_written = Arc::new(AtomicU64::new(0));
        let frames_written_clone = frames_written.clone();
        let mut writer_stdin: ChildStdin = stdin;
        std::thread::spawn(move || {
            while let Ok(body) = input_rx.recv() {
                if write_helper_record(&mut writer_stdin, HELPER_KIND_FRAME, &body).is_err() {
                    break;
                }
                frames_written_clone.fetch_add(1, Ordering::Relaxed);
            }
            let _ = writer_stdin.flush();
        });

        // 读取查看器事件（输入）与生命周期事件。
        let (events_tx, events_rx) = mpsc::unbounded_channel::<ViewerEvent>();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(|l| l.ok()) {
                let trimmed = line.trim();
                if trimmed.is_empty() {
                    continue;
                }
                let Ok(value) = serde_json::from_str::<serde_json::Value>(trimmed) else {
                    continue;
                };
                if let Some(event) = value.get("event").and_then(|v| v.as_str()) {
                    let _ = events_tx.send(ViewerEvent::Lifecycle(event.to_string()));
                    if event == "closed" || event == "stdin_closed" {
                        break;
                    }
                    continue;
                }
                match serde_json::from_value::<InputEvent>(value) {
                    Ok(input) => {
                        let _ = events_tx.send(ViewerEvent::Input(input));
                    }
                    Err(err) => eprintln!("[client] 无法解析查看器事件: {err}"),
                }
            }
        });

        Ok(Self {
            child,
            input_tx: Some(input_tx),
            events_rx,
            frames_written,
        })
    }

    fn send_frame(&self, body: Vec<u8>) {
        if let Some(tx) = &self.input_tx {
            let _ = tx.try_send(body);
        }
    }

    fn shutdown(&mut self) {
        self.input_tx.take();
        let deadline = Instant::now() + Duration::from_millis(800);
        loop {
            match self.child.try_wait() {
                Ok(Some(_)) => return,
                Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(20)),
                _ => break,
            }
        }
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

async fn send_control(sink: &mut WsSink, channel: &mut SecureChannel, message: &ControlMessage) -> Result<()> {
    let wire = channel.seal(&encode_control_record(message)?)?;
    sink.send(Message::Binary(wire.into()))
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

/// 运行控制端会话。
pub async fn watch(opts: ClientOptions) -> Result<ClientSummary> {
    validate_session_id(&opts.session)?;
    validate_pair_code(&opts.pair_code)?;
    if opts.client_name.trim().is_empty() {
        bail!("client name must not be empty");
    }
    let started = Instant::now();
    let mut warnings: Vec<String> = Vec::new();

    let url = relay_url(&opts.relay, "client", &opts.session, &opts.pair_code);
    let (ws, _) = tokio_tungstenite::connect_async(&url)
        .await
        .with_context(|| format!("connect relay {url}"))?;
    let (mut sink, mut stream) = ws.split();

    // 1) 发送 hello_client（含一次性 X25519 公钥）。
    let kx = KeyExchange::generate()?;
    let client_pub = kx.public_bytes();
    let hello = HandshakeMessage::HelloClient {
        v: PROTOCOL_VERSION,
        session: opts.session.clone(),
        client_name: opts.client_name.clone(),
        pub_key: base64::engine::general_purpose::STANDARD.encode(client_pub),
        pair_code: opts.pair_code.clone(),
    };
    sink.send(Message::Text(serde_json::to_string(&hello)?.into()))
        .await
        .map_err(|e| anyhow!("send hello_client failed: {e}"))?;

    // 2) 等待 accept / reject（或中继错误）。
    let accept_deadline = Instant::now() + Duration::from_secs(180);
    let agent_pub: [u8; 32] = loop {
        let remaining = accept_deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            bail!("timed out waiting 180s for agent to accept pairing");
        }
        let next = match tokio::time::timeout(remaining, stream.next()).await {
            Err(_) => bail!("timed out waiting 180s for agent to accept pairing"),
            Ok(next) => next,
        };
        match next {
            None => bail!("relay closed connection before pairing completed"),
            Some(Err(err)) => bail!("websocket error while waiting for accept: {err}"),
            Some(Ok(Message::Text(text))) => {
                let value: serde_json::Value = serde_json::from_str(&text).context("parse handshake reply")?;
                match value.get("type").and_then(|v| v.as_str()).unwrap_or("") {
                    "accept" => {
                        let v = value.get("v").and_then(|v| v.as_u64()).unwrap_or(0) as u8;
                        if v != PROTOCOL_VERSION {
                            bail!("unsupported protocol version {v} in accept");
                        }
                        let pub_key = value
                            .get("pub_key")
                            .and_then(|v| v.as_str())
                            .ok_or_else(|| anyhow!("accept missing pub_key"))?;
                        break decode_b64_key(pub_key)?;
                    }
                    "reject" => {
                        let reason = value
                            .get("reason")
                            .and_then(|v| v.as_str())
                            .unwrap_or("no reason");
                        bail!("pairing rejected by agent: {reason}");
                    }
                    "relay_error" => {
                        let reason = value
                            .get("reason")
                            .and_then(|v| v.as_str())
                            .unwrap_or("unknown relay error");
                        bail!("relay rejected connection: {reason}");
                    }
                    other => bail!("unexpected handshake message type '{other}'"),
                }
            }
            Some(Ok(Message::Ping(payload))) => {
                let _ = sink.send(Message::Pong(payload)).await;
            }
            Some(Ok(_)) => continue,
        }
    };
    let key = kx.derive_session_key(&agent_pub, &opts.session, &agent_pub, &client_pub)?;
    let mut channel = SecureChannel::new(key, Role::Client)?;

    // 3) 等待首条加密记录并确认是 SessionReady（同时校验会话密钥一致）。
    let ready_deadline = Instant::now() + Duration::from_secs(20);
    let (window_info, encoder_info) = loop {
        let remaining = ready_deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            bail!("timed out waiting for session_ready after pairing");
        }
        let next = match tokio::time::timeout(remaining, stream.next()).await {
            Err(_) => bail!("timed out waiting for session_ready after pairing"),
            Ok(next) => next,
        };
        match next {
            Some(Ok(Message::Binary(data))) => {
                let plain = channel
                    .open(&data)
                    .context("decrypt session_ready (session key mismatch?)")?;
                match crate::protocol::decode_record(&plain)? {
                    Record::Control(ControlMessage::SessionReady {
                        window,
                        encoder,
                        ..
                    }) => break (window, encoder),
                    other => bail!("expected session_ready, got {other:?}"),
                }
            }
            Some(Ok(Message::Close(_))) | None => bail!("connection closed before session_ready"),
            Some(Err(err)) => bail!("websocket error before session_ready: {err}"),
            Some(Ok(_)) => continue,
        }
    };

    // 4) 可选：启动查看器（按远端窗口原始像素尺寸建窗）。
    let mut viewer = if opts.viewer {
        let width = window_info.width.clamp(320, 1600);
        let height = window_info.height.clamp(240, 1000);
        match ViewerHandle::spawn(&opts.viewer_title, width, height) {
            Ok(v) => Some(v),
            Err(err) => {
                warnings.push(format!("viewer unavailable, falling back to headless: {err:#}"));
                None
            }
        }
    } else {
        None
    };

    let mut seen_keyframe = false;
    let mut frames_received = 0u64;
    let mut keyframes_received = 0u64;
    let mut frames_dropped_before_keyframe = 0u64;
    let mut frames_skipped_no_viewer = 0u64;
    let mut bytes_received = 0u64;
    let mut input_events_sent = 0u64;
    let mut viewer_events_received = 0u64;
    let mut frame_intervals: Vec<f64> = Vec::new();
    let mut last_frame_at: Option<Instant> = None;
    let mut window_state = "ok".to_string();
    let close_reason: String;
    let mut window_frames = 0u64;
    let mut last_feedback_at = Instant::now();
    let mut last_keyframe_request_at: Option<Instant> = None;

    // 输入脚本队列
    let mut script = opts.input_script.clone();
    script.sort_by_key(|s| s.at_ms);
    let mut script_index = 0usize;
    let script_start = Instant::now();

    let deadline = if opts.duration.is_zero() {
        None
    } else {
        Some(started + opts.duration)
    };
    let mut feedback_tick = tokio::time::interval(Duration::from_secs(1));
    feedback_tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    feedback_tick.tick().await; // 丢弃立即触发的第一个 tick

    'main: loop {
        let next_script_deadline = script.get(script_index).map(|item| {
            let at = script_start + Duration::from_millis(item.at_ms);
            tokio::time::Instant::from_std(at)
        });
        let sleep_deadline = async {
            if let Some(deadline) = deadline {
                tokio::time::sleep_until(tokio::time::Instant::from_std(deadline)).await;
            } else {
                std::future::pending::<()>().await;
            }
        };

        tokio::select! {
            ws_message = stream.next() => {
                match ws_message {
                    None => { close_reason = "relay closed connection".to_string(); break 'main; }
                    Some(Err(err)) => { close_reason = format!("websocket error: {err}"); break 'main; }
                    Some(Ok(Message::Binary(data))) => {
                        let plain = match channel.open(&data) {
                            Ok(p) => p,
                            Err(err) => {
                                warnings.push(format!("dropped unauthenticated record: {err:#}"));
                                continue;
                            }
                        };
                        match crate::protocol::decode_record(&plain) {
                            Ok(Record::Frame(packet)) => {
                                bytes_received += packet.data.len() as u64;
                                if !seen_keyframe {
                                    if !packet.keyframe {
                                        frames_dropped_before_keyframe += 1;
                                        // 还没拿到关键帧：请求 IDR，并限频。
                                        let should_request = last_keyframe_request_at
                                            .map(|t| t.elapsed() > Duration::from_millis(500))
                                            .unwrap_or(true);
                                        if should_request {
                                            last_keyframe_request_at = Some(Instant::now());
                                            let _ = send_control(&mut sink, &mut channel, &ControlMessage::RequestKeyframe).await;
                                        }
                                        continue;
                                    }
                                    seen_keyframe = true;
                                }
                                frames_received += 1;
                                window_frames += 1;
                                if packet.keyframe {
                                    keyframes_received += 1;
                                }
                                let now = Instant::now();
                                if let Some(prev) = last_frame_at {
                                    frame_intervals.push(now.duration_since(prev).as_secs_f64() * 1000.0);
                                }
                                last_frame_at = Some(now);
                                match viewer.as_ref() {
                                    Some(v) => v.send_frame(encode_frame_body(&packet)),
                                    None => frames_skipped_no_viewer += 1,
                                }
                            }
                            Ok(Record::Control(message)) => match message {
                                ControlMessage::Warning { text } => {
                                    if !warnings.contains(&text) {
                                        warnings.push(text);
                                    }
                                }
                                ControlMessage::WindowStatus { state, detail } => {
                                    window_state = state_label(state).to_string();
                                    println!("[client] 窗口状态: {window_state} {}", detail.unwrap_or_default());
                                }
                                ControlMessage::Bye { reason } => {
                                    close_reason = format!("agent ended session: {reason}");
                                    break 'main;
                                }
                                _ => {}
                            },
                            Err(err) => warnings.push(format!("failed to decode record: {err:#}")),
                        }
                    }
                    Some(Ok(Message::Close(_))) => { close_reason = "relay sent close frame".to_string(); break 'main; }
                    Some(Ok(_)) => {}
                }
            }
            viewer_event = async {
                match viewer.as_mut() {
                    Some(v) => v.events_rx.recv().await,
                    None => std::future::pending().await,
                }
            } => {
                match viewer_event {
                    None => {
                        warnings.push("viewer process ended".to_string());
                        viewer = None;
                    }
                    Some(ViewerEvent::Lifecycle(event)) => {
                        if event == "closed" || event == "stdin_closed" {
                            close_reason = format!("viewer window closed ({event})");
                            break 'main;
                        }
                    }
                    Some(ViewerEvent::Input(event)) => {
                        viewer_events_received += 1;
                        match event.sanitized() {
                            Ok(event) => {
                                if send_control(&mut sink, &mut channel, &ControlMessage::Input { event }).await.is_ok() {
                                    input_events_sent += 1;
                                }
                            }
                            Err(err) => warnings.push(format!("ignored invalid viewer input: {err:#}")),
                        }
                    }
                }
            }
            _ = feedback_tick.tick() => {
                let elapsed = last_feedback_at.elapsed().as_secs_f64().max(0.001);
                let recv_fps = window_frames as f32 / elapsed as f32;
                window_frames = 0;
                last_feedback_at = Instant::now();
                let _ = send_control(&mut sink, &mut channel, &ControlMessage::Feedback {
                    recv_fps,
                    frames_received,
                    frames_dropped: frames_dropped_before_keyframe,
                    queue_ms: 0.0,
                }).await;
                eprintln!(
                    "[client] 收流 {:.1} fps | 累计 {} 帧 ({} 关键帧, 丢弃 {} 未等到关键帧) | {:.1} KB",
                    recv_fps, frames_received, keyframes_received, frames_dropped_before_keyframe, bytes_received as f64 / 1024.0
                );
            }
            _ = async {
                match next_script_deadline {
                    Some(at) => tokio::time::sleep_until(at).await,
                    None => std::future::pending::<()>().await,
                }
            } => {
                if let Some(item) = script.get(script_index) {
                    script_index += 1;
                    match item.event.clone().sanitized() {
                        Ok(event) => {
                            if let Err(err) = send_control(&mut sink, &mut channel, &ControlMessage::Input { event }).await {
                                warnings.push(format!("send scripted input failed: {err:#}"));
                            } else {
                                input_events_sent += 1;
                            }
                        }
                        Err(err) => warnings.push(format!("invalid scripted input: {err:#}")),
                    }
                }
            }
            _ = sleep_deadline => {
                close_reason = "client duration elapsed".to_string();
                let _ = send_control(&mut sink, &mut channel, &ControlMessage::Close { reason: close_reason.clone() }).await;
                break 'main;
            }
            _ = tokio::signal::ctrl_c() => {
                close_reason = "interrupted by ctrl-c".to_string();
                let _ = send_control(&mut sink, &mut channel, &ControlMessage::Close { reason: close_reason.clone() }).await;
                break 'main;
            }
        }
    }

    let _ = send_control(
        &mut sink,
        &mut channel,
        &ControlMessage::Close {
            reason: "client disconnecting".to_string(),
        },
    )
    .await;
    let _ = sink.close().await;

    let viewer_frames_written = viewer.as_ref().map(|v| v.frames_written.load(Ordering::Relaxed)).unwrap_or(0);
    if let Some(v) = viewer.as_mut() {
        v.shutdown();
    }

    let elapsed = started.elapsed().as_secs_f64().max(0.001);
    let summary = ClientSummary {
        session: opts.session.clone(),
        client_name: opts.client_name.clone(),
        window: Some(window_info),
        encoder: encoder_info,
        duration_ms: started.elapsed().as_millis() as u64,
        frames_received,
        keyframes_received,
        frames_dropped_before_keyframe,
        frames_skipped_no_viewer,
        bytes_received,
        recv_fps: frames_received as f64 / elapsed,
        frame_interval_ms: latency_stats(&frame_intervals),
        input_events_sent,
        viewer_frames_written,
        viewer_events_received,
        window_state,
        close_reason,
        warnings,
    };

    if let Some(path) = &opts.report_path {
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                let _ = std::fs::create_dir_all(parent);
            }
        }
        let json = serde_json::to_string_pretty(&summary)?;
        std::fs::write(path, json).with_context(|| format!("write client report {}", path.display()))?;
    }

    Ok(summary)
}

fn state_label(state: WindowState) -> &'static str {
    match state {
        WindowState::Ok => "ok",
        WindowState::Minimized => "minimized",
        WindowState::NotOnScreen => "not_on_screen",
        WindowState::Closed => "closed",
        WindowState::NoFrames => "no_frames",
        WindowState::ProtectedOrBlank => "protected_or_blank",
        WindowState::PermissionDenied => "permission_denied",
        WindowState::EncoderError => "encoder_error",
    }
}

/// 解析 `--input-script` 文件（JSON 数组：`[{"at_ms": 500, "event": {...}}]`）。
pub fn load_input_script(path: &std::path::Path) -> Result<Vec<ScriptedInput>> {
    let text = std::fs::read_to_string(path)
        .with_context(|| format!("read input script {}", path.display()))?;
    let script: Vec<ScriptedInput> =
        serde_json::from_str(&text).with_context(|| format!("parse input script {}", path.display()))?;
    Ok(script)
}

/// 串行化输入帧记录（供导出/测试复用）。
pub fn frame_record_for_test(packet: &FramePacket) -> Vec<u8> {
    encode_frame_body(packet)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn script_parsing_accepts_events() {
        let dir = std::env::temp_dir().join(format!("wa_client_script_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("script.json");
        std::fs::write(
            &path,
            r#"[
                {"at_ms": 100, "event": {"type": "mouse_move", "u": 0.5, "v": 0.5}},
                {"at_ms": 200, "event": {"type": "mouse_button", "button": "left", "down": true, "u": 0.2, "v": 0.3}},
                {"at_ms": 300, "event": {"type": "key", "keycode": 36, "down": true, "modifiers": ["meta"]}}
            ]"#,
        )
        .unwrap();
        let script = load_input_script(&path).unwrap();
        assert_eq!(script.len(), 3);
        assert_eq!(script[0].at_ms, 100);
        assert!(matches!(script[1].event, InputEvent::MouseButton { .. }));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn malformed_script_is_rejected() {
        let dir = std::env::temp_dir().join(format!("wa_client_bad_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("script.json");
        std::fs::write(&path, r#"[{"at_ms": 1, "event": {"type": "bogus"}}]"#).unwrap();
        assert!(load_input_script(&path).is_err());
        let _ = std::fs::remove_dir_all(dir);
    }
}
