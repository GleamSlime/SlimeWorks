//! 命令行入口：list-windows / capture / stats（阶段 A）、
//! gen-session / relay / serve / watch（阶段 B/C 加密中继会话）。

use crate::agent::{self, AgentOptions, AgentSummary};
use crate::client::{self, ClientOptions, ClientSummary};
use crate::model::{CaptureReport, CaptureRequest, WindowInfo, WindowSelector};
use crate::pipeline::duration_from_secs;
use crate::platform;
use crate::protocol::{generate_pair_code, generate_session_id};
use crate::relay;
use crate::VERSION;
use serde::Serialize;
use std::future::Future;
use anyhow::{bail, Context, Result};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

const HELP: &str = "window-agent-poc - single-window capture + H.264 + encrypted relay session PoC

USAGE (stage A: local capture):
  window-agent-poc list-windows [--backend mock|windows|macos] [--json]
  window-agent-poc capture --output <file.h264> (--title <text> | --pid <pid> | --hwnd <id> | --window-id <id>)
                           [--duration <secs>] [--fps <fps>] [--bitrate <kbps>]
                           [--stats <file.json>] [--backend <name>] [--json]
  window-agent-poc stats --input <file.h264|file.stats.json> [--json]

USAGE (stage B/C: encrypted remote window session):
  window-agent-poc gen-session [--code-length 8] [--json]
  window-agent-poc relay --listen <addr:port>            (default 127.0.0.1:8787)
  window-agent-poc serve --relay <ws-url> [--session <id>] [--pair-code <code>]
                         (--window-id <id> | --title <text> | --pid <pid> | --hwnd <id>)
                         [--fps 15] [--bitrate 2000] [--max-bitrate 4000]
                         [--approve] [--report <file.json>] [--backend <name>]
  window-agent-poc watch --relay <ws-url> --session <id> --pair-code <code>
                         [--client-name <name>] [--no-viewer] [--viewer-title <text>]
                         [--duration <secs>] [--input-script <file.json>] [--report <file.json>]
  window-agent-poc --help | --version

NOTES:
  * capture writes Annex-B H.264 to --output and JSON report to --stats
    (default: <output>.stats.json).
  * On Linux use --backend mock (default). Windows/macOS backends only work
    on their native platform.
  * serve/watch need a relay (relay) and the macOS helper (bin/window_capture_helper).
    serve asks for interactive approval by default; --approve is for automated tests only.
  * watch opens a viewer window by default; --no-viewer is headless stats mode and can
    be combined with --input-script for automated verification.
  * Playback of Annex-B output: ffplay -f h264 <file.h264> (or VLC).
";

/// 解析并执行 CLI 参数（args[0] 为程序名）。
pub fn run(args: &[String]) -> Result<()> {
    if args.len() <= 1 {
        print!("{HELP}");
        return Ok(());
    }
    match args[1].as_str() {
        "-h" | "--help" | "help" => {
            print!("{HELP}");
            Ok(())
        }
        "-V" | "--version" | "version" => {
            println!("window-agent-poc {VERSION}");
            Ok(())
        }
        "list-windows" => cmd_list_windows(&args[2..]),
        "capture" => cmd_capture(&args[2..]),
        "stats" => cmd_stats(&args[2..]),
        "gen-session" => cmd_gen_session(&args[2..]),
        "relay" => cmd_relay(&args[2..]),
        "serve" => cmd_serve(&args[2..]),
        "watch" => cmd_watch(&args[2..]),
        other => bail!("unknown command '{other}'; use --help"),
    }
}

fn cmd_list_windows(args: &[String]) -> Result<()> {
    let mut backend_name = platform::default_backend_name().to_string();
    let mut json = false;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--backend" => {
                backend_name = take_value(args, &mut i, "--backend")?;
            }
            "--json" => json = true,
            other => bail!("unknown option for list-windows: {other}"),
        }
        i += 1;
    }
    let backend = platform::make_backend(&backend_name)?;
    let windows = backend.list_windows()?;
    if json {
        println!("{}", serde_json::to_string_pretty(&windows)?);
    } else {
        print_windows(&windows, backend.name());
    }
    Ok(())
}

