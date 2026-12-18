//! 单文件执行流水线：校验源 → 探测 → 参数决策 → 转码 → 校验成品 → 同目录命名 → 源文件策略。
//!
//! 状态机与副作用分离：每一步先落库当前状态，崩溃后 `resume` 能按已持久化的
//! 临时文件/成品/删除标记继续，不会「源已删除但无有效成品」。

use crate::fingerprint;
use crate::paths;
use crate::probe;
use crate::process;
use crate::rules::{build_plan, FfmpegIdentity, PlanInput};
use crate::store::{dirs, index, jobs};
use crate::types::{JobProgress, JobRow, JobState, Stage};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};


/// 卷级空间预约：Drop 时自动归还，任务失败/取消都不会泄漏额度。
struct SpaceReservation {
    key: String,
    bytes: i64,
}

impl Drop for SpaceReservation {
    fn drop(&mut self) {
        let mut guard = SPACE_RESERVED.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(slot) = guard.iter_mut().find(|(key, _)| *key == self.key) {
            slot.1 = (slot.1 - self.bytes).max(0);
        }
    }
}

static SPACE_RESERVED: Mutex<Vec<(String, i64)>> = Mutex::new(Vec::new());

/// 启动前检查并占用「源体积 + 64MB」的空间额度。
fn reserve_space(dir: &Path, required: i64) -> Result<SpaceReservation, String> {
    let available = paths::available_bytes(dir)
        .ok_or_else(|| "无法读取输出目录剩余空间".to_string())? as i64;
    let key = paths::volume_key(dir);
    let mut guard = SPACE_RESERVED.lock().unwrap_or_else(|e| e.into_inner());
    let reserved: i64 = guard
        .iter()
        .filter(|(volume, _)| *volume == key)
        .map(|(_, bytes)| *bytes)
        .sum();
    if available - reserved < required {
        return Err(format!(
            "磁盘剩余空间不足（可用 {} MB，已预留 {} MB，需要约 {} MB）",
            available / 1024 / 1024,
            reserved / 1024 / 1024,
            required / 1024 / 1024
        ));
    }
    guard.push((key.clone(), required));
    Ok(SpaceReservation {
        key,
        bytes: required,
    })
}

