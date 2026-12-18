//! 四接口驱动的本地捕获流水线与窗口选择逻辑。

use crate::model::{
    CaptureReport, CaptureRequest, CapturedFrame, EncoderInfo, LatencyStats, WindowInfo,
    WindowSelector,
};
use crate::output::AnnexBFileOutput;
use crate::stats::{latency_stats, monotonic_us, unix_ms, us_to_ms};
use crate::traits::{OutputSink, VideoEncoder, WindowCapturer, WindowEnumerator};
use anyhow::{bail, Context, Result};
use std::time::{Duration, Instant};

/// 按标题/pid/HWND/CGWindowID 组合条件选择唯一窗口。
pub fn resolve_window(windows: &[WindowInfo], selector: &WindowSelector) -> Result<WindowInfo> {
    if selector.is_empty() {
        bail!("no window selector: pass --title, --pid, --hwnd or --window-id");
    }
    if let (Some(hwnd), Some(window_id)) = (selector.hwnd, selector.window_id) {
        if hwnd != window_id {
            bail!("--hwnd ({hwnd}) and --window-id ({window_id}) disagree; pass only one");
        }
    }
    let exact_id = selector.exact_id();
    let mut pool: Vec<&WindowInfo> = windows
        .iter()
        .filter(|w| exact_id.map(|id| w.id == id).unwrap_or(true))
        .filter(|w| selector.pid.map(|pid| w.pid == pid).unwrap_or(true))
        .collect();

    if let Some(title) = &selector.title {
        let needle = title.trim();
        if needle.is_empty() {
            bail!("--title must not be empty");
        }
        let lower = needle.to_lowercase();
        let exact: Vec<&WindowInfo> = pool
            .iter()
            .copied()
            .filter(|w| w.title.to_lowercase() == lower)
            .collect();
        if !exact.is_empty() {
            pool = exact;
        } else {
            pool = pool
                .into_iter()
                .filter(|w| w.title.to_lowercase().contains(&lower))
                .collect();
        }
    }

    match pool.len() {
        1 => Ok(pool[0].clone()),
        0 => {
            let refs: Vec<&WindowInfo> = windows.iter().collect();
            let available = list_candidates(&refs);
            bail!(
                "no window matched selector (title={:?}, pid={:?}, id={:?}); available: {available}",
                selector.title,
                selector.pid,
                exact_id
            );
        }
        n => bail!(
            "matched {n} windows, refine with --window-id/--hwnd or exact --title: {}",
            list_candidates(&pool)
        ),
    }
}

fn list_candidates(windows: &[&WindowInfo]) -> String {
    let mut parts = Vec::new();
    for w in windows.iter().take(8) {
        parts.push(format!("[{}] pid={} '{}'", w.id, w.pid, w.title));
    }
    if windows.len() > 8 {
        parts.push(format!("... (+{} more)", windows.len() - 8));
    }
    parts.join(", ")
}

/// 编码器工厂：拿到首帧真实尺寸后创建硬件/软件编码器。
pub type EncoderFactory<'a> =
    &'a mut dyn FnMut(&CapturedFrame, &CaptureRequest) -> Result<Box<dyn VideoEncoder>>;

