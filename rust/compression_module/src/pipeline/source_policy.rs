//! 成品校验、同目录命名与源文件策略（最终化阶段）。
//!
//! 单独成文件的原因：这段是「删除源文件」的唯一执行点，必须集中、可审查；
//! 任何新增的删除/改名路径都要经过 `finish_or_policy` → `remove_source_and_restore_name`。

use super::{cleanup_temp, content_fingerprint, finish, verify_state};
use crate::fingerprint;
use crate::paths;
use crate::probe;
use crate::store::jobs::OutputRecord;
use crate::store::{dirs, index, jobs};
use crate::trash;
use crate::types::{CompressionPlan, DirectoryRow, JobRow, JobState, MediaProbe, Stage};
use std::collections::HashSet;
use std::path::{Path, PathBuf};

/// 成品校验结果。
#[derive(Debug, Clone)]
pub struct OutputInfo {
    pub size: i64,
    pub fingerprint: String,
    pub video_bitrate: i64,
    pub audio_bitrates: String,
    pub duration_ms: i64,
}

pub(super) fn finalize_output(
    job: &JobRow,
    dir: &DirectoryRow,
    plan: &CompressionPlan,
    source: &Path,
    temp_path: &Path,
    output: &OutputInfo,
    source_probe: &MediaProbe,
) -> Result<(), String> {
    let taken: HashSet<String> = HashSet::new();
    let mut final_path = paths::unique_compressed_path(source, &plan.output_extension, &taken);

    // 同名成品存在时：内容指纹与规则都与本次一致 → 复用，删掉本次临时文件
    if final_path.exists() {
        if let Ok(existing) = verify_output(&final_path, source_probe, false, false) {
            if existing.fingerprint == output.fingerprint {
                if paths::path_key(temp_path) != paths::path_key(&final_path) {
                    cleanup_temp(temp_path);
                }
                let record = OutputRecord {
                    output_path: final_path.to_string_lossy().to_string(),
                    final_path: final_path.to_string_lossy().to_string(),
                    output_size: existing.size,
                    output_fingerprint: existing.fingerprint,
                    out_video_bitrate: existing.video_bitrate,
                    out_audio_bitrates: existing.audio_bitrates,
                };
                jobs::set_output(&job.id, &record)?;
                index::insert_output(
                    &record.output_fingerprint,
                    &plan.rule_fingerprint,
                    &paths::path_key(Path::new(&record.final_path)),
                    &job.directory_id,
                    &job.id,
                )?;
                return finish_or_policy(job, dir, plan, source, &record);
            }
        }
        // 否则换一个不覆盖无关旧成品的名字
        final_path = paths::unique_compressed_path(source, &plan.output_extension, &taken_set(&final_path));
    }

    if let Err(err) = std::fs::rename(temp_path, &final_path) {
        cleanup_temp(temp_path);
        finish(
            job,
            JobState::Failed,
            Stage::Done,
            "rename_failed",
            &format!("重命名成品失败: {}", err),
        )?;
        return Ok(());
    }
    crate::fault::hit(crate::fault::FaultPoint::FinalizedOutput);
    let record = OutputRecord {
        output_path: final_path.to_string_lossy().to_string(),
        final_path: final_path.to_string_lossy().to_string(),
        output_size: output.size,
        output_fingerprint: output.fingerprint.clone(),
        out_video_bitrate: output.video_bitrate,
        out_audio_bitrates: output.audio_bitrates.clone(),
    };
    jobs::set_output(&job.id, &record)?;
    index::insert_output(
        &record.output_fingerprint,
        &plan.rule_fingerprint,
        &paths::path_key(Path::new(&record.final_path)),
        &job.directory_id,
        &job.id,
    )?;
    finish_or_policy(job, dir, plan, source, &record)
}

fn taken_set(path: &Path) -> HashSet<String> {
    let mut set = HashSet::new();
    set.insert(paths::path_key(path));
    set
}

