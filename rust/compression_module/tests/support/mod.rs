#![allow(dead_code)]
//! issue #62 自动化验收：严格 5% 真实编码、精确故障注入、去重端到端与故障矩阵。
//!
//! 所有用例只用临时目录与合成样本；没有 ffmpeg 时跳过并说明原因。

use compression_module::fingerprint;
use compression_module::pipeline;
use compression_module::probe;
use compression_module::rules::{build_plan, FfmpegIdentity, PlanInput};
use compression_module::scanner;
use compression_module::store::{self, dirs, jobs};
use compression_module::types::{
    DirectoryConfig, DirectoryRow, JobFilter, JobRow, Preset, SourcePolicy,
};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::atomic::AtomicBool;
use std::sync::Mutex;

pub static TEST_LOCK: Mutex<()> = Mutex::new(());

pub fn ffmpeg_available() -> bool {
    Command::new("ffmpeg")
        .arg("-version")
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

pub fn run_ffmpeg(args: &[&str]) -> bool {
    Command::new("ffmpeg")
        .args(["-hide_banner", "-loglevel", "error", "-y"])
        .args(args)
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// 生成 mpeg4+aac 源文件，质量/速度预设会重编码为 H.264 产生真实体积差。
pub fn make_source(path: &Path, seconds: f64, size: &str) {
    let path_str = path.to_string_lossy().to_string();
    let duration = format!("{seconds:.2}");
    let source = format!("testsrc2=size={size}:rate=25");
    let ok = run_ffmpeg(&[
        "-f", "lavfi", "-i", &source,
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
        "-t", &duration,
        "-c:v", "mpeg4", "-q:v", "2",
        "-c:a", "aac", "-b:a", "128k",
        "-shortest",
        &path_str,
    ]);
    assert!(ok, "生成测试样本失败: {}", path.display());
}

/// 生成 FLAC 源文件（低压缩级别），用于可精确构造 5% 边界的真实音频转码。
pub fn make_flac_source(path: &Path, seconds: f64, amplitude: f64) {
    let path_str = path.to_string_lossy().to_string();
    let duration = format!("{seconds:.2}");
    let source = format!("anoisesrc=color=white:sample_rate=48000:amplitude={amplitude:.3}");
    let ok = run_ffmpeg(&[
        "-f", "lavfi", "-i", &source,
        "-t", &duration,
        "-ac", "1",
        "-c:a", "flac",
        "-compression_level", "0",
        &path_str,
    ]);
    assert!(ok, "生成 FLAC 测试样本失败: {}", path.display());
}

pub fn config_for(media: &Path, policy: SourcePolicy, preset: Preset) -> DirectoryConfig {
    DirectoryConfig {
        path: media.to_string_lossy().to_string(),
        preset,
        include_audio: true,
        include_video: true,
        resize_enabled: false,
        max_long_edge: 0,
        video_bitrate_bps: 0,
        source_policy: policy,
    }
}

/// 直接使用 store + pipeline 串行执行；不需要启动后台调度线程。
pub struct DirectEnv {
    _data: tempfile::TempDir,
    pub media: tempfile::TempDir,
}

impl DirectEnv {
    pub fn new() -> Self {
        let data = tempfile::tempdir().unwrap();
        let media = tempfile::tempdir().unwrap();
        store::init(data.path()).expect("初始化测试数据库失败");
        Self {
            _data: data,
            media,
        }
    }

    pub fn add_dir(&self, policy: SourcePolicy, preset: Preset) -> DirectoryRow {
        let media = self.media.path().to_string_lossy().to_string();
        let config = config_for(self.media.path(), policy, preset);
        dirs::insert_directory(&config, &media, "batch-test")
            .expect("插入目录失败")
            .0
    }

    /// 针对媒体目录中的一个文件建立任务并标记 running（模拟调度器领取）。
    pub fn running_job(&self, dir: &DirectoryRow, filename: &str) -> JobRow {
        let path = self.media.path().join(filename);
        let meta = fs::metadata(&path).unwrap();
        let row = jobs::insert_job(jobs::NewJob {
            directory_id: dir.id.clone(),
            rel_path: filename.to_string(),
            source_path: path.to_string_lossy().to_string(),
            source_size: meta.len() as i64,
            source_mtime: pipeline::mtime_ms(&meta),
            source_fingerprint: fingerprint::sha256_file(&path).unwrap(),
            probe_fingerprint: String::new(),
            rule_fingerprint: String::new(),
            preset: dir.preset.as_str().to_string(),
            media_duration_ms: 0,
            src_video_bitrate: 0,
            src_audio_bitrates: "[]".to_string(),
            params_snapshot: String::new(),
            reuse: None,
        })
        .unwrap();
        assert!(jobs::mark_running(&row.id).unwrap());
        jobs::get_job(&row.id).unwrap().unwrap()
    }

    pub fn scan_and_run_all(&self, dir: &DirectoryRow) -> usize {
        let summary = scanner::scan_directory(&dir.id, &AtomicBool::new(false)).unwrap();
        let mut ran = 0;
        while let Some(job) = jobs::claim_next_queued().unwrap() {
            pipeline::execute(&job, &AtomicBool::new(false), &Mutex::new(None), |_| {})
                .expect("任务执行返回错误");
            ran += 1;
        }
        assert_eq!(ran as i64, summary.enqueued);
        ran
    }
}

impl Drop for DirectEnv {
    fn drop(&mut self) {
        store::shutdown();
    }
}

pub fn run_single(job: &JobRow) {
    pipeline::execute(job, &AtomicBool::new(false), &Mutex::new(None), |_| {})
        .expect("任务执行返回错误");
}

pub fn stored(env: &DirectEnv, dir: &DirectoryRow, filename: &str) -> JobRow {
    let jobs = jobs::list_jobs(&JobFilter {
        directory_id: dir.id.clone(),
        limit: 100,
        ..Default::default()
    })
    .unwrap();
    let _ = env;
    jobs.into_iter()
        .find(|job| job.rel_path == filename)
        .expect("任务应存在")
}

pub struct EnvVarGuard {
    key: &'static str,
    old: Option<String>,
}

impl EnvVarGuard {
    pub fn set(key: &'static str, value: &str) -> Self {
        let old = std::env::var(key).ok();
        std::env::set_var(key, value);
        Self { key, old }
    }
}

impl Drop for EnvVarGuard {
    fn drop(&mut self) {
        match self.old.take() {
            Some(value) => std::env::set_var(self.key, value),
            None => std::env::remove_var(self.key),
        }
    }
}

/// 用实际规则参数跑一次 ffmpeg，得到真实编码输出体积。
pub fn measure_output_size(
    source: &Path,
    out: &Path,
    media_dir: &Path,
    preset: Preset,
) -> Option<u64> {
    let probe = probe::probe_media(source).ok()?;
    let config = config_for(media_dir, SourcePolicy::Keep, preset);
    let identity = FfmpegIdentity {
        version: probe::ffmpeg_version(),
        encoders: probe::ffmpeg_encoders(),
    };
    let plan = build_plan(PlanInput {
        probe: &probe,
        config: &config,
        source_path: source,
        ffmpeg: &identity,
    });
    if !plan.skip_reason.is_empty() {
        return None;
    }
    let status = Command::new("ffmpeg")
        .args(&plan.args)
        .arg(out)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .ok()?;
    if !status.success() || !out.is_file() {
        return None;
    }
    Some(fs::metadata(out).ok()?.len())
}

pub fn write_padded_copy(base: &Path, target: &Path, size: u64) {
    let bytes = fs::read(base).unwrap();
    assert!(
        bytes.len() as u64 <= size,
        "目标体积 {} 不能小于基础样本 {}",
        size,
        bytes.len()
    );
    fs::write(target, &bytes).unwrap();
    if size > bytes.len() as u64 {
        let padding = vec![0u8; (size - bytes.len() as u64) as usize];
        let mut file = OpenOptions::new().append(true).open(target).unwrap();
        file.write_all(&padding).unwrap();
    }
}
