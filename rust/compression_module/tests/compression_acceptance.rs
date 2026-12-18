//! issue #62 自动化验收：严格 5% 真实转码边界与去重端到端。
//!
//! 所有用例只用临时目录与合成样本；没有 ffmpeg 时跳过并说明原因。
mod support;
use support::*;

use compression_module::scanner;
use compression_module::store::{dirs, jobs};
use compression_module::types::{JobFilter, JobState, Preset, SourcePolicy};
use std::fs;
use std::sync::atomic::AtomicBool;

#[test]
fn delete_if_over_five_percent_real_encoding_boundaries() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let env = DirectEnv::new();
    let probe_dir = tempfile::tempdir().unwrap();
    let base = env.media.path().join("_base.flac");
    let tmp_out = probe_dir.path().join("encoded.flac");

    // 搜索真实转码输出体积能被 19 整除且源体积可落在 5% 边界窗口的 FLAC 样本；
    // 采样噪声幅度连续可调，通常一二十次即可命中。
    let mut chosen: Option<(Vec<u8>, u64)> = None;
    'search: for step in 0..220 {
        let amplitude = 0.35 + (step % 110) as f64 * 0.005;
        let seconds = if step < 110 { 1.0 } else { 1.1 };
        make_flac_source(&base, seconds, amplitude);
        let Some(output_size) =
            measure_output_size(&base, &tmp_out, env.media.path(), Preset::Speed)
        else {
            continue;
        };
        let source_size = fs::metadata(&base).unwrap().len();
        if output_size >= 38 && output_size % 19 == 0 {
            let exact_equal = output_size * 20 / 19;
            if source_size > output_size && source_size <= exact_equal - 1 {
                chosen = Some((fs::read(&base).unwrap(), output_size));
                break 'search;
            }
        }
    }
    let (base_bytes, output_size) =
        chosen.expect("未能在限定搜索内找到可精确构造 5% 边界的真实转码样本");
    fs::remove_file(&base).ok();

    let exact_equal = output_size * 20 / 19;
    let strictly_over = exact_equal + 1;
    let strictly_under = exact_equal - 1;
    assert!(exact_equal > output_size);
    assert_eq!((exact_equal - output_size) * 100, exact_equal * 5);
    assert!(strictly_under > output_size && strictly_under < exact_equal);
    assert!(strictly_over > exact_equal);

    let base_path = probe_dir.path().join("base.flac");
    fs::write(&base_path, &base_bytes).unwrap();
    for (name, size) in [
        ("a_over.flac", strictly_over),
        ("b_equal.flac", exact_equal),
        ("c_under.flac", strictly_under),
    ] {
        write_padded_copy(&base_path, &env.media.path().join(name), size);
    }

    let dir = env.add_dir(SourcePolicy::DeleteIfOver5Percent, Preset::Speed);
    let ran = env.scan_and_run_all(&dir);
    assert_eq!(ran, 3, "三个边界样本都应入队执行");

    let over = stored(&env, &dir, "a_over.flac");
    assert_eq!(over.state, JobState::Completed, "{}", over.error_message);
    assert_eq!(over.output_size, output_size as i64);
    let over_path = env.media.path().join("a_over.flac");
    assert!(over_path.exists(), ">5% 应删除源后恢复原名");
    assert_eq!(fs::metadata(&over_path).unwrap().len(), output_size);
    assert!(!env.media.path().join("a_over.compressed.flac").exists());
    assert!(over.source_removed);

    for name in ["b_equal.flac", "c_under.flac"] {
        let job = stored(&env, &dir, name);
        assert_eq!(job.state, JobState::Completed, "{}", job.error_message);
        assert_eq!(job.error_code, "below_threshold");
        assert_eq!(job.delete_state, "kept_below_threshold");
        assert!(!job.source_removed);
        let source = env.media.path().join(name);
        assert!(source.exists(), "等于/低于 5% 必须保留源文件");
        let expected_source = if name.starts_with('b') {
            exact_equal
        } else {
            strictly_under
        };
        assert_eq!(fs::metadata(&source).unwrap().len(), expected_source);
        let compressed = env
            .media
            .path()
            .join(format!("{}.compressed.flac", &name[..name.len() - 5]));
        assert!(compressed.exists(), "应保留 .compressed 成品: {}", compressed.display());
        assert_eq!(fs::metadata(&compressed).unwrap().len(), output_size);
    }
}

/// 子进程入口：在指定故障点被强杀，供父进程验证崩溃恢复。

