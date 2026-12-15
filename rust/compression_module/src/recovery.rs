//! 启动恢复：清理残留进程、重新排队被打断的任务、继续校验/最终化/删除/改名。
//!
//! 原则（PRD §4.6）：
//! - 只按持久化的 PID + 启动时间 + 本任务临时路径核对后结束残留 FFmpeg，禁止 `pkill ffmpeg`；
//! - 只有未完成临时文件时从头重新编码，不谎称支持断点续传；
//! - 成品已就位时先校验再继续最终化；
//! - 源文件删除结果未知且源仍在 → `needs_attention`，绝不自动再删一次；
//! - 待确认删除在重启后仍然等用户确认。

use crate::pipeline;
use crate::process;
use crate::store::{self, jobs};
use crate::types::{JobState, Stage, MAX_JOB_ATTEMPTS};

/// 执行一次完整恢复；可重复调用（幂等）。
pub fn recover_all() {
    cleanup_stale_processes();
    requeue_interrupted();
    resume_half_done();
    store::bump_data_version();
}

/// 结束「确认属于本工具」的残留 FFmpeg。
fn cleanup_stale_processes() {
    for (job_id, pid, signature) in jobs::active_processes() {
        let alive = process::pid_alive(pid);
        let signature_ok = signature.is_empty()
            || process::process_signature(pid).as_deref() == Some(signature.as_str());
        let job = jobs::get_job(&job_id).ok().flatten();
        let temp_matches = job
            .as_ref()
            .map(|job| {
                !job.temp_path.is_empty()
                    && process::process_command_line(pid)
                        .map(|command| command.contains(&job.temp_path))
                        .unwrap_or(false)
            })
            .unwrap_or(false);
        // 三条同时满足才结束进程：存活、启动时间一致、命令行引用了本任务临时文件
        if alive && signature_ok && temp_matches {
            slime_logger::sw_warn!(
                "[compression] 清理上次崩溃遗留的转码进程 pid={} job={}",
                pid,
                job_id
            );
            process::kill_process_tree_hard(pid);
        }
        jobs::clear_process(&job_id);
    }
}

/// `running` / `interrupted`：清理临时文件后重新排队，连续失败达上限则标记失败。
fn requeue_interrupted() {
    let jobs = jobs::jobs_in_states(&[JobState::Running, JobState::Interrupted]).unwrap_or_default();
    if !jobs.is_empty() {
        slime_logger::sw_info!("[compression] 恢复 {} 个中断任务", jobs.len());
    }
    for job in jobs {
        pipeline::cleanup_cancelled_artifact(&job.temp_path);
        let recover = jobs::bump_recover_count(&job.id);
        if job.attempt_count.max(recover) >= MAX_JOB_ATTEMPTS {
            let _ = jobs::finish_job(
                &job.id,
                JobState::Failed,
                Stage::Done,
                "too_many_attempts",
                "连续多次启动失败，已停止自动重试，可手动重试",
            );
            continue;
        }
        if job.state == JobState::Running {
            let _ = jobs::update_state(&job.id, JobState::Interrupted, Stage::Encoding, "", "");
        }
        let _ = jobs::update_state(
            &job.id,
            JobState::Queued,
            Stage::Discovered,
            "",
            "",
        );
    }
}

/// `verifying` / `finalizing` / `deleting_source` / `restoring_name`：按已落库的中间产物继续。
fn resume_half_done() {
    let pending = jobs::jobs_in_states(&[
        JobState::Verifying,
        JobState::Finalizing,
        JobState::DeletingSource,
        JobState::RestoringName,
    ])
    .unwrap_or_default();
    for job in pending {
        if let Err(err) = pipeline::resume(&job) {
            slime_logger::sw_warn!("[compression] 恢复任务 {} 失败: {}", job.id, err);
            let _ = jobs::finish_job(
                &job.id,
                JobState::NeedsAttention,
                Stage::Done,
                "resume_failed",
                &format!("恢复失败: {}", err),
            );
        }
    }
}

