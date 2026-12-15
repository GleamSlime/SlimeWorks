//! 参数校准入口（本机执行，云端 CI 不需要真实样本）。
//!
//! PRD §4.4 要求最终 CRF/preset/音频码率必须用代表性样本校准，且**不得修改样本来源目录**。
//! 本工具只读取 `--root`，把截取的样本、成品与报告都写到 `--out`（默认系统临时目录）：
//!
//! ```bash
//! cargo run -p compression_module --bin compression_calibrate -- \
//!     --root "$SLIME_MEDIA_TEST_ROOT" --preset quality --preset speed \
//!     --sample-seconds 60 --out /tmp/compression-calibration
//! ```
//!
//! 输出为 TSV（文件、预设、源体积、成品体积、节省率、视频/音频码率、耗时、SSIM），
//! 可直接重定向到文件作为调参报告。SSIM/VMAF 需要本机 ffmpeg 带对应滤镜。

use compression_module::pipeline;
use compression_module::probe;
use compression_module::process;
use compression_module::rules::{build_plan, FfmpegIdentity, PlanInput};
use compression_module::types::{DirectoryConfig, Preset, SourcePolicy};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::AtomicBool;
use std::sync::Mutex;
use std::time::Instant;

struct Options {
    root: PathBuf,
    out: PathBuf,
    presets: Vec<Preset>,
    sample_seconds: u32,
    limit: usize,
    ssim: bool,
    vmaf: bool,
}

