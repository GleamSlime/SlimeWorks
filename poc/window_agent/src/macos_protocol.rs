//! macOS Swift helper 与 Rust 后端之间的 JSON 协议及报告装配。
//!
//! 该模块不依赖 macOS，可在 Linux 上通过单测锁定字段契约。

use crate::model::{CaptureReport, CaptureRequest, EncoderInfo, LatencyStats, WindowInfo};
use crate::stats::unix_ms;
use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::Path;

/// helper `list` 输出的单个窗口。
#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq)]
pub struct HelperWindow {
    pub id: u64,
    pub pid: u32,
    #[serde(default)]
    pub app_name: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub width: u32,
    #[serde(default)]
    pub height: u32,
    #[serde(default)]
    pub is_minimized: bool,
    #[serde(default)]
    pub is_on_screen: bool,
}

impl HelperWindow {
    /// 转换为核心框架的窗口模型。
    pub fn into_window_info(self) -> WindowInfo {
        WindowInfo {
            id: self.id,
            pid: self.pid,
            app_name: self.app_name,
            title: self.title,
            width: self.width,
            height: self.height,
            is_minimized: self.is_minimized,
            is_on_screen: self.is_on_screen,
            backend: "macos".to_string(),
        }
    }
}

/// helper `capture` 输出的原始汇总；缺失字段由默认值兜底。
#[derive(Clone, Debug, Default, Deserialize, Serialize)]
pub struct HelperSummary {
    #[serde(default)]
    pub started_unix_ms: u64,
    #[serde(default)]
    pub duration_actual_ms: u64,
    #[serde(default)]
    pub frames_captured: u64,
    #[serde(default)]
    pub frames_encoded: u64,
    #[serde(default)]
    pub frames_dropped: u64,
    #[serde(default)]
    pub idle_frames: u64,
    #[serde(default)]
    pub keyframes: u64,
    #[serde(default)]
    pub bytes_written: u64,
    #[serde(default)]
    pub encoder_implementation: String,
    #[serde(default)]
    pub encoder_hardware: bool,
    #[serde(default)]
    pub encoder_software_fallback: bool,
    #[serde(default)]
    pub encoder_fallback_reason: Option<String>,
    #[serde(default)]
    pub encoder_note: Option<String>,
    #[serde(default)]
    pub capture_queue_ms: LatencyStats,
    #[serde(default)]
    pub encode_ms: LatencyStats,
    #[serde(default)]
    pub output_write_ms: LatencyStats,
    #[serde(default)]
    pub end_to_end_ms: LatencyStats,
    #[serde(default)]
    pub status: String,
    #[serde(default)]
    pub warnings: Vec<String>,
    #[serde(default)]
    pub notes: Vec<String>,
}

/// 解析 helper 的窗口列表 JSON。
pub fn parse_helper_windows(json: &[u8]) -> Result<Vec<WindowInfo>> {
    let windows: Vec<HelperWindow> =
        serde_json::from_slice(json).context("parse helper window list JSON")?;
    Ok(windows
        .into_iter()
        .map(HelperWindow::into_window_info)
        .collect())
}

/// 解析 helper 的捕获汇总 JSON。
pub fn parse_helper_summary(json: &[u8]) -> Result<HelperSummary> {
    serde_json::from_slice(json).context("parse helper capture summary JSON")
}

