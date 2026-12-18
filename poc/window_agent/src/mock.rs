//! Linux 可运行的 mock 后端：合成窗口、合成帧与可播放 H.264 I_PCM 编码。

use crate::h264_ipcm::H264IpcmEncoder;
use crate::model::{
    CaptureReport, CaptureRequest, CapturedFrame, EncodedPacket, EncoderInfo, PixelFormat,
    WindowInfo,
};
use crate::pipeline;
use crate::stats::monotonic_us;
use crate::traits::{Backend, CaptureSession, VideoEncoder, WindowCapturer, WindowEnumerator};
use anyhow::Result;
use std::time::{Duration, Instant};

const MOCK_TITLE_EDITOR: &str = "Mock Editor - Design Notes";
const MOCK_TITLE_TERMINAL: &str = "Mock Terminal";
const MOCK_TITLE_MINIMIZED: &str = "Mock Minimized Window";

/// 纯内存 mock 后端，不依赖图形环境。
#[derive(Default)]
pub struct MockBackend;

impl Backend for MockBackend {
    fn name(&self) -> &'static str {
        "mock"
    }

    fn list_windows(&self) -> Result<Vec<WindowInfo>> {
        MockEnumerator.list_windows()
    }

    fn capture(&self, request: &CaptureRequest) -> Result<CaptureReport> {
        let enumerator = MockEnumerator;
        let capturer = MockCapturer;
        let mut factory =
            |frame: &CapturedFrame, req: &CaptureRequest| -> Result<Box<dyn VideoEncoder>> {
                Ok(Box::new(MockEncoder::new(
                    frame.width,
                    frame.height,
                    req.fps,
                    req.bitrate_kbps,
                )?))
            };
        pipeline::run_pipeline(&enumerator, &capturer, &mut factory, request)
    }
}

/// mock 窗口枚举器。
pub struct MockEnumerator;

impl WindowEnumerator for MockEnumerator {
    fn backend_name(&self) -> &'static str {
        "mock"
    }

    fn list_windows(&self) -> Result<Vec<WindowInfo>> {
        Ok(vec![
            mock_window(1001, 4242, "MockNotes", MOCK_TITLE_EDITOR, 320, 240, false),
            mock_window(1002, 4243, "MockTerm", MOCK_TITLE_TERMINAL, 256, 160, false),
            mock_window(1003, 4244, "MockMail", MOCK_TITLE_MINIMIZED, 256, 160, true),
        ])
    }
}

fn mock_window(
    id: u64,
    pid: u32,
    app: &str,
    title: &str,
    width: u32,
    height: u32,
    minimized: bool,
) -> WindowInfo {
    WindowInfo {
        id,
        pid,
        app_name: app.to_string(),
        title: title.to_string(),
        width,
        height,
        is_minimized: minimized,
        is_on_screen: !minimized,
        backend: "mock".to_string(),
    }
}

/// mock 捕获器。
pub struct MockCapturer;

impl WindowCapturer for MockCapturer {
    fn backend_name(&self) -> &'static str {
        "mock"
    }

    fn start_capture(
        &self,
        window: &WindowInfo,
        fps: u32,
        duration: Duration,
    ) -> Result<Box<dyn CaptureSession>> {
        if fps == 0 {
            anyhow::bail!("fps must be greater than zero");
        }
        let max_frames = (duration.as_secs_f64() * fps as f64).round() as u64;
        Ok(Box::new(MockCaptureSession {
            window: window.clone(),
            fps,
            duration,
            start: Instant::now(),
            next_seq: 0,
            max_frames,
            finished: window.is_minimized,
            stopped: false,
            notes: if window.is_minimized {
                vec!["mock target window is minimized; no frames will be produced".to_string()]
            } else {
                Vec::new()
            },
        }))
    }
}

struct MockCaptureSession {
    window: WindowInfo,
    fps: u32,
    duration: Duration,
    start: Instant,
    next_seq: u64,
    max_frames: u64,
    finished: bool,
    stopped: bool,
    notes: Vec<String>,
}

impl MockCaptureSession {
    fn end_time(&self) -> Instant {
        self.start + self.duration
    }
}