/// 按目录的源文件策略收尾。`plan` 只用于判断容器是否与源一致。
fn finish_or_policy(
    job: &JobRow,
    dir: &DirectoryRow,
    plan: &CompressionPlan,
    source: &Path,
    record: &OutputRecord,
) -> Result<(), String> {
    match dir.source_policy {
        crate::types::SourcePolicy::Keep => finish(
            job,
            JobState::Completed,
            Stage::Done,
            "",
            "",
        ),
        crate::types::SourcePolicy::ConfirmAfterBatch => {
            // 与自动删除相同：容器/扩展名变化时无法恢复原文件名，
            // 因而不能把源文件列为删除候选，否则确认后会得到扩展名错误的成品。
            let source_ext = paths::extension_lower(source);
            if source_ext != plan.output_extension {
                jobs::set_delete_state(&job.id, "kept_container_changed", "")?;
                return finish(
                    job,
                    JobState::Completed,
                    Stage::Done,
                    "container_changed",
                    "输出容器与源扩展名不一致，已保留源文件与 .compressed 成品",
                );
            }
            jobs::set_delete_state(&job.id, "candidate", "")?;
            dirs::set_delete_confirm_state(&dir.id, "pending")?;
            finish(
                job,
                JobState::PendingDeleteConfirmation,
                Stage::Done,
                "",
                "",
            )
        }
        policy => {
            // 无法保持容器/扩展名一致时不删除源、不改名
            let source_ext = paths::extension_lower(source);
            if source_ext != plan.output_extension {
                jobs::set_delete_state(&job.id, "kept_container_changed", "")?;
                return finish(
                    job,
                    JobState::Completed,
                    Stage::Done,
                    "container_changed",
                    "输出容器与源扩展名不一致，已保留源文件与 .compressed 成品",
                );
            }
            if policy == crate::types::SourcePolicy::DeleteIfOver5Percent
                && !crate::types::strictly_over_direct_delete_threshold(
                    job.source_size,
                    record.output_size,
                )
            {
                jobs::set_delete_state(&job.id, "kept_below_threshold", "")?;
                return finish(
                    job,
                    JobState::Completed,
                    Stage::Done,
                    "below_threshold",
                    "节省率未超过 5%，已保留源文件与 .compressed 成品",
                );
            }
            remove_source_and_restore_name(job, dir, source, record, policy)
        }
    }
}

/// 删除/改名前的最后一道路径复核：集合根必须可解析且安全，
/// 目标不得是符号链接，canonical 后必须仍位于该压缩目录根之下。
fn validate_path_under_root(dir: &DirectoryRow, target: &Path) -> Result<PathBuf, String> {
    let root = std::fs::canonicalize(&dir.root_path)
        .map_err(|e| format!("压缩根目录不可访问: {}", e))?;
    if db_module::path_safety::is_forbidden_root(&root) {
        return Err("压缩根目录位于禁止操作的位置".to_string());
    }
    let meta = std::fs::symlink_metadata(target)
        .map_err(|e| format!("目标不可访问 {}: {}", target.display(), e))?;
    if meta.file_type().is_symlink() {
        return Err(format!("拒绝跟随符号链接: {}", target.display()));
    }
    if !meta.is_file() {
        return Err(format!("目标不是普通文件: {}", target.display()));
    }
    let real = target
        .canonicalize()
        .map_err(|e| format!("目标路径解析失败 {}: {}", target.display(), e))?;
    if real.strip_prefix(&root).is_err() {
        return Err(format!("目标不在压缩目录根内: {}", real.display()));
    }
    Ok(real)
}