/// 把 helper 汇总装配为统一的 `CaptureReport`。
pub fn build_report(
    request: &CaptureRequest,
    window: WindowInfo,
    stats_path: &Path,
    summary: HelperSummary,
) -> CaptureReport {
    let duration_ms = if summary.duration_actual_ms > 0 {
        summary.duration_actual_ms
    } else {
        request.duration.as_millis() as u64
    };
    let elapsed_secs = (duration_ms as f64 / 1000.0).max(0.001);
    let mut warnings = summary.warnings;
    let notes = summary.notes;

    let encoder = if summary.encoder_implementation.is_empty() {
        None
    } else {
        let info = EncoderInfo {
            implementation: summary.encoder_implementation,
            codec: "h264".to_string(),
            hardware: summary.encoder_hardware,
            software_fallback: summary.encoder_software_fallback,
            fallback_reason: summary.encoder_fallback_reason,
            note: summary.encoder_note,
        };
        if let Some(warning) = info.fallback_warning() {
            push_unique(&mut warnings, warning);
        }
        Some(info)
    };

    let mut status = summary.status;
    if status.is_empty() {
        status = if summary.frames_captured == 0 {
            "no_frames".to_string()
        } else if summary.frames_encoded == 0 {
            "encode_empty".to_string()
        } else {
            "ok".to_string()
        };
    }
    if summary.frames_captured == 0 && status == "no_frames" {
        warnings.push(format!(
            "no frames captured within {} ms (window minimized, protected, closed, or capture stopped)",
            request.duration.as_millis()
        ));
    }
    if summary.frames_encoded == 0 && summary.frames_captured > 0 && status == "encode_empty" {
        push_unique(
            &mut warnings,
            "frames were captured but encoder produced no packets".to_string(),
        );
    }

    CaptureReport {
        schema_version: 1,
        backend: "macos".to_string(),
        platform: "macos".to_string(),
        started_unix_ms: if summary.started_unix_ms > 0 {
            summary.started_unix_ms
        } else {
            unix_ms()
        },
        window,
        output_path: request.output_path.display().to_string(),
        stats_path: stats_path.display().to_string(),
        output_format: "annex-b-h264".to_string(),
        encoder,
        target_fps: request.fps,
        target_bitrate_kbps: request.bitrate_kbps,
        duration_requested_ms: request.duration.as_millis() as u64,
        duration_actual_ms: duration_ms,
        frames_captured: summary.frames_captured,
        frames_encoded: summary.frames_encoded,
        frames_dropped: summary.frames_dropped,
        keyframes: summary.keyframes,
        bytes_written: summary.bytes_written,
        actual_fps: summary.frames_encoded as f64 / elapsed_secs,
        actual_bitrate_kbps: summary.bytes_written as f64 * 8.0 / 1000.0 / elapsed_secs,
        capture_queue_ms: summary.capture_queue_ms,
        encode_ms: summary.encode_ms,
        output_write_ms: summary.output_write_ms,
        end_to_end_ms: summary.end_to_end_ms,
        status,
        warnings,
        notes,
    }
}

/// 写出 pretty JSON 统计文件（自动创建父目录）。
pub fn write_report_json(stats_path: &Path, report: &CaptureReport) -> Result<()> {
    if let Some(parent) = stats_path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)
                .with_context(|| format!("create stats dir {}", parent.display()))?;
        }
    }
    let json = serde_json::to_string_pretty(report).context("serialize capture report to JSON")?;
    fs::write(stats_path, format!("{json}\n"))
        .with_context(|| format!("write stats file {}", stats_path.display()))?;
    Ok(())
}

/// 校验 helper JSON 行数/顶层结构，供后端在调用前快速失败。
pub fn ensure_json_array(json: &[u8]) -> Result<()> {
    let trimmed = json
        .iter()
        .copied()
        .skip_while(|b| b.is_ascii_whitespace())
        .next();
    match trimmed {
        Some(b'[') => Ok(()),
        Some(_) => bail!("helper output is not a JSON array"),
        None => bail!("helper returned empty output"),
    }
}