fn cmd_capture(args: &[String]) -> Result<()> {
    let mut output: Option<PathBuf> = None;
    let mut stats: Option<PathBuf> = None;
    let mut selector = WindowSelector::default();
    let mut duration = 5.0f64;
    let mut fps = 15u32;
    let mut bitrate = 2000u32;
    let mut backend_name = platform::default_backend_name().to_string();
    let mut json = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--output" | "-o" => {
                output = Some(PathBuf::from(take_value(args, &mut i, "--output")?));
            }
            "--stats" => {
                stats = Some(PathBuf::from(take_value(args, &mut i, "--stats")?));
            }
            "--title" => selector.title = Some(take_value(args, &mut i, "--title")?),
            "--pid" => {
                selector.pid = Some(parse_u32(&take_value(args, &mut i, "--pid")?, "--pid")?);
            }
            "--hwnd" => {
                selector.hwnd = Some(parse_u64(&take_value(args, &mut i, "--hwnd")?, "--hwnd")?);
            }
            "--window-id" => {
                selector.window_id = Some(parse_u64(
                    &take_value(args, &mut i, "--window-id")?,
                    "--window-id",
                )?);
            }
            "--duration" => {
                duration = take_value(args, &mut i, "--duration")?
                    .parse::<f64>()
                    .context("--duration expects seconds as number")?;
            }
            "--fps" => {
                fps = parse_u32(&take_value(args, &mut i, "--fps")?, "--fps")?;
            }
            "--bitrate" => {
                bitrate = parse_u32(&take_value(args, &mut i, "--bitrate")?, "--bitrate")?;
            }
            "--backend" => {
                backend_name = take_value(args, &mut i, "--backend")?;
            }
            "--json" => json = true,
            other => bail!("unknown option for capture: {other}"),
        }
        i += 1;
    }

    let output = output.ok_or_else(|| anyhow::anyhow!("capture requires --output <file.h264>"))?;
    if selector.is_empty() {
        bail!("capture requires one of --title, --pid, --hwnd, --window-id");
    }
    if fps == 0 || fps > 120 {
        bail!("--fps must be in 1..=120");
    }
    if bitrate == 0 {
        bail!("--bitrate must be greater than zero (kbps)");
    }
    let backend_name = if backend_name == "auto" {
        platform::default_backend_name().to_string()
    } else {
        backend_name
    };
    let request = CaptureRequest {
        selector,
        duration: duration_from_secs(duration)?,
        fps,
        bitrate_kbps: bitrate,
        output_path: output,
        stats_path: stats,
        backend: backend_name.clone(),
        json_stdout: json,
    };
    let backend = platform::make_backend(&backend_name)?;
    let report = backend.capture(&request)?;
    if json {
        println!("{}", serde_json::to_string_pretty(&report)?);
    } else {
        print_report(&report);
    }
    if report.status != "ok" {
        bail!(
            "capture finished with status '{}' (report: {})",
            report.status,
            report.stats_path
        );
    }
    Ok(())
}

fn cmd_stats(args: &[String]) -> Result<()> {
    let mut input: Option<PathBuf> = None;
    let mut json = false;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--input" | "-i" => {
                input = Some(PathBuf::from(take_value(args, &mut i, "--input")?));
            }
            "--json" => json = true,
            other => bail!("unknown option for stats: {other}"),
        }
        i += 1;
    }
    let input = input.ok_or_else(|| anyhow::anyhow!("stats requires --input <file>"))?;
    let stats_path = resolve_stats_path(&input)?;
    let text = fs::read_to_string(&stats_path)
        .with_context(|| format!("read stats file {}", stats_path.display()))?;
    let report: CaptureReport = serde_json::from_str(&text)
        .with_context(|| format!("parse stats JSON {}", stats_path.display()))?;
    if json {
        println!("{}", serde_json::to_string_pretty(&report)?);
    } else {
        print_report(&report);
    }
    Ok(())
}

