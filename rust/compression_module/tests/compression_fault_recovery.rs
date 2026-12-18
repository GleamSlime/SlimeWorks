//! issue #62 自动化验收：精确崩溃注入、重启恢复与故障矩阵。
//!
//! 故障注入钩子只在调试/测试构建启用；所有数据都在临时目录。
mod support;
use support::*;

use compression_module::fingerprint;
use compression_module::pipeline;
use compression_module::recovery;
use compression_module::store::{self, dirs, jobs};
use compression_module::types::{JobFilter, JobState, Preset, SourcePolicy};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::AtomicBool;
use std::sync::Mutex;

#[test]
#[ignore]
fn fault_child_runner() {
    let Ok(data_dir) = std::env::var("SLIME_FAULT_CHILD_DATA") else {
        return;
    };
    let media_dir = std::env::var("SLIME_FAULT_CHILD_MEDIA").unwrap();
    let policy = SourcePolicy::parse(
        &std::env::var("SLIME_FAULT_CHILD_POLICY").unwrap_or_else(|_| "keep".into()),
    )
    .unwrap();
    store::init(Path::new(&data_dir)).unwrap();
    let media_path = PathBuf::from(&media_dir);
    let config = config_for(&media_path, policy, Preset::Speed);
    let dir = dirs::insert_directory(&config, &media_dir, "fault")
        .unwrap()
        .0;
    let source = media_path.join("sample.mp4");
    let meta = fs::metadata(&source).unwrap();
    let row = jobs::insert_job(jobs::NewJob {
        directory_id: dir.id.clone(),
        rel_path: "sample.mp4".into(),
        source_path: source.to_string_lossy().to_string(),
        source_size: meta.len() as i64,
        source_mtime: pipeline::mtime_ms(&meta),
        source_fingerprint: fingerprint::sha256_file(&source).unwrap(),
        probe_fingerprint: String::new(),
        rule_fingerprint: String::new(),
        preset: "speed".into(),
        media_duration_ms: 0,
        src_video_bitrate: 0,
        src_audio_bitrates: "[]".into(),
        params_snapshot: String::new(),
        reuse: None,
    })
    .unwrap();
    assert!(jobs::mark_running(&row.id).unwrap());
    let running = jobs::get_job(&row.id).unwrap().unwrap();
    // 正常情况下会命中故障点被 abort；返回说明故障点未生效
    let _ = pipeline::execute(&running, &AtomicBool::new(false), &Mutex::new(None), |_| {});
    std::process::exit(2);
}

fn spawn_fault_child(fault: &str, data: &Path, media: &Path, policy: SourcePolicy) {
    let exe = std::env::current_exe().unwrap();
    let status = Command::new(exe)
        .args([
            "--exact",
            "fault_child_runner",
            "--ignored",
            "--nocapture",
            "--test-threads=1",
        ])
        .env("SLIME_COMPRESSION_FAULT", fault)
        .env("SLIME_FAULT_CHILD_DATA", data)
        .env("SLIME_FAULT_CHILD_MEDIA", media)
        .env("SLIME_FAULT_CHILD_POLICY", policy.as_str())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .unwrap();
    assert!(
        !status.success(),
        "故障点 {} 未触发进程终止，子进程状态: {:?}",
        fault,
        status
    );
}

fn prepared_child(policy: SourcePolicy, seconds: f64) -> (tempfile::TempDir, tempfile::TempDir) {
    let data = tempfile::tempdir().unwrap();
    let media = tempfile::tempdir().unwrap();
    make_source(&media.path().join("sample.mp4"), seconds, "640x360");
    let _ = policy;
    (data, media)
}

fn count_part_files(dir: &Path) -> usize {
    fs::read_dir(dir)
        .unwrap()
        .flatten()
        .filter(|entry| entry.file_name().to_string_lossy().contains(".slime-part"))
        .count()
}