/// 运行一次完整的本地捕获→编码→输出流水线并写统计报告。
pub fn run_pipeline(
    enumerator: &dyn WindowEnumerator,
    capturer: &dyn WindowCapturer,
    encoder_factory: EncoderFactory<'_>,
    request: &CaptureRequest,
) -> Result<CaptureReport> {
    if request.fps == 0 || request.fps > 120 {
        bail!("fps must be in 1..=120, got {}", request.fps);
    }
    if request.bitrate_kbps == 0 {
        bail!("bitrate must be greater than zero");
    }
    if request.duration.is_zero() {
        bail!("duration must be greater than zero");
    }

    let windows = enumerator.list_windows().context("enumerate windows")?;
    let window = resolve_window(&windows, &request.selector)?;
    let stats_path = request.resolved_stats_path();
    let mut output = AnnexBFileOutput::create(&request.output_path, &stats_path)?;
    let mut session = capturer
        .start_capture(&window, request.fps, request.duration)
        .with_context(|| format!("start capture for window '{}'", window.title))?;

    let mut notes = session.notes();
    let mut warnings = Vec::new();
    let mut capture_queue_samples = Vec::new();
    let mut encode_samples = Vec::new();
    let mut output_write_samples = Vec::new();
    let mut end_to_end_samples = Vec::new();

    let mut frames_captured = 0u64;
    let mut frames_encoded = 0u64;
    let mut keyframes = 0u64;
    let mut bytes_written = 0u64;
    let mut encoder: Option<Box<dyn VideoEncoder>> = None;
    let mut encoder_info: Option<EncoderInfo> = None;

    let started_unix_ms = unix_ms();
    let started = Instant::now();
    let deadline = started + request.duration;

    let loop_result: Result<()> = (|| {
        while Instant::now() < deadline {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                break;
            }
            let frame = match session.next_frame(remaining)? {
                Some(frame) => frame,
                None => {
                    if session.is_finished() {
                        break;
                    }
                    continue;
                }
            };
            frame.validate().context("validate captured frame")?;
            frames_captured += 1;
            let captured_ts = frame.captured_ts_us;
            capture_queue_samples.push(us_to_ms(monotonic_us().saturating_sub(captured_ts)));

            if encoder.is_none() {
                let enc = encoder_factory(&frame, request).context("create encoder")?;
                let info = enc.info();
                if let Some(note) = &info.note {
                    push_unique(&mut notes, note.clone());
                }
                if let Some(warning) = info.fallback_warning() {
                    push_unique(&mut warnings, warning);
                }
                encoder_info = Some(info);
                encoder = Some(enc);
            }

            let enc = encoder.as_mut().expect("encoder created above");
            let encode_start = Instant::now();
            let packets = enc
                .encode(frame)
                .with_context(|| format!("encode frame #{frames_captured}"))?;
            encode_samples.push(encode_start.elapsed().as_secs_f64() * 1000.0);

            let mut wrote_any = false;
            for packet in packets {
                wrote_any = true;
                if packet.keyframe {
                    keyframes += 1;
                }
                bytes_written += packet.data.len() as u64;
                let write_start = Instant::now();
                output
                    .write_packet(&packet)
                    .context("write encoded packet")?;
                output_write_samples.push(write_start.elapsed().as_secs_f64() * 1000.0);
            }
            if wrote_any {
                frames_encoded += 1;
                end_to_end_samples.push(us_to_ms(monotonic_us().saturating_sub(captured_ts)));
            }
        }
        Ok(())
    })();

    let capture_notes = session.notes();
    for note in capture_notes {
        push_unique(&mut notes, note);
    }
    let dropped = session.dropped_frames();
    session.stop();
    loop_result?;

    if let Some(enc) = encoder.as_mut() {
        let packets = enc.finish().context("flush encoder")?;
        for packet in packets {
            if packet.keyframe {
                keyframes += 1;
            }
            bytes_written += packet.data.len() as u64;
            let write_start = Instant::now();
            output
                .write_packet(&packet)
                .context("write flushed packet")?;
            output_write_samples.push(write_start.elapsed().as_secs_f64() * 1000.0);
        }
    }

    let elapsed = started.elapsed();
    let elapsed_secs = elapsed.as_secs_f64().max(0.001);
    let status = if frames_captured == 0 {
        "no_frames"
    } else if frames_encoded == 0 {
        "encode_empty"
    } else {
        "ok"
    };
    if frames_captured == 0 {
        warnings.push(format!(
            "no frames captured within {} ms (window minimized, protected, closed, or capture stopped)",
            request.duration.as_millis()
        ));
    } else if frames_encoded == 0 {
        warnings.push("frames were captured but encoder produced no packets".to_string());
    }

    let report = CaptureReport {
        schema_version: 1,
        backend: enumerator.backend_name().to_string(),
        platform: std::env::consts::OS.to_string(),
        started_unix_ms,
        window,
        output_path: request.output_path.display().to_string(),
        stats_path: stats_path.display().to_string(),
        output_format: "annex-b-h264".to_string(),
        encoder: encoder_info,
        target_fps: request.fps,
        target_bitrate_kbps: request.bitrate_kbps,
        duration_requested_ms: request.duration.as_millis() as u64,
        duration_actual_ms: elapsed.as_millis() as u64,
        frames_captured,
        frames_encoded,
        frames_dropped: dropped,
        keyframes,
        bytes_written,
        actual_fps: frames_encoded as f64 / elapsed_secs,
        actual_bitrate_kbps: bytes_written as f64 * 8.0 / 1000.0 / elapsed_secs,
        capture_queue_ms: latency_stats(&capture_queue_samples),
        encode_ms: latency_stats(&encode_samples),
        output_write_ms: latency_stats(&output_write_samples),
        end_to_end_ms: latency_stats(&end_to_end_samples),
        status: status.to_string(),
        warnings,
        notes,
    };

    output.finish(&report)?;
    Ok(report)
}