fn resolve_stats_path(input: &Path) -> Result<PathBuf> {
    if input.extension().and_then(|e| e.to_str()) == Some("json") {
        if input.exists() {
            return Ok(input.to_path_buf());
        }
        bail!("stats file not found: {}", input.display());
    }
    let sidecar = PathBuf::from(format!("{}.stats.json", input.display()));
    if sidecar.exists() {
        return Ok(sidecar);
    }
    if input.exists() {
        bail!("no sidecar stats file found at {}", sidecar.display());
    }
    bail!(
        "input not found: {} (also tried {})",
        input.display(),
        sidecar.display()
    );
}

fn print_windows(windows: &[WindowInfo], backend: &str) {
    println!("backend {backend} ({} windows)", windows.len());
    println!(
        "{:<18} {:<8} {:<4} {:<11} {:<14} {}",
        "ID", "PID", "MIN", "SIZE", "APP", "TITLE"
    );
    for w in windows {
        println!(
            "{:<18} {:<8} {:<4} {:<11} {:<14} {}",
            w.id,
            w.pid,
            if w.is_minimized { "yes" } else { "no" },
            format!("{}x{}", w.width, w.height),
            truncate(&w.app_name, 14),
            w.title
        );
    }
}

fn print_report(r: &CaptureReport) {
    println!(
        "capture report: status={} backend={} platform={}",
        r.status, r.backend, r.platform
    );
    println!(
        "window: [{}] pid={} \"{}\" ({}x{}, minimized={}) app={}",
        r.window.id,
        r.window.pid,
        r.window.title,
        r.window.width,
        r.window.height,
        r.window.is_minimized,
        r.window.app_name
    );
    println!(
        "output: {} (format={}, bytes={})",
        r.output_path, r.output_format, r.bytes_written
    );
    println!("stats:  {}", r.stats_path);
    match &r.encoder {
        Some(e) => println!(
            "encoder: {} (codec={}, hardware={}, software_fallback={}{})",
            e.implementation,
            e.codec,
            e.hardware,
            e.software_fallback,
            e.fallback_reason
                .as_deref()
                .map(|reason| format!(", reason={reason}"))
                .unwrap_or_default()
        ),
        None => println!("encoder: none (no frames captured)"),
    }
    println!(
        "frames: captured={} encoded={} dropped={} keyframes={}",
        r.frames_captured, r.frames_encoded, r.frames_dropped, r.keyframes
    );
    println!(
        "duration: requested={} ms actual={} ms | fps: target={} actual={:.2}",
        r.duration_requested_ms, r.duration_actual_ms, r.target_fps, r.actual_fps
    );
    println!(
        "bitrate: target={} kbps actual={:.1} kbps",
        r.target_bitrate_kbps, r.actual_bitrate_kbps
    );
    println!(
        "latency ms (p50/p95/max): queue={:.2}/{:.2}/{:.2} encode={:.2}/{:.2}/{:.2} write={:.2}/{:.2}/{:.2} e2e={:.2}/{:.2}/{:.2}",
        r.capture_queue_ms.p50_ms,
        r.capture_queue_ms.p95_ms,
        r.capture_queue_ms.max_ms,
        r.encode_ms.p50_ms,
        r.encode_ms.p95_ms,
        r.encode_ms.max_ms,
        r.output_write_ms.p50_ms,
        r.output_write_ms.p95_ms,
        r.output_write_ms.max_ms,
        r.end_to_end_ms.p50_ms,
        r.end_to_end_ms.p95_ms,
        r.end_to_end_ms.max_ms
    );
    for warning in &r.warnings {
        println!("WARNING: {warning}");
    }
    for note in &r.notes {
        println!("NOTE: {note}");
    }
    println!(
        "playback: ffplay -f h264 \"{}\"  (or open {} with VLC)",
        r.output_path, r.output_path
    );
}

// ── 阶段 B/C：会话命令 ───────────────────────────────────────────────────────

fn block_on<F: Future>(future: F) -> Result<F::Output> {
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .context("build tokio runtime")?;
    Ok(runtime.block_on(future))
}