fn push_unique(target: &mut Vec<String>, value: String) {
    if !value.is_empty() && !target.contains(&value) {
        target.push(value);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{PixelFormat, WindowSelector};
    use std::path::PathBuf;
    use std::time::Duration;

    fn request() -> CaptureRequest {
        CaptureRequest {
            selector: WindowSelector {
                window_id: Some(42),
                ..Default::default()
            },
            duration: Duration::from_millis(2000),
            fps: 30,
            bitrate_kbps: 4000,
            output_path: PathBuf::from("/tmp/out.h264"),
            stats_path: None,
            backend: "macos".to_string(),
            json_stdout: false,
        }
    }

    #[test]
    fn parses_helper_windows_and_sets_backend() {
        let json = br#"[
            {"id": 101, "pid": 777, "app_name": "Notes", "title": "Draft", "width": 800, "height": 600, "is_minimized": false, "is_on_screen": true},
            {"id": 202, "pid": 778, "app_name": "Mail", "title": "Inbox", "width": 640, "height": 480, "is_minimized": false, "is_on_screen": false}
        ]"#;
        assert!(ensure_json_array(json).is_ok());
        let windows = parse_helper_windows(json).unwrap();
        assert_eq!(windows.len(), 2);
        assert_eq!(windows[0].backend, "macos");
        assert_eq!(windows[0].id, 101);
        assert_eq!(windows[1].title, "Inbox");
        assert!(!windows[1].is_on_screen);
    }

    #[test]
    fn builds_report_with_explicit_software_fallback_warning() {
        let summary = HelperSummary {
            started_unix_ms: 123,
            duration_actual_ms: 1000,
            frames_captured: 30,
            frames_encoded: 30,
            frames_dropped: 2,
            keyframes: 1,
            bytes_written: 500_000,
            encoder_implementation: "VideoToolbox H.264 software fallback encoder".to_string(),
            encoder_hardware: false,
            encoder_software_fallback: true,
            encoder_fallback_reason: Some("no hardware encoder".to_string()),
            capture_queue_ms: LatencyStats {
                samples: 30,
                p50_ms: 1.0,
                p95_ms: 2.0,
                mean_ms: 1.2,
                max_ms: 3.0,
            },
            status: "ok".to_string(),
            notes: vec!["helper note".to_string()],
            ..Default::default()
        };
        let window = HelperWindow {
            id: 42,
            pid: 7,
            app_name: "App".to_string(),
            title: "Win".to_string(),
            width: 800,
            height: 600,
            is_minimized: false,
            is_on_screen: true,
        }
        .into_window_info();
        let report = build_report(
            &request(),
            window,
            Path::new("/tmp/out.stats.json"),
            summary,
        );
        assert_eq!(report.backend, "macos");
        assert_eq!(report.platform, "macos");
        assert_eq!(report.status, "ok");
        assert_eq!(report.frames_dropped, 2);
        assert!((report.actual_fps - 30.0).abs() < 1e-9);
        assert!((report.actual_bitrate_kbps - 4000.0).abs() < 1e-9);
        let encoder = report.encoder.unwrap();
        assert!(!encoder.hardware);
        assert!(encoder.software_fallback);
        assert!(report
            .warnings
            .iter()
            .any(|w| w.contains("software H.264 fallback")));
        assert!(report.notes.contains(&"helper note".to_string()));
    }

    #[test]
    fn empty_summary_reports_no_frames_without_encoder() {
        let window = HelperWindow {
            id: 42,
            ..Default::default()
        }
        .into_window_info();
        let report = build_report(
            &request(),
            window,
            Path::new("/tmp/out.stats.json"),
            HelperSummary::default(),
        );
        assert_eq!(report.status, "no_frames");
        assert!(report.encoder.is_none());
        assert!(!report.warnings.is_empty());
    }

    #[test]
    fn writes_and_reparses_stats_json() {
        let dir = std::env::temp_dir().join(format!(
            "window_agent_macos_protocol_{}_{}",
            std::process::id(),
            crate::stats::monotonic_us()
        ));
        let stats = dir.join("nested/out.stats.json");
        let window = HelperWindow {
            id: 42,
            ..Default::default()
        }
        .into_window_info();
        let report = build_report(
            &request(),
            window,
            &stats,
            HelperSummary {
                status: "ok".to_string(),
                ..Default::default()
            },
        );
        write_report_json(&stats, &report).unwrap();
        let parsed: CaptureReport =
            serde_json::from_str(&fs::read_to_string(&stats).unwrap()).unwrap();
        assert_eq!(parsed.backend, "macos");
        assert_eq!(parsed.window.id, 42);
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn rejects_non_array_helper_output() {
        assert!(ensure_json_array(b"{\"error\": 1}").is_err());
        assert!(ensure_json_array(b"  ").is_err());
        // 防御性检查不影响后续正常解析。
        let _ = PixelFormat::Bgra8;
    }
}