/// 执行「删除/回收源文件 → 成品改回原名」。每一步都先落库，崩溃可续。
pub fn remove_source_and_restore_name(
    job: &JobRow,
    dir: &DirectoryRow,
    source: &Path,
    record: &OutputRecord,
    policy: crate::types::SourcePolicy,
) -> Result<(), String> {
    if !verify_state(job, JobState::DeletingSource, Stage::DeletingSource) {
        return Ok(());
    }
    // 最后一道不可绕过的保护：旧版本可能已把容器变化任务列为候选，
    // 或崩溃恢复时只恢复了 JobRow。此处以持久化规则快照为准，绝不删除/改名。
    let plan = plan_from_snapshot(job);
    let source_ext = paths::extension_lower(source);
    if plan.output_extension.is_empty() || source_ext != plan.output_extension {
        jobs::set_delete_state(&job.id, "kept_container_changed", "")?;
        return finish(
            job,
            JobState::Completed,
            Stage::Done,
            "container_changed",
            "输出容器与源扩展名不一致或规则快照缺失，已保留源文件与 .compressed 成品",
        );
    }
    jobs::set_delete_state(&job.id, "running", "")?;
    // 删除前重新校验路径：源文件必须是压缩根内的普通文件，拒绝符号链接/越界目标
    let validated_source = match validate_path_under_root(dir, source) {
        Ok(real) => real,
        Err(err) => {
            jobs::set_delete_state(&job.id, "failed", "")?;
            return finish(
                job,
                JobState::NeedsAttention,
                Stage::Done,
                "source_path_denied",
                &format!("删除源文件前路径校验拒绝: {}", err),
            );
        }
    };
    // 删除前再次核对源身份：体积/mtime/内容指纹任一不符都不删
    let metadata = match std::fs::symlink_metadata(&validated_source) {
        Ok(meta) => meta,
        Err(err) => {
            jobs::set_delete_state(&job.id, "failed", "")?;
            return finish(
                job,
                JobState::NeedsAttention,
                Stage::Done,
                "source_missing_before_delete",
                &format!("删除源文件前发现源不可用: {}", err),
            );
        }
    };
    let current_fp = content_fingerprint(&validated_source, &metadata).unwrap_or_default();
    if metadata.len() as i64 != job.source_size
        || (!job.source_fingerprint.is_empty() && current_fp != job.source_fingerprint)
    {
        jobs::set_delete_state(&job.id, "failed", "")?;
        return finish(
            job,
            JobState::NeedsAttention,
            Stage::Done,
            "source_changed_before_delete",
            "源文件在删除前发生变化，已保留源文件与成品",
        );
    }

    let delete_result = match policy {
        crate::types::SourcePolicy::Trash => trash::move_to_trash(&validated_source),
        _ => std::fs::remove_file(&validated_source)
            .map(|_| "已永久删除源文件".to_string())
            .map_err(|e| format!("删除源文件失败: {}", e)),
    };
    if let Err(err) = delete_result {
        jobs::set_delete_state(&job.id, "failed", "")?;
        return finish(
            job,
            JobState::NeedsAttention,
            Stage::Done,
            "source_delete_failed",
            &err,
        );
    }
    let _ = jobs::set_source_removed(&job.id, true);
    jobs::set_delete_state(
        &job.id,
        if policy == crate::types::SourcePolicy::Trash {
            "recycled"
        } else {
            "deleted"
        },
        "",
    )?;
    crate::fault::hit(crate::fault::FaultPoint::AfterSourceDelete);

    // 成品改回原名；原路径被占用时绝不覆盖
    if !verify_state(job, JobState::RestoringName, Stage::RestoringName) {
        return Ok(());
    }
    crate::fault::hit(crate::fault::FaultPoint::BeforeRestoreName);
    restore_name_only(job, dir, source, record)
}