fn push_unique(target: &mut Vec<String>, value: String) {
    if !value.is_empty() && !target.contains(&value) {
        target.push(value);
    }
}

/// 生成空统计占位，便于 helper 后端缺少某些字段时填默认值。
pub fn empty_latency() -> LatencyStats {
    LatencyStats::default()
}

/// 将秒数转 Duration 并校验范围，供 CLI 复用。
pub fn duration_from_secs(secs: f64) -> Result<Duration> {
    if !secs.is_finite() || secs <= 0.0 || secs > 86400.0 {
        bail!("duration must be within (0, 86400] seconds, got {secs}");
    }
    Ok(Duration::from_secs_f64(secs))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::EncoderInfo;

    fn win(id: u64, pid: u32, title: &str) -> WindowInfo {
        WindowInfo {
            id,
            pid,
            app_name: "app".to_string(),
            title: title.to_string(),
            width: 100,
            height: 100,
            is_minimized: false,
            is_on_screen: true,
            backend: "test".to_string(),
        }
    }

    #[test]
    fn resolves_exact_title_before_substring() {
        let windows = vec![win(1, 7, "Editor"), win(2, 8, "Editor - Preview")];
        let exact = resolve_window(
            &windows,
            &WindowSelector {
                title: Some("editor".to_string()),
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(exact.id, 1);

        let sub = resolve_window(
            &windows,
            &WindowSelector {
                title: Some("preview".to_string()),
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(sub.id, 2);
    }

    #[test]
    fn pid_selector_requires_unique_candidate() {
        let windows = vec![win(1, 7, "A"), win(2, 7, "B")];
        let err = resolve_window(
            &windows,
            &WindowSelector {
                pid: Some(7),
                ..Default::default()
            },
        )
        .unwrap_err();
        assert!(err.to_string().contains("matched 2 windows"));

        let single = vec![win(1, 7, "A"), win(2, 8, "B")];
        let found = resolve_window(
            &single,
            &WindowSelector {
                pid: Some(8),
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(found.id, 2);
    }

    #[test]
    fn empty_or_missing_selector_is_reported() {
        let windows = vec![win(1, 7, "A")];
        assert!(resolve_window(&windows, &WindowSelector::default()).is_err());
        assert!(resolve_window(
            &windows,
            &WindowSelector {
                title: Some("missing".to_string()),
                ..Default::default()
            }
        )
        .is_err());
    }

    #[test]
    fn software_fallback_generates_explicit_warning() {
        let info = EncoderInfo {
            implementation: "mf-software".to_string(),
            codec: "h264".to_string(),
            hardware: false,
            software_fallback: true,
            fallback_reason: Some("no hardware MFT".to_string()),
            note: None,
        };
        let warning = info.fallback_warning().unwrap();
        assert!(warning.contains("software H.264 fallback"));
        assert!(warning.contains("no hardware MFT"));
    }
}
