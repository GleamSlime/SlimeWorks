//! ffprobe 探测与 FFmpeg 能力探测。
//!
//! 探测结果的用途：
//! - 判定文件到底是视频/音频/无关注（`.ts` 代码文件、封面 MJPEG 不能被误判成视频）；
//! - 为参数决策提供编码、分辨率、声道、HDR、字幕/附件信息；
//! - 校验成品是否包含预期流、时长是否合理。

use crate::types::{
    Capabilities, MediaKind, MediaProbe, MediaStream, Preset, SourcePolicy, MAX_CONCURRENCY,
    COMPRESSION_RULES_VERSION,
};
use serde_json::Value;
use std::path::Path;
use std::process::{Command, Stdio};

/// 必须存在的编码器：缺了就不能按预设启动，要提前告诉用户。
const REQUIRED_ENCODERS: &[&str] = &["libx264", "aac"];
/// 可选编码器：缺失时降级到兼容方案（例如没有 libx265 时「文件小」退回 x264）。
const OPTIONAL_ENCODERS: &[&str] = &["libx265", "flac", "libopus", "libvpx-vp9", "libsvtav1"];

/// Windows 下 GUI 程序启动控制台子进程会弹黑窗。
#[cfg(windows)]
fn suppress_console(cmd: &mut Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    cmd.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(windows))]
fn suppress_console(_cmd: &mut Command) {}

pub fn ffprobe_executable() -> String {
    db_module::ffmpeg::ffprobe_cmd()
}

pub fn ffmpeg_executable() -> String {
    db_module::ffmpeg::ffmpeg_cmd()
}

/// 用 ffprobe 读取完整媒体信息。失败即视为「无法识别」，调用方不得据此删除源文件。
pub fn probe_media(path: &Path) -> Result<MediaProbe, String> {
    let mut cmd = Command::new(ffprobe_executable());
    cmd.args([
        "-v",
        "error",
        "-print_format",
        "json",
        "-show_format",
        "-show_streams",
        "-show_chapters",
    ])
    .arg(path)
    .stdin(Stdio::null())
    .stdout(Stdio::piped())
    .stderr(Stdio::piped());
    suppress_console(&mut cmd);
    let output = cmd
        .output()
        .map_err(|e| format!("启动 ffprobe 失败（{}）: {}", ffprobe_executable(), e))?;
    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(format!("ffprobe 无法识别该文件: {}", first_line(&stderr)));
    }
    let text = String::from_utf8_lossy(&output.stdout);
    parse_probe_json(&text)
}

fn first_line(text: &str) -> String {
    text.lines()
        .find(|line| !line.trim().is_empty())
        .unwrap_or("")
        .trim()
        .chars()
        .take(200)
        .collect()
}

/// 解析 ffprobe JSON。全部字段做类型容错：不同版本会把数字写成字符串。
pub fn parse_probe_json(text: &str) -> Result<MediaProbe, String> {
    let root: Value =
        serde_json::from_str(text).map_err(|e| format!("解析 ffprobe 输出失败: {}", e))?;
    let format = root.get("format").cloned().unwrap_or(Value::Null);
    let mut probe = MediaProbe {
        format_name: string_field(&format, "format_name"),
        format_long_name: string_field(&format, "format_long_name"),
        size_bytes: int_field(&format, "size"),
        bit_rate: int_field(&format, "bit_rate"),
        duration_ms: seconds_to_ms(float_field(&format, "duration")),
        ..Default::default()
    };

    if let Some(streams) = root.get("streams").and_then(|value| value.as_array()) {
        for stream in streams {
            let parsed = parse_stream(stream);
            match parsed.codec_type.as_str() {
                "video" => probe.video_streams.push(parsed),
                "audio" => probe.audio_streams.push(parsed),
                "subtitle" => probe.subtitle_streams.push(parsed),
                "attachment" => probe.attachment_streams.push(parsed),
                "data" => probe.data_streams.push(parsed),
                _ => {}
            }
        }
    }
    probe.chapter_count = root
        .get("chapters")
        .and_then(|value| value.as_array())
        .map(|items| items.len() as i64)
        .unwrap_or(0);

    // 主视频轨选第一条非封面视频流；封面（attached_pic）单独保留在 video_streams 里
    probe.cover_streams = probe
        .video_streams
        .iter()
        .filter(|s| s.attached_pic)
        .cloned()
        .collect();
    probe.primary_video = probe.video_streams.iter().find(|s| !s.attached_pic).cloned();
    probe.video_streams.retain(|s| !s.attached_pic);

    if probe.duration_ms <= 0 {
        let max_stream = probe
            .video_streams
            .iter()
            .chain(probe.audio_streams.iter())
            .map(|stream| stream.duration_ms)
            .max()
            .unwrap_or(0);
        probe.duration_ms = max_stream;
    }
    probe.hdr = detect_hdr(&probe);
    Ok(probe)
}

