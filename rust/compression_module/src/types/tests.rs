
    use super::*;

    #[test]
    fn preset_parse_accepts_aliases_and_chinese() {
        assert_eq!(Preset::parse("quality"), Some(Preset::Quality));
        assert_eq!(Preset::parse("质量优先"), Some(Preset::Quality));
        assert_eq!(Preset::parse("AUDIO_FIRST"), Some(Preset::AudioFirst));
        assert_eq!(Preset::parse("unknown"), None);
    }

    #[test]
    fn source_policy_parse_and_removes_source() {
        assert_eq!(SourcePolicy::parse("keep"), Some(SourcePolicy::Keep));
        assert_eq!(
            SourcePolicy::parse("delete_if_over_5"),
            Some(SourcePolicy::DeleteIfOver5Percent)
        );
        assert!(!SourcePolicy::Keep.removes_source());
        assert!(SourcePolicy::Trash.removes_source());
        assert!(SourcePolicy::ConfirmAfterBatch.removes_source());
    }

    #[test]
    fn state_machine_blocks_late_events_after_cancel() {
        assert!(JobState::Queued.can_transition_to(JobState::Running));
        assert!(JobState::Running.can_transition_to(JobState::Cancelled));
        // 探测后、进入编码前也可能判定无需压缩并直接跳过。
        assert!(JobState::Running.can_transition_to(JobState::Skipped));
        // 取消后迟到的进程事件不能把任务写回 completed
        assert!(!JobState::Cancelled.can_transition_to(JobState::Completed));
        assert!(!JobState::Completed.can_transition_to(JobState::Queued));
        // 全量确认必须经过 pending_delete_confirmation
        assert!(JobState::Finalizing.can_transition_to(JobState::PendingDeleteConfirmation));
        // 校验阶段发现成品没有收益时允许直接跳过
        assert!(JobState::Verifying.can_transition_to(JobState::Skipped));
        assert!(JobState::PendingDeleteConfirmation.can_transition_to(JobState::DeletingSource));
    }

    #[test]
    fn cancelled_jobs_are_not_part_of_effective_total() {
        assert!(JobState::Completed.counts_as_effective());
        assert!(JobState::Failed.counts_as_effective());
        assert!(!JobState::Cancelled.counts_as_effective());
        // 待确认删除还没处理完源文件，不算「已处理」
        assert!(!JobState::PendingDeleteConfirmation.is_finished_for_progress());
    }

    #[test]
    fn five_percent_threshold_is_strict() {
        // 恰好 5% 不删
        assert!(!strictly_over_direct_delete_threshold(1000, 950));
        // 略高于 5% 才删
        assert!(strictly_over_direct_delete_threshold(1000, 949));
        // 变大不删
        assert!(!strictly_over_direct_delete_threshold(1000, 1200));
        // 非法体积不删
        assert!(!strictly_over_direct_delete_threshold(0, 100));
    }

    #[test]
    fn directory_validation_rejects_empty_media_and_unknown_bitrate() {
        let base = DirectoryConfig {
            path: "/tmp/x".into(),
            preset: Preset::Quality,
            include_audio: false,
            include_video: false,
            resize_enabled: false,
            max_long_edge: 0,
            video_bitrate_bps: 0,
            source_policy: SourcePolicy::Keep,
        };
        assert!(base.validate().is_err());
        let ok = DirectoryConfig {
            include_video: true,
            ..base.clone()
        };
        assert!(ok.validate().is_ok());
        let bad = DirectoryConfig {
            include_video: true,
            resize_enabled: true,
            max_long_edge: 4096,
            ..base
        };
        assert!(bad.validate().is_err());
    }

    #[test]
    fn savings_ratio_handles_zero_size() {
        let mut job = JobRow {
            id: "1".into(),
            directory_id: "d".into(),
            rel_path: "a.mp4".into(),
            source_path: "/tmp/a.mp4".into(),
            source_size: 2000,
            source_mtime: 0,
            source_fingerprint: String::new(),
            probe_fingerprint: String::new(),
            rule_fingerprint: String::new(),
            state: JobState::Completed,
            stage: "done".into(),
            preset: "quality".into(),
            params_snapshot: String::new(),
            attempt_count: 1,
            recover_count: 0,
            active_ms: 0,
            run_started_at: 0,
            temp_path: String::new(),
            output_path: String::new(),
            final_path: String::new(),
            output_fingerprint: String::new(),
            output_size: 1000,
            media_duration_ms: 0,
            src_video_bitrate: 0,
            src_audio_bitrates: String::new(),
            out_video_bitrate: 0,
            out_audio_bitrates: String::new(),
            verified: true,
            source_removed: false,
            delete_state: "none".into(),
            delete_request_id: String::new(),
            pending_op: String::new(),
            error_code: String::new(),
            error_message: String::new(),
            reused: false,
            finished_at: 0,
            created_at: 0,
            updated_at: 0,
            progress_percent: 0.0,
        };
        assert_eq!(job.saved_bytes(), 1000);
        assert!((job.savings_ratio() - 0.5).abs() < 1e-9);
        job.output_size = 0;
        assert_eq!(job.savings_ratio(), 0.0);
    }
