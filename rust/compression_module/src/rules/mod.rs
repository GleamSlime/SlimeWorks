//! 参数决策：把「预设 + 目录级尺寸/码率选项 + 源媒体特征」翻译成白名单 FFmpeg 参数。
//!
//! 硬约束（PRD §4.4）：
//! - 默认不改变分辨率、视频码率、帧率、宽高比、旋转方向和声道数；
//! - 只有勾选目录级「调整尺寸/视频码率」后才出现对应参数；
//! - 预设只能映射到本文件白名单里的参数，禁止把用户字符串拼进命令行；
//! - 输出容器优先沿用源容器，容器不支持时改 MKV（视频）或 M4A/FLAC/Ogg（音频），
//!   实际扩展名必须与封装一致。
//!
//! 实际 CRF/preset 是 PRD 的初始基线，校准入口见 `src/bin/compression_calibrate.rs`。

use crate::fingerprint;
use crate::types::{
    CompressionPlan, DirectoryConfig, MediaKind, MediaProbe, Preset, COMPRESSION_RULES_VERSION,
};
use std::path::Path;

/// 已探测到的本机 FFmpeg 能力（版本 + 编码器），参与规则指纹。
#[derive(Debug, Clone, Default)]
pub struct FfmpegIdentity {
    pub version: String,
    pub encoders: Vec<String>,
}

impl FfmpegIdentity {
    pub fn has_encoder(&self, name: &str) -> bool {
        self.encoders.iter().any(|item| item == name)
    }
}

/// 成品容器（决定扩展名与 muxer）。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Container {
    Mp4,
    Mkv,
    M4a,
    Flac,
    Mp3,
    Ogg,
}

impl Container {
    pub fn extension(self) -> &'static str {
        match self {
            Container::Mp4 => "mp4",
            Container::Mkv => "mkv",
            Container::M4a => "m4a",
            Container::Flac => "flac",
            Container::Mp3 => "mp3",
            Container::Ogg => "ogg",
        }
    }

    pub fn muxer(self) -> &'static str {
        match self {
            Container::Mp4 => "mp4",
            Container::Mkv => "matroska",
            Container::M4a => "ipod",
            Container::Flac => "flac",
            Container::Mp3 => "mp3",
            Container::Ogg => "ogg",
        }
    }

    fn supports_audio_copy(self, codec: &str) -> bool {
        match self {
            Container::Mp4 | Container::M4a => {
                matches!(codec, "aac" | "mp3" | "alac" | "ac3" | "eac3")
            }
            Container::Mkv => matches!(
                codec,
                "aac"
                    | "mp3"
                    | "ac3"
                    | "eac3"
                    | "dts"
                    | "flac"
                    | "opus"
                    | "vorbis"
                    | "truehd"
                    | "alac"
            ) || codec.starts_with("pcm_"),
            Container::Ogg => matches!(codec, "opus" | "vorbis"),
            Container::Flac => codec == "flac",
            Container::Mp3 => codec == "mp3",
        }
    }
}

/// 源容器族：只用于保守地沿用容器，最终仍以流信息为准。
fn source_family(ext: &str) -> &'static str {
    match ext {
        "mp4" | "m4v" | "mov" | "3gp" => "mp4",
        "mkv" => "mkv",
        "webm" => "webm",
        "avi" => "avi",
        "ts" | "m2ts" | "mts" => "ts",
        "flv" => "flv",
        "wmv" => "wmv",
        "mpg" | "mpeg" => "mpeg",
        "mp3" => "mp3",
        "m4a" | "aac" | "alac" => "m4a",
        "flac" => "flac",
        "wav" | "aif" | "aiff" | "ape" | "wma" => "pcm",
        "ogg" | "oga" | "opus" => "ogg",
        _ => "other",
    }
}

fn is_lossless_audio(codec: &str) -> bool {
    codec == "flac"
        || codec == "alac"
        || codec == "ape"
        || codec == "wavpack"
        || codec == "truehd"
        || codec.starts_with("pcm_")
}

fn audio_bitrate_for(preset: Preset, channels: i64) -> &'static str {
    match preset {
        Preset::Quality | Preset::AudioFirst => {
            if channels > 6 {
                "320k"
            } else if channels > 2 {
                "256k"
            } else {
                "192k"
            }
        }
        Preset::Speed => {
            if channels > 2 {
                "192k"
            } else {
                "160k"
            }
        }
        Preset::Small => {
            if channels > 2 {
                "160k"
            } else {
                "128k"
            }
        }
    }
}