impl CaptureSession for MockCaptureSession {
    fn next_frame(&mut self, timeout: Duration) -> Result<Option<CapturedFrame>> {
        if self.stopped || self.finished || self.window.is_minimized {
            self.finished = true;
            return Ok(None);
        }
        let now = Instant::now();
        if now >= self.end_time() || self.next_seq >= self.max_frames {
            self.finished = true;
            return Ok(None);
        }
        let interval = Duration::from_secs_f64(1.0 / self.fps as f64);
        let due = self.start + interval.mul_f64(self.next_seq as f64);
        if due > now {
            let wait = due - now;
            std::thread::sleep(wait.min(timeout));
            if Instant::now() < due {
                return Ok(None);
            }
        }
        if Instant::now() >= self.end_time() {
            self.finished = true;
            return Ok(None);
        }
        let frame = CapturedFrame {
            sequence: self.next_seq,
            width: self.window.width,
            height: self.window.height,
            pixel_format: PixelFormat::Bgra8,
            data: render_mock_frame(
                self.window.id,
                self.window.width,
                self.window.height,
                self.next_seq,
            ),
            captured_ts_us: monotonic_us(),
        };
        self.next_seq += 1;
        Ok(Some(frame))
    }

    fn is_finished(&self) -> bool {
        self.finished
            || self.stopped
            || self.window.is_minimized
            || self.next_seq >= self.max_frames
            || Instant::now() >= self.end_time()
    }

    fn stop(&mut self) {
        self.stopped = true;
        self.finished = true;
    }

    fn notes(&self) -> Vec<String> {
        self.notes.clone()
    }
}

/// 生成确定性的合成 BGRA 画面：背景渐变 + 彩条 + 移动块 + 边框。
pub fn render_mock_frame(window_id: u64, width: u32, height: u32, seq: u64) -> Vec<u8> {
    let w = width as usize;
    let h = height as usize;
    let mut buf = vec![0u8; w * h * 4];
    let bar_w = (w / 6).max(1);
    let box_size = (w / 10).max(8);
    let phase = ((seq * 9) as usize + window_id as usize) % w.max(1);

    for y in 0..h {
        for x in 0..w {
            let mut b = 24u8.wrapping_add(((x * 120) / w.max(1)) as u8);
            let mut g = 32u8.wrapping_add(((y * 120) / h.max(1)) as u8);
            let mut r = 40u8.wrapping_add((((x + y) * 80) / (w + h).max(1)) as u8);

            if y < h / 8 {
                let idx = (x / bar_w).min(5);
                // 简洁彩条：白、黄、青、绿、品、红（BGRA 顺序）。
                let bars = [
                    (255u8, 255u8, 255u8),
                    (0, 255, 255),
                    (255, 255, 0),
                    (0, 255, 0),
                    (255, 0, 255),
                    (0, 0, 255),
                ];
                let (b_, g_, r_) = bars[idx];
                b = b_;
                g = g_;
                r = r_;
            }

            let bx = phase.min(w.saturating_sub(box_size));
            let by = h / 2 - box_size / 2;
            if x >= bx && x < bx + box_size && y >= by && y < by + box_size {
                b = 240;
                g = 240;
                r = 240;
            }
            if x % 32 == 0 || y % 32 == 0 {
                b = b.saturating_add(25);
                g = g.saturating_add(25);
                r = r.saturating_add(25);
            }
            if x < 2 || y < 2 || x + 2 >= w || y + 2 >= h {
                b = 20;
                g = 20;
                r = 20;
            }
            let idx = (y * w + x) * 4;
            buf[idx] = b;
            buf[idx + 1] = g;
            buf[idx + 2] = r;
            buf[idx + 3] = 255;
        }
    }
    buf
}

/// mock 编码器：有效 H.264 I_PCM，首帧带 SPS/PPS，每帧 IDR。
pub struct MockEncoder {
    inner: H264IpcmEncoder,
    fps: u32,
    bitrate_kbps: u32,
}

impl MockEncoder {
    pub fn new(width: u32, height: u32, fps: u32, bitrate_kbps: u32) -> Result<Self> {
        Ok(Self {
            inner: H264IpcmEncoder::new(width, height)?,
            fps: fps.max(1),
            bitrate_kbps,
        })
    }
}