/// 只做「成品改回原名」：删除动作已完成，不能再次删除源文件。
fn restore_name_only(
    job: &JobRow,
    dir: &DirectoryRow,
    source: &Path,
    record: &OutputRecord,
) -> Result<(), String> {
    if source.exists() {
        // 原路径出现新文件：内容与成品一致则视为已就位，否则转人工处理
        let existing_fp = std::fs::metadata(source)
            .ok()
            .and_then(|meta| content_fingerprint(source, &meta))
            .unwrap_or_default();
        if !existing_fp.is_empty() && existing_fp == record.output_fingerprint {
            let final_path = Path::new(&record.final_path);
            if paths::path_key(final_path) != paths::path_key(source) {
                let _ = index::remove_output_by_path(&paths::path_key(final_path));
                cleanup_temp(final_path);
            }
            let _ = index::remove_output_by_path(&paths::path_key(source));
            index::insert_output(
                &record.output_fingerprint,
                &job.rule_fingerprint,
                &paths::path_key(source),
                &job.directory_id,
                &job.id,
            )?;
            let _ = dirs::set_delete_confirm_state(&dir.id, "done");
            return finish(job, JobState::Completed, Stage::Done, "", "");
        }
        return finish(
            job,
            JobState::NeedsAttention,
            Stage::Done,
            "restore_conflict",
            "原文件名已被其他文件占用，已保留成品供人工处理",
        );
    }
    let final_path = PathBuf::from(&record.final_path);
    if !final_path.exists() {
        return finish(
            job,
            JobState::NeedsAttention,
            Stage::Done,
            "artifact_lost",
            "成品文件不存在，无法改回原名",
        );
    }
    // 改回原名属于写路径，同样要复核源/成品都在压缩根内且不是符号链接
    let validated_final = match validate_path_under_root(dir, &final_path) {
        Ok(real) => real,
        Err(err) => {
            return finish(
                job,
                JobState::NeedsAttention,
                Stage::Done,
                "artifact_path_denied",
                &format!("成品改回原名路径校验拒绝: {}", err),
            );
        }
    };
    let source_parent = source
        .parent()
        .and_then(|parent| std::fs::canonicalize(parent).ok());
    let root_real = std::fs::canonicalize(&dir.root_path).ok();
    let source_ok = source_parent
        .zip(root_real)
        .map(|(parent, root)| parent.strip_prefix(&root).is_ok())
        .unwrap_or(false);
    if !source_ok {
        return finish(
            job,
            JobState::NeedsAttention,
            Stage::Done,
            "restore_path_denied",
            "还原目标目录不在压缩根目录内，已保留成品供人工处理",
        );
    }
    if let Err(err) = std::fs::rename(&validated_final, source) {
        return finish(
            job,
            JobState::NeedsAttention,
            Stage::Done,
            "restore_failed",
            &format!("成品改回原名失败: {}", err),
        );
    }
    // 成品身份索引跟随最终路径更新
    let _ = index::remove_output_by_path(&paths::path_key(&final_path));
    index::insert_output(
        &record.output_fingerprint,
        &job.rule_fingerprint,
        &paths::path_key(source),
        &job.directory_id,
        &job.id,
    )?;
    let _ = dirs::set_delete_confirm_state(&dir.id, "done");
    jobs::finish_job(&job.id, JobState::Completed, Stage::Done, "", "").map(|_| ())
}

/// 已有同规则成品时复用：只接受「同目录、成品仍在、内容指纹匹配」的情况。
///
/// 复用其他源文件的成品时复制到当前源文件自己的 `.compressed` 路径，
/// 避免后续删除/改名策略把另一个文件的成品挪走。
pub(super) fn reuse_existing_output(
    job: &JobRow,
    dir: &DirectoryRow,
    plan: &CompressionPlan,
    source_fingerprint: &str,
    rule_fingerprint: &str,
) -> Option<OutputRecord> {
    let Some((_, output_size, final_path, _, out_video, out_audio)) =
        index::find_completed_by_dedupe(&dir.id, source_fingerprint, rule_fingerprint)
    else {
        return None;
    };
    let path = PathBuf::from(&final_path);
    if !path.exists() || output_size <= 0 {
        return None;
    }
    let source = PathBuf::from(&job.source_path);
    if paths::path_key(&path) == paths::path_key(&source) {
        return None;
    }
    let desired = paths::unique_compressed_path(&source, &plan.output_extension, &HashSet::new());
    if paths::path_key(&path) != paths::path_key(&desired) {
        if let Err(err) = std::fs::copy(&path, &desired) {
            slime_logger::sw_warn!(
                "[compression] 复用同内容成品复制失败 {} -> {}: {}",
                path.display(),
                desired.display(),
                err
            );
            return None;
        }
    }
    let existing = verify_output(&desired, &MediaProbe::default(), false, false).ok()?;
    Some(OutputRecord {
        output_path: desired.to_string_lossy().to_string(),
        final_path: desired.to_string_lossy().to_string(),
        output_size: existing.size,
        output_fingerprint: existing.fingerprint,
        out_video_bitrate: if existing.video_bitrate > 0 {
            existing.video_bitrate
        } else {
            out_video
        },
        out_audio_bitrates: if existing.audio_bitrates.is_empty() || existing.audio_bitrates == "[]"
        {
            out_audio
        } else {
            existing.audio_bitrates
        },
    })
}

