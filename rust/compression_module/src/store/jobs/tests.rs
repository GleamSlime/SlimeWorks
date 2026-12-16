
    use super::super::tests::with_test_store;
    use super::*;
    use crate::types::{Preset, SourcePolicy};

    fn seed_directory() -> String {
        let config = crate::types::DirectoryConfig {
            path: "/media/a".into(),
            preset: Preset::Quality,
            include_audio: true,
            include_video: true,
            resize_enabled: false,
            max_long_edge: 0,
            video_bitrate_bps: 0,
            source_policy: SourcePolicy::Keep,
        };
        super::super::dirs::insert_directory(&config, "/media/a", "batch")
            .unwrap()
            .0
            .id
    }

    fn new_job(directory_id: &str, name: &str, rule: &str) -> JobRow {
        insert_job(NewJob {
            directory_id: directory_id.to_string(),
            rel_path: name.to_string(),
            source_path: format!("/media/a/{name}"),
            source_size: 1000,
            source_mtime: 1,
            source_fingerprint: format!("fp-{name}"),
            probe_fingerprint: "pp".into(),
            rule_fingerprint: rule.to_string(),
            preset: "quality".into(),
            media_duration_ms: 10_000,
            src_video_bitrate: 1000,
            src_audio_bitrates: "[128000]".into(),
            params_snapshot: String::new(),
            reuse: None,
        })
        .unwrap()
    }

    #[test]
    fn insert_then_claim_and_transition() {
        with_test_store(|| {
            let dir = seed_directory();
            let job = new_job(&dir, "a.mp4", "rule1");
            assert_eq!(job.state, JobState::Queued);
            let claimed = claim_next_queued().unwrap().expect("应有可领取任务");
            assert_eq!(claimed.id, job.id);
            assert!(mark_running(&job.id).unwrap() == false, "已 running 不需要再 mark");
            // running → verifying → finalizing → completed
            assert!(update_state(&job.id, JobState::Verifying, Stage::Verifying, "", "").unwrap());
            assert!(update_state(&job.id, JobState::Finalizing, Stage::Finalizing, "", "").unwrap());
            assert!(update_state(&job.id, JobState::Completed, Stage::Done, "", "").unwrap());
            let stored = get_job(&job.id).unwrap().unwrap();
            assert!(stored.state.is_terminal());
            assert!(stored.finished_at > 0);
            assert_eq!(stored.progress_percent, 100.0);
        });
    }

    #[test]
    fn claimed_job_can_finish_as_skipped_before_encoding() {
        with_test_store(|| {
            let dir = seed_directory();
            let job = new_job(&dir, "already-efficient.m4a", "rule1");
            let claimed = claim_next_queued().unwrap().expect("应领取任务");
            assert_eq!(claimed.state, JobState::Running);

            assert!(
                finish_job(&job.id, JobState::Skipped, Stage::Done, "skipped", "无需压缩")
                    .unwrap()
            );
            let stored = get_job(&job.id).unwrap().unwrap();
            assert_eq!(stored.state, JobState::Skipped);
            assert_eq!(stored.error_code, "skipped");
            assert!(stored.finished_at > 0);
            assert_eq!(stored.run_started_at, 0);
        });
    }

    #[test]
    fn pending_delete_confirmation_is_fully_processed() {
        with_test_store(|| {
            let dir = seed_directory();
            let job = new_job(&dir, "a.mp4", "rule1");
            update_state(&job.id, JobState::Running, Stage::Encoding, "", "").unwrap();
            update_state(&job.id, JobState::Verifying, Stage::Verifying, "", "").unwrap();
            update_state(&job.id, JobState::Finalizing, Stage::Finalizing, "", "").unwrap();
            update_state(
                &job.id,
                JobState::PendingDeleteConfirmation,
                Stage::Finalizing,
                "",
                "",
            )
            .unwrap();
            let stored = get_job(&job.id).unwrap().unwrap();
            assert_eq!(stored.state, JobState::PendingDeleteConfirmation);
            assert_eq!(stored.progress_percent, 100.0);
        });
    }

    #[test]
    fn cancelled_job_ignores_late_completion() {
        with_test_store(|| {
            let dir = seed_directory();
            let job = new_job(&dir, "a.mp4", "rule1");
            assert_eq!(cancel_job(&job.id).unwrap(), JobState::Queued);
            // 迟到的进程完成事件不能把 cancelled 改写回 completed
            assert!(!update_state(&job.id, JobState::Completed, Stage::Done, "", "").unwrap());
            assert_eq!(get_job(&job.id).unwrap().unwrap().state, JobState::Cancelled);
        });
    }

    #[test]
    fn duplicate_source_keeps_existing_result_unless_rule_changes() {
        with_test_store(|| {
            let dir = seed_directory();
            let job = new_job(&dir, "a.mp4", "rule1");
            update_state(&job.id, JobState::Running, Stage::Encoding, "", "").unwrap();
            update_state(&job.id, JobState::Verifying, Stage::Verifying, "", "").unwrap();
            update_state(&job.id, JobState::Finalizing, Stage::Finalizing, "", "").unwrap();
            update_state(&job.id, JobState::Completed, Stage::Done, "", "").unwrap();
            // 同内容同规则 → 保持 completed，不重复入队
            let same = new_job(&dir, "a.mp4", "rule1");
            assert_eq!(same.id, job.id);
            assert_eq!(same.state, JobState::Completed);
            // 规则变化 → 重新排队
            let changed = new_job(&dir, "a.mp4", "rule2");
            assert_eq!(changed.state, JobState::Queued);
            assert_eq!(changed.rule_fingerprint, "rule2");
        });
    }

    #[test]
    fn summary_counts_and_saved_bytes() {
        with_test_store(|| {
            let dir = seed_directory();
            let a = new_job(&dir, "a.mp4", "r");
            let b = new_job(&dir, "b.mp4", "r");
            update_state(&a.id, JobState::Running, Stage::Encoding, "", "").unwrap();
            update_state(&a.id, JobState::Verifying, Stage::Verifying, "", "").unwrap();
            update_state(&a.id, JobState::Finalizing, Stage::Finalizing, "", "").unwrap();
            set_output(
                &a.id,
                &OutputRecord {
                    output_path: "/media/a/a.compressed.mp4".into(),
                    final_path: "/media/a/a.compressed.mp4".into(),
                    output_size: 400,
                    output_fingerprint: "out".into(),
                    out_video_bitrate: 10,
                    out_audio_bitrates: "[]".into(),
                },
            )
            .unwrap();
            update_state(&a.id, JobState::Completed, Stage::Done, "", "").unwrap();
            cancel_job(&b.id).unwrap();
            let summary = summary(Some(&dir)).unwrap();
            assert_eq!(summary.total, 2);
            assert_eq!(summary.completed, 1);
            assert_eq!(summary.cancelled, 1);
            assert_eq!(summary.saved_bytes, 600);
            assert_eq!(summary.total_bytes, 2000);
        });
    }

    #[test]
    fn retry_directory_includes_completed_but_keeps_deleted_sources() {
        with_test_store(|| {
            let dir = seed_directory();
            let kept = new_job(&dir, "completed-kept.mp4", "r");
            let deleted = new_job(&dir, "completed-deleted.mp4", "r");
            for job in [&kept, &deleted] {
                for (state, stage) in [
                    (JobState::Running, Stage::Encoding),
                    (JobState::Verifying, Stage::Verifying),
                    (JobState::Finalizing, Stage::Finalizing),
                    (JobState::Completed, Stage::Done),
                ] {
                    update_state(&job.id, state, stage, "", "").unwrap();
                }
            }
            let source_dir = tempfile::tempdir().unwrap();
            let kept_source = source_dir.path().join("kept.mp4");
            std::fs::write(&kept_source, b"video").unwrap();
            let deleted_source = source_dir.path().join("deleted.mp4");
            with_conn(|conn| {
                for (id, path) in [(&kept.id, &kept_source), (&deleted.id, &deleted_source)] {
                    conn.execute(
                        "UPDATE jobs SET source_path = ?1 WHERE id = ?2",
                        params![path.to_string_lossy().to_string(), id],
                    ).unwrap();
                }
                Ok(())
            }).unwrap();

            let changed = retry_directory(&dir).unwrap();

            assert_eq!(changed, 1, "只重新排队源文件仍存在的完成记录");
            assert_eq!(get_job(&kept.id).unwrap().unwrap().state, JobState::Queued);
            assert_eq!(get_job(&deleted.id).unwrap().unwrap().state, JobState::Completed);
        });
    }

    #[test]
    fn retry_and_clear_finished() {
        with_test_store(|| {
            let dir = seed_directory();
            let job = new_job(&dir, "a.mp4", "r");
            cancel_job(&job.id).unwrap();
            assert!(retry_job(&job.id).unwrap());
            assert_eq!(get_job(&job.id).unwrap().unwrap().state, JobState::Queued);
            update_state(&job.id, JobState::Cancelled, Stage::Done, "", "").unwrap();
            assert_eq!(clear_finished("").unwrap(), 1);
            assert!(get_job(&job.id).unwrap().is_none());
        });
    }

#[test]
fn progress_is_persisted_and_clamped() {
    with_test_store(|| {
        let dir = seed_directory();
        let job = new_job(&dir, "a.mp4", "r");
        set_progress(&job.id, 42.5).unwrap();
        assert_eq!(get_job(&job.id).unwrap().unwrap().progress_percent, 42.5);
        // 越界值必须收敛，避免界面出现 180%
        set_progress(&job.id, 180.0).unwrap();
        assert_eq!(get_job(&job.id).unwrap().unwrap().progress_percent, 100.0);
    });
}
