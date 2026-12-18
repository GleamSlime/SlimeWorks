//! 命令行入口：list-windows / capture / stats。

use crate::model::{CaptureReport, CaptureRequest, WindowInfo, WindowSelector};
use crate::pipeline::duration_from_secs;
use crate::platform;
use crate::VERSION;
use anyhow::{bail, Context, Result};
use std::fs;
use std::path::{Path, PathBuf};

const HELP: &str = "\
window-agent-poc - Stage A single-window capture + H.264 PoC

USAGE:
  window-agent-poc list-windows [--backend mock|windows|macos] [--json]
  window-agent-poc capture --output <file.h264> (--title <text> | --pid <pid> | --hwnd <id> | --window-id <id>)
                           [--duration <secs>] [--fps <fps>] [--bitrate <kbps>]
                           [--stats <file.json>] [--backend <name>] [--json]
  window-agent-poc stats --input <file.h264|file.stats.json> [--json]
  window-agent-poc --help | --version

NOTES:
  * capture writes Annex-B H.264 to --output and JSON report to --stats
    (default: <output>.stats.json).
  * On Linux use --backend mock (default). Windows/macOS backends only work
    on their native platform.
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
