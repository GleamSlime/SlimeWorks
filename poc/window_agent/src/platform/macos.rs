//! macOS 后端：通过 Swift helper 承载 ScreenCaptureKit 单窗口捕获与
//! VideoToolbox 低延迟 H.264 编码（最低 macOS 12.3）。

use crate::macos_protocol::{
    build_report, ensure_json_array, parse_helper_summary, parse_helper_windows, write_report_json,
};
use crate::model::{CaptureReport, CaptureRequest, WindowInfo};
use crate::pipeline;
use crate::traits::{Backend, WindowEnumerator};
use anyhow::{bail, Context, Result};
use std::fs;
use std::path::PathBuf;
use std::process::Command;

const HELPER_ENV: &str = "WINDOW_AGENT_MACOS_HELPER";
const PERMISSION_EXIT_CODE: i32 = 3;

/// macOS PoC 后端。
pub struct MacOsBackend;

impl Backend for MacOsBackend {
    fn name(&self) -> &'static str {
        "macos"
    }

    fn list_windows(&self) -> Result<Vec<WindowInfo>> {
        MacOsEnumerator.list_windows()
    }

    fn capture(&self, request: &CaptureRequest) -> Result<CaptureReport> {
        if request.fps == 0 || request.fps > 120 {
            bail!("fps must be in 1..=120, got {}", request.fps);
        }
        if request.bitrate_kbps == 0 {
            bail!("bitrate must be greater than zero");
        }
        if request.duration.is_zero() {
            bail!("duration must be greater than zero");
        }

        let windows = self.list_windows().context("enumerate windows")?;
        let window = pipeline::resolve_window(&windows, &request.selector)?;
        let stats_path = request.resolved_stats_path();
        if let Some(parent) = request.output_path.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent)
                    .with_context(|| format!("create output dir {}", parent.display()))?;
            }
        }

        let duration_secs = request.duration.as_secs_f64();
        let args = vec![
            "capture".to_string(),
            "--window-id".to_string(),
            window.id.to_string(),
            "--duration".to_string(),
            format!("{duration_secs:.3}"),
            "--fps".to_string(),
            request.fps.to_string(),
            "--bitrate".to_string(),
            request.bitrate_kbps.to_string(),
            "--output".to_string(),
            request.output_path.display().to_string(),
        ];
        let stdout = run_helper(&args)?;
        let summary = parse_helper_summary(&stdout)?;
        let report = build_report(request, window, &stats_path, summary);
        write_report_json(&stats_path, &report)?;
        Ok(report)
    }
}

/// macOS 窗口枚举器（由 helper 查询 SCShareableContent）。
pub struct MacOsEnumerator;

impl WindowEnumerator for MacOsEnumerator {
    fn backend_name(&self) -> &'static str {
        "macos"
    }

    fn list_windows(&self) -> Result<Vec<WindowInfo>> {
        let stdout = run_helper(&["list".to_string()])?;
        ensure_json_array(&stdout)?;
        parse_helper_windows(&stdout)
    }
}

/// 查找 helper 可执行文件：环境变量优先，其次可执行文件同目录与 crate `bin/`。
pub fn helper_path() -> Result<PathBuf> {
    if let Ok(path) = std::env::var(HELPER_ENV) {
        let path = PathBuf::from(path);
        if !path.is_file() {
            bail!("{HELPER_ENV} points to missing file: {}", path.display());
        }
        return Ok(path);
    }
    let mut candidates: Vec<PathBuf> = Vec::new();
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join("window_capture_helper"));
            candidates.push(dir.join("../bin/window_capture_helper"));
        }
    }
    candidates.push(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("bin/window_capture_helper"));
    for candidate in &candidates {
        if candidate.is_file() {
            return Ok(candidate.clone());
        }
    }
    bail!(
        "macOS capture helper not found (tried {}); build it with scripts/build_macos_helper.sh or set {HELPER_ENV}",
        candidates
            .iter()
            .map(|p| p.display().to_string())
            .collect::<Vec<_>>()
            .join(", ")
    )
}

fn run_helper(args: &[String]) -> Result<Vec<u8>> {
    let path = helper_path()?;
    let output = Command::new(&path)
        .args(args)
        .output()
        .with_context(|| format!("spawn macOS helper {}", path.display()))?;
    if output.status.success() {
        return Ok(output.stdout);
    }
    let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();
    if output.status.code() == Some(PERMISSION_EXIT_CODE) {
        bail!(
            "macOS screen recording permission is required: {stderr}. Grant it in System Settings > Privacy & Security > Screen & System Audio Recording, then restart the helper/terminal"
        );
    }
    let detail = if stderr.is_empty() {
        format!("exit status {}", output.status)
    } else {
        format!("{} (exit status {})", stderr, output.status)
    };
    bail!("macOS helper '{}' failed: {detail}", args.join(" "))
}
