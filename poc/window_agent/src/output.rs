//! 本地 Annex-B 文件输出与统计报告落盘。

use crate::model::{CaptureReport, EncodedPacket, OutputSummary};
use crate::traits::OutputSink;
use anyhow::{Context, Result};
use std::fs::{self, File};
use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};

/// 把 Annex-B 码流写入 `.h264` 文件，并在结束时写 `<stats>.json`。
pub struct AnnexBFileOutput {
    writer: BufWriter<File>,
    output_path: PathBuf,
    stats_path: PathBuf,
    bytes_written: u64,
}

impl AnnexBFileOutput {
    /// 创建输出文件（自动创建父目录）。
    pub fn create(output_path: &Path, stats_path: &Path) -> Result<Self> {
        if let Some(parent) = output_path.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent)
                    .with_context(|| format!("create output dir {}", parent.display()))?;
            }
        }
        let file = File::create(output_path)
            .with_context(|| format!("create output file {}", output_path.display()))?;
        Ok(Self {
            writer: BufWriter::new(file),
            output_path: output_path.to_path_buf(),
            stats_path: stats_path.to_path_buf(),
            bytes_written: 0,
        })
    }

    /// 已写入的字节数。
    pub fn bytes_written(&self) -> u64 {
        self.bytes_written
    }
}

impl OutputSink for AnnexBFileOutput {
    fn write_packet(&mut self, packet: &EncodedPacket) -> Result<()> {
        if packet.data.is_empty() {
            return Ok(());
        }
        self.writer
            .write_all(&packet.data)
            .with_context(|| format!("write H.264 packet to {}", self.output_path.display()))?;
        self.bytes_written += packet.data.len() as u64;
        Ok(())
    }

    fn finish(&mut self, report: &CaptureReport) -> Result<OutputSummary> {
        self.writer
            .flush()
            .with_context(|| format!("flush H.264 output {}", self.output_path.display()))?;
        if let Some(parent) = self.stats_path.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent)
                    .with_context(|| format!("create stats dir {}", parent.display()))?;
            }
        }
        let json =
            serde_json::to_string_pretty(report).context("serialize capture report to JSON")?;
        fs::write(&self.stats_path, format!("{json}\n"))
            .with_context(|| format!("write stats file {}", self.stats_path.display()))?;
        Ok(OutputSummary {
            output_path: self.output_path.display().to_string(),
            stats_path: self.stats_path.display().to_string(),
            bytes_written: self.bytes_written,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{CaptureReport, EncoderInfo, LatencyStats, WindowInfo};

    fn report_for(path: &Path, stats_path: &Path) -> CaptureReport {
        CaptureReport {
            schema_version: 1,
            backend: "test".to_string(),
            platform: "linux".to_string(),
            started_unix_ms: 1,
            window: WindowInfo {
                id: 1,
                pid: 2,
                app_name: "test".to_string(),
                title: "Test".to_string(),
                width: 16,
                height: 16,
                is_minimized: false,
                is_on_screen: true,
                backend: "test".to_string(),
            },
            output_path: path.display().to_string(),
            stats_path: stats_path.display().to_string(),
            output_format: "annex-b-h264".to_string(),
            encoder: Some(EncoderInfo {
                implementation: "test".to_string(),
                codec: "h264".to_string(),
                hardware: true,
                software_fallback: false,
                fallback_reason: None,
                note: None,
            }),
            target_fps: 1,
            target_bitrate_kbps: 100,
            duration_requested_ms: 1,
            duration_actual_ms: 1,
            frames_captured: 1,
            frames_encoded: 1,
            frames_dropped: 0,
            keyframes: 1,
            bytes_written: 5,
            actual_fps: 1.0,
            actual_bitrate_kbps: 1.0,
            capture_queue_ms: LatencyStats::default(),
            encode_ms: LatencyStats::default(),
            output_write_ms: LatencyStats::default(),
            end_to_end_ms: LatencyStats::default(),
            status: "ok".to_string(),
            warnings: Vec::new(),
            notes: Vec::new(),
        }
    }

    #[test]
    fn writes_packets_and_stats() {
        let dir = std::env::temp_dir().join(format!(
            "window_agent_output_{}_{}",
            std::process::id(),
            crate::stats::monotonic_us()
        ));
        let out = dir.join("out.h264");
        let stats = dir.join("out.stats.json");
        let mut sink = AnnexBFileOutput::create(&out, &stats).unwrap();
        let packet = EncodedPacket {
            frame_index: 0,
            timestamp_us: 0,
            duration_us: 1000,
            keyframe: true,
            data: vec![0, 0, 0, 1, 0x65],
        };
        sink.write_packet(&packet).unwrap();
        let report = report_for(&out, &stats);
        let summary = sink.finish(&report).unwrap();
        assert_eq!(summary.bytes_written, 5);
        assert_eq!(fs::read(&out).unwrap(), packet.data);
        let parsed: CaptureReport =
            serde_json::from_str(&fs::read_to_string(&stats).unwrap()).unwrap();
        assert_eq!(parsed.status, "ok");
        let _ = fs::remove_dir_all(dir);
    }
}