fn write_json_report<T: Serialize>(path: &Path, value: &T) -> Result<()> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)
                .with_context(|| format!("create report dir {}", parent.display()))?;
        }
    }
    let json = serde_json::to_string_pretty(value)?;
    fs::write(path, json).with_context(|| format!("write report {}", path.display()))?;
    Ok(())
}

fn cmd_gen_session(args: &[String]) -> Result<()> {
    let mut code_length = 8usize;
    let mut json = false;
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--code-length" => {
                code_length =
                    parse_u32(&take_value(args, &mut i, "--code-length")?, "--code-length")? as usize;
            }
            "--json" => json = true,
            other => bail!("unknown option for gen-session: {other}"),
        }
        i += 1;
    }
    let session = generate_session_id()?;
    let pair_code = generate_pair_code(code_length)?;
    if json {
        println!(
            "{}",
            serde_json::to_string_pretty(&serde_json::json!({
                "session": session,
                "pair_code": pair_code,
            }))?
        );
    } else {
        println!("session: {session}");
        println!("pair_code: {pair_code}");
    }
    Ok(())
}

fn cmd_relay(args: &[String]) -> Result<()> {
    let mut listen = "127.0.0.1:8787".to_string();
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--listen" => listen = take_value(args, &mut i, "--listen")?,
            other => bail!("unknown option for relay: {other}"),
        }
        i += 1;
    }
    let addr: std::net::SocketAddr = listen
        .parse()
        .with_context(|| format!("invalid --listen address '{listen}' (expected ip:port)"))?;
    block_on(async move {
        let (local, handle) = relay::bind(addr).await?;
        println!("[relay] listening on ws://{local}/relay (ctrl-c to stop)");
        tokio::signal::ctrl_c().await.ok();
        handle.abort();
        Ok(())
    })?
}

fn cmd_serve(args: &[String]) -> Result<()> {
    let mut relay_url = "ws://127.0.0.1:8787".to_string();
    let mut session: Option<String> = None;
    let mut pair_code: Option<String> = None;
    let mut selector = WindowSelector::default();
    let mut fps = 15u32;
    let mut bitrate = 2000u32;
    let mut max_bitrate: Option<u32> = None;
    let mut auto_approve = false;
    let mut report: Option<PathBuf> = None;
    let mut backend_name = platform::default_backend_name().to_string();

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--relay" => relay_url = take_value(args, &mut i, "--relay")?,
            "--session" => session = Some(take_value(args, &mut i, "--session")?),
            "--pair-code" => pair_code = Some(take_value(args, &mut i, "--pair-code")?),
            "--title" => selector.title = Some(take_value(args, &mut i, "--title")?),
            "--pid" => selector.pid = Some(parse_u32(&take_value(args, &mut i, "--pid")?, "--pid")?),
            "--hwnd" => selector.hwnd = Some(parse_u64(&take_value(args, &mut i, "--hwnd")?, "--hwnd")?),
            "--window-id" => {
                selector.window_id =
                    Some(parse_u64(&take_value(args, &mut i, "--window-id")?, "--window-id")?)
            }
            "--fps" => fps = parse_u32(&take_value(args, &mut i, "--fps")?, "--fps")?,
            "--bitrate" => bitrate = parse_u32(&take_value(args, &mut i, "--bitrate")?, "--bitrate")?,
            "--max-bitrate" => {
                max_bitrate = Some(parse_u32(
                    &take_value(args, &mut i, "--max-bitrate")?,
                    "--max-bitrate",
                )?)
            }
            "--approve" => auto_approve = true,
            "--report" => report = Some(PathBuf::from(take_value(args, &mut i, "--report")?)),
            "--backend" => backend_name = take_value(args, &mut i, "--backend")?,
            other => bail!("unknown option for serve: {other}"),
        }
        i += 1;
    }
    if fps == 0 || fps > 120 {
        bail!("--fps must be in 1..=120");
    }
    if bitrate == 0 {
        bail!("--bitrate must be greater than zero");
    }
    if selector.is_empty() {
        bail!("serve requires one of --window-id, --title, --pid, --hwnd");
    }
    let session = match session {
        Some(s) => s,
        None => generate_session_id()?,
    };
    let pair_code = match pair_code {
        Some(c) => c,
        None => generate_pair_code(8)?,
    };
    // 先校验会话标识与配对码，避免枚举窗口后才报参数错误。
    crate::protocol::validate_session_id(&session)?;
    crate::protocol::validate_pair_code(&pair_code)?;

    let backend = platform::make_backend(&backend_name)?;
    let windows = backend.list_windows().context("enumerate windows")?;
    let window = crate::pipeline::resolve_window(&windows, &selector)?;
    println!(
        "[agent] 会话 {} | 配对码 {} | 目标窗口 [{}] \"{}\" ({}x{})",
        session, pair_code, window.id, window.title, window.width, window.height
    );

    let options = AgentOptions {
        relay: relay_url,
        session,
        pair_code,
        window,
        fps,
        bitrate_kbps: bitrate,
        max_bitrate_kbps: max_bitrate.unwrap_or_else(|| bitrate.max(4000)),
        auto_approve,
    };
    let summary = block_on(agent::serve(options))??;
    if let Some(path) = report.as_ref() {
        write_json_report(path, &summary)?;
    }
    print_agent_summary(&summary);
    Ok(())
}