/// 复用成品时仍按当前策略处理源文件（仅限同目录成品）。
pub(super) fn apply_policy_for_existing(
    job: &JobRow,
    dir: &DirectoryRow,
    plan: &CompressionPlan,
    record: OutputRecord,
) -> Result<(), String> {
    // 复用的任务同样要经过 verifying → finalizing，才能按策略进入删除/确认分支
    let current = jobs::get_job(&job.id)?.map(|row| row.state);
    if current == Some(JobState::Running)
        && !verify_state(job, JobState::Verifying, Stage::Verifying)
    {
        return Ok(());
    }
    if !verify_state(job, JobState::Finalizing, Stage::Finalizing) {
        return Ok(());
    }
    jobs::set_output(&job.id, &record)?;
    let _ = jobs::set_reused(&job.id, true);
    let _ = jobs::set_delete_state(&job.id, "reused", "")?;
    let source = PathBuf::from(&job.source_path);
    finish_or_policy(job, dir, plan, &source, &record)
}

/// 在源文件同目录里找 `<主名>.compressed[-n].<扩展名>` 成品（崩溃恢复用）。
///
/// 只接受文件名匹配且扩展名与入队快照容器一致的候选，取最新修改时间的一个；
/// 后续还会重新跑完整校验（流、时长、内容指纹），不会仅凭文件名认定成功。
fn find_orphan_output(job: &JobRow) -> Option<PathBuf> {
    let source = PathBuf::from(&job.source_path);
    let parent = source.parent()?;
    let stem = source.file_stem()?.to_string_lossy().to_string();
    let prefix = format!("{stem}{}", crate::paths::COMPRESSED_MARKER);
    let expected_ext = plan_from_snapshot(job).output_extension;
    let mut best: Option<(std::time::SystemTime, PathBuf)> = None;
    for entry in std::fs::read_dir(parent).ok()?.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if !name.starts_with(&prefix) {
            continue;
        }
        let path = entry.path();
        if !expected_ext.is_empty()
            && !path
                .extension()
                .and_then(|ext| ext.to_str())
                .map(|ext| ext.eq_ignore_ascii_case(&expected_ext))
                .unwrap_or(false)
        {
            continue;
        }
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let Ok(modified) = meta.modified() else {
            continue;
        };
        if best.as_ref().map(|(time, _)| modified > *time).unwrap_or(true) {
            best = Some((modified, path));
        }
    }
    best.map(|(_, path)| path)
}

