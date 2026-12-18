//! 阶段 A 四个核心接口：窗口枚举、捕获、编码、输出。

use crate::model::{
    CaptureReport, CaptureRequest, CapturedFrame, EncodedPacket, EncoderInfo, OutputSummary,
    WindowInfo,
};
use anyhow::Result;
use std::time::Duration;

/// 接口一：枚举可捕获窗口。
pub trait WindowEnumerator: Send {
    fn backend_name(&self) -> &'static str;
    fn list_windows(&self) -> Result<Vec<WindowInfo>>;
}

/// 单次捕获会话；由 [`WindowCapturer::start_capture`] 创建。
pub trait CaptureSession: Send {
    /// 等待下一帧；超时或无帧返回 `Ok(None)`。
    fn next_frame(&mut self, timeout: Duration) -> Result<Option<CapturedFrame>>;
    /// 是否已自然结束（窗口关闭等）。
    fn is_finished(&self) -> bool {
        false
    }
    /// 停止捕获并释放资源。
    fn stop(&mut self);
    /// 捕获端主动丢弃的帧数（例如队列满）。
    fn dropped_frames(&self) -> u64 {
        0
    }
    /// 会话附加说明（例如权限/边框降级提示）。
    fn notes(&self) -> Vec<String> {
        Vec::new()
    }
}

/// 接口二：按窗口启动捕获。
pub trait WindowCapturer: Send + Sync {
    fn backend_name(&self) -> &'static str;
    fn start_capture(
        &self,
        window: &WindowInfo,
        fps: u32,
        duration: Duration,
    ) -> Result<Box<dyn CaptureSession>>;
}

/// 接口三：视频编码器（输出 Annex-B H.264）。
pub trait VideoEncoder: Send {
    fn info(&self) -> EncoderInfo;
    fn encode(&mut self, frame: CapturedFrame) -> Result<Vec<EncodedPacket>>;
    /// 冲刷编码器并返回剩余码流。
    fn finish(&mut self) -> Result<Vec<EncodedPacket>>;
}

/// 接口四：本地输出（文件 + 统计报告）。
pub trait OutputSink {
    fn write_packet(&mut self, packet: &EncodedPacket) -> Result<()>;
    /// 写统计报告；报告中的 `bytes_written` 应已由流水线填好。
    fn finish(&mut self, report: &CaptureReport) -> Result<OutputSummary>;
}

/// 绑定一组四接口实现的完整后端门面。
pub trait Backend: Send + Sync {
    fn name(&self) -> &'static str;
    fn list_windows(&self) -> Result<Vec<WindowInfo>>;
    fn capture(&self, request: &CaptureRequest) -> Result<CaptureReport>;
}