/// 结束进程后、重新排队前，清理已失效任务的临时文件。
pub fn cleanup_orphan_temp_files() {
    for state in [JobState::Queued, JobState::Skipped, JobState::Failed, JobState::Cancelled] {
        for job in jobs::jobs_in_states(&[state]).unwrap_or_default() {
            if !job.temp_path.is_empty() && job.output_path.is_empty() {
                pipeline::cleanup_cancelled_artifact(&job.temp_path);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::tests::with_test_store;
    use crate::types::{DirectoryConfig, Preset, SourcePolicy};

    fn seed_job(dir_id: &str, name: &str) -> crate::types::JobRow {
        jobs::insert_job(jobs::NewJob {
            directory_id: dir_id.to_string(),
            rel_path: name.to_string(),
            source_path: format!("/media/{name}"),
            source_size: 100,
            source_mtime: 1,
            source_fingerprint: "fp".into(),
            probe_fingerprint: "pp".into(),
            rule_fingerprint: "rp".into(),
            preset: "quality".into(),
            media_duration_ms: 1000,
            src_video_bitrate: 100,
            src_audio_bitrates: "[]".into(),
            params_snapshot: String::new(),
            reuse: None,
        })
        .unwrap()
    }

    #[test]
    fn interrupted_running_jobs_are_requeued() {
        with_test_store(|| {
            let config = DirectoryConfig {
                path: "/media".into(),
                preset: Preset::Quality,
                include_audio: true,
                include_video: true,
                resize_enabled: false,
                max_long_edge: 0,
                video_bitrate_bps: 0,
                source_policy: SourcePolicy::Keep,
            };
            let dir = crate::store::dirs::insert_directory(&config, "/media", "b")
                .unwrap()
                .0;
            let job = seed_job(&dir.id, "a.mp4");
            jobs::mark_running(&job.id).unwrap();
            assert_eq!(jobs::get_job(&job.id).unwrap().unwrap().state, JobState::Running);
            recover_all();
            let recovered = jobs::get_job(&job.id).unwrap().unwrap();
            assert_eq!(recovered.state, JobState::Queued);
            assert!(recovered.recover_count >= 1);
        });
    }

    #[test]
    fn pending_delete_confirmation_survives_restart() {
        with_test_store(|| {
            let config = DirectoryConfig {
                path: "/media".into(),
                preset: Preset::Quality,
                include_audio: true,
                include_video: true,
                resize_enabled: false,
                max_long_edge: 0,
                video_bitrate_bps: 0,
                source_policy: SourcePolicy::ConfirmAfterBatch,
            };
            let dir = crate::store::dirs::insert_directory(&config, "/media", "b")
                .unwrap()
                .0;
            let job = seed_job(&dir.id, "a.mp4");
            jobs::mark_running(&job.id).unwrap();
            jobs::update_state(&job.id, JobState::Verifying, Stage::Verifying, "", "").unwrap();
            jobs::update_state(&job.id, JobState::Finalizing, Stage::Finalizing, "", "").unwrap();
            jobs::update_state(
                &job.id,
                JobState::PendingDeleteConfirmation,
                Stage::Done,
                "",
                "",
            )
            .unwrap();
            recover_all();
            // 待确认记录不得被自动删除，也不会变成完成
            assert_eq!(
                jobs::get_job(&job.id).unwrap().unwrap().state,
                JobState::PendingDeleteConfirmation
            );
        });
    }

    #[test]
    fn delete_unknown_after_crash_needs_attention() {
        with_test_store(|| {
            let config = DirectoryConfig {
                path: "/media".into(),
                preset: Preset::Quality,
                include_audio: true,
                include_video: true,
                resize_enabled: false,
                max_long_edge: 0,
                video_bitrate_bps: 0,
                source_policy: SourcePolicy::DeletePermanent,
            };
            let dir = crate::store::dirs::insert_directory(&config, "/media", "b")
                .unwrap()
                .0;
            let job = seed_job(&dir.id, "a.mp4");
            jobs::mark_running(&job.id).unwrap();
            jobs::update_state(&job.id, JobState::Verifying, Stage::Verifying, "", "").unwrap();
            jobs::update_state(&job.id, JobState::Finalizing, Stage::Finalizing, "", "").unwrap();
            jobs::update_state(&job.id, JobState::DeletingSource, Stage::DeletingSource, "", "")
                .unwrap();
            recover_all();
            assert_eq!(
                jobs::get_job(&job.id).unwrap().unwrap().state,
                JobState::NeedsAttention
            );
        });
    }
}
