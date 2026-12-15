//! 目录递归扫描：扩展名初筛 → ffprobe 确认 → 指纹与规则去重 → 入队。
//!
//! 扫描在独立线程里跑（由 api 层触发），不阻塞 UI / 节点请求；
//! 已发现并探测的文件立即入队，界面显示「扫描中，数量可能增加」。

use crate::fingerprint;
use crate::paths;
use crate::pipeline;
use crate::probe;
use crate::rules::{build_plan, FfmpegIdentity, PlanInput};
use crate::store::{dirs, index, jobs};
use crate::types::{DirectoryRow, JobState, MediaKind};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::OnceLock;
use walkdir::WalkDir;

#[derive(Debug, Default, Clone)]
pub struct ScanSummary {
    pub total_files: i64,
    pub total_bytes: i64,
    pub ignored_files: i64,
    pub enqueued: i64,
}

fn ffmpeg_identity() -> &'static FfmpegIdentity {
    static IDENTITY: OnceLock<FfmpegIdentity> = OnceLock::new();
    IDENTITY.get_or_init(|| FfmpegIdentity {
        version: probe::ffmpeg_version(),
        encoders: probe::ffmpeg_encoders(),
    })
}

/// 扫描一个目录并把候选写进任务表。返回最终计数。
pub fn scan_directory(directory_id: &str, cancel: &AtomicBool) -> Result<ScanSummary, String> {
    let Some(dir) = dirs::get_directory(directory_id)? else {
        return Err("压缩目录不存在".to_string());
    };
    let root = PathBuf::from(&dir.root_path);
    if !root.is_dir() {
        dirs::set_scan_state(directory_id, "failed", "目录不可用（可能已断开）", 0, 0, 0)?;
        return Ok(ScanSummary::default());
    }
    let mut summary = ScanSummary::default();
    let mut processed = 0i64;

    for entry in WalkDir::new(&root)
        .follow_links(false)
        .into_iter()
        .filter_entry(|entry| !is_skipped_entry(entry.path()))
    {
        if cancel.load(Ordering::SeqCst) {
            dirs::set_scan_state(
                directory_id,
                "cancelled",
                "",
                summary.total_files,
                summary.total_bytes,
                summary.ignored_files,
            )?;
            jobs::cancel_directory_queued(directory_id)?;
            return Ok(summary);
        }
        let Ok(entry) = entry else {
            summary.ignored_files += 1;
            continue;
        };
        if !entry.file_type().is_file() {
            continue;
        }
        let path = entry.path();
        let ext = paths::extension_lower(path);
        if !paths::is_media_extension(&ext)
            || paths::is_part_file(path)
            || paths::is_compressed_name(path)
        {
            // 本工具成品不能作为下一轮源文件，否则重扫会产生
            // `.compressed.compressed` 嵌套；删除源并恢复原名后才按原路径识别。
            continue;
        }
        processed += 1;
        match plan_for_file(&dir, &root, path) {
            Ok(outcome) => {
                summary.total_files += 1;
                summary.total_bytes += outcome.size;
                if outcome.enqueued {
                    summary.enqueued += 1;
                }
                if outcome.ignored {
                    summary.ignored_files += 1;
                }
            }
            Err(_) => {
                // 探测失败/损坏媒体：计入忽略，不让单个坏文件中断整目录
                summary.ignored_files += 1;
            }
        }
        // 每 25 个文件刷新一次进度，节点/桌面都能看到扫描在推进
        if processed % 25 == 0 {
            dirs::set_scan_state(
                directory_id,
                "scanning",
                "",
                summary.total_files,
                summary.total_bytes,
                summary.ignored_files,
            )?;
        }
    }

    let state = if summary.total_files == 0 {
        "empty"
    } else {
        "done"
    };
    dirs::set_scan_state(
        directory_id,
        state,
        "",
        summary.total_files,
        summary.total_bytes,
        summary.ignored_files,
    )?;
    Ok(summary)
}

struct FileOutcome {
    size: i64,
    enqueued: bool,
    ignored: bool,
}