fn cmd_watch(args: &[String]) -> Result<()> {
    let mut relay_url = "ws://127.0.0.1:8787".to_string();
    let mut session: Option<String> = None;
    let mut pair_code: Option<String> = None;
    let mut client_name = std::env::var("USER")
        .map(|user| format!("{user}-viewer"))
        .unwrap_or_else(|_| "slimeworks-viewer".to_string());
    let mut viewer = true;
    let mut viewer_title = "Remote Window".to_string();
    let mut duration = 0.0f64;
    let mut input_script: Option<PathBuf> = None;
    let mut report: Option<PathBuf> = None;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--relay" => relay_url = take_value(args, &mut i, "--relay")?,
            "--session" => session = Some(take_value(args, &mut i, "--session")?),
            "--pair-code" => pair_code = Some(take_value(args, &mut i, "--pair-code")?),
            "--client-name" => client_name = take_value(args, &mut i, "--client-name")?,
            "--no-viewer" => viewer = false,
            "--viewer-title" => viewer_title = take_value(args, &mut i, "--viewer-title")?,
            "--duration" => {
                duration = take_value(args, &mut i, "--duration")?
                    .parse::<f64>()
                    .context("--duration expects seconds as number")?;
            }
            "--input-script" => {
                input_script = Some(PathBuf::from(take_value(args, &mut i, "--input-script")?))
            }
            "--report" => report = Some(PathBuf::from(take_value(args, &mut i, "--report")?)),
            other => bail!("unknown option for watch: {other}"),
        }
        i += 1;
    }
    let session = session.ok_or_else(|| anyhow::anyhow!("watch requires --session <id>"))?;
    let pair_code = pair_code.ok_or_else(|| anyhow::anyhow!("watch requires --pair-code <code>"))?;
    if !duration.is_finite() || duration < 0.0 {
        bail!("--duration must be a non-negative number of seconds");
    }
    let script = match input_script.as_ref() {
        Some(path) => client::load_input_script(path)?,
        None => Vec::new(),
    };
    let options = ClientOptions {
        relay: relay_url,
        session,
        pair_code,
        client_name,
        viewer,
        viewer_title,
        duration: if duration > 0.0 {
            Duration::from_secs_f64(duration)
        } else {
            Duration::ZERO
        },
        input_script: script,
        report_path: report.clone(),
    };
    let summary = block_on(client::watch(options))??;
    print_client_summary(&summary);
    Ok(())
}

fn print_agent_summary(s: &AgentSummary) {
    println!(
        "agent summary: session={} window=[{}] \"{}\" duration={} ms",
        s.session, s.window.id, s.window.title, s.duration_ms
    );
    println!(
        "  frames_sent={} keyframes={} bytes={} dropped_before_send={}",
        s.frames_sent, s.keyframes_sent, s.bytes_sent, s.frames_dropped_before_send
    );
    println!(
        "  input: received={} forwarded={} injected={} dry_run={} mode={}",
        s.input_events_received,
        s.input_events_forwarded,
        s.input_events_injected,
        s.input_events_dry_run,
        s.input_mode
    );
    println!("  close_reason={}", s.close_reason);
    for change in &s.qos_changes {
        println!(
            "  qos t={}ms {} -> {} kbps / {} fps ({})",
            change.at_ms, change.direction, change.bitrate_kbps, change.fps, change.reason
        );
    }
    for w in &s.warnings {
        println!("  WARNING: {w}");
    }
}