/// 执行一个已领取（running）的任务。
pub fn execute(
    job: &JobRow,
    cancel: &AtomicBool,
    pid_slot: &Mutex<Option<u32>>,
    mut on_progress: impl FnMut(&JobProgress),
) -> Result<(), String> {
    let Some(dir) = dirs::get_directory(&job.directory_id)? else {
        finish(
            job,
            JobState::Failed,
            Stage::Done,
            "directory_missing",
            "压缩目录记录不存在",
        )?;
        return Ok(());
    };
    let config = dir.config();
    let source = PathBuf::from(&job.source_path);
    // 本任务的最新记录：源文件或规则在排队期间变化后，删除校验与策略都使用新值
    let mut owned_job = job.clone();
    let job = &mut owned_job;

    // ── 1. 源文件与指纹复核（排队期间文件可能被替换）──────────────────────
    let metadata = match std::fs::metadata(&source) {
        Ok(meta) => meta,
        Err(err) => {
            finish(
                job,
                JobState::Failed,
                Stage::Done,
                "source_missing",
                &format!("源文件不可用: {}", err),
            )?;
            return Ok(());
        }
    };
    let source_size = metadata.len() as i64;
    if source_size <= 0 {
        finish(
            job,
            JobState::Failed,
            Stage::Done,
            "source_empty",
            "源文件为空",
        )?;
        return Ok(());
    }
    let mtime = mtime_ms(&metadata);
    let fingerprint = content_fingerprint(&source, &metadata).unwrap_or_default();
    let source_changed = source_size != job.source_size
        || mtime != job.source_mtime
        || (!fingerprint.is_empty()
            && !job.source_fingerprint.is_empty()
            && fingerprint != job.source_fingerprint);

    // ── 2. 探测与参数决策 ────────────────────────────────────────────────
    let source_probe = match probe::probe_media(&source) {
        Ok(value) => value,
        Err(err) => {
            finish(
                job,
                JobState::Failed,
                Stage::Done,
                "probe_failed",
                &format!("无法识别媒体信息: {}", err),
            )?;
            return Ok(());
        }
    };
    let plan = build_plan(PlanInput {
        probe: &source_probe,
        config: &config,
        source_path: &source,
        ffmpeg: ffmpeg_identity(),
    });
    if !plan.skip_reason.is_empty() {
        finish(job, JobState::Skipped, Stage::Done, "skipped", &plan.skip_reason)?;
        return Ok(());
    }
    let rule_fingerprint = plan.rule_fingerprint.clone();
    let rule_changed = rule_fingerprint != job.rule_fingerprint;
    // 落库参数快照：恢复时据此判断成品应包含哪些流
    let _ = jobs::set_params_snapshot(&job.id, &plan.params_json);

    // 内容/规则与入队时不一致时刷新记录，后续删除校验与策略都以最新值为准
    if source_changed || rule_changed {
        jobs::insert_job(jobs::NewJob {
            directory_id: job.directory_id.clone(),
            rel_path: job.rel_path.clone(),
            source_path: job.source_path.clone(),
            source_size,
            source_mtime: mtime,
            source_fingerprint: fingerprint.clone(),
            probe_fingerprint: fingerprint::probe_fingerprint(&source_probe),
            rule_fingerprint: rule_fingerprint.clone(),
            preset: plan.preset.clone(),
            media_duration_ms: source_probe.duration_ms,
            src_video_bitrate: source_probe.video_bitrate(),
            src_audio_bitrates: serde_json::to_string(&source_probe.audio_bitrates())
                .unwrap_or_else(|_| "[]".to_string()),
            params_snapshot: plan.params_json.clone(),
            reuse: None,
        })?;
        // insert_job 对 running 记录只刷新体积/指纹，不会改状态；本地同步一份新值
        job.source_size = source_size;
        job.source_mtime = mtime;
        job.source_fingerprint = fingerprint.clone();
        job.rule_fingerprint = rule_fingerprint.clone();
        job.preset = plan.preset.clone();
        job.params_snapshot = plan.params_json.clone();
        job.media_duration_ms = source_probe.duration_ms;
    }

    // ── 3. 已有同规则成品直接复用（不重复编码）───────────────────────────
    // 先看本任务自己的已校验成品（重试/删除策略变化时不必重新编码）
    if !source_changed && !rule_changed && job.verified && !job.final_path.is_empty() {
        let existing_path = PathBuf::from(&job.final_path);
        if existing_path.is_file() {
            let need_video = plan.video_codec != "none";
            let need_audio = plan.audio_codec != "none";
            if let Ok(existing) = source_policy::verify_output(
                &existing_path,
                &source_probe,
                need_video,
                need_audio,
            ) {
                if (job.output_fingerprint.is_empty()
                    || existing.fingerprint == job.output_fingerprint)
                    && existing.size < source_size
                {
                    let record = jobs::OutputRecord {
                        output_path: job.output_path.clone(),
                        final_path: job.final_path.clone(),
                        output_size: existing.size,
                        output_fingerprint: existing.fingerprint,
                        out_video_bitrate: existing.video_bitrate,
                        out_audio_bitrates: existing.audio_bitrates,
                    };
                    source_policy::apply_policy_for_existing(job, &dir, &plan, record)?;
                    return Ok(());
                }
            }
        }
    }
    if let Some(reused) = source_policy::reuse_existing_output(
        job,
        &dir,
        &plan,
        &fingerprint,
        &rule_fingerprint,
    ) {
        source_policy::apply_policy_for_existing(job, &dir, &plan, reused)?;
        return Ok(());
    }

    // ── 4. 磁盘空间与输出路径 ───────────────────────────────────────────
    let temp_path = paths::temp_output_path(&source, &plan.output_extension, &job.id);
    let output_dir = temp_path.parent().unwrap_or_else(|| Path::new("."));
    if !paths::same_volume(&source, output_dir) {
        finish(
            job,
            JobState::Failed,
            Stage::Done,
            "cross_volume",
            "临时文件与源文件不在同一卷，无法原子替换",
        )?;
        return Ok(());
    }
    // 并发任务按卷共享预留额度，避免多个任务各自看到同一份剩余空间而全部启动。
    let _space = match reserve_space(output_dir, source_size + 64 * 1024 * 1024) {
        Ok(reservation) => reservation,
        Err(message) => {
            finish(job, JobState::Failed, Stage::Done, "disk_space", &message)?;
            return Ok(());
        }
    };
    if crate::fault::error_requested(crate::fault::FaultPoint::DiskSpace) {
        finish(
            job,
            JobState::Failed,
            Stage::Done,
            "disk_space",
            "测试注入：磁盘空间不足",
        )?;
        return Ok(());
    }
    let _ = jobs::set_temp_path(&job.id, &temp_path.to_string_lossy());
    if crate::fault::error_requested(crate::fault::FaultPoint::ReadOnly) {
        finish(
            job,
            JobState::Failed,
            Stage::Done,
            "temp_unwritable",
            "测试注入：输出目录只读",
        )?;
        return Ok(());
    }
    if let Err(err) = std::fs::remove_file(&temp_path) {
        if err.kind() != std::io::ErrorKind::NotFound {
            finish(
                job,
                JobState::Failed,
                Stage::Done,
                "temp_unwritable",
                &format!("无法准备临时文件: {}", err),
            )?;
            return Ok(());
        }
    }

    // ── 5. 转码 ─────────────────────────────────────────────────────────
    let mut args = plan.args.clone();
    args.push(temp_path.to_string_lossy().to_string());
    let mut last_persist = Instant::now();
    let mut last_percent = job.progress_percent;
    let outcome = process::run_ffmpeg(
        &args,
        source_probe.duration_ms,
        &job.id,
        cancel,
        pid_slot,
        |progress| {
            // 数据库按 2 秒 / 2% 节流；界面进度仍走内存回调，不被写库拖慢
            if progress.percent - last_percent >= 2.0
                || last_persist.elapsed() >= Duration::from_secs(2)
            {
                last_persist = Instant::now();
                last_percent = progress.percent;
                let _ = jobs::set_progress(&job.id, progress.percent);
            }
            on_progress(progress);
        },
    )?;
    if outcome.status == process::RunStatus::Cancelled || cancel.load(Ordering::SeqCst) {
        cleanup_temp(&temp_path);
        // 正常退出应用导致的停止要按 interrupted 记录，重启后自动继续；
        // 用户主动取消才是终态 cancelled。
        let next = if crate::SHUTTING_DOWN.load(Ordering::SeqCst) {
            JobState::Interrupted
        } else {
            JobState::Cancelled
        };
        finish(job, next, Stage::Done, "cancelled", "已取消")?;
        return Ok(());
    }
    if let process::RunStatus::Failed(code) = outcome.status {
        cleanup_temp(&temp_path);
        finish(
            job,
            JobState::Failed,
            Stage::Done,
            "ffmpeg_failed",
            &format!(
                "FFmpeg 退出码 {}：{}",
                code,
                summarize_error(&outcome.stderr)
            ),
        )?;
        return Ok(());
    }

    // ── 6. 成品校验 ─────────────────────────────────────────────────────
    if !verify_state(job, JobState::Verifying, Stage::Verifying) {
        cleanup_temp(&temp_path);
        return Ok(());
    }
    crate::fault::hit(crate::fault::FaultPoint::Verifying);
    let need_video = plan.video_codec != "none";
    let need_audio = plan.audio_codec != "none";
    let output = match verify_output(&temp_path, &source_probe, need_video, need_audio) {
        Ok(info) => info,
        Err(err) => {
            cleanup_temp(&temp_path);
            finish(
                job,
                JobState::Failed,
                Stage::Done,
                "output_invalid",
                &format!("成品校验失败: {}", err),
            )?;
            return Ok(());
        }
    };

    // 输出变大：删除本次成品，保留源文件
    if output.size >= source_size {
        cleanup_temp(&temp_path);
        finish(
            job,
            JobState::Skipped,
            Stage::Done,
            "no_gain",
            &format!(
                "压缩无收益（原 {} 字节，成品 {} 字节），已保留原文件",
                source_size, output.size
            ),
        )?;
        return Ok(());
    }

    // ── 7. 最终化 ───────────────────────────────────────────────────────
    if !verify_state(job, JobState::Finalizing, Stage::Finalizing) {
        cleanup_temp(&temp_path);
        return Ok(());
    }
    source_policy::finalize_output(job, &dir, &plan, &source, &temp_path, &output, &source_probe)
}