/// 规则决策的输入。
pub struct PlanInput<'a> {
    pub probe: &'a MediaProbe,
    pub config: &'a DirectoryConfig,
    pub source_path: &'a Path,
    pub ffmpeg: &'a FfmpegIdentity,
}

/// 生成压缩计划。`skip_reason` 非空时调用方必须跳过并保留源文件。
pub fn build_plan(input: PlanInput<'_>) -> CompressionPlan {
    let probe = input.probe;
    let config = input.config;
    let preset = config.preset;
    let mut plan = CompressionPlan {
        preset: preset.as_str().to_string(),
        ..Default::default()
    };

    // 多视频流无法可靠映射，标记暂不支持（不能静默丢轨）。
    if probe.video_streams.len() > 1 {
        plan.skip_reason = "暂不支持多视频流文件（避免静默丢轨）".to_string();
        return plan;
    }

    let kind = probe.kind();
    if kind == MediaKind::Ignored {
        plan.skip_reason = "未发现可处理的音频或视频流".to_string();
        return plan;
    }
    if kind == MediaKind::Video && !config.include_video {
        plan.skip_reason = "该目录未选择处理视频".to_string();
        return plan;
    }
    if kind == MediaKind::Audio && !config.include_audio {
        plan.skip_reason = "该目录未选择处理音频".to_string();
        return plan;
    }

    if kind == MediaKind::Audio {
        build_audio_plan(&input, &mut plan)
    } else {
        build_video_plan(&input, &mut plan)
    }
}

