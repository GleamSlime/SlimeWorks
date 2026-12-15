//! 真实 FFmpeg 集成测试：扫描 → 转码 → 校验 → 同目录命名 → 源文件策略 → 取消。
//!
//! 用例在临时目录生成短样本，绝不读取或修改任何真实样本目录。
//! 没有 ffmpeg 时打印跳过原因并通过（CI 的 test-rust 会显式安装 ffmpeg）。

use compression_module::api;
use compression_module::store::jobs;
use compression_module::types::{JobFilter, JobRow, JobState, SourcePolicy};
use serde_json::json;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Mutex;
use std::time::{Duration, Instant};

/// 压缩模块是进程级单例，集成测试必须串行。
static TEST_LOCK: Mutex<()> = Mutex::new(());

fn ffmpeg_available() -> bool {
    Command::new("ffmpeg")
        .arg("-version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

fn run_ffmpeg(args: &[&str]) -> bool {
    Command::new("ffmpeg")
        .args(["-hide_banner", "-loglevel", "error", "-y"])
        .args(args)
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

/// 用 mpeg4 生成源文件：质量预设会重新编码为 H.264，能真实产生体积收益。
fn make_source(path: &Path, seconds: u32, size: &str, video_codec: &str) {
    let path_str = path.to_string_lossy().to_string();
    let duration = seconds.to_string();
    let source = format!("testsrc2=size={size}:rate=25");
    let ok = run_ffmpeg(&[
        "-f",
        "lavfi",
        "-i",
        &source,
        "-f",
        "lavfi",
        "-i",
        "sine=frequency=440:sample_rate=48000",
        "-t",
        &duration,
        "-c:v",
        video_codec,
        "-q:v",
        "2",
        "-c:a",
        "aac",
        "-b:a",
        "128k",
        "-shortest",
        &path_str,
    ]);
    assert!(ok, "生成测试样本失败: {}", path.display());
}

struct Harness {
    _data: tempfile::TempDir,
    media: tempfile::TempDir,
    directory_id: String,
}

impl Harness {
    /// 先在隔离媒体目录生成样本，再初始化压缩模块并添加目录（一次扫描即可发现）。
    fn with_source(
        policy: SourcePolicy,
        name: &str,
        seconds: u32,
        size: &str,
        video_codec: &str,
    ) -> Self {
        let data = tempfile::tempdir().unwrap();
        let media = tempfile::tempdir().unwrap();
        make_source(&media.path().join(name), seconds, size, video_codec);
        api::init(&data.path().to_string_lossy()).expect("初始化压缩模块失败");
        let added = api::add_directory(&json!({
            "path": media.path().to_string_lossy(),
            "preset": "quality",
            "includeAudio": true,
            "includeVideo": true,
            "sourcePolicy": policy.as_str(),
        }))
        .expect("添加目录失败");
        let directory_id = added["directory"]["id"].as_str().unwrap().to_string();
        assert!(api::wait_scan_idle(&directory_id, Duration::from_secs(60)));
        Self {
            _data: data,
            media,
            directory_id,
        }
    }

    fn source_path(&self, name: &str) -> PathBuf {
        self.media.path().join(name)
    }

    fn jobs(&self) -> Vec<JobRow> {
        jobs::list_jobs(&JobFilter {
            directory_id: self.directory_id.clone(),
            limit: 100,
            ..Default::default()
        })
        .unwrap()
    }

    fn first_job(&self) -> JobRow {
        self.jobs().into_iter().next().expect("扫描应发现样本")
    }

    fn wait_state(&self, job_id: &str, states: &[JobState], timeout: Duration) -> JobState {
        let deadline = Instant::now() + timeout;
        loop {
            let current = jobs::get_job(job_id).unwrap().expect("任务应存在").state;
            if states.contains(&current) {
                return current;
            }
            if Instant::now() > deadline {
                panic!("任务 {} 未在超时内进入期望状态，当前 {}", job_id, current);
            }
            std::thread::sleep(Duration::from_millis(100));
        }
    }
}

impl Drop for Harness {
    fn drop(&mut self) {
        api::shutdown();
    }
}

#[test]
fn keep_policy_writes_compressed_next_to_source() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let harness = Harness::with_source(SourcePolicy::Keep, "sample.mp4", 3, "640x360", "mpeg4");
    let source = harness.source_path("sample.mp4");
    let original = std::fs::read(&source).unwrap();
    let job = harness.first_job();
    let state = harness.wait_state(
        &job.id,
        &[JobState::Completed, JobState::Skipped, JobState::Failed],
        Duration::from_secs(180),
    );
    let stored = jobs::get_job(&job.id).unwrap().unwrap();
    assert_eq!(state, JobState::Completed, "{}", stored.error_message);

    // 源文件保留且内容未变
    assert_eq!(std::fs::read(&source).unwrap(), original);
    let compressed = harness.source_path("sample.compressed.mp4");
    assert!(compressed.exists(), "同目录应生成 .compressed 成品");
    assert!(std::fs::metadata(&compressed).unwrap().len() < original.len() as u64);
    assert!(compression_module::probe::probe_media(&compressed).is_ok());
    assert!(stored.verified);
    assert!(stored.output_size > 0);
    assert!(stored.saved_bytes() > 0);
}

#[test]
fn delete_permanent_removes_source_and_restores_original_name() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let harness = Harness::with_source(
        SourcePolicy::DeletePermanent,
        "delete-me.mp4",
        3,
        "640x360",
        "mpeg4",
    );
    let source = harness.source_path("delete-me.mp4");
    let original = std::fs::read(&source).unwrap();
    let job = harness.first_job();
    harness.wait_state(
        &job.id,
        &[JobState::Completed, JobState::NeedsAttention, JobState::Failed],
        Duration::from_secs(180),
    );
    let stored = jobs::get_job(&job.id).unwrap().unwrap();
    assert_eq!(stored.state, JobState::Completed, "{}", stored.error_message);
    assert!(stored.source_removed);
    // 原名路径仍然存在，但内容已是被压缩后的成品
    assert!(source.exists(), "成品应改回原文件名");
    assert_ne!(std::fs::read(&source).unwrap(), original);
    assert!(!harness.source_path("delete-me.compressed.mp4").exists());
}

#[test]
fn confirm_after_batch_never_deletes_before_confirmation() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let harness = Harness::with_source(
        SourcePolicy::ConfirmAfterBatch,
        "batch.mp4",
        3,
        "640x360",
        "mpeg4",
    );
    let source = harness.source_path("batch.mp4");
    let job = harness.first_job();
    let state = harness.wait_state(
        &job.id,
        &[JobState::PendingDeleteConfirmation, JobState::Completed, JobState::Failed],
        Duration::from_secs(180),
    );
    assert_eq!(state, JobState::PendingDeleteConfirmation);
    // 确认前源文件与 .compressed 都必须保留
    assert!(source.exists());
    assert!(harness.source_path("batch.compressed.mp4").exists());

    let candidates =
        api::list_delete_candidates(&json!({ "directoryId": harness.directory_id })).unwrap();
    assert_eq!(candidates["candidates"].as_array().unwrap().len(), 1);

    let request = json!({
        "directoryId": harness.directory_id,
        "jobIds": [job.id],
        "requestId": "req-confirm-1",
    });
    let first = api::confirm_delete(&request).unwrap();
    assert_eq!(first["results"][0]["ok"], json!(true), "{}", first);
    // 重复 request_id 不重复删除
    let second = api::confirm_delete(&request).unwrap();
    assert_eq!(second, first);
    assert!(source.exists(), "确认后成品改回原名");
    assert!(!harness.source_path("batch.compressed.mp4").exists());
}