impl VideoEncoder for MockEncoder {
    fn info(&self) -> EncoderInfo {
        EncoderInfo {
            implementation: format!(
                "mock-ipcm {}x{} (H.264 Constrained Baseline I_PCM, keyframe-only)",
                self.inner.width(),
                self.inner.height()
            ),
            codec: "h264".to_string(),
            hardware: false,
            software_fallback: false,
            fallback_reason: None,
            note: Some(format!(
                "synthetic mock encoder: requested {} kbps is recorded but I_PCM is not rate-controlled",
                self.bitrate_kbps
            )),
        }
    }

    fn encode(&mut self, frame: CapturedFrame) -> Result<Vec<EncodedPacket>> {
        frame.validate()?;
        let data = self.inner.encode_bgra(&frame.data)?;
        let timestamp_us = frame.sequence * 1_000_000 / self.fps as u64;
        let duration_us = 1_000_000 / self.fps as u64;
        Ok(vec![EncodedPacket {
            frame_index: frame.sequence,
            timestamp_us,
            duration_us,
            keyframe: true,
            data,
        }])
    }

    fn finish(&mut self) -> Result<Vec<EncodedPacket>> {
        Ok(Vec::new())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::annexb::{has_idr, has_sps};
    use crate::model::WindowSelector;
    use std::fs;
    use std::path::PathBuf;

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "window_agent_mock_{}_{}_{}",
            tag,
            std::process::id(),
            monotonic_us()
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn renders_different_frames_deterministically() {
        let a = render_mock_frame(1001, 320, 240, 0);
        let b = render_mock_frame(1001, 320, 240, 1);
        assert_eq!(a.len(), 320 * 240 * 4);
        assert_ne!(a, b);
        assert_eq!(a, render_mock_frame(1001, 320, 240, 0));
    }

    #[test]
    fn capture_by_title_writes_playable_annex_b_and_stats() {
        let dir = temp_dir("capture");
        let output = dir.join("mock.h264");
        let request = CaptureRequest {
            selector: WindowSelector {
                title: Some("Mock Editor".to_string()),
                ..Default::default()
            },
            duration: Duration::from_millis(250),
            fps: 8,
            bitrate_kbps: 1000,
            output_path: output.clone(),
            stats_path: None,
            backend: "mock".to_string(),
            json_stdout: false,
        };
        let report = MockBackend.capture(&request).unwrap();
        assert_eq!(report.status, "ok");
        assert!(report.frames_captured >= 1);
        assert_eq!(report.frames_captured, report.frames_encoded);
        assert_eq!(report.frames_dropped, 0);
        assert!(report.keyframes >= 1);
        assert!(report.bytes_written > 0);
        assert!(report.encoder.as_ref().unwrap().note.is_some());
        let data = fs::read(&output).unwrap();
        assert!(has_sps(&data) && has_idr(&data));
        let stats = fs::read_to_string(format!("{}.stats.json", output.display())).unwrap();
        let parsed: CaptureReport = serde_json::from_str(&stats).unwrap();
        assert_eq!(parsed.frames_encoded, report.frames_encoded);
        assert_eq!(parsed.encoder.unwrap().codec, "h264");
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn minimized_window_reports_no_frames() {
        let dir = temp_dir("minimized");
        let output = dir.join("minimized.h264");
        let request = CaptureRequest {
            selector: WindowSelector {
                title: Some(MOCK_TITLE_MINIMIZED.to_string()),
                ..Default::default()
            },
            duration: Duration::from_millis(100),
            fps: 10,
            bitrate_kbps: 1000,
            output_path: output.clone(),
            stats_path: Some(dir.join("custom.json")),
            backend: "mock".to_string(),
            json_stdout: false,
        };
        let report = MockBackend.capture(&request).unwrap();
        assert_eq!(report.status, "no_frames");
        assert_eq!(report.frames_captured, 0);
        assert!(report.encoder.is_none());
        assert!(!report.warnings.is_empty());
        assert!(output.exists());
        assert!(dir.join("custom.json").exists());
        let _ = fs::remove_dir_all(dir);
    }
}