/// 判断单个文件是否入队。已存在的同内容同规则成品按指纹复用。
fn plan_for_file(dir: &DirectoryRow, root: &Path, path: &Path) -> Result<FileOutcome, String> {
    let metadata = std::fs::metadata(path).map_err(|e| format!("读取文件失败: {}", e))?;
    let ext = paths::extension_lower(path);
    let size = metadata.len() as i64;
    let mtime = pipeline::mtime_ms(&metadata);
    let source_fingerprint = pipeline::content_fingerprint(path, &metadata).unwrap_or_default();
    let rel_path = path
        .strip_prefix(root)
        .unwrap_or(path)
        .to_string_lossy()
        .to_string();
    let mut input = new_job_input(dir, rel_path, path, size, mtime);
    input.source_fingerprint = source_fingerprint.clone();

    // 当前批次刚生成的 `.compressed` 成品：只排除仍属于活动任务的输出
    if paths::is_compressed_name(path) {
        if let Some((_, _, owner_dir)) = index::lookup_output_by_path(&paths::path_key(path)) {
            if owner_dir == dir.id {
                return Ok(FileOutcome {
                    size,
                    enqueued: false,
                    ignored: false,
                });
            }
        }
    }

    let source_probe = match probe::probe_media(path) {
        Ok(probe) => probe,
        Err(error) => {
            // `.ts` 同时是 TypeScript 扩展名，探测失败按非媒体忽略；其他明确
            // 媒体扩展名必须让用户在任务列表看到失败，而不是只增加忽略数。
            if ext == "ts" || error.contains("启动 ffprobe") {
                return Err(error);
            }
            let job = jobs::insert_job(input)?;
            let message = format!("{error}；源文件已保留，可修复后重试");
            let _ = jobs::finish_job(
                &job.id,
                JobState::Failed,
                crate::types::Stage::Probing,
                "probe_failed",
                &message,
            );
            return Ok(FileOutcome {
                size,
                enqueued: false,
                ignored: false,
            });
        }
    };
    if probe::classify(&source_probe, dir.include_audio, dir.include_video) == MediaKind::Ignored {
        return Ok(FileOutcome {
            size,
            enqueued: false,
            ignored: true,
        });
    }
    let plan = build_plan(PlanInput {
        probe: &source_probe,
        config: &dir.config(),
        source_path: path,
        ffmpeg: ffmpeg_identity(),
    });
    let rule_fingerprint = plan.rule_fingerprint.clone();
    let probe_fingerprint = fingerprint::probe_fingerprint(&source_probe);
    let audio_bitrates =
        serde_json::to_string(&source_probe.audio_bitrates()).unwrap_or_else(|_| "[]".to_string());

    // 已经是当前规则产出的成品（例如源删除后恢复原名）：跳过并说明原因
    if !source_fingerprint.is_empty()
        && index::lookup_outputs(&source_fingerprint, &rule_fingerprint)
            .iter()
            .any(|hit| hit.final_path == paths::path_key(path))
    {
        let mut current = input.clone();
        current.probe_fingerprint = probe_fingerprint.clone();
        current.rule_fingerprint = rule_fingerprint.clone();
        current.media_duration_ms = source_probe.duration_ms;
        current.src_video_bitrate = source_probe.video_bitrate();
        current.src_audio_bitrates = audio_bitrates.clone();
        current.params_snapshot = plan.params_json.clone();
        let job = jobs::insert_job(current)?;
        let _ = jobs::finish_job(
            &job.id,
            JobState::Skipped,
            crate::types::Stage::Done,
            "already_compressed",
            "已是当前规则的压缩成品，跳过",
        );
        return Ok(FileOutcome {
            size,
            enqueued: false,
            ignored: false,
        });
    }

    // 同一目录内同内容同规则已有验证成品：仍入队，由调度器在执行前复用并套用当前策略，
    // 避免扫描阶段直接写 completed 而跳过源文件策略。
    let mut current = input;
    current.probe_fingerprint = probe_fingerprint;
    current.rule_fingerprint = rule_fingerprint;
    current.preset = plan.preset.clone();
    current.media_duration_ms = source_probe.duration_ms;
    current.src_video_bitrate = source_probe.video_bitrate();
    current.src_audio_bitrates = audio_bitrates;
    current.params_snapshot = plan.params_json.clone();
    let job = jobs::insert_job(current)?;
    if !plan.skip_reason.is_empty() {
        let _ = jobs::finish_job(
            &job.id,
            JobState::Skipped,
            crate::types::Stage::Done,
            "skipped",
            &plan.skip_reason,
        );
        return Ok(FileOutcome {
            size,
            enqueued: false,
            ignored: false,
        });
    }
    Ok(FileOutcome {
        size,
        enqueued: job.state == JobState::Queued,
        ignored: false,
    })
}

fn new_job_input(
    dir: &DirectoryRow,
    rel_path: String,
    path: &Path,
    size: i64,
    mtime: i64,
) -> jobs::NewJob {
    jobs::NewJob {
        directory_id: dir.id.clone(),
        rel_path,
        source_path: path.to_string_lossy().to_string(),
        source_size: size,
        source_mtime: mtime,
        source_fingerprint: String::new(),
        probe_fingerprint: String::new(),
        rule_fingerprint: String::new(),
        preset: dir.preset.as_str().to_string(),
        media_duration_ms: 0,
        src_video_bitrate: 0,
        src_audio_bitrates: "[]".to_string(),
        params_snapshot: String::new(),
        reuse: None,
    }
}

