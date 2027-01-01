//! macOS Swift helper 的流式协议（`stream` / `view` / `input`）。
//!
//! - helper stdout：`[payload_len u32 BE][kind u8][payload]`
//!   - `kind = 0`：JSON 事件（UTF-8）
//!   - `kind = 1`：视频帧体（布局见 [`crate::protocol::encode_frame_body`]）
//! - helper stdin：UTF-8 命令行（NDJSON），命令见 [`HelperCommand`] / [`crate::input::InputEvent`]。

use crate::protocol::{decode_frame_body, encode_frame_body, FramePacket};
use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};
use std::io::{Read, Write};

/// helper 流记录：JSON 事件。
pub const HELPER_KIND_JSON: u8 = 0;
/// helper 流记录：视频帧体。
pub const HELPER_KIND_FRAME: u8 = 1;
/// 单条 helper 记录上限（16 MiB）。
pub const MAX_HELPER_RECORD: usize = 16 * 1024 * 1024;

/// helper `stream` / `capture` 上报的事件 JSON。
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(tag = "event", rename_all = "snake_case")]
pub enum HelperEvent {
    /// 编码器与会话已就绪。
    Ready {
        width: u32,
        height: u32,
        fps: u32,
        bitrate_kbps: u32,
        encoder_implementation: String,
        encoder_hardware: bool,
        #[serde(default)]
        encoder_software_fallback: bool,
        #[serde(default)]
        encoder_fallback_reason: Option<String>,
        #[serde(default)]
        encoder_note: Option<String>,
    },
    Warning {
        text: String,
    },
    Note {
        text: String,
    },
    /// 捕获结束时的汇总状态。
    Status {
        status: String,
        #[serde(default)]
        frames_captured: u64,
        #[serde(default)]
        frames_encoded: u64,
        #[serde(default)]
        frames_dropped: u64,
        #[serde(default)]
        idle_frames: u64,
        #[serde(default)]
        keyframes: u64,
        #[serde(default)]
        bytes_written: u64,
    },
}

/// Rust → helper 的控制命令（NDJSON 写入 stdin）。
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(tag = "cmd", rename_all = "snake_case")]
pub enum HelperCommand {
    /// 动态调整目标码率（kbps）。
    Bitrate { kbps: u32 },
    /// 动态调整目标帧率上限。
    Fps { fps: u32 },
    /// 请求尽快产生一个关键帧。
    Keyframe,
    /// 停止流式捕获并退出。
    Stop,
}

impl HelperCommand {
    pub fn to_line(&self) -> String {
        let mut line = serde_json::to_string(self).expect("serialize helper command");
        line.push('\n');
        line
    }
}

/// 把一条记录写入流（`[len u32 BE][kind][payload]`）。
pub fn write_helper_record<W: Write>(writer: &mut W, kind: u8, payload: &[u8]) -> Result<()> {
    if payload.len() > MAX_HELPER_RECORD {
        bail!("helper record too large: {} bytes", payload.len());
    }
    let mut header = [0u8; 5];
    header[0..4].copy_from_slice(&(payload.len() as u32).to_be_bytes());
    header[4] = kind;
    writer.write_all(&header)?;
    writer.write_all(payload)?;
    writer.flush()?;
    Ok(())
}

/// 把一帧编码为 helper 流记录并写入。
pub fn write_helper_frame<W: Write>(writer: &mut W, packet: &FramePacket) -> Result<()> {
    write_helper_record(writer, HELPER_KIND_FRAME, &encode_frame_body(packet))
}

/// 从流中读取一条记录；EOF 返回 `Ok(None)`。
pub fn read_helper_record<R: Read>(reader: &mut R) -> Result<Option<(u8, Vec<u8>)>> {
    let mut header = [0u8; 5];
    let mut filled = 0;
    while filled < header.len() {
        match reader.read(&mut header[filled..]) {
            Ok(0) => {
                if filled == 0 {
                    return Ok(None);
                }
                bail!("truncated helper record header ({filled}/5 bytes)");
            }
            Ok(n) => filled += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e).context("read helper record header"),
        }
    }
    let len = u32::from_be_bytes([header[0], header[1], header[2], header[3]]) as usize;
    if len > MAX_HELPER_RECORD {
        bail!("helper record length {len} exceeds limit");
    }
    let mut payload = vec![0u8; len];
    reader
        .read_exact(&mut payload)
        .with_context(|| format!("read helper record payload ({len} bytes)"))?;
    Ok(Some((header[4], payload)))
}

/// helper 流事件（已解码）。
#[derive(Clone, Debug, PartialEq)]
pub enum HelperItem {
    Event(HelperEvent),
    Frame(FramePacket),
}

/// 解析一条 helper 记录为事件或帧。
pub fn decode_helper_item(kind: u8, payload: &[u8]) -> Result<HelperItem> {
    match kind {
        HELPER_KIND_JSON => {
            let event: HelperEvent =
                serde_json::from_slice(payload).context("parse helper event JSON")?;
            Ok(HelperItem::Event(event))
        }
        HELPER_KIND_FRAME => Ok(HelperItem::Frame(decode_frame_body(payload)?)),
        other => bail!("unknown helper record kind {other}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn records_roundtrip_and_eof_is_none() {
        let packet = FramePacket {
            seq: 7,
            capture_ts_us: 1000,
            width: 640,
            height: 360,
            keyframe: false,
            data: vec![0, 0, 0, 1, 0x41, 0x9A],
        };
        let mut buf = Vec::new();
        write_helper_frame(&mut buf, &packet).unwrap();
        let event = HelperEvent::Warning {
            text: "软件回退".into(),
        };
        write_helper_record(&mut buf, HELPER_KIND_JSON, &serde_json::to_vec(&event).unwrap()).unwrap();

        let mut cursor = Cursor::new(buf);
        let (kind, payload) = read_helper_record(&mut cursor).unwrap().unwrap();
        assert_eq!(decode_helper_item(kind, &payload).unwrap(), HelperItem::Frame(packet));
        let (kind, payload) = read_helper_record(&mut cursor).unwrap().unwrap();
        assert_eq!(decode_helper_item(kind, &payload).unwrap(), HelperItem::Event(event));
        assert!(read_helper_record(&mut cursor).unwrap().is_none());
    }

    #[test]
    fn truncated_record_is_error_not_panic() {
        let mut cursor = Cursor::new(vec![0, 0, 0, 10, 1, 2, 3]);
        assert!(read_helper_record(&mut cursor).is_err());
    }

    #[test]
    fn commands_serialize_as_ndjson() {
        let line = HelperCommand::Bitrate { kbps: 1500 }.to_line();
        assert_eq!(line, "{\"cmd\":\"bitrate\",\"kbps\":1500}\n");
        assert!(HelperCommand::Keyframe.to_line().contains("keyframe"));
    }
}