fn build_audio_plan(input: &PlanInput<'_>, plan: &mut CompressionPlan) -> CompressionPlan {
    let probe = input.probe;
    let preset = input.config.preset;
    let source_codec = probe
        .primary_audio()
        .map(|stream| stream.codec_name.clone())
        .unwrap_or_default();
    let channels = probe.primary_audio().map(|s| s.channels).unwrap_or(2);
    let source_ext = crate::paths::extension_lower(input.source_path);
    let family = source_family(&source_ext);
    let lossless = is_lossless_audio(&source_codec);

    // 保音质：有损源不再二次有损编码；已是 FLAC 的无损源重复编码无收益。
    if preset == Preset::AudioFirst {
        if !lossless {
            plan.skip_reason = "保音质：有损音源不再二次有损编码".to_string();
            return plan.clone();
        }
        if source_codec == "flac" {
            plan.skip_reason = "保音质：已是 FLAC 无损编码，无需重复压缩".to_string();
            return plan.clone();
        }
    }
    // 质量优先对已经无损/高兼容的有损源不重复转码，避免无收益产物。
    if preset == Preset::Quality && !lossless {
        plan.skip_reason = "质量优先：已有损编码不再二次有损转码".to_string();
        return plan.clone();
    }
    if preset != Preset::Small && preset != Preset::Speed && source_codec == "flac" {
        plan.skip_reason = "已是 FLAC 无损编码，无需重复压缩".to_string();
        return plan.clone();
    }

    // 选择目标容器与编码器
    let (container, codec, bitrate) = if lossless {
        (Container::Flac, "flac", "")
    } else if preset == Preset::Small {
        if input.ffmpeg.has_encoder("libopus") {
            (Container::Ogg, "libopus", "96k")
        } else {
            (Container::M4a, "aac", "128k")
        }
    } else {
        (Container::M4a, "aac", audio_bitrate_for(preset, channels))
    };
    // 源本身就是 AAC 且目标也是 AAC 时，直接按目标码率重编码仍可能有收益；
    // 但若预设要求「跟随预设」且源码率低于目标，则复制更安全（不放大）。
    let source_bitrate = probe.primary_audio().map(|s| s.bit_rate).unwrap_or(0);
    let target_bitrate = parse_bitrate(bitrate);
    let copy_audio = !lossless
        && container == Container::M4a
        && source_codec == "aac"
        && source_bitrate > 0
        && target_bitrate > 0
        && source_bitrate <= target_bitrate;
    let (container, codec) = if copy_audio {
        (Container::M4a, "copy")
    } else {
        (container, codec)
    };
    let has_extra_tracks = !probe.subtitle_streams.is_empty()
        || !probe.attachment_streams.is_empty()
        || !probe.data_streams.is_empty();
    // 封面在 MP4/M4A 中可以 attached_pic 保留；OGG/FLAC 等容器不能直接套用时，
    // 改用 MKV，绝不把 -vn 当成“保留元数据”。有字幕/附件/数据流时同样走 MKV。
    let (container, codec, bitrate) = if !probe.cover_streams.is_empty() || has_extra_tracks {
        match container {
            Container::M4a if !has_extra_tracks => (container, codec, bitrate),
            Container::Mkv => (container, codec, bitrate),
            Container::Flac => (Container::Mkv, codec, bitrate),
            Container::Ogg if has_extra_tracks => (Container::Mkv, codec, bitrate),
            Container::Ogg => (Container::M4a, "aac", "128k"),
            _ if has_extra_tracks => (Container::Mkv, codec, bitrate),
            _ => (Container::M4a, codec, bitrate),
        }
    } else {
        (container, codec, bitrate)
    };
    // 源扩展名与容器一致时沿用（例如 mp3→mp3 复制没有收益，已在上面跳过）
    let container = if family == "mp3" && codec == "copy" && probe.cover_streams.is_empty() {
        Container::Mp3
    } else {
        container
    };

    plan.container = container.extension().to_string();
    plan.output_extension = container.extension().to_string();
    plan.audio_codec = codec.to_string();
    plan.video_codec = "none".to_string();

    let mut args: Vec<String> = base_args(input.source_path);
    args.push("-map".into());
    args.push("0:a?".into());
    if !probe.cover_streams.is_empty() && matches!(container, Container::M4a | Container::Mp4) {
        for cover in &probe.cover_streams {
            args.push("-map".into());
            args.push(format!("0:{}", cover.index));
        }
    }
    if container == Container::Mkv {
        if !probe.cover_streams.is_empty() {
            args.push("-map".into());
            args.push("0:v?".into());
        }
        if !probe.subtitle_streams.is_empty() {
            args.push("-map".into());
            args.push("0:s?".into());
        }
        if !probe.attachment_streams.is_empty() {
            args.push("-map".into());
            args.push("0:t?".into());
        }
        if !probe.data_streams.is_empty() {
            args.push("-map".into());
            args.push("0:d?".into());
        }
    }
    if probe.cover_streams.is_empty() {
        args.push("-vn".into());
    }
    if probe.subtitle_streams.is_empty() || container != Container::Mkv {
        args.push("-sn".into());
    }
    if probe.data_streams.is_empty() || container != Container::Mkv {
        args.push("-dn".into());
    }
    args.push("-map_metadata".into());
    args.push("0".into());
    args.push("-map_chapters".into());
    args.push("0".into());
    if !probe.cover_streams.is_empty() {
        args.push("-c:v".into());
        args.push("copy".into());
        args.push("-disposition:v:0".into());
        args.push("attached_pic".into());
    }
    if !probe.subtitle_streams.is_empty() && container == Container::Mkv {
        args.push("-c:s".into());
        args.push("copy".into());
    }
    if !probe.attachment_streams.is_empty() && container == Container::Mkv {
        args.push("-c:t".into());
        args.push("copy".into());
    }
    if !probe.data_streams.is_empty() && container == Container::Mkv {
        args.push("-c:d".into());
        args.push("copy".into());
    }
    if codec == "copy" {
        args.push("-c:a".into());
        args.push("copy".into());
    } else {
        args.push("-c:a".into());
        args.push(codec.to_string());
        if !bitrate.is_empty() {
            args.push("-b:a".into());
            args.push(bitrate.to_string());
        }
    }
    args.push("-f".into());
    args.push(container.muxer().into());
    plan.args = args;

    let canonical = vec![
        format!("v=none"),
        format!("a={}:{}", codec, bitrate),
        format!("container={}", container.extension()),
        format!("preset={}", preset.as_str()),
        format!("audio={}", probe.audio_streams.len()),
        format!("covers={}", probe.cover_streams.len()),
        format!("subs={}", probe.subtitle_streams.len()),
        format!("attachments={}", probe.attachment_streams.len()),
        format!("data={}", probe.data_streams.len()),
        format!("chapters={}", probe.chapter_count),
        format!("rules={}", COMPRESSION_RULES_VERSION),
    ];
    plan.rule_fingerprint = fingerprint::rule_fingerprint(
        &canonical,
        container.extension(),
        &input.ffmpeg.version,
        &input.ffmpeg.encoders,
    );
    plan.params_json = params_json(plan, "", "");
    plan.clone()
}