fn parse_stream(stream: &Value) -> MediaStream {
    let disposition = stream.get("disposition").cloned().unwrap_or(Value::Null);
    let mut rotation = int_field(stream, "rotate");
    if rotation == 0 {
        if let Some(side_data) = stream.get("side_data_list").and_then(|v| v.as_array()) {
            for item in side_data {
                let value = int_field(item, "rotation");
                if value != 0 {
                    rotation = value;
                }
            }
        }
    }
    MediaStream {
        index: int_field(stream, "index"),
        codec_type: string_field(stream, "codec_type"),
        codec_name: string_field(stream, "codec_name"),
        profile: string_field(stream, "profile"),
        pix_fmt: string_field(stream, "pix_fmt"),
        width: int_field(stream, "width"),
        height: int_field(stream, "height"),
        bit_rate: int_field(stream, "bit_rate"),
        channels: int_field(stream, "channels"),
        channel_layout: string_field(stream, "channel_layout"),
        sample_rate: int_field(stream, "sample_rate"),
        avg_frame_rate: string_field(stream, "avg_frame_rate"),
        duration_ms: seconds_to_ms(float_field(stream, "duration")),
        color_primaries: string_field(stream, "color_primaries"),
        color_transfer: string_field(stream, "color_transfer"),
        color_space: string_field(stream, "color_space"),
        attached_pic: disposition
            .get("attached_pic")
            .map(|v| v.as_i64().unwrap_or(0) == 1)
            .unwrap_or(false),
        rotation,
    }
}

fn detect_hdr(probe: &MediaProbe) -> bool {
    let Some(video) = probe.primary_video.as_ref() else {
        return false;
    };
    let transfer = video.color_transfer.to_ascii_lowercase();
    let primaries = video.color_primaries.to_ascii_lowercase();
    transfer.contains("smpte2084")
        || transfer.contains("arib-std-b67")
        || primaries.contains("bt2020")
        || video.pix_fmt.contains("10le")
        || video.pix_fmt.contains("12le")
}

/// 判定文件是否属于本次要处理的目标类型。
///
/// `.ts` 这类扩展名既是 MPEG-TS 也是 TypeScript：只有真正探测到音视频流才算媒体。
pub fn classify(probe: &MediaProbe, include_audio: bool, include_video: bool) -> MediaKind {
    let kind = probe.kind();
    match kind {
        MediaKind::Video if include_video => MediaKind::Video,
        MediaKind::Audio if include_audio => MediaKind::Audio,
        _ => MediaKind::Ignored,
    }
}

fn string_field(value: &Value, key: &str) -> String {
    match value.get(key) {
        Some(Value::String(text)) => text.clone(),
        Some(Value::Number(number)) => number.to_string(),
        _ => String::new(),
    }
}

fn int_field(value: &Value, key: &str) -> i64 {
    match value.get(key) {
        Some(Value::Number(number)) => number.as_i64().or_else(|| {
            number
                .as_f64()
                .map(|float| float.round() as i64)
        }).unwrap_or(0),
        Some(Value::String(text)) => text.trim().parse::<f64>().map(|f| f.round() as i64).unwrap_or(0),
        _ => 0,
    }
}

fn float_field(value: &Value, key: &str) -> f64 {
    match value.get(key) {
        Some(Value::Number(number)) => number.as_f64().unwrap_or(0.0),
        Some(Value::String(text)) => text.trim().parse::<f64>().unwrap_or(0.0),
        _ => 0.0,
    }
}

