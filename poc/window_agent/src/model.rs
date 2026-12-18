//! 数据模型：窗口、请求、帧、编码包与统计报告。

use serde::{Deserialize, Serialize};
use std::path::PathBuf;
use std::time::Duration;

/// 枚举得到的顶层窗口描述。
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct WindowInfo {
    /// Windows 为 HWND，macOS 为 CGWindowID，mock 为固定编号。
    pub id: u64,
    pub pid: u32,
    pub app_name: String,
    pub title: String,
    /// 枚举时的窗口尺寸（点或逻辑像素；真机捕获以实际帧尺寸为准）。
    pub width: u32,
    pub height: u32,
    pub is_minimized: bool,
    pub is_on_screen: bool,
    pub backend: String,
}

/// 选择目标窗口的过滤条件；多个条件同时生效。
#[derive(Clone, Debug, Default)]
pub struct WindowSelector {
    pub title: Option<String>,
    pub pid: Option<u32>,
    /// Windows HWND；与 window_id 共用底层 id 字段。
    pub hwnd: Option<u64>,
    /// macOS CGWindowID 或 mock 窗口编号。
    pub window_id: Option<u64>,
}

impl WindowSelector {
    /// 是否至少指定了一个选择条件。
    pub fn is_empty(&self) -> bool {
        self.title.is_none()
            && self.pid.is_none()
            && self.hwnd.is_none()
            && self.window_id.is_none()
    }

    /// 精确匹配窗口 id 的条件（hwnd 优先）。
    pub fn exact_id(&self) -> Option<u64> {
        self.hwnd.or(self.window_id)
    }
}

/// capture 子命令的完整请求。
#[derive(Clone, Debug)]
pub struct CaptureRequest {
    pub selector: WindowSelector,
    pub duration: Duration,
    pub fps: u32,
    pub bitrate_kbps: u32,
    pub output_path: PathBuf,
    pub stats_path: Option<PathBuf>,
    pub backend: String,
    /// 是否把报告 JSON 打到 stdout（仍会写 stats 文件）。
    pub json_stdout: bool,
}

impl CaptureRequest {
    /// 实际统计文件路径：显式指定优先，否则为 `<output>.stats.json`。
    pub fn resolved_stats_path(&self) -> PathBuf {
        self.stats_path
            .clone()
            .unwrap_or_else(|| PathBuf::from(format!("{}.stats.json", self.output_path.display())))
    }
}

/// 像素格式；阶段 A 只使用 BGRA8 作为捕获输出。
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum PixelFormat {
    Bgra8,
}

impl PixelFormat {
    /// 每像素字节数。
    pub fn bytes_per_pixel(self) -> usize {
        match self {
            PixelFormat::Bgra8 => 4,
        }
    }
}

/// 捕获到的一帧 CPU 可读图像（Windows/mock 路径；macOS helper 内部完成）。
#[derive(Clone, Debug)]
pub struct CapturedFrame {
    pub sequence: u64,
    pub width: u32,
    pub height: u32,
    pub pixel_format: PixelFormat,
    pub data: Vec<u8>,
    /// 帧在捕获端就绪时的进程单调时钟（微秒）。
    pub captured_ts_us: u64,
}

impl CapturedFrame {
    /// 校验帧缓冲尺寸，避免下游越界读取。
    pub fn validate(&self) -> anyhow::Result<()> {
        let expected =
            self.width as usize * self.height as usize * self.pixel_format.bytes_per_pixel();
        if self.width == 0 || self.height == 0 || self.data.len() != expected {
            anyhow::bail!(
                "invalid frame {}x{} buffer: expected {} bytes, got {}",
                self.width,
                self.height,
                expected,
                self.data.len()
            );
        }
        Ok(())
    }
}

/// 编码器输出的一段 Annex-B 码流。
#[derive(Clone, Debug)]
pub struct EncodedPacket {
    pub frame_index: u64,
    pub timestamp_us: u64,
    pub duration_us: u64,
    pub keyframe: bool,
    /// Annex-B 字节流（含 4 字节起始码）。
    pub data: Vec<u8>,
}

/// 编码器描述，写入报告并决定是否打印软件回退提示。
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct EncoderInfo {
    pub implementation: String,
    pub codec: String,
    pub hardware: bool,
    pub software_fallback: bool,
    pub fallback_reason: Option<String>,
    pub note: Option<String>,
}

impl EncoderInfo {
    /// 软件回退时给用户的显式提示文案。
    pub fn fallback_warning(&self) -> Option<String> {
        if !self.software_fallback {
            return None;
        }
        let reason = self
            .fallback_reason
            .as_deref()
            .unwrap_or("hardware encoder unavailable");
        Some(format!(
            "software H.264 fallback in use: {reason} (implementation: {})",
            self.implementation
        ))
    }
}

/// 时延统计，单位毫秒。
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct LatencyStats {
    pub samples: usize,
    pub p50_ms: f64,
    pub p95_ms: f64,
    pub mean_ms: f64,
    pub max_ms: f64,
}

/// 单次 capture 的报告，同时写入 `<output>.stats.json`。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CaptureReport {
    pub schema_version: u32,
    pub backend: String,
    pub platform: String,
    pub started_unix_ms: u64,
    pub window: WindowInfo,
    pub output_path: String,
    pub stats_path: String,
    /// 例如 `annex-b-h264`。
    pub output_format: String,
    pub encoder: Option<EncoderInfo>,
    pub target_fps: u32,
    pub target_bitrate_kbps: u32,
    pub duration_requested_ms: u64,
    pub duration_actual_ms: u64,
    pub frames_captured: u64,
    pub frames_encoded: u64,
    pub frames_dropped: u64,
    pub keyframes: u64,
    pub bytes_written: u64,
    pub actual_fps: f64,
    pub actual_bitrate_kbps: f64,
    /// 帧从捕获就绪到进入编码器前的等待/拷贝时延。
    pub capture_queue_ms: LatencyStats,
    pub encode_ms: LatencyStats,
    pub output_write_ms: LatencyStats,
    /// 从帧捕获就绪到该帧编码包写完后的端到端本地流水线时延。
    pub end_to_end_ms: LatencyStats,
    /// `ok` 或 `no_frames`。
    pub status: String,
    pub warnings: Vec<String>,
    pub notes: Vec<String>,
}

impl CaptureReport {
    /// 是否成功捕获到帧。
    pub fn has_frames(&self) -> bool {
        self.frames_captured > 0
    }
}

/// 输出层写入完成后的结果摘要。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct OutputSummary {
    pub output_path: String,
    pub stats_path: String,
    pub bytes_written: u64,
}