#[test]
fn dedup_reuses_within_directory_without_stealing_and_rescan_is_idempotent() {
    if !ffmpeg_available() {
        eprintln!("跳过：本机没有 ffmpeg");
        return;
    }
    let _serial = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let env = DirectEnv::new();
    let source_a = env.media.path().join("a.mp4");
    make_source(&source_a, 2.0, "320x180");
    fs::copy(&source_a, env.media.path().join("b.mp4")).unwrap();

    let dir = env.add_dir(SourcePolicy::Keep, Preset::Speed);
    let ran = env.scan_and_run_all(&dir);
    assert_eq!(ran, 2);
    let list = jobs::list_jobs(&JobFilter {
        directory_id: dir.id.clone(),
        limit: 20,
        ..Default::default()
    })
    .unwrap();
    let job_a = list.iter().find(|j| j.rel_path == "a.mp4").unwrap();
    let job_b = list.iter().find(|j| j.rel_path == "b.mp4").unwrap();
    assert_eq!(job_a.state, JobState::Completed, "{}", job_a.error_message);
    assert_eq!(job_b.state, JobState::Completed, "{}", job_b.error_message);
    // 同目录同内容复用：第二份不重新编码，但成品路径独立，不能互相覆盖
    assert!(job_a.reused || job_b.reused, "同内容不同路径应复用已有成品");
    assert_ne!(job_a.final_path, job_b.final_path);
    assert!(env.media.path().join("a.compressed.mp4").exists());
    assert!(env.media.path().join("b.compressed.mp4").exists());
    assert_eq!(job_a.output_size, job_b.output_size);
    assert_eq!(job_a.output_fingerprint, job_b.output_fingerprint);
    let original_output = job_a.output_fingerprint.clone();

    // 仅修改删除策略：重试只复用成品并套用新策略，不重新编码
    let delete_config = config_for(env.media.path(), SourcePolicy::DeletePermanent, Preset::Speed);
    dirs::update_directory_config(&dir.id, &delete_config).unwrap();
    let retried = jobs::retry_directory(&dir.id).unwrap();
    assert_eq!(retried, 2);
    while let Some(job) = jobs::claim_next_queued().unwrap() {
        run_single(&job);
    }
    let list = jobs::list_jobs(&JobFilter {
        directory_id: dir.id.clone(),
        limit: 20,
        ..Default::default()
    })
    .unwrap();
    for job in &list {
        assert_eq!(job.state, JobState::Completed, "{}", job.error_message);
        assert!(job.reused, "策略变化不应重新编码");
        assert_eq!(job.output_fingerprint, original_output);
        assert!(job.source_removed);
    }
    assert!(env.media.path().join("a.mp4").exists());
    assert!(env.media.path().join("b.mp4").exists());
    assert!(!env.media.path().join("a.compressed.mp4").exists());
    assert!(!env.media.path().join("b.compressed.mp4").exists());

    // 删除历史后重扫：原名成品命中成品索引，直接跳过，不会无限压缩
    let removed = jobs::clear_finished(&dir.id).unwrap();
    assert_eq!(removed, 2);
    let size_before = fs::metadata(env.media.path().join("a.mp4")).unwrap().len();
    let summary = scanner::scan_directory(&dir.id, &AtomicBool::new(false)).unwrap();
    assert_eq!(summary.total_files, 2);
    assert!(jobs::claim_next_queued().unwrap().is_none(), "已压缩成品不应再次入队");
    let list = jobs::list_jobs(&JobFilter {
        directory_id: dir.id.clone(),
        limit: 20,
        ..Default::default()
    })
    .unwrap();
    assert_eq!(list.len(), 2);
    for job in &list {
        assert_eq!(job.state, JobState::Skipped);
        assert_eq!(job.error_code, "already_compressed");
    }
    assert_eq!(fs::metadata(env.media.path().join("a.mp4")).unwrap().len(), size_before);
    drop(env);

    // 跨目录同内容：不得借用其他目录成品，必须在各自目录独立生成
    let env2 = DirectEnv::new();
    let other = tempfile::tempdir().unwrap();
    let dir_a_path = env2.media.path().to_string_lossy().to_string();
    let dir_b_path = other.path().to_string_lossy().to_string();
    make_source(&env2.media.path().join("same.mp4"), 2.0, "320x180");
    fs::copy(
        env2.media.path().join("same.mp4"),
        other.path().join("same.mp4"),
    )
    .unwrap();
    let cfg_a = config_for(env2.media.path(), SourcePolicy::Keep, Preset::Speed);
    let cfg_b = config_for(other.path(), SourcePolicy::Keep, Preset::Speed);
    let dir_a = dirs::insert_directory(&cfg_a, &dir_a_path, "a").unwrap().0;
    let dir_b = dirs::insert_directory(&cfg_b, &dir_b_path, "b").unwrap().0;
    scanner::scan_directory(&dir_a.id, &AtomicBool::new(false)).unwrap();
    scanner::scan_directory(&dir_b.id, &AtomicBool::new(false)).unwrap();
    while let Some(job) = jobs::claim_next_queued().unwrap() {
        run_single(&job);
    }
    let jobs_a = jobs::list_jobs(&JobFilter {
        directory_id: dir_a.id.clone(),
        limit: 10,
        ..Default::default()
    })
    .unwrap();
    let jobs_b = jobs::list_jobs(&JobFilter {
        directory_id: dir_b.id.clone(),
        limit: 10,
        ..Default::default()
    })
    .unwrap();
    assert_eq!(jobs_a[0].state, JobState::Completed, "{}", jobs_a[0].error_message);
    assert_eq!(jobs_b[0].state, JobState::Completed, "{}", jobs_b[0].error_message);
    assert!(env2.media.path().join("same.compressed.mp4").exists());
    assert!(other.path().join("same.compressed.mp4").exists());
    assert!(!jobs_b[0].reused, "不同目录不能复用其他目录成品");
}