fn seconds_to_ms(seconds: f64) -> i64 {
    if seconds.is_finite() && seconds > 0.0 {
        (seconds * 1000.0).round() as i64
    } else {
        0
    }
}

/// 读取可执行文件的版本首行；不存在、无法启动或退出码非 0 都按不可用处理。
fn executable_version(executable: &str) -> String {
    let mut cmd = Command::new(executable);
    cmd.arg("-version")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    suppress_console(&mut cmd);
    match cmd.output() {
        Ok(output) if output.status.success() => String::from_utf8_lossy(&output.stdout)
            .lines()
            .next()
            .unwrap_or("")
            .trim()
            .chars()
            .take(160)
            .collect(),
        _ => String::new(),
    }
}

/// 读取 ffmpeg 版本首行，例如 `ffmpeg version 6.1.1 Copyright ...`。
pub fn ffmpeg_version() -> String {
    executable_version(&ffmpeg_executable())
}

/// 读取 ffprobe 版本首行，独立判断探测工具是否可用。
pub fn ffprobe_version() -> String {
    executable_version(&ffprobe_executable())
}

/// 列出本机可用的编码器（只保留白名单里关心的几个）。
pub fn ffmpeg_encoders() -> Vec<String> {
    let mut cmd = Command::new(ffmpeg_executable());
    cmd.args(["-hide_banner", "-encoders"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    suppress_console(&mut cmd);
    let Ok(output) = cmd.output() else {
        return Vec::new();
    };
    if !output.status.success() {
        return Vec::new();
    }
    let text = String::from_utf8_lossy(&output.stdout);
    let mut found: Vec<String> = Vec::new();
    for line in text.lines() {
        let mut parts = line.split_whitespace();
        let flags = parts.next().unwrap_or("");
        let name = parts.next().unwrap_or("");
        if !flags.starts_with('V') && !flags.starts_with('A') && !flags.starts_with('S') {
            continue;
        }
        if REQUIRED_ENCODERS.contains(&name) || OPTIONAL_ENCODERS.contains(&name) {
            if !found.iter().any(|item| item == name) {
                found.push(name.to_string());
            }
        }
    }
    found
}

/// 汇总环境能力：ffmpeg/ffprobe、必需编码器、回收站支持、并发范围与规则版本。
pub fn detect_capabilities(trash_supported: bool, trash_reason: &str) -> Capabilities {
    let ffmpeg_path = ffmpeg_executable();
    let ffprobe_path = ffprobe_executable();
    let version = ffmpeg_version();
    let probe_version = ffprobe_version();
    let ffmpeg_available = !version.is_empty();
    let ffprobe_available = !probe_version.is_empty();
    let encoders = ffmpeg_encoders();
    let missing: Vec<String> = REQUIRED_ENCODERS
        .iter()
        .filter(|name| !encoders.iter().any(|item| item == *name))
        .map(|name| name.to_string())
        .collect();
    let mut problems: Vec<String> = Vec::new();
    if !ffmpeg_available {
        problems.push("未找到可用的 ffmpeg".to_string());
    }
    if !ffprobe_available {
        problems.push("未找到可用的 ffprobe".to_string());
    }
    if !missing.is_empty() {
        problems.push(format!("缺少必需编码器: {}", missing.join(", ")));
    }
    if !trash_supported {
        problems.push(format!("当前平台不支持回收站: {}", trash_reason));
    }
    Capabilities {
        // 编码与探测任一缺失都不能启动；分项状态单独上报给客户端展示。
        available: ffmpeg_available && ffprobe_available && missing.is_empty(),
        ffmpeg_available,
        ffprobe_available,
        ffmpeg_path,
        ffprobe_path,
        ffmpeg_version: version,
        ffprobe_version: probe_version,
        encoders,
        missing_encoders: missing,
        trash_supported,
        trash_reason: trash_reason.to_string(),
        concurrency_min: 1,
        concurrency_max: MAX_CONCURRENCY,
        rules_version: COMPRESSION_RULES_VERSION,
        schema_version: crate::store::SCHEMA_VERSION,
        source_policies: [
            SourcePolicy::Keep,
            SourcePolicy::DeletePermanent,
            SourcePolicy::ConfirmAfterBatch,
            SourcePolicy::DeleteIfOver5Percent,
            SourcePolicy::Trash,
        ]
        .iter()
        .map(|policy| policy.as_str().to_string())
        .collect(),
        presets: [Preset::Quality, Preset::Speed, Preset::Small, Preset::AudioFirst]
            .iter()
            .map(|preset| preset.as_str().to_string())
            .collect(),
        problem: problems.join("；"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = r#"{
        "streams": [
            {"index":0,"codec_type":"video","codec_name":"h264","profile":"High","width":1920,"height":1080,
             "pix_fmt":"yuv420p","bit_rate":"5000000","avg_frame_rate":"30000/1001","duration":"10.5",
             "disposition":{"attached_pic":0}},
            {"index":1,"codec_type":"audio","codec_name":"aac","channels":2,"channel_layout":"stereo",
             "sample_rate":"48000","bit_rate":"192000","duration":"10.5"},
            {"index":2,"codec_type":"video","codec_name":"mjpeg","width":600,"height":600,
             "disposition":{"attached_pic":1}},
            {"index":3,"codec_type":"subtitle","codec_name":"subrip"}
        ],
        "format": {"format_name":"mov,mp4,m4a","duration":"10.5","size":"1000000","bit_rate":"800000"},
        "chapters": [{}, {}]
    }"#;

    #[test]
    fn capabilities_wire_reports_independent_ffmpeg_and_ffprobe_state() {
        let value = serde_json::to_value(Capabilities::default()).unwrap();
        let object = value.as_object().unwrap();
        for key in [
            "ffmpegAvailable",
            "ffprobeAvailable",
            "ffmpegVersion",
            "ffprobeVersion",
        ] {
            assert!(object.contains_key(key), "能力响应缺少 {key}");
        }
    }

    #[test]
    fn parse_probe_keeps_cover_out_of_video_streams() {
        let probe = parse_probe_json(SAMPLE).unwrap();
        assert_eq!(probe.video_streams.len(), 1);
        assert_eq!(probe.primary_video.as_ref().unwrap().codec_name, "h264");
        assert_eq!(probe.audio_streams.len(), 1);
        assert_eq!(probe.subtitle_streams.len(), 1);
        assert_eq!(probe.chapter_count, 2);
        assert_eq!(probe.duration_ms, 10500);
        assert_eq!(probe.kind(), MediaKind::Video);
        assert!(!probe.hdr);
    }

    #[test]
    fn classify_respects_media_selection() {
        let probe = parse_probe_json(SAMPLE).unwrap();
        assert_eq!(classify(&probe, true, true), MediaKind::Video);
        // 只选了音频：视频文件不当成音频处理
        assert_eq!(classify(&probe, true, false), MediaKind::Ignored);
        // 只有封面图的文件不能被当作视频
        let cover_only = parse_probe_json(
            r#"{"streams":[{"index":0,"codec_type":"video","codec_name":"mjpeg",
                "disposition":{"attached_pic":1}}],"format":{"format_name":"mp3"}}"#,
        )
        .unwrap();
        assert_eq!(cover_only.kind(), MediaKind::Ignored);
    }

    #[test]
    fn audio_only_and_hdr_detection() {
        let probe = parse_probe_json(
            r#"{"streams":[
                {"index":0,"codec_type":"video","codec_name":"hevc","pix_fmt":"yuv420p10le",
                 "color_transfer":"smpte2084","color_primaries":"bt2020","width":3840,"height":2160},
                {"index":1,"codec_type":"audio","codec_name":"flac","channels":6}
            ],"format":{"format_name":"matroska,webm","duration":"60"}}"#,
        )
        .unwrap();
        assert!(probe.hdr);
        assert_eq!(probe.kind(), MediaKind::Video);
    }

    #[test]
    fn tolerates_string_numbers_and_missing_fields() {
        let probe = parse_probe_json(r#"{"streams":[],"format":{}}"#).unwrap();
        assert_eq!(probe.duration_ms, 0);
        assert_eq!(probe.kind(), MediaKind::Ignored);
    }
}