#[test]
fn crash_recovery_at_each_pipeline_boundary() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());

    // 1) 编码中强杀：重启后清理临时文件并重新编码
    {
        let (data, media) = prepared_child(SourcePolicy::Keep, 6.0);
        spawn_fault_child("encoding", data.path(), media.path(), SourcePolicy::Keep);
        store::init(data.path()).unwrap();
        let dir = dirs::list_directories().unwrap().remove(0);
        let job = jobs::list_jobs(&JobFilter {
            directory_id: dir.id.clone(),
            limit: 10,
            ..Default::default()
        })
        .unwrap()
        .remove(0);
        assert_eq!(job.state, JobState::Running);
        recovery::recover_all();
        let after = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(after.state, JobState::Queued);
        if let Some(claimed) = jobs::claim_next_queued().unwrap() {
            run_single(&claimed);
        }
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::Completed, "{}", done.error_message);
        assert!(done.final_path.ends_with(".compressed.mp4"));
        assert!(Path::new(&done.final_path).exists());
        assert_eq!(count_part_files(media.path()), 0);
        store::shutdown();
    }

    // 2) 校验前强杀：part 半成品必须最终命名为 .compressed 而不是直接当成品
    {
        let (data, media) = prepared_child(SourcePolicy::Keep, 2.0);
        spawn_fault_child("verifying", data.path(), media.path(), SourcePolicy::Keep);
        store::init(data.path()).unwrap();
        let dir = dirs::list_directories().unwrap().remove(0);
        let job = jobs::list_jobs(&JobFilter {
            directory_id: dir.id.clone(),
            limit: 10,
            ..Default::default()
        })
        .unwrap()
        .remove(0);
        assert_eq!(job.state, JobState::Verifying);
        assert!(Path::new(&job.temp_path).exists(), "崩溃时应保留 parts 临时文件");
        recovery::recover_all();
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::Completed, "{}", done.error_message);
        assert!(!done.final_path.contains(".slime-part"), "{}", done.final_path);
        assert!(done.final_path.ends_with(".compressed.mp4"));
        assert!(Path::new(&done.final_path).exists());
        assert_eq!(count_part_files(media.path()), 0);
        assert!(media.path().join("sample.mp4").exists());
        store::shutdown();
    }

    // 3) 成品已就位但未登记路径：重启后按相邻成品继续最终化，不生成第二份
    {
        let (data, media) = prepared_child(SourcePolicy::Keep, 2.0);
        spawn_fault_child(
            "finalized_output",
            data.path(),
            media.path(),
            SourcePolicy::Keep,
        );
        store::init(data.path()).unwrap();
        let dir = dirs::list_directories().unwrap().remove(0);
        let job = jobs::list_jobs(&JobFilter {
            directory_id: dir.id.clone(),
            limit: 10,
            ..Default::default()
        })
        .unwrap()
        .remove(0);
        assert_eq!(job.state, JobState::Finalizing);
        assert!(job.output_path.is_empty());
        let compressed = media.path().join("sample.compressed.mp4");
        assert!(compressed.exists());
        recovery::recover_all();
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::Completed, "{}", done.error_message);
        assert_eq!(done.final_path, compressed.to_string_lossy());
        assert!(!media.path().join("sample.compressed-2.mp4").exists());
        store::shutdown();
    }

    // 4) 删除源后、改名前强杀（DeletingSource）：恢复只补改名，不再删除
    {
        let (data, media) = prepared_child(SourcePolicy::DeletePermanent, 2.0);
        spawn_fault_child(
            "after_source_delete",
            data.path(),
            media.path(),
            SourcePolicy::DeletePermanent,
        );
        store::init(data.path()).unwrap();
        let dir = dirs::list_directories().unwrap().remove(0);
        let job = jobs::list_jobs(&JobFilter {
            directory_id: dir.id.clone(),
            limit: 10,
            ..Default::default()
        })
        .unwrap()
        .remove(0);
        assert_eq!(job.state, JobState::DeletingSource);
        assert!(!media.path().join("sample.mp4").exists());
        assert!(media.path().join("sample.compressed.mp4").exists());
        recovery::recover_all();
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::Completed, "{}", done.error_message);
        assert!(done.source_removed);
        assert!(media.path().join("sample.mp4").exists());
        assert!(!media.path().join("sample.compressed.mp4").exists());
        assert_eq!(
            fs::metadata(media.path().join("sample.mp4")).unwrap().len() as i64,
            done.output_size
        );
        store::shutdown();
    }

    // 5) 已进入 RestoringName 后强杀：恢复直接完成改名
    {
        let (data, media) = prepared_child(SourcePolicy::DeletePermanent, 2.0);
        spawn_fault_child(
            "before_restore_name",
            data.path(),
            media.path(),
            SourcePolicy::DeletePermanent,
        );
        store::init(data.path()).unwrap();
        let dir = dirs::list_directories().unwrap().remove(0);
        let job = jobs::list_jobs(&JobFilter {
            directory_id: dir.id.clone(),
            limit: 10,
            ..Default::default()
        })
        .unwrap()
        .remove(0);
        assert_eq!(job.state, JobState::RestoringName);
        assert!(!media.path().join("sample.mp4").exists());
        recovery::recover_all();
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::Completed, "{}", done.error_message);
        assert!(media.path().join("sample.mp4").exists());
        assert!(!media.path().join("sample.compressed.mp4").exists());
        store::shutdown();
    }
}