/// 校验成品：可解析、包含预期流、时长不离谱，并计算内容指纹与码率。
pub fn verify_output(
    path: &Path,
    source_probe: &MediaProbe,
    need_video: bool,
    need_audio: bool,
) -> Result<OutputInfo, String> {
    let metadata = std::fs::metadata(path)
        .map_err(|e| format!("成品不存在或不可读 {}: {}", path.display(), e))?;
    let size = metadata.len() as i64;
    if size <= 0 {
        return Err("成品体积为 0".to_string());
    }
    let output_probe = probe::probe_media(path).map_err(|e| format!("成品无法被 ffprobe 识别: {}", e))?;
    if need_video && output_probe.video_streams.is_empty() {
        return Err("成品缺少视频流".to_string());
    }
    if need_audio && output_probe.audio_streams.is_empty() {
        return Err("成品缺少音频流".to_string());
    }
    // 转码可以换编码/容器，但不能静默丢掉源中应保留的轨道和章节。
    // 无 probe 的旧恢复调用只校验“存在所需流”，不做数量比较。
    if !source_probe.format_name.is_empty() {
        let track_expectations = [
            ("音频", source_probe.audio_streams.len(), output_probe.audio_streams.len()),
            ("字幕", source_probe.subtitle_streams.len(), output_probe.subtitle_streams.len()),
            ("封面", source_probe.cover_streams.len(), output_probe.cover_streams.len()),
            ("附件", source_probe.attachment_streams.len(), output_probe.attachment_streams.len()),
            ("数据", source_probe.data_streams.len(), output_probe.data_streams.len()),
        ];
        for (label, before, after) in track_expectations {
            if after < before {
                return Err(format!("成品丢失{label}流（源 {before} 条，成品 {after} 条）"));
            }
        }
        if output_probe.chapter_count < source_probe.chapter_count {
            return Err(format!(
                "成品丢失章节（源 {} 个，成品 {} 个）",
                source_probe.chapter_count, output_probe.chapter_count
            ));
        }
    }
    if source_probe.duration_ms > 0 && output_probe.duration_ms > 0 {
        let diff = (source_probe.duration_ms - output_probe.duration_ms).abs();
        let tolerance = (source_probe.duration_ms / 50).max(2000);
        if diff > tolerance {
            return Err(format!(
                "成品时长与源相差过大（源 {} ms，成品 {} ms）",
                source_probe.duration_ms, output_probe.duration_ms
            ));
        }
    }
    let audio_bitrates: Vec<i64> = output_probe.audio_bitrates();
    let mut video_bitrate = output_probe.video_bitrate();
    if video_bitrate <= 0 && output_probe.bit_rate > 0 {
        // 容器只给了总码率时扣掉音频部分估算视频码率
        let audio_sum: i64 = audio_bitrates.iter().sum();
        video_bitrate = (output_probe.bit_rate - audio_sum).max(0);
    }
    Ok(OutputInfo {
        size,
        fingerprint: fingerprint::sha256_file(path)
            .map_err(|e| format!("计算成品指纹失败: {}", e))?,
        video_bitrate,
        audio_bitrates: serde_json::to_string(&audio_bitrates)
            .unwrap_or_else(|_| "[]".to_string()),
        duration_ms: output_probe.duration_ms,
    })
}