fn build_video_plan(input: &PlanInput<'_>, plan: &mut CompressionPlan) -> CompressionPlan {
    let probe = input.probe;
    let config = input.config;
    let preset = config.preset;
    let Some(video) = probe.primary_video.as_ref() else {
        plan.skip_reason = "未发现视频流".to_string();
        return plan.clone();
    };
    let source_codec = video.codec_name.clone();
    let source_ext = crate::paths::extension_lower(input.source_path);
    let family = source_family(&source_ext);
    let pix_fmt = video.pix_fmt.clone();
    let is_10bit = pix_fmt.contains("10le") || pix_fmt.contains("12le");
    let source_efficient = matches!(source_codec.as_str(), "h264" | "hevc" | "av1" | "vp9");

    let max_long_edge = config.effective_max_long_edge();
    let bitrate_target = config.effective_video_bitrate();
    let wants_resize = max_long_edge > 0 && needs_scale(video.width, video.height, max_long_edge);
    let scale_filter = if wants_resize {
        scale_filter(video.width, video.height, max_long_edge)
    } else {
        String::new()
    };

    // 视频编码器决策
    let mut video_codec = "copy".to_string();
    let mut encoder_args: Vec<String> = Vec::new();
    let force_encode = wants_resize || bitrate_target > 0;
    match preset {
        Preset::Quality | Preset::AudioFirst => {
            if !source_efficient || force_encode {
                video_codec = "libx264".to_string();
                if bitrate_target > 0 {
                    encoder_args = bitrate_args("libx264", bitrate_target);
                } else {
                    encoder_args = vec![
                        "-crf".into(),
                        "18".into(),
                        "-preset".into(),
                        "slow".into(),
                    ];
                }
            }
        }
        Preset::Speed => {
            video_codec = "libx264".to_string();
            if bitrate_target > 0 {
                encoder_args = bitrate_args("libx264", bitrate_target);
            } else {
                encoder_args = vec![
                    "-crf".into(),
                    "23".into(),
                    "-preset".into(),
                    "veryfast".into(),
                ];
            }
        }
        Preset::Small => {
            if source_codec == "av1" && !force_encode {
                // AV1 源默认不重复编码
                video_codec = "copy".to_string();
            } else if input.ffmpeg.has_encoder("libx265") {
                video_codec = "libx265".to_string();
                if bitrate_target > 0 {
                    encoder_args = bitrate_args("libx265", bitrate_target);
                } else {
                    encoder_args = vec![
                        "-crf".into(),
                        "28".into(),
                        "-preset".into(),
                        "medium".into(),
                    ];
                }
                if is_10bit {
                    encoder_args.push("-pix_fmt".into());
                    encoder_args.push("yuv420p10le".into());
                }
            } else {
                // 没有 libx265 时退回 x264，不能静默失败
                video_codec = "libx264".to_string();
                if bitrate_target > 0 {
                    encoder_args = bitrate_args("libx264", bitrate_target);
                } else {
                    encoder_args = vec![
                        "-crf".into(),
                        "26".into(),
                        "-preset".into(),
                        "medium".into(),
                    ];
                }
            }
        }
    }

    // 容器：字幕/附件/数据流或无法安全封装的编码一律改 MKV
    let has_extra_tracks = !probe.subtitle_streams.is_empty()
        || !probe.attachment_streams.is_empty()
        || !probe.data_streams.is_empty()
        || !probe.cover_streams.is_empty();
    let container = decide_video_container(
        family,
        &source_codec,
        video_codec.as_str(),
        has_extra_tracks,
    );

    plan.video_codec = video_codec.clone();
    plan.scale_filter = scale_filter.clone();
    plan.container = container.extension().to_string();
    plan.output_extension = container.extension().to_string();

    // 音频：可兼容时复制，否则按预设码率重编码；声道数不变。
    let audio_stream = probe.primary_audio();
    let (audio_codec, audio_bitrate) = match (preset, audio_stream) {
        (_, None) => ("none".to_string(), ""),
        (Preset::AudioFirst, Some(stream)) => {
            if is_lossless_audio(&stream.codec_name) && stream.codec_name != "flac" {
                // PCM/ALAC 等无损源转 FLAC（仍需容器支持）
                ("flac".to_string(), "")
            } else if container.supports_audio_copy(&stream.codec_name) {
                ("copy".to_string(), "")
            } else if stream.codec_name == "flac" {
                ("flac".to_string(), "")
            } else {
                ("aac".to_string(), audio_bitrate_for(preset, stream.channels))
            }
        }
        (_, Some(stream)) => {
            if container.supports_audio_copy(&stream.codec_name)
                && audio_copy_is_safe(preset, &stream.codec_name)
            {
                ("copy".to_string(), "")
            } else if preset == Preset::Small && input.ffmpeg.has_encoder("libopus") {
                ("libopus".to_string(), "96k")
            } else {
                ("aac".to_string(), audio_bitrate_for(preset, stream.channels))
            }
        }
    };
    // FLAC 音频无法进 MP4：改 MKV，否则重新编码
    let (container, audio_codec) = if audio_codec == "flac" && container == Container::Mp4 {
        (Container::Mkv, "flac".to_string())
    } else {
        (container, audio_codec)
    };
    plan.container = container.extension().to_string();
    plan.output_extension = container.extension().to_string();
    plan.audio_codec = audio_codec.to_string();

    // 参数数组
    let mut args: Vec<String> = base_args(input.source_path);
    args.push("-map".into());
    // 不能用 0:v:0：部分文件的封面 attached_pic 排在主视频之前。
    args.push(format!("0:{}", video.index));
    for cover in &probe.cover_streams {
        args.push("-map".into());
        args.push(format!("0:{}", cover.index));
    }
    if audio_stream.is_some() {
        args.push("-map".into());
        args.push("0:a?".into());
    }
    if !probe.subtitle_streams.is_empty() {
        args.push("-map".into());
        args.push("0:s?".into());
    }
    if container == Container::Mkv {
        if !probe.attachment_streams.is_empty() {
            args.push("-map".into());
            args.push("0:t?".into());
        }
        if !probe.data_streams.is_empty() {
            args.push("-map".into());
            args.push("0:d?".into());
        }
    }
    args.push("-map_metadata".into());
    args.push("0".into());
    args.push("-map_chapters".into());
    args.push("0".into());
    if !probe.cover_streams.is_empty() {
        args.push("-c:v".into());
        args.push("copy".into());
    }
    args.push("-c:v:0".into());
    args.push(video_codec.clone());
    if !probe.cover_streams.is_empty() {
        args.push("-disposition:v:1".into());
        args.push("attached_pic".into());
    }
    args.extend(encoder_args.iter().cloned());
    if !scale_filter.is_empty() {
        args.push("-filter:v:0".into());
        args.push(scale_filter.clone());
    }
    // HDR 色彩信息：只在重编码时显式保留，避免发灰
    if video_codec != "copy" {
        push_color_args(&mut args, video);
    }
    if audio_codec != "none" {
        args.push("-c:a".into());
        args.push(audio_codec.clone());
        if audio_codec != "copy" && !audio_bitrate.is_empty() {
            args.push("-b:a".into());
            args.push(audio_bitrate.to_string());
        }
    }
    if !probe.subtitle_streams.is_empty() {
        args.push("-c:s".into());
        args.push("copy".into());
    }
    if container == Container::Mkv {
        args.push("-c:t".into());
        args.push("copy".into());
        if !probe.data_streams.is_empty() {
            args.push("-c:d".into());
            args.push("copy".into());
        }
    }
    if container == Container::Mp4 {
        args.push("-movflags".into());
        args.push("+faststart".into());
    }
    args.push("-f".into());
    args.push(container.muxer().into());
    plan.args = args;

    let canonical = vec![
        format!("v={}", plan.video_codec),
        format!("vargs={}", canonical_encoder_args(&encoder_args)),
        format!("scale={}", if scale_filter.is_empty() { "orig" } else { "long-edge" }),
        if scale_filter.is_empty() {
            format!("max_long={}", video.width.max(video.height))
        } else {
            format!("max_long={}", max_long_edge)
        },
        format!("bitrate={}", bitrate_target),
        format!("a={}:{}", audio_codec, audio_bitrate),
        format!("container={}", container.extension()),
        format!("subs={}", probe.subtitle_streams.len()),
        format!("audio={}", probe.audio_streams.len()),
        format!("covers={}", probe.cover_streams.len()),
        format!("attachments={}", probe.attachment_streams.len()),
        format!("data={}", probe.data_streams.len()),
        format!("chapters={}", probe.chapter_count),
        format!("hdr={}", probe.hdr),
        format!("rules={}", COMPRESSION_RULES_VERSION),
    ];
    plan.rule_fingerprint = fingerprint::rule_fingerprint(
        &canonical,
        container.extension(),
        &input.ffmpeg.version,
        &input.ffmpeg.encoders,
    );
    plan.params_json = params_json(plan, &scale_filter, &bitrate_target.to_string());
    plan.clone()
}