/// 校验/最终化阶段的状态推进；任务已被取消时返回 false 并清理。
fn verify_state(job: &JobRow, state: JobState, stage: Stage) -> bool {
    match jobs::update_state(&job.id, state, stage, "", "") {
        Ok(true) => true,
        Ok(false) => {
            // 例如用户在这期间取消了任务：不要把任务改回完成
            false
        }
        Err(_) => false,
    }
}


pub mod source_policy;

pub use source_policy::{remove_source_and_restore_name, resume, verify_output, OutputInfo};

/// 本机 ffmpeg 能力缓存：版本/编码器在进程生命周期内不变。
fn ffmpeg_identity() -> &'static FfmpegIdentity {
    static IDENTITY: OnceLock<FfmpegIdentity> = OnceLock::new();
    IDENTITY.get_or_init(|| FfmpegIdentity {
        version: probe::ffmpeg_version(),
        encoders: probe::ffmpeg_encoders(),
    })
}

/// 内容指纹（带缓存）：大小/mtime/文件身份不变时命中缓存。
pub fn content_fingerprint(path: &Path, metadata: &std::fs::Metadata) -> Option<String> {
    let key = paths::path_key(path);
    let size = metadata.len() as i64;
    let mtime = mtime_ms(metadata);
    let identity = paths::file_identity(metadata, path);
    if let Some(cached) = index::cached_content_fingerprint(&key, size, mtime, &identity) {
        return Some(cached);
    }
    let computed = fingerprint::sha256_file(path).ok()?;
    let _ = index::store_content_fingerprint(&key, size, mtime, &identity, &computed);
    Some(computed)
}