#[test]
fn cancel_running_job_keeps_source_and_cleans_temp() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let harness = Harness::with_source(SourcePolicy::Keep, "long.mp4", 120, "1280x720", "mpeg4");
    let source = harness.source_path("long.mp4");
    let job = harness.first_job();
    // 等到真正开始转码
    let deadline = Instant::now() + Duration::from_secs(60);
    while jobs::get_job(&job.id).unwrap().unwrap().state != JobState::Running {
        assert!(Instant::now() < deadline, "任务一直没有开始运行");
        std::thread::sleep(Duration::from_millis(100));
    }
    let started = Instant::now();
    api::cancel_job(&json!({ "jobId": job.id })).unwrap();
    let state = harness.wait_state(
        &job.id,
        &[JobState::Cancelled, JobState::Completed],
        Duration::from_secs(20),
    );
    assert_eq!(state, JobState::Cancelled, "取消应生效");
    assert!(started.elapsed() < Duration::from_secs(15));
    assert!(source.exists());
    assert!(compression_module::probe::probe_media(&source).is_ok());
    let leftovers: Vec<PathBuf> = std::fs::read_dir(harness.media.path())
        .unwrap()
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|path| {
            path.file_name()
                .and_then(|name| name.to_str())
                .map(|name| name.contains(".slime-part"))
                .unwrap_or(false)
        })
        .collect();
    assert!(leftovers.is_empty(), "取消后不应残留临时文件: {:?}", leftovers);
}

#[test]
fn already_efficient_source_is_skipped_without_gain() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let harness = Harness::with_source(SourcePolicy::Keep, "efficient.mp4", 3, "640x360", "libx264");
    let source = harness.source_path("efficient.mp4");
    let job = harness.first_job();
    let state = harness.wait_state(
        &job.id,
        &[JobState::Skipped, JobState::Completed, JobState::Failed],
        Duration::from_secs(180),
    );
    assert_eq!(state, JobState::Skipped, "{}", job.id);
    assert!(source.exists());
    assert!(!harness.source_path("efficient.compressed.mp4").exists());
}

/// 模拟「`.compressed` 已就位但任务记录还没写完」的崩溃点：
/// 重启后应校验并收尾，而不是丢成 artifact_lost 或重复编码。
#[test]
fn recovers_orphan_compressed_after_crash() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let harness = Harness::with_source(SourcePolicy::Keep, "crash.mp4", 3, "640x360", "mpeg4");
    let job = harness.first_job();
    harness.wait_state(
        &job.id,
        &[JobState::Completed, JobState::Skipped, JobState::Failed],
        Duration::from_secs(180),
    );
    let produced = harness.source_path("crash.compressed.mp4");
    assert!(produced.exists(), "应先产生 .compressed 成品");
    // 把记录强制回退到「成品已生成、尚未登记」的崩溃状态
    compression_module::store::with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET state='verifying', stage='verifying', output_path='', final_path='',
                output_size=0, output_fingerprint='', verified=0, finished_at=0 WHERE id=?1",
            [&job.id],
        )
        .map_err(|e| e.to_string())?;
        Ok(())
    })
    .unwrap();
    // 重启调度器触发恢复（同一个数据目录）
    api::shutdown();
    api::init(&harness._data.path().to_string_lossy()).expect("重新初始化失败");
    let state = harness.wait_state(
        &job.id,
        &[JobState::Completed, JobState::Failed],
        Duration::from_secs(120),
    );
    let stored = jobs::get_job(&job.id).unwrap().unwrap();
    assert_eq!(state, JobState::Completed, "{}", stored.error_message);
    assert!(stored.verified);
    assert!(stored.output_size > 0);
    assert!(produced.exists());
    assert!(!harness.source_path("crash.compressed-2.mp4").exists(), "不应重复编码");
}