/// 除「保音质」外，复制 AAC 音频没问题；Opus/Vorbis 进 MP4 会失败，由
/// `supports_audio_copy` 已经拦住。这里补充：文件小/速度优先希望更小体积时，
/// 若源音频码率很低也不必强行重编码，交给成品体积判断。
fn audio_copy_is_safe(preset: Preset, codec: &str) -> bool {
    match preset {
        Preset::AudioFirst => true,
        // 有损音频复制即可，避免无意义的二次有损
        _ => !matches!(codec, "pcm_s16le" | "pcm_s24le" | "pcm_s32le"),
    }
}

fn decide_video_container(
    family: &str,
    source_codec: &str,
    video_codec: &str,
    has_extra_tracks: bool,
) -> Container {
    if has_extra_tracks {
        return Container::Mkv;
    }
    let effective_codec = if video_codec == "copy" {
        source_codec
    } else {
        "h264"
    };
    match family {
        "mp4" => Container::Mp4,
        "mkv" => Container::Mkv,
        "webm" => {
            if effective_codec == "vp9" {
                Container::Mkv
            } else {
                Container::Mkv
            }
        }
        "ts" | "mpeg" => Container::Mp4,
        _ => {
            if matches!(effective_codec, "h264" | "hevc" | "av1") {
                Container::Mp4
            } else {
                Container::Mkv
            }
        }
    }
}