fn print_client_summary(s: &ClientSummary) {
    println!(
        "client summary: session={} duration={} ms close={}",
        s.session, s.duration_ms, s.close_reason
    );
    if let Some(w) = &s.window {
        println!(
            "  window=[{}] \"{}\" ({}x{}) app={}",
            w.id, w.title, w.width, w.height, w.app_name
        );
    }
    if let Some(enc) = &s.encoder {
        println!(
            "  encoder: {} (hardware={}, software_fallback={})",
            enc.implementation, enc.hardware, enc.software_fallback
        );
    }
    println!(
        "  frames={} keyframes={} dropped_before_keyframe={} bytes={} recv_fps={:.2}",
        s.frames_received,
        s.keyframes_received,
        s.frames_dropped_before_keyframe,
        s.bytes_received,
        s.recv_fps
    );
    println!(
        "  frame_interval_ms: samples={} p50={:.2} p95={:.2} max={:.2}",
        s.frame_interval_ms.samples,
        s.frame_interval_ms.p50_ms,
        s.frame_interval_ms.p95_ms,
        s.frame_interval_ms.max_ms
    );
    println!(
        "  input_sent={} viewer_events={} viewer_frames={} skipped_no_viewer={} window_state={}",
        s.input_events_sent,
        s.viewer_events_received,
        s.viewer_frames_written,
        s.frames_skipped_no_viewer,
        s.window_state
    );
    for w in &s.warnings {
        println!("  WARNING: {w}");
    }
}

fn take_value(args: &[String], index: &mut usize, flag: &str) -> Result<String> {
    if *index + 1 >= args.len() {
        bail!("{flag} requires a value");
    }
    *index += 1;
    Ok(args[*index].clone())
}

fn parse_u32(text: &str, flag: &str) -> Result<u32> {
    text.parse::<u32>()
        .with_context(|| format!("{flag} expects a non-negative integer, got '{text}'"))
}

fn parse_u64(text: &str, flag: &str) -> Result<u64> {
    text.parse::<u64>()
        .with_context(|| format!("{flag} expects a non-negative integer, got '{text}'"))
}

fn truncate(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_string();
    }
    let mut out: String = text.chars().take(max.saturating_sub(1)).collect();
    out.push('~');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn help_and_version_succeed() {
        assert!(run(&["prog".to_string(), "--help".to_string()]).is_ok());
        assert!(run(&["prog".to_string(), "--version".to_string()]).is_ok());
    }

    #[test]
    fn capture_requires_selector_and_output() {
        let err = run(&[
            "prog".to_string(),
            "capture".to_string(),
            "--output".to_string(),
            "/tmp/x.h264".to_string(),
        ])
        .unwrap_err();
        assert!(err.to_string().contains("--title"));
    }

    #[test]
    fn list_mock_windows_succeeds() {
        run(&[
            "prog".to_string(),
            "list-windows".to_string(),
            "--backend".to_string(),
            "mock".to_string(),
        ])
        .unwrap();
    }

    #[test]
    fn stats_sidecar_resolution() {
        let dir = std::env::temp_dir().join(format!(
            "window_agent_cli_{}_{}",
            std::process::id(),
            crate::stats::monotonic_us()
        ));
        fs::create_dir_all(&dir).unwrap();
        let h264 = dir.join("a.h264");
        let sidecar = dir.join("a.h264.stats.json");
        fs::write(&sidecar, "{}").unwrap();
        assert_eq!(resolve_stats_path(&h264).unwrap(), sidecar);
        assert_eq!(resolve_stats_path(&sidecar).unwrap(), sidecar);
        let _ = fs::remove_dir_all(dir);
    }
}