pub fn mtime_ms(metadata: &std::fs::Metadata) -> i64 {
    metadata
        .modified()
        .ok()
        .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|duration| duration.as_millis() as i64)
        .unwrap_or(0)
}

pub(super) fn cleanup_temp(path: &Path) {
    let _ = std::fs::remove_file(path);
}

fn summarize_error(stderr: &str) -> String {
    let line = stderr
        .lines()
        .rev()
        .find(|line| !line.trim().is_empty())
        .unwrap_or("");
    line.trim().chars().take(300).collect()
}

pub(super) fn finish(
    job: &JobRow,
    state: JobState,
    stage: Stage,
    code: &str,
    message: &str,
) -> Result<(), String> {
    if !jobs::finish_job(&job.id, state, stage, code, message)? {
        // 状态机拒绝（例如已取消）：不要覆盖用户的取消结果，只清理临时文件。
        // 这里是「任务卡在中间状态」的最可能来源，必须留日志。
        slime_logger::sw_warn!(
            "[compression] 任务 {} 的状态转移被拒绝: -> {} ({})",
            job.id,
            state.as_str(),
            code
        );
        if !job.temp_path.is_empty() {
            cleanup_temp(Path::new(&job.temp_path));
        }
    }
    Ok(())
}

/// 取消后清理：删除本任务的临时文件（不碰成品）。
pub fn cleanup_cancelled_artifact(temp_path: &str) {
    if temp_path.is_empty() {
        return;
    }
    let path = Path::new(temp_path);
    if paths::is_part_file(path) {
        cleanup_temp(path);
    }
}

/// 供调度器记录目录扫描态用。
pub fn release_scheduler_temp(job: &JobRow) {
    cleanup_cancelled_artifact(&job.temp_path);
}

#[cfg(test)]
mod tests;