/// 恢复入口：按崩溃时持久化的状态继续。
pub fn resume(job: &JobRow) -> Result<(), String> {
    match job.state {
        JobState::Verifying | JobState::Finalizing => {
            let candidate = if !job.output_path.is_empty() {
                PathBuf::from(&job.output_path)
            } else if !job.final_path.is_empty() {
                PathBuf::from(&job.final_path)
            } else {
                PathBuf::from(&job.temp_path)
            };
            let candidate = if candidate.exists() {
                candidate
            } else if let Some(found) = find_orphan_output(job) {
                // 崩溃发生在「rename 到 .compressed 之后、记录路径之前」：
                // 按相邻目录里同主名的成品继续校验，不误删也不谎报完成
                slime_logger::sw_info!(
                    "[compression] 恢复时发现未记录的成品 {}，继续校验",
                    found.display()
                );
                found
            } else {
                // 半成品丢失：重新编码（不谎报完成）
                let _ = jobs::update_state(
                    job.id.as_str(),
                    JobState::Failed,
                    Stage::Done,
                    "artifact_lost",
                    "恢复时成品与临时文件都不存在",
                );
                return Ok(());
            };
            let plan = plan_from_snapshot(job);
            let need_video = plan.video_codec != "none";
            let need_audio = plan.audio_codec != "none";
            let output = match verify_output(&candidate, &MediaProbe::default(), need_video, need_audio) {
                Ok(info) => info,
                Err(err) => {
                    cleanup_temp(&candidate);
                    return finish(
                        job,
                        JobState::Failed,
                        Stage::Done,
                        "output_invalid",
                        &format!("恢复校验失败: {}", err),
                    );
                }
            };
            if output.size >= job.source_size {
                cleanup_temp(&candidate);
                return finish(
                    job,
                    JobState::Skipped,
                    Stage::Done,
                    "no_gain",
                    "恢复校验时发现成品没有变小，已保留原文件",
                );
            }
            let Some(dir) = dirs::get_directory(&job.directory_id)? else {
                return finish(job, JobState::Failed, Stage::Done, "directory_missing", "压缩目录记录不存在");
            };
            let source = PathBuf::from(&job.source_path);
            if jobs::get_job(&job.id)?.map(|row| row.state) != Some(JobState::Finalizing) {
                if !jobs::update_state(&job.id, JobState::Finalizing, Stage::Finalizing, "", "")? {
                    return Ok(());
                }
            }
            // 校验阶段崩溃留下的临时半成品必须先完成同目录最终命名，不能把 part 文件当成品
            if paths::is_part_file(&candidate) {
                return finalize_output(
                    job,
                    &dir,
                    &plan,
                    &source,
                    &candidate,
                    &output,
                    &MediaProbe::default(),
                );
            }
            let record = OutputRecord {
                output_path: candidate.to_string_lossy().to_string(),
                final_path: candidate.to_string_lossy().to_string(),
                output_size: output.size,
                output_fingerprint: output.fingerprint,
                out_video_bitrate: output.video_bitrate,
                out_audio_bitrates: output.audio_bitrates,
            };
            jobs::set_output(&job.id, &record)?;
            index::insert_output(
                &record.output_fingerprint,
                &job.rule_fingerprint,
                &paths::path_key(Path::new(&record.final_path)),
                &job.directory_id,
                &job.id,
            )?;
            finish_or_policy(job, &dir, &plan, &source, &record)
        }
        JobState::DeletingSource => {
            // 删除结果未知：源还在就交给用户核对，绝不自动再删一次
            let source = PathBuf::from(&job.source_path);
            if source.exists() {
                jobs::set_delete_state(&job.id, "failed", "")?;
                jobs::update_state(
                    &job.id,
                    JobState::NeedsAttention,
                    Stage::Done,
                    "delete_unknown_after_crash",
                    "崩溃后源文件删除结果未知，已停止自动处理，请核对",
                )?;
            } else if let Some(dir) = dirs::get_directory(&job.directory_id)? {
                let record = OutputRecord {
                    output_path: job.output_path.clone(),
                    final_path: if job.final_path.is_empty() {
                        job.output_path.clone()
                    } else {
                        job.final_path.clone()
                    },
                    output_size: job.output_size,
                    output_fingerprint: job.output_fingerprint.clone(),
                    out_video_bitrate: job.out_video_bitrate,
                    out_audio_bitrates: job.out_audio_bitrates.clone(),
                };
                let plan = plan_from_snapshot(job);
                let _ = plan;
                if jobs::update_state(&job.id, JobState::RestoringName, Stage::RestoringName, "", "")? {
                    // 删除动作已完成，只补做安全改名，不得再次删除源文件
                    restore_name_only(job, &dir, &source, &record)?;
                }
            }
            Ok(())
        }
        JobState::RestoringName => {
            let Some(dir) = dirs::get_directory(&job.directory_id)? else {
                return Ok(());
            };
            let source = PathBuf::from(&job.source_path);
            let record = OutputRecord {
                output_path: job.output_path.clone(),
                final_path: if job.final_path.is_empty() {
                    job.output_path.clone()
                } else {
                    job.final_path.clone()
                },
                output_size: job.output_size,
                output_fingerprint: job.output_fingerprint.clone(),
                out_video_bitrate: job.out_video_bitrate,
                out_audio_bitrates: job.out_audio_bitrates.clone(),
            };
            // 改名结果按成品内容指纹与原名占用情况判定，冲突时保留双方交人工处理
            restore_name_only(job, &dir, &source, &record)
        }
        _ => Ok(()),
    }
}

/// 从参数快照恢复「是否有视频/音频」的判断（恢复期不需要完整参数）。
fn plan_from_snapshot(job: &JobRow) -> CompressionPlan {
    let mut plan = CompressionPlan::default();
    if let Ok(value) = serde_json::from_str::<serde_json::Value>(&job.params_snapshot) {
        plan.video_codec = value
            .get("videoCodec")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        plan.audio_codec = value
            .get("audioCodec")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        plan.container = value
            .get("container")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        plan.output_extension = plan.container.clone();
    }
    if plan.video_codec.is_empty() {
        plan.video_codec = "copy".to_string();
    }
    if plan.audio_codec.is_empty() {
        plan.audio_codec = "copy".to_string();
    }
    plan
}