fn base_args(source: &Path) -> Vec<String> {
    vec![
        "-hide_banner".into(),
        "-nostdin".into(),
        "-y".into(),
        "-loglevel".into(),
        "error".into(),
        "-progress".into(),
        "pipe:1".into(),
        "-nostats".into(),
        "-i".into(),
        source.to_string_lossy().to_string(),
    ]
}

fn push_color_args(args: &mut Vec<String>, video: &crate::types::MediaStream) {
    // 只在源带明确色彩信息时透传，避免把 SDR 误标成 HDR
    if !video.color_primaries.is_empty() && video.color_primaries != "unknown" {
        args.push("-color_primaries".into());
        args.push(video.color_primaries.clone());
    }
    if !video.color_transfer.is_empty() && video.color_transfer != "unknown" {
        args.push("-color_trc".into());
        args.push(video.color_transfer.clone());
    }
    if !video.color_space.is_empty() && video.color_space != "unknown" {
        args.push("-colorspace".into());
        args.push(video.color_space.clone());
    }
}

fn bitrate_args(codec: &str, bitrate: i64) -> Vec<String> {
    let maxrate = (bitrate as f64 * 1.5).round() as i64;
    let bufsize = (bitrate as f64 * 2.0).round() as i64;
    let _ = codec;
    vec![
        "-b:v".into(),
        bitrate.to_string(),
        "-maxrate".into(),
        maxrate.to_string(),
        "-bufsize".into(),
        bufsize.to_string(),
    ]
}

fn parse_bitrate(raw: &str) -> i64 {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return 0;
    }
    let (digits, factor) = if let Some(value) = trimmed.strip_suffix('k') {
        (value, 1000)
    } else if let Some(value) = trimmed.strip_suffix('M') {
        (value, 1_000_000)
    } else {
        (trimmed, 1)
    };
    digits.parse::<i64>().map(|value| value * factor).unwrap_or(0)
}

/// 长边是否真的需要缩放（不放大）。
pub fn needs_scale(width: i64, height: i64, max_long_edge: u32) -> bool {
    if max_long_edge == 0 || width <= 0 || height <= 0 {
        return false;
    }
    width.max(height) > max_long_edge as i64
}

/// 等比缩放到长边上限；`-2` 保证另一条边是偶数。
pub fn scale_filter(width: i64, height: i64, max_long_edge: u32) -> String {
    if !needs_scale(width, height, max_long_edge) {
        return String::new();
    }
    if width >= height {
        format!("scale={}:-2", max_long_edge)
    } else {
        format!("scale=-2:{}", max_long_edge)
    }
}

fn canonical_encoder_args(args: &[String]) -> String {
    args.join(",")
}

fn params_json(plan: &CompressionPlan, scale: &str, bitrate: &str) -> String {
    serde_json::json!({
        "preset": plan.preset,
        "videoCodec": plan.video_codec,
        "audioCodec": plan.audio_codec,
        "container": plan.container,
        "scale": scale,
        "videoBitrateBps": bitrate.parse::<i64>().unwrap_or(0),
        "rulesVersion": COMPRESSION_RULES_VERSION,
    })
    .to_string()
}

#[cfg(test)]
mod tests;