/// 不进入遍历的目录：本工具临时目录与回收站。
fn is_skipped_entry(path: &Path) -> bool {
    path.file_name()
        .and_then(|name| name.to_str())
        .map(|name| name == ".Trash" || name == ".Trashes" || name.starts_with(".Trash-"))
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::tests::with_test_store;
    use crate::types::{Preset, SourcePolicy, COMPRESSION_RULES_VERSION};

    fn make_dir(root: &Path) -> DirectoryRow {
        let config = crate::types::DirectoryConfig {
            path: root.to_string_lossy().to_string(),
            preset: Preset::Quality,
            include_audio: true,
            include_video: true,
            resize_enabled: false,
            max_long_edge: 0,
            video_bitrate_bps: 0,
            source_policy: SourcePolicy::Keep,
        };
        dirs::insert_directory(&config, config.path.as_str(), "batch")
            .unwrap()
            .0
    }

    #[test]
    fn non_media_and_part_files_are_ignored_without_ffmpeg() {
        // 没有 ffmpeg 也不会把 .ts 代码文件和临时文件当媒体入队
        with_test_store(|| {
            let temp = tempfile::tempdir().unwrap();
            std::fs::write(temp.path().join("note.ts"), b"export const a = 1;").unwrap();
            std::fs::write(temp.path().join("a.slime-part-123.mp4"), b"x").unwrap();
            std::fs::write(temp.path().join("readme.txt"), b"x").unwrap();
            let dir = make_dir(temp.path());
            let cancel = AtomicBool::new(false);
            let summary = scan_directory(&dir.id, &cancel).unwrap();
            assert_eq!(summary.total_files, 0);
            // .ts 是媒体扩展名，但 ffprobe 确认不是媒体，计入「无法识别/忽略」
            assert_eq!(summary.ignored_files, 1);
            let stored = dirs::get_directory(&dir.id).unwrap().unwrap();
            assert_eq!(stored.scan_state, "empty");
        });
    }

    #[test]
    fn corrupt_media_is_a_visible_failed_job_but_typescript_is_ignored() {
        with_test_store(|| {
            let temp = tempfile::tempdir().unwrap();
            std::fs::write(temp.path().join("broken.mp4"), b"not a real mp4").unwrap();
            std::fs::write(temp.path().join("note.ts"), b"export const a = 1;").unwrap();
            let dir = make_dir(temp.path());
            let summary = scan_directory(&dir.id, &AtomicBool::new(false)).unwrap();
            assert_eq!(summary.total_files, 1, "只有明确媒体扩展名计入候选");
            assert_eq!(summary.ignored_files, 1, "TypeScript 仍只计入忽略");
            let jobs = jobs::list_jobs(&crate::types::JobFilter {
                directory_id: dir.id.clone(),
                states: Vec::new(),
                offset: 0,
                limit: 100,
            })
            .unwrap();
            assert_eq!(jobs.len(), 1);
            assert_eq!(jobs[0].state, JobState::Failed);
            assert_eq!(jobs[0].error_code, "probe_failed");
            assert!(jobs[0].source_path.ends_with("broken.mp4"));
            assert!(Path::new(&jobs[0].source_path).exists());
        });
    }

    #[test]
    fn compressed_outputs_are_never_collected_as_new_sources() {
        with_test_store(|| {
            let temp = tempfile::tempdir().unwrap();
            let root = temp.path();
            std::fs::write(root.join("movie.mp4"), b"source").unwrap();
            std::fs::write(root.join("movie.compressed.mp4"), b"output").unwrap();
            std::fs::write(root.join("movie.compressed-2.mkv"), b"output2").unwrap();
            std::fs::write(root.join("movie.slime-part-abc.mp4"), b"part").unwrap();
            let dir = make_dir(root);
            let summary = scan_directory(&dir.id, &AtomicBool::new(false)).unwrap();
            // 四个文件都先经过媒体扩展名初筛；两个成品和临时片段不计入候选。
            assert_eq!(summary.total_files, 1);
            let jobs = jobs::list_jobs(&crate::types::JobFilter {
                directory_id: dir.id.clone(),
                limit: 100,
                ..Default::default()
            })
            .unwrap();
            assert_eq!(jobs.len(), 1);
            assert!(jobs[0].source_path.ends_with("movie.mp4"));
        });
    }

    #[test]
    fn scan_cancel_marks_state_and_queued_jobs() {
        with_test_store(|| {
            let temp = tempfile::tempdir().unwrap();
            let dir = make_dir(temp.path());
            let cancel = AtomicBool::new(true);
            let summary = scan_directory(&dir.id, &cancel).unwrap();
            assert_eq!(summary.total_files, 0);
            let stored = dirs::get_directory(&dir.id).unwrap().unwrap();
            assert_eq!(stored.scan_state, "cancelled");
        });
    }

    #[test]
    fn missing_directory_marks_scan_failed() {
        with_test_store(|| {
            let temp = tempfile::tempdir().unwrap();
            let dir = make_dir(temp.path());
            std::fs::remove_dir_all(temp.path()).unwrap();
            let cancel = AtomicBool::new(false);
            scan_directory(&dir.id, &cancel).unwrap();
            let stored = dirs::get_directory(&dir.id).unwrap().unwrap();
            assert_eq!(stored.scan_state, "failed");
            assert!(stored.scan_error.contains("不可用"));
        });
    }

    #[test]
    fn rules_version_is_reported() {
        assert!(COMPRESSION_RULES_VERSION >= 1);
    }
}