fn main() {
    let options = match parse_args(std::env::args().skip(1).collect()) {
        Ok(options) => options,
        Err(err) => {
            eprintln!("参数错误: {err}");
            eprintln!(
                "用法: compression_calibrate --root <目录> [--out <目录>] \
                 [--preset quality|speed|small|audio_first] [--sample-seconds 60] \
                 [--limit 20] [--ssim] [--vmaf]"
            );
            std::process::exit(2);
        }
    };
    if !options.root.is_dir() {
        eprintln!("样本目录不存在: {}", options.root.display());
        std::process::exit(2);
    }
    std::fs::create_dir_all(&options.out).expect("创建输出目录失败");
    let identity = FfmpegIdentity {
        version: probe::ffmpeg_version(),
        encoders: probe::ffmpeg_encoders(),
    };
    println!(
        "# ffmpeg: {}\n# encoders: {}\n# root: {}\n# out: {}",
        identity.version,
        identity.encoders.join(","),
        options.root.display(),
        options.out.display()
    );
    println!(
        "file\tpreset\tsource_bytes\toutput_bytes\tsavings\tvideo_kbps\taudio_kbps\telapsed_ms\tssim\tvmaf\tnote"
    );
    let files = collect_media(&options.root, options.limit);
    for (index, file) in files.iter().enumerate() {
        let sample = match make_sample(file, &options.out, index, options.sample_seconds) {
            Ok(Some(path)) => path,
            Ok(None) => file.clone(),
            Err(err) => {
                eprintln!("# 截取样本失败 {}: {}", file.display(), err);
                continue;
            }
        };
        let Ok(source_probe) = probe::probe_media(&sample) else {
            eprintln!("# 无法探测，跳过: {}", sample.display());
            continue;
        };
        let source_size = std::fs::metadata(&sample).map(|m| m.len() as i64).unwrap_or(0);
        for preset in &options.presets {
            let config = DirectoryConfig {
                path: sample.to_string_lossy().to_string(),
                preset: *preset,
                include_audio: true,
                include_video: true,
                resize_enabled: false,
                max_long_edge: 0,
                video_bitrate_bps: 0,
                source_policy: SourcePolicy::Keep,
            };
            let plan = build_plan(PlanInput {
                probe: &source_probe,
                config: &config,
                source_path: &sample,
                ffmpeg: &identity,
            });
            if !plan.skip_reason.is_empty() {
                println!(
                    "{}\t{}\t{}\t0\t0\t0\t0\t0\t-\t{}",
                    file.display(),
                    preset.as_str(),
                    source_size,
                    plan.skip_reason
                );
                continue;
            }
            let output = options
                .out
                .join(format!("{}-{}.{}", index, preset.as_str(), plan.output_extension));
            let _ = std::fs::remove_file(&output);
            let mut args = plan.args.clone();
            args.push(output.to_string_lossy().to_string());
            let started = Instant::now();
            let cancel = AtomicBool::new(false);
            let pid_slot = Mutex::new(None);
            let outcome = process::run_ffmpeg(
                &args,
                source_probe.duration_ms,
                "calibrate",
                &cancel,
                &pid_slot,
                |_| {},
            );
            let elapsed_ms = started.elapsed().as_millis() as i64;
            let note = match outcome {
                Ok(outcome) if outcome.status == process::RunStatus::Success => String::new(),
                Ok(outcome) => format!("ffmpeg_failed: {}", first_line(&outcome.stderr)),
                Err(err) => err,
            };
            let output_size = std::fs::metadata(&output)
                .map(|meta| meta.len() as i64)
                .unwrap_or(0);
            if output_size == 0 {
                println!(
                    "{}\t{}\t{}\t0\t0\t0\t0\t{}\t-\t{}",
                    file.display(),
                    preset.as_str(),
                    source_size,
                    elapsed_ms,
                    note
                );
                continue;
            }
            let info = pipeline::verify_output(&output, &source_probe, false, false).ok();
            let (video_kbps, audio_kbps) = info
                .as_ref()
                .map(|info| (info.video_bitrate / 1000, info.audio_bitrates.clone()))
                .unwrap_or((0, "[]".into()));
            let savings = if source_size > 0 {
                (source_size - output_size) as f64 / source_size as f64 * 100.0
            } else {
                0.0
            };
            let ssim = if options.ssim {
                measure_ssim(&sample, &output)
                    .map(|value| format!("{:.4}", value))
                    .unwrap_or_else(|| "-".to_string())
            } else {
                "-".to_string()
            };
            let vmaf = if options.vmaf {
                measure_vmaf(&sample, &output)
                    .map(|value| format!("{:.2}", value))
                    .unwrap_or_else(|| "-".to_string())
            } else {
                "-".to_string()
            };
            println!(
                "{}\t{}\t{}\t{}\t{:.2}%\t{}\t{}\t{}\t{}\t{}\t{}",
                file.display(),
                preset.as_str(),
                source_size,
                output_size,
                savings,
                video_kbps,
                audio_kbps,
                elapsed_ms,
                ssim,
                vmaf,
                note
            );
        }
    }
}

fn parse_args(args: Vec<String>) -> Result<Options, String> {
    let mut root: Option<PathBuf> = None;
    let mut out: Option<PathBuf> = None;
    let mut presets: Vec<Preset> = Vec::new();
    let mut sample_seconds = 60u32;
    let mut limit = 20usize;
    let mut ssim = false;
    let mut vmaf = false;
    let mut iter = args.into_iter();
    while let Some(arg) = iter.next() {
        let mut need = |what: &str| -> Result<String, String> {
            iter.next().ok_or_else(|| format!("{what} 缺少取值"))
        };
        match arg.as_str() {
            "--root" => root = Some(PathBuf::from(need("--root")?)),
            "--out" => out = Some(PathBuf::from(need("--out")?)),
            "--preset" => {
                let raw = need("--preset")?;
                let preset = Preset::parse(&raw).ok_or_else(|| format!("未知预设: {raw}"))?;
                presets.push(preset);
            }
            "--sample-seconds" => {
                sample_seconds = need("--sample-seconds")?
                    .parse()
                    .map_err(|_| "样本秒数必须是整数".to_string())?;
            }
            "--limit" => {
                limit = need("--limit")?
                    .parse()
                    .map_err(|_| "limit 必须是整数".to_string())?;
            }
            "--ssim" => ssim = true,
            "--vmaf" => vmaf = true,
            other => return Err(format!("未知参数 {other}")),
        }
    }
    let root = root.ok_or_else(|| "必须指定 --root".to_string())?;
    let out = out.unwrap_or_else(|| {
        std::env::temp_dir().join(format!("compression-calibration-{}", std::process::id()))
    });
    if presets.is_empty() {
        presets = vec![Preset::Quality, Preset::Speed, Preset::Small, Preset::AudioFirst];
    }
    Ok(Options {
        root,
        out,
        presets,
        sample_seconds,
        limit,
        ssim,
        vmaf,
    })
}

