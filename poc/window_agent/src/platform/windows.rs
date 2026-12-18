//! Windows 后端：WGC 单窗口捕获 + Media Foundation 硬件 H.264（显式软件回退）。

use crate::model::{CaptureReport, CaptureRequest, CapturedFrame, WindowInfo};
use crate::pipeline;
use crate::platform::windows_enum::Win32Enumerator;
use crate::platform::windows_mf::MfH264Encoder;
use crate::platform::windows_wgc::WgcCapturer;
use crate::traits::{Backend, VideoEncoder, WindowEnumerator};
use anyhow::Result;

/// Windows PoC 后端。
pub struct WindowsBackend;

impl Backend for WindowsBackend {
    fn name(&self) -> &'static str {
        "windows"
    }

    fn list_windows(&self) -> Result<Vec<WindowInfo>> {
        Win32Enumerator.list_windows()
    }

    fn capture(&self, request: &CaptureRequest) -> Result<CaptureReport> {
        let enumerator = Win32Enumerator;
        let capturer = WgcCapturer;
        let mut factory =
            |frame: &CapturedFrame, req: &CaptureRequest| -> Result<Box<dyn VideoEncoder>> {
                Ok(Box::new(MfH264Encoder::new(
                    frame.width,
                    frame.height,
                    req.fps,
                    req.bitrate_kbps,
                )?))
            };
        pipeline::run_pipeline(&enumerator, &capturer, &mut factory, request)
    }
}