#[test]
fn original_name_conflict_after_delete_keeps_both_for_manual_review() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let (data, media) = prepared_child(SourcePolicy::DeletePermanent, 2.0);
    spawn_fault_child(
        "before_restore_name",
        data.path(),
        media.path(),
        SourcePolicy::DeletePermanent,
    );
    // 崩溃期间原路径出现新文件，恢复时必须保留双方并转 needs_attention
    let conflict = media.path().join("sample.mp4");
    fs::write(&conflict, b"new-conflict-file").unwrap();
    store::init(data.path()).unwrap();
    let job = jobs::list_jobs(&JobFilter {
        directory_id: dirs::list_directories().unwrap()[0].id.clone(),
        limit: 10,
        ..Default::default()
    })
    .unwrap()
    .remove(0);
    recovery::recover_all();
    let done = jobs::get_job(&job.id).unwrap().unwrap();
    assert_eq!(done.state, JobState::NeedsAttention);
    assert_eq!(done.error_code, "restore_conflict");
    assert_eq!(fs::read(&conflict).unwrap(), b"new-conflict-file");
    assert!(media.path().join("sample.compressed.mp4").exists());
    store::shutdown();
}

#[test]
fn failure_matrix_covers_name_conflict_source_change_trash_and_disk_errors() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());

    // 输出同名冲突：保留无关旧成品，换 -2 名称
    {
        let env = DirectEnv::new();
        make_source(&env.media.path().join("sample.mp4"), 2.0, "320x180");
        fs::write(env.media.path().join("sample.compressed.mp4"), b"old-unrelated").unwrap();
        let dir = env.add_dir(SourcePolicy::Keep, Preset::Speed);
        let job = env.running_job(&dir, "sample.mp4");
        run_single(&job);
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::Completed, "{}", done.error_message);
        assert!(done.final_path.ends_with("sample.compressed-2.mp4"));
        assert_eq!(
            fs::read(env.media.path().join("sample.compressed.mp4")).unwrap(),
            b"old-unrelated"
        );
        assert!(Path::new(&done.final_path).exists());
    }

    // 排队期间源文件变化：按新内容重新生成并校验后再执行删除策略
    {
        let env = DirectEnv::new();
        let source = env.media.path().join("changed.mp4");
        make_source(&source, 2.0, "320x180");
        let dir = env.add_dir(SourcePolicy::DeletePermanent, Preset::Speed);
        let stale_job = env.running_job(&dir, "changed.mp4");
        make_source(&source, 3.0, "480x270");
        let new_size = fs::metadata(&source).unwrap().len() as i64;
        let new_fp = fingerprint::sha256_file(&source).unwrap();
        run_single(&stale_job);
        let done = jobs::get_job(&stale_job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::Completed, "{}", done.error_message);
        assert_eq!(done.source_size, new_size, "应按新内容刷新体积");
        assert_eq!(done.source_fingerprint, new_fp, "应按新内容刷新指纹");
        assert!(done.source_removed);
        assert!(source.exists());
        assert_eq!(fs::metadata(&source).unwrap().len() as i64, done.output_size);
        assert!(!env.media.path().join("changed.compressed.mp4").exists());
    }

    // 编码后源文件被修改：删除前复核必须拦截并保留双方
    {
        let env = DirectEnv::new();
        let source = env.media.path().join("late_change.mp4");
        make_source(&source, 2.0, "320x180");
        let dir = env.add_dir(SourcePolicy::DeletePermanent, Preset::Speed);
        let job = env.running_job(&dir, "late_change.mp4");
        let artifact = env.media.path().join("late_change.compressed.mp4");
        fs::copy(&source, &artifact).unwrap();
        let artifact_size = fs::metadata(&artifact).unwrap().len() as i64;
        jobs::set_params_snapshot(
            &job.id,
            r#"{"videoCodec":"libx264","audioCodec":"aac","container":"mp4"}"#,
        )
        .unwrap();
        jobs::update_state(&job.id, JobState::Verifying, compression_module::types::Stage::Verifying, "", "")
            .unwrap();
        jobs::update_state(&job.id, JobState::Finalizing, compression_module::types::Stage::Finalizing, "", "")
            .unwrap();
        let record = jobs::OutputRecord {
            output_path: artifact.to_string_lossy().to_string(),
            final_path: artifact.to_string_lossy().to_string(),
            output_size: artifact_size,
            output_fingerprint: fingerprint::sha256_file(&artifact).unwrap(),
            out_video_bitrate: 0,
            out_audio_bitrates: "[]".into(),
        };
        // 源文件在最后复核前变化
        let mut file = OpenOptions::new().append(true).open(&source).unwrap();
        file.write_all(b"tampered").unwrap();
        pipeline::remove_source_and_restore_name(
            &jobs::get_job(&job.id).unwrap().unwrap(),
            &dir,
            &source,
            &record,
            SourcePolicy::DeletePermanent,
        )
        .unwrap();
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::NeedsAttention);
        assert_eq!(done.error_code, "source_changed_before_delete");
        assert!(source.exists());
        assert!(artifact.exists());
    }

    // 回收站失败：绝不降级永久删除，转 needs_attention
    {
        let env = DirectEnv::new();
        let source = env.media.path().join("trash.mp4");
        make_source(&source, 2.0, "320x180");
        let original = fs::read(&source).unwrap();
        let dir = env.add_dir(SourcePolicy::Trash, Preset::Speed);
        let job = env.running_job(&dir, "trash.mp4");
        let _guard = EnvVarGuard::set("SLIME_COMPRESSION_FAULT", "trash_fail");
        run_single(&job);
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::NeedsAttention);
        assert_eq!(done.error_code, "source_delete_failed");
        assert_eq!(fs::read(&source).unwrap(), original);
        assert!(env.media.path().join("trash.compressed.mp4").exists());
        assert!(!done.source_removed);
    }

    // 空间不足与只读目录注入：保留源文件、不留下成品或临时文件
    for (fault, code) in [
        ("disk_space", "disk_space"),
        ("read_only", "temp_unwritable"),
    ] {
        let env = DirectEnv::new();
        let source = env.media.path().join(format!("{fault}.mp4"));
        make_source(&source, 2.0, "320x180");
        let original = fs::read(&source).unwrap();
        let dir = env.add_dir(SourcePolicy::Keep, Preset::Speed);
        let job = env.running_job(&dir, &format!("{fault}.mp4"));
        let _guard = EnvVarGuard::set("SLIME_COMPRESSION_FAULT", fault);
        run_single(&job);
        let done = jobs::get_job(&job.id).unwrap().unwrap();
        assert_eq!(done.state, JobState::Failed, "{}", done.error_message);
        assert_eq!(done.error_code, code);
        assert_eq!(fs::read(&source).unwrap(), original);
        assert!(!env.media.path().join(format!("{fault}.compressed.mp4")).exists());
        assert_eq!(count_part_files(env.media.path()), 0);
    }
}