fn collect_media(root: &Path, limit: usize) -> Vec<PathBuf> {
    let mut files = Vec::new();
    for entry in walkdir::WalkDir::new(root)
        .follow_links(false)
        .into_iter()
        .filter_map(Result::ok)
    {
        if !entry.file_type().is_file() {
            continue;
        }
        let ext = compression_module::paths::extension_lower(entry.path());
        if !compression_module::paths::is_media_extension(&ext) {
            continue;
        }
        if compression_module::paths::is_part_file(entry.path()) {
            continue;
        }
        files.push(entry.path().to_path_buf());
        if limit > 0 && files.len() >= limit {
            break;
        }
    }
    files
}

/// 截取 30–90 秒样本；来源目录只读，输出写到 `out`。
fn make_sample(
    source: &Path,
    out: &Path,
    index: usize,
    seconds: u32,
) -> Result<Option<PathBuf>, String> {
    let ext = compression_module::paths::extension_lower(source);
    let target = out.join(format!("sample-{index}.{ext}"));
    let mut cmd = Command::new(db_module::ffmpeg::ffmpeg_cmd());
    cmd.args(["-hide_banner", "-loglevel", "error", "-nostdin", "-y"])
        .args(["-t", &seconds.to_string()])
        .arg("-i")
        .arg(source)
        .args(["-map", "0", "-c", "copy"])
        .arg(&target);
    let status = cmd
        .status()
        .map_err(|e| format!("启动 ffmpeg 失败: {}", e))?;
    if !status.success() || !target.exists() {
        return Ok(None);
    }
    Ok(Some(target))
}

fn measure_ssim(reference: &Path, output: &Path) -> Option<f64> {
    let mut cmd = Command::new(db_module::ffmpeg::ffmpeg_cmd());
    cmd.args(["-hide_banner", "-nostdin", "-i"])
        .arg(output)
        .arg("-i")
        .arg(reference)
        .args(["-lavfi", "[0:v][1:v]ssim", "-f", "null", "-"]);
    let result = cmd.output().ok()?;
    let text = String::from_utf8_lossy(&result.stderr);
    let line = text.lines().rev().find(|line| line.contains("All:"))?;
    let value = line.split("All:").nth(1)?.trim().split_whitespace().next()?;
    value.parse::<f64>().ok()
}

fn measure_vmaf(reference: &Path, output: &Path) -> Option<f64> {
    let mut cmd = Command::new(db_module::ffmpeg::ffmpeg_cmd());
    cmd.args(["-hide_banner", "-nostdin", "-i"])
        .arg(output)
        .arg("-i")
        .arg(reference)
        .args(["-lavfi", "libvmaf", "-f", "null", "-"]);
    let result = cmd.output().ok()?;
    let text = String::from_utf8_lossy(&result.stderr);
    let line = text.lines().rev().find(|line| line.contains("VMAF score"))?;
    line.split("VMAF score:").nth(1)?.trim().parse::<f64>().ok()
}

fn first_line(text: &str) -> String {
    text.lines()
        .find(|line| !line.trim().is_empty())
        .unwrap_or("")
        .trim()
        .chars()
        .take(160)
        .collect()
}
