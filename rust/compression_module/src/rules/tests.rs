
    use super::*;
    use crate::types::{MediaStream, SourcePolicy};

    fn identity() -> FfmpegIdentity {
        FfmpegIdentity {
            version: "ffmpeg version 6.1".into(),
            encoders: vec![
                "libx264".into(),
                "libx265".into(),
                "aac".into(),
                "flac".into(),
                "libopus".into(),
            ],
        }
    }

    fn config(preset: Preset) -> DirectoryConfig {
        DirectoryConfig {
            path: "/media".into(),
            preset,
            include_audio: true,
            include_video: true,
            resize_enabled: false,
            max_long_edge: 0,
            video_bitrate_bps: 0,
            source_policy: SourcePolicy::Keep,
        }
    }

    fn video_probe(codec: &str, width: i64, height: i64) -> MediaProbe {
        let stream = MediaStream {
            index: 0,
            codec_type: "video".into(),
            codec_name: codec.into(),
            pix_fmt: "yuv420p".into(),
            width,
            height,
            bit_rate: 5_000_000,
            avg_frame_rate: "30000/1001".into(),
            duration_ms: 60_000,
            ..Default::default()
        };
        MediaProbe {
            format_name: "mov,mp4".into(),
            duration_ms: 60_000,
            size_bytes: 40_000_000,
            primary_video: Some(stream.clone()),
            video_streams: vec![stream],
            audio_streams: vec![MediaStream {
                index: 1,
                codec_type: "audio".into(),
                codec_name: "aac".into(),
                channels: 2,
                bit_rate: 192_000,
                duration_ms: 60_000,
                ..Default::default()
            }],
            ..Default::default()
        }
    }

    fn plan_for(preset: Preset, probe: &MediaProbe, source: &str) -> CompressionPlan {
        let identity = identity();
        let config = config(preset);
        build_plan(PlanInput {
            probe,
            config: &config,
            source_path: Path::new(source),
            ffmpeg: &identity,
        })
    }

    #[test]
    fn quality_copies_efficient_source_by_default() {
        let probe = video_probe("h264", 1920, 1080);
        let plan = plan_for(Preset::Quality, &probe, "/media/a.mp4");
        assert!(plan.skip_reason.is_empty());
        assert_eq!(plan.video_codec, "copy");
        assert_eq!(plan.audio_codec, "copy");
        assert_eq!(plan.output_extension, "mp4");
        assert!(plan.args.contains(&"+faststart".to_string()));
        // 默认不缩放、不变码率
        assert!(!plan.args.iter().any(|arg| arg == "-filter:v:0"));
        assert!(!plan.args.iter().any(|arg| arg == "-b:v"));
    }

    #[test]
    fn quality_reencodes_mpeg2_source() {
        let probe = video_probe("mpeg2video", 720, 576);
        let plan = plan_for(Preset::Quality, &probe, "/media/a.mpg");
        assert_eq!(plan.video_codec, "libx264");
        assert!(plan.args.windows(2).any(|w| w == ["-crf", "18"]));
        assert_eq!(plan.output_extension, "mp4");
    }

    #[test]
    fn speed_preset_uses_veryfast_crf23() {
        let probe = video_probe("h264", 1920, 1080);
        let plan = plan_for(Preset::Speed, &probe, "/media/a.mp4");
        assert_eq!(plan.video_codec, "libx264");
        assert!(plan.args.windows(2).any(|w| w == ["-crf", "23"]));
        assert!(plan.args.windows(2).any(|w| w == ["-preset", "veryfast"]));
    }

    #[test]
    fn small_preset_uses_x265_and_copies_av1() {
        let hevc = video_probe("hevc", 3840, 2160);
        let plan = plan_for(Preset::Small, &hevc, "/media/a.mkv");
        assert_eq!(plan.video_codec, "libx265");
        assert_eq!(plan.output_extension, "mkv");
        let av1 = video_probe("av1", 3840, 2160);
        let plan = plan_for(Preset::Small, &av1, "/media/a.mkv");
        assert_eq!(plan.video_codec, "copy");
    }

    #[test]
    fn resize_only_when_enabled_and_never_upscale() {
        let probe = video_probe("h264", 1920, 1080);
        let identity = identity();
        let mut config = config(Preset::Quality);
        config.resize_enabled = true;
        config.max_long_edge = 1280;
        let plan = build_plan(PlanInput {
            probe: &probe,
            config: &config,
            source_path: Path::new("/media/a.mp4"),
            ffmpeg: &identity,
        });
        // 指定尺寸后必须真正编码，不能 copy
        assert_eq!(plan.video_codec, "libx264");
        assert!(plan.args.windows(2).any(|w| w == ["-filter:v:0", "scale=1280:-2"]));

        // 目标比源大 → 不放大
        config.max_long_edge = 3840;
        let plan = build_plan(PlanInput {
            probe: &probe,
            config: &config,
            source_path: Path::new("/media/a.mp4"),
            ffmpeg: &identity,
        });
        assert!(!plan.args.iter().any(|arg| arg == "-filter:v:0"));
        assert_eq!(plan.video_codec, "copy");
    }

    #[test]
    fn bitrate_target_does_not_emit_crf() {
        let probe = video_probe("h264", 1920, 1080);
        let identity = identity();
        let mut config = config(Preset::Quality);
        config.resize_enabled = true;
        config.video_bitrate_bps = 3_000_000;
        let plan = build_plan(PlanInput {
            probe: &probe,
            config: &config,
            source_path: Path::new("/media/a.mp4"),
            ffmpeg: &identity,
        });
        assert!(plan.args.windows(2).any(|w| w == ["-b:v", "3000000"]));
        assert!(!plan.args.iter().any(|arg| arg == "-crf"));
        assert!(plan.args.iter().any(|arg| arg == "-maxrate"));
    }

    #[test]
    fn audio_first_skips_lossy_audio_only() {
        let probe = MediaProbe {
            format_name: "mp3".into(),
            duration_ms: 1000,
            audio_streams: vec![MediaStream {
                index: 0,
                codec_type: "audio".into(),
                codec_name: "mp3".into(),
                channels: 2,
                bit_rate: 320_000,
                ..Default::default()
            }],
            ..Default::default()
        };
        let plan = plan_for(Preset::AudioFirst, &probe, "/media/a.mp3");
        assert!(plan.skip_reason.contains("有损"));

        // WAV 可以无损转 FLAC
        let wav = MediaProbe {
            format_name: "wav".into(),
            duration_ms: 1000,
            audio_streams: vec![MediaStream {
                index: 0,
                codec_type: "audio".into(),
                codec_name: "pcm_s16le".into(),
                channels: 2,
                ..Default::default()
            }],
            ..Default::default()
        };
        let plan = plan_for(Preset::AudioFirst, &wav, "/media/a.wav");
        assert!(plan.skip_reason.is_empty());
        assert_eq!(plan.audio_codec, "flac");
        assert_eq!(plan.output_extension, "flac");
    }

    #[test]
    fn small_preset_audio_only_prefers_opus_when_available() {
        let probe = MediaProbe {
            format_name: "mp3".into(),
            duration_ms: 1000,
            audio_streams: vec![MediaStream {
                index: 0,
                codec_type: "audio".into(),
                codec_name: "mp3".into(),
                channels: 2,
                bit_rate: 320_000,
                ..Default::default()
            }],
            ..Default::default()
        };
        let plan = plan_for(Preset::Small, &probe, "/media/a.mp3");
        assert_eq!(plan.audio_codec, "libopus");
        assert_eq!(plan.output_extension, "ogg");
    }

    #[test]
    fn multi_video_stream_is_skipped() {
        let mut probe = video_probe("h264", 1920, 1080);
        probe.video_streams.push(probe.video_streams[0].clone());
        let plan = plan_for(Preset::Quality, &probe, "/media/a.mp4");
        assert!(plan.skip_reason.contains("多视频流"));
    }

    #[test]
    fn subtitles_force_mkv_container() {
        let mut probe = video_probe("h264", 1920, 1080);
        probe.subtitle_streams.push(MediaStream {
            index: 2,
            codec_type: "subtitle".into(),
            codec_name: "subrip".into(),
            ..Default::default()
        });
        let plan = plan_for(Preset::Quality, &probe, "/media/a.mp4");
        assert_eq!(plan.output_extension, "mkv");
        assert!(plan.args.windows(2).any(|w| w == ["-c:s", "copy"]));
    }

    #[test]
    fn rule_fingerprint_changes_with_params_but_not_policy() {
        let probe = video_probe("h264", 1920, 1080);
        let quality = plan_for(Preset::Quality, &probe, "/media/a.mp4");
        let speed = plan_for(Preset::Speed, &probe, "/media/a.mp4");
        assert_ne!(quality.rule_fingerprint, speed.rule_fingerprint);
        // 仅删除策略变化不参与规则指纹
        let identity = identity();
        let mut config = config(Preset::Quality);
        config.source_policy = SourcePolicy::DeletePermanent;
        let same = build_plan(PlanInput {
            probe: &probe,
            config: &config,
            source_path: Path::new("/media/a.mp4"),
            ffmpeg: &identity,
        });
        assert_eq!(quality.rule_fingerprint, same.rule_fingerprint);
        // 尺寸变化 → 规则变化
        config.resize_enabled = true;
        config.max_long_edge = 1280;
        let resized = build_plan(PlanInput {
            probe: &probe,
            config: &config,
            source_path: Path::new("/media/a.mp4"),
            ffmpeg: &identity,
        });
        assert_ne!(quality.rule_fingerprint, resized.rule_fingerprint);
    }

    #[test]
    fn vertical_video_scales_by_height() {
        assert_eq!(scale_filter(1080, 1920, 1280), "scale=-2:1280");
        assert_eq!(scale_filter(1920, 1080, 1280), "scale=1280:-2");
        assert_eq!(scale_filter(720, 576, 1280), "");
        assert!(needs_scale(1920, 1080, 1280));
        assert!(!needs_scale(1920, 1080, 0));
    }

    #[test]
    fn audio_only_plan_never_maps_video() {
        let probe = MediaProbe {
            format_name: "wav".into(),
            duration_ms: 1000,
            audio_streams: vec![MediaStream {
                index: 0,
                codec_type: "audio".into(),
                codec_name: "pcm_s24le".into(),
                channels: 6,
                ..Default::default()
            }],
            ..Default::default()
        };
        let plan = plan_for(Preset::Quality, &probe, "/media/a.wav");
        assert_eq!(plan.output_extension, "flac");
        assert!(plan.args.iter().any(|arg| arg == "-vn"));
        assert!(!plan.args.iter().any(|arg| arg == "0:v:0"));
    }

    #[test]
    fn cover_uses_real_stream_index_and_is_not_counted_as_main_video() {
        let cover = MediaStream {
            index: 0,
            codec_type: "video".into(),
            codec_name: "mjpeg".into(),
            attached_pic: true,
            ..Default::default()
        };
        let audio = MediaStream {
            index: 1,
            codec_type: "audio".into(),
            codec_name: "aac".into(),
            channels: 2,
            bit_rate: 128_000,
            ..Default::default()
        };
        let probe = MediaProbe {
            format_name: "mov,mp4,m4a".into(),
            duration_ms: 10_000,
            audio_streams: vec![audio],
            cover_streams: vec![cover.clone()],
            ..Default::default()
        };
        let plan = plan_for(Preset::Speed, &probe, "/media/a.m4a");
        assert_eq!(plan.output_extension, "m4a");
        assert!(plan.args.windows(2).any(|w| w == ["-map", "0:0"]));
        assert!(plan.args.windows(2).any(|w| w == ["-c:v", "copy"]));
        assert!(!plan.args.iter().any(|arg| arg == "-vn"));

        let mut video = video_probe("mpeg2video", 640, 480);
        video.primary_video.as_mut().unwrap().index = 2;
        video.video_streams[0].index = 2;
        video.cover_streams = vec![cover];
        let plan = plan_for(Preset::Quality, &video, "/media/a.mp4");
        assert_eq!(plan.output_extension, "mkv");
        assert!(plan.args.windows(2).any(|w| w == ["-map", "0:2"]));
        assert!(plan.args.windows(2).any(|w| w == ["-c:v:0", "libx264"]));
    }
