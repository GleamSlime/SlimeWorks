//! 文件任务表的读写与状态机落库。
//!
//! 所有状态变更都必须经过这里：`update_state` 会拒绝状态机不允许的转移，
//! 取消后迟到的进程事件因此不会把任务重新写成 completed。
use super::{bump_data_version, now_ms, with_conn};
use crate::types::{JobFilter, JobRow, JobState, Stage};
use rusqlite::{params, params_from_iter, OptionalExtension, Row};

const COLUMNS: &str = "id, directory_id, rel_path, source_path, source_size, source_mtime, \
     source_fingerprint, probe_fingerprint, rule_fingerprint, state, stage, preset, \
     params_snapshot, attempt_count, recover_count, active_ms, run_started_at, temp_path, \
     output_path, final_path, output_fingerprint, output_size, media_duration_ms, \
     src_video_bitrate, src_audio_bitrates, out_video_bitrate, out_audio_bitrates, verified, \
     source_removed, delete_state, delete_request_id, pending_op, error_code, error_message, \
     reused, finished_at, created_at, updated_at, progress_percent";

/// 状态集合里算作「运行中」的阶段。
pub const RUNNING_STATES: &[JobState] = &[
    JobState::Running,
    JobState::Verifying,
    JobState::Finalizing,
    JobState::DeletingSource,
    JobState::RestoringName,
];

/// 算作「未进入终态」的状态。
pub const ACTIVE_STATES: &[JobState] = &[
    JobState::Queued,
    JobState::Running,
    JobState::Verifying,
    JobState::Finalizing,
    JobState::DeletingSource,
    JobState::RestoringName,
    JobState::Interrupted,
];

fn state_list(states: &[JobState]) -> Vec<String> {
    states.iter().map(|state| state.as_str().to_string()).collect()
}

fn row_to_job(row: &Row<'_>) -> rusqlite::Result<JobRow> {
    let state: String = row.get(9)?;
    Ok(JobRow {
        id: row.get(0)?,
        directory_id: row.get(1)?,
        rel_path: row.get(2)?,
        source_path: row.get(3)?,
        source_size: row.get(4)?,
        source_mtime: row.get(5)?,
        source_fingerprint: row.get(6)?,
        probe_fingerprint: row.get(7)?,
        rule_fingerprint: row.get(8)?,
        state: JobState::parse(&state).unwrap_or(JobState::Failed),
        stage: row.get(10)?,
        preset: row.get(11)?,
        params_snapshot: row.get(12)?,
        attempt_count: row.get(13)?,
        recover_count: row.get(14)?,
        active_ms: row.get(15)?,
        run_started_at: row.get(16)?,
        temp_path: row.get(17)?,
        output_path: row.get(18)?,
        final_path: row.get(19)?,
        output_fingerprint: row.get(20)?,
        output_size: row.get(21)?,
        media_duration_ms: row.get(22)?,
        src_video_bitrate: row.get(23)?,
        src_audio_bitrates: row.get(24)?,
        out_video_bitrate: row.get(25)?,
        out_audio_bitrates: row.get(26)?,
        verified: row.get::<_, i64>(27)? != 0,
        source_removed: row.get::<_, i64>(28)? != 0,
        delete_state: row.get(29)?,
        delete_request_id: row.get(30)?,
        pending_op: row.get(31)?,
        error_code: row.get(32)?,
        error_message: row.get(33)?,
        reused: row.get::<_, i64>(34)? != 0,
        finished_at: row.get(35)?,
        created_at: row.get(36)?,
        updated_at: row.get(37)?,
        progress_percent: row.get(38)?,
    })
}

/// 插入任务需要的字段。
#[derive(Clone)]
pub struct NewJob {
    pub directory_id: String,
    pub rel_path: String,
    pub source_path: String,
    pub source_size: i64,
    pub source_mtime: i64,
    pub source_fingerprint: String,
    pub probe_fingerprint: String,
    pub rule_fingerprint: String,
    pub preset: String,
    pub media_duration_ms: i64,
    pub src_video_bitrate: i64,
    pub src_audio_bitrates: String,
    /// 入队时的参数快照（JSON），恢复时用于判断应有哪些流
    pub params_snapshot: String,
    /// 已有可复用的成品时直接以 completed 落库
    pub reuse: Option<ReusedOutput>,
}

#[derive(Debug, Clone)]
pub struct ReusedOutput {
    pub final_path: String,
    pub output_size: i64,
    pub output_fingerprint: String,
    pub out_video_bitrate: i64,
    pub out_audio_bitrates: String,
}

/// 新增任务；同一目录同一源路径已存在时更新指纹与体积（重新扫描），
/// 但不覆盖已进入终态的结果记录。
pub fn insert_job(input: NewJob) -> Result<JobRow, String> {
    let row = with_conn(|conn| {
        let now = now_ms();
        let existing: Option<(String, String)> = conn
            .query_row(
                "SELECT id, state FROM jobs WHERE directory_id = ?1 AND source_path = ?2",
                params![input.directory_id, input.source_path],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .optional()
            .map_err(|e| format!("查询已有压缩任务失败: {}", e))?;
        if let Some((id, state)) = existing {
            let current = JobState::parse(&state).unwrap_or(JobState::Failed);
            if !current.is_terminal() {
                // 队列里的重复扫描只刷新体积/指纹
                conn.execute(
                    "UPDATE jobs SET source_size = ?2, source_mtime = ?3, source_fingerprint = ?4,
                        probe_fingerprint = ?5, rule_fingerprint = ?6, media_duration_ms = ?7,
                        updated_at = ?8 WHERE id = ?1",
                    params![
                        id,
                        input.source_size,
                        input.source_mtime,
                        input.source_fingerprint,
                        input.probe_fingerprint,
                        input.rule_fingerprint,
                        input.media_duration_ms,
                        now
                    ],
                )
                .map_err(|e| format!("更新压缩任务失败: {}", e))?;
                let sql = format!("SELECT {COLUMNS} FROM jobs WHERE id = ?1");
                return conn
                    .query_row(&sql, params![id], row_to_job)
                    .map_err(|e| format!("读取压缩任务失败: {}", e));
            }
            // 终态记录：内容与规则都变了才重新入队，否则保持原结果（去重）
            let old_fp: String = conn
                .query_row(
                    "SELECT source_fingerprint || '|' || rule_fingerprint FROM jobs WHERE id = ?1",
                    params![id],
                    |row| row.get(0),
                )
                .unwrap_or_default();
            let new_fp = format!("{}|{}", input.source_fingerprint, input.rule_fingerprint);
            if old_fp == new_fp {
                let sql = format!("SELECT {COLUMNS} FROM jobs WHERE id = ?1");
                return conn
                    .query_row(&sql, params![id], row_to_job)
                    .map_err(|e| format!("读取压缩任务失败: {}", e));
            }
            conn.execute(
                "UPDATE jobs SET source_size = ?2, source_mtime = ?3, source_fingerprint = ?4,
                    probe_fingerprint = ?5, rule_fingerprint = ?6, media_duration_ms = ?7,
                    preset = ?8, params_snapshot = ?10, state = 'queued', stage = 'discovered', attempt_count = 0,
                    recover_count = 0, error_code = '', error_message = '', output_path = '',
                    final_path = '', output_fingerprint = '', output_size = 0,
                    verified = 0, source_removed = 0, delete_state = 'none', pending_op = '',
                    reused = 0, finished_at = 0, temp_path = '', run_started_at = 0, updated_at = ?9
                 WHERE id = ?1",
                params![
                    id,
                    input.source_size,
                    input.source_mtime,
                    input.source_fingerprint,
                    input.probe_fingerprint,
                    input.rule_fingerprint,
                    input.media_duration_ms,
                    input.preset,
                    now,
                    input.params_snapshot
                ],
            )
            .map_err(|e| format!("重新入队压缩任务失败: {}", e))?;
            let sql = format!("SELECT {COLUMNS} FROM jobs WHERE id = ?1");
            return conn
                .query_row(&sql, params![id], row_to_job)
                .map_err(|e| format!("读取压缩任务失败: {}", e));
        }

        let id = format!("job_{}", uuid::Uuid::new_v4().simple());
        let (state, finished_at, verified, delete_state, reused, output_path, final_path,
             output_size, output_fp, out_v, out_a) = match &input.reuse {
            Some(reuse) => (
                "completed",
                now,
                1,
                "none",
                1,
                reuse.final_path.clone(),
                reuse.final_path.clone(),
                reuse.output_size,
                reuse.output_fingerprint.clone(),
                reuse.out_video_bitrate,
                reuse.out_audio_bitrates.clone(),
            ),
            None => (
                "queued",
                0,
                0,
                "none",
                0,
                String::new(),
                String::new(),
                0,
                String::new(),
                0,
                String::new(),
            ),
        };
        conn.execute(
            "INSERT INTO jobs(
                id, directory_id, rel_path, source_path, source_size, source_mtime,
                source_fingerprint, probe_fingerprint, rule_fingerprint, state, stage, preset,
                params_snapshot, attempt_count, recover_count, active_ms, run_started_at,
                temp_path, output_path, final_path, output_fingerprint, output_size,
                media_duration_ms, src_video_bitrate, src_audio_bitrates, out_video_bitrate,
                out_audio_bitrates, verified, source_removed, delete_state, delete_request_id,
                pending_op, error_code, error_message, reused, finished_at, created_at, updated_at
             ) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, 'discovered', ?11, '', 0, 0, 0, 0,
                '', ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21, 0, ?22, '', '', '', '', ?23,
                ?24, ?25, ?25)",
            params![
                id,
                input.directory_id,
                input.rel_path,
                input.source_path,
                input.source_size,
                input.source_mtime,
                input.source_fingerprint,
                input.probe_fingerprint,
                input.rule_fingerprint,
                state,
                input.preset,
                output_path,
                final_path,
                output_fp,
                output_size,
                input.media_duration_ms,
                input.src_video_bitrate,
                input.src_audio_bitrates,
                out_v,
                out_a,
                verified,
                delete_state,
                reused,
                finished_at,
                now
            ],
        )
        .map_err(|e| format!("保存压缩任务失败: {}", e))?;
        if !input.params_snapshot.is_empty() {
            conn.execute(
                "UPDATE jobs SET params_snapshot = ?2 WHERE id = ?1",
                params![id, input.params_snapshot],
            )
            .map_err(|e| format!("保存参数快照失败: {}", e))?;
        }
        let sql = format!("SELECT {COLUMNS} FROM jobs WHERE id = ?1");
        conn.query_row(&sql, params![id], row_to_job)
            .map_err(|e| format!("读取压缩任务失败: {}", e))
    })?;
    bump_data_version();
    Ok(row)
}

pub fn get_job(id: &str) -> Result<Option<JobRow>, String> {
    with_conn(|conn| {
        let sql = format!("SELECT {COLUMNS} FROM jobs WHERE id = ?1");
        conn.query_row(&sql, params![id], row_to_job)
            .optional()
            .map_err(|e| format!("读取压缩任务失败: {}", e))
    })
}

pub fn list_jobs(filter: &JobFilter) -> Result<Vec<JobRow>, String> {
    with_conn(|conn| {
        let mut sql = format!("SELECT {COLUMNS} FROM jobs WHERE 1 = 1");
        let mut values: Vec<String> = Vec::new();
        if !filter.directory_id.is_empty() {
            sql.push_str(" AND directory_id = ?");
            values.push(filter.directory_id.clone());
        }
        if !filter.states.is_empty() {
            let placeholders = std::iter::repeat("?")
                .take(filter.states.len())
                .collect::<Vec<_>>()
                .join(",");
            sql.push_str(&format!(" AND state IN ({placeholders})"));
            values.extend(state_list(&filter.states));
        }
        sql.push_str(" ORDER BY created_at ASC, rowid ASC LIMIT ? OFFSET ?");
        let limit = if filter.limit > 0 { filter.limit } else { 200 };
        let offset = filter.offset.max(0);
        values.push(limit.to_string());
        values.push(offset.to_string());
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| format!("查询压缩任务失败: {}", e))?;
        let rows = stmt
            .query_map(params_from_iter(values.iter()), row_to_job)
            .map_err(|e| format!("查询压缩任务失败: {}", e))?
            .collect::<rusqlite::Result<Vec<_>>>()
            .map_err(|e| format!("读取压缩任务失败: {}", e))?;
        Ok(rows)
    })
}

pub fn jobs_in_states(states: &[JobState]) -> Result<Vec<JobRow>, String> {
    if states.is_empty() {
        return Ok(Vec::new());
    }
    with_conn(|conn| {
        let placeholders = std::iter::repeat("?")
            .take(states.len())
            .collect::<Vec<_>>()
            .join(",");
        let sql = format!(
            "SELECT {COLUMNS} FROM jobs WHERE state IN ({placeholders}) ORDER BY created_at ASC"
        );
        let values = state_list(states);
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| format!("查询压缩任务失败: {}", e))?;
        let rows = stmt
            .query_map(params_from_iter(values.iter()), row_to_job)
            .map_err(|e| format!("查询压缩任务失败: {}", e))?
            .collect::<rusqlite::Result<Vec<_>>>()
            .map_err(|e| format!("读取压缩任务失败: {}", e))?;
        Ok(rows)
    })
}

/// 状态变更的唯一入口：校验转移、累加实际运行区间、维护终态时间。
pub fn update_state(
    id: &str,
    next: JobState,
    stage: Stage,
    error_code: &str,
    error_message: &str,
) -> Result<bool, String> {
    let applied = with_conn(|conn| {
        let current: Option<String> = conn
            .query_row("SELECT state FROM jobs WHERE id = ?1", params![id], |row| {
                row.get(0)
            })
            .optional()
            .map_err(|e| format!("读取压缩任务状态失败: {}", e))?;
        let Some(current) = current else {
            return Ok(false);
        };
        let current = JobState::parse(&current).unwrap_or(JobState::Failed);
        if !current.can_transition_to(next) {
            return Ok(false);
        }
        let now = now_ms();
        let was_running = RUNNING_STATES.contains(&current);
        let run_started: i64 = conn
            .query_row("SELECT run_started_at FROM jobs WHERE id = ?1", params![id], |row| {
                row.get(0)
            })
            .unwrap_or(0);
        let elapsed = if was_running && run_started > 0 {
            (now - run_started).max(0)
        } else {
            0
        };
        let finished_at = if next.is_terminal() { now } else { 0 };
        conn.execute(
            "UPDATE jobs SET state = ?2, stage = ?3, error_code = ?4, error_message = ?5,
                active_ms = active_ms + ?6, run_started_at = CASE WHEN ?7 = 1 THEN 0 ELSE run_started_at END,
                finished_at = CASE WHEN ?8 > 0 THEN ?8 ELSE finished_at END,
                progress_percent = CASE WHEN ?2 IN ('completed','skipped','pending_delete_confirmation') THEN 100.0
                                        ELSE progress_percent END,
                updated_at = ?9
             WHERE id = ?1",
            params![
                id,
                next.as_str(),
                stage.as_str(),
                error_code,
                error_message,
                elapsed,
                if was_running { 1 } else { 0 },
                finished_at,
                now
            ],
        )
        .map_err(|e| format!("更新压缩任务状态失败: {}", e))?;
        Ok(true)
    })?;
    if applied {
        bump_data_version();
    }
    Ok(applied)
}

/// 开始运行：记录本次运行区间起点与尝试次数。
pub fn mark_running(id: &str) -> Result<bool, String> {
    let applied = with_conn(|conn| {
        let current: Option<String> = conn
            .query_row("SELECT state FROM jobs WHERE id = ?1", params![id], |row| {
                row.get(0)
            })
            .optional()
            .map_err(|e| format!("读取压缩任务状态失败: {}", e))?;
        let Some(current) = current else {
            return Ok(false);
        };
        let current = JobState::parse(&current).unwrap_or(JobState::Failed);
        if current != JobState::Queued {
            return Ok(false);
        }
        let now = now_ms();
        conn.execute(
            "UPDATE jobs SET state = 'running', stage = 'encoding', run_started_at = ?2,
                attempt_count = attempt_count + 1, error_code = '', error_message = '', updated_at = ?2
             WHERE id = ?1",
            params![id, now],
        )
        .map_err(|e| format!("标记压缩任务开始失败: {}", e))?;
        Ok(true)
    })?;
    if applied {
        bump_data_version();
    }
    Ok(applied)
}

/// 把任务写成终态；状态机不允许时返回 false（例如已取消的任务收到迟到完成事件）。
pub fn finish_job(
    id: &str,
    state: JobState,
    stage: Stage,
    error_code: &str,
    error_message: &str,
) -> Result<bool, String> {
    update_state(id, state, stage, error_code, error_message)
}

/// 记录成品信息（验证通过后）。
pub struct OutputRecord {
    pub output_path: String,
    pub final_path: String,
    pub output_size: i64,
    pub output_fingerprint: String,
    pub out_video_bitrate: i64,
    pub out_audio_bitrates: String,
}

impl OutputRecord {
    /// 从任务记录还原成品信息（确认删除、恢复时使用）。
    pub fn from_job(job: &JobRow) -> Self {
        Self {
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
        }
    }
}

pub fn set_output(id: &str, output: &OutputRecord) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET output_path = ?2, final_path = ?3, output_size = ?4,
                output_fingerprint = ?5, out_video_bitrate = ?6, out_audio_bitrates = ?7,
                verified = 1, updated_at = ?8 WHERE id = ?1",
            params![
                id,
                output.output_path,
                output.final_path,
                output.output_size,
                output.output_fingerprint,
                output.out_video_bitrate,
                output.out_audio_bitrates,
                now_ms()
            ],
        )
        .map_err(|e| format!("保存成品信息失败: {}", e))?;
        Ok(())
    })?;
    bump_data_version();
    Ok(())
}

/// 进度落库：调用方负责按「2 秒或 2%」节流，避免高频写库。
pub fn set_progress(id: &str, percent: f64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET progress_percent = ?2, updated_at = ?3 WHERE id = ?1",
            params![id, percent.clamp(0.0, 100.0), now_ms()],
        )
        .map_err(|e| format!("更新压缩进度失败: {}", e))?;
        Ok(())
    })
}

/// 记录本次实际使用的参数快照（运行开始时写入，恢复时据此判断预期流）。
pub fn set_params_snapshot(id: &str, snapshot: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET params_snapshot = ?2, updated_at = ?3 WHERE id = ?1",
            params![id, snapshot, now_ms()],
        )
        .map_err(|e| format!("保存参数快照失败: {}", e))?;
        Ok(())
    })
}

pub fn set_temp_path(id: &str, temp_path: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET temp_path = ?2, updated_at = ?3 WHERE id = ?1",
            params![id, temp_path, now_ms()],
        )
        .map_err(|e| format!("保存临时文件路径失败: {}", e))?;
        Ok(())
    })
}

pub fn set_delete_state(id: &str, state: &str, request_id: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET delete_state = ?2, delete_request_id = ?3, updated_at = ?4 WHERE id = ?1",
            params![id, state, request_id, now_ms()],
        )
        .map_err(|e| format!("更新源文件删除状态失败: {}", e))?;
        Ok(())
    })?;
    bump_data_version();
    Ok(())
}

pub fn set_source_removed(id: &str, removed: bool) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET source_removed = ?2, updated_at = ?3 WHERE id = ?1",
            params![id, if removed { 1i64 } else { 0i64 }, now_ms()],
        )
        .map_err(|e| format!("更新源文件状态失败: {}", e))?;
        Ok(())
    })
}

pub fn set_pending_op(id: &str, op: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET pending_op = ?2, updated_at = ?3 WHERE id = ?1",
            params![id, op, now_ms()],
        )
        .map_err(|e| format!("更新恢复操作标记失败: {}", e))?;
        Ok(())
    })
}

/// 原子领取下一个排队任务（按目录顺序 + 入队顺序）。
pub fn claim_next_queued() -> Result<Option<JobRow>, String> {
    let claimed = with_conn_mut_claim()?;
    if claimed.is_some() {
        bump_data_version();
    }
    Ok(claimed)
}

fn with_conn_mut_claim() -> Result<Option<JobRow>, String> {
    super::with_conn_mut(|conn| {
        let tx = conn
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)
            .map_err(|e| format!("开启调度事务失败: {}", e))?;
        let picked: Option<String> = tx
            .query_row(
                "SELECT j.id FROM jobs j
                 JOIN directories d ON d.id = j.directory_id
                 WHERE j.state = 'queued' AND d.removed = 0
                 ORDER BY d.sort_order ASC, j.created_at ASC, j.rowid ASC LIMIT 1",
                [],
                |row| row.get(0),
            )
            .optional()
            .map_err(|e| format!("领取排队任务失败: {}", e))?;
        let Some(id) = picked else {
            tx.commit().map_err(|e| format!("提交调度事务失败: {}", e))?;
            return Ok(None);
        };
        let now = now_ms();
        tx.execute(
            "UPDATE jobs SET state = 'running', stage = 'encoding', run_started_at = ?2,
                attempt_count = attempt_count + 1, error_code = '', error_message = '',
                updated_at = ?2 WHERE id = ?1",
            params![id, now],
        )
        .map_err(|e| format!("领取排队任务失败: {}", e))?;
        let sql = format!("SELECT {COLUMNS} FROM jobs WHERE id = ?1");
        let job = tx
            .query_row(&sql, params![id], row_to_job)
            .map_err(|e| format!("读取领取的任务失败: {}", e))?;
        tx.commit().map_err(|e| format!("提交调度事务失败: {}", e))?;
        Ok(Some(job))
    })
}

/// 取消：排队中的立刻取消；运行中的由调度器终止进程后再落终态。
pub fn cancel_job(id: &str) -> Result<JobState, String> {
    let state = with_conn(|conn| {
        let current: Option<String> = conn
            .query_row("SELECT state FROM jobs WHERE id = ?1", params![id], |row| {
                row.get(0)
            })
            .optional()
            .map_err(|e| format!("读取压缩任务状态失败: {}", e))?;
        let Some(current) = current else {
            return Err("压缩任务不存在".to_string());
        };
        let current = JobState::parse(&current).unwrap_or(JobState::Failed);
        if current == JobState::Queued {
            let now = now_ms();
            conn.execute(
                "UPDATE jobs SET state = 'cancelled', stage = 'done', finished_at = ?2,
                    updated_at = ?2 WHERE id = ?1",
                params![id, now],
            )
            .map_err(|e| format!("取消压缩任务失败: {}", e))?;
        }
        Ok(current)
    })?;
    bump_data_version();
    Ok(state)
}

pub fn cancel_directory_queued(directory_id: &str) -> Result<i64, String> {
    let changed = with_conn(|conn| {
        let now = now_ms();
        conn.execute(
            "UPDATE jobs SET state = 'cancelled', stage = 'done', finished_at = ?2, updated_at = ?2
             WHERE directory_id = ?1 AND state = 'queued'",
            params![directory_id, now],
        )
        .map_err(|e| format!("取消目录排队任务失败: {}", e))
        .map(|value| value as i64)
    })?;
    bump_data_version();
    Ok(changed)
}

/// 重试单个任务：失败/取消/需要关注的终态回到队列，保留累计实际耗时。
pub fn retry_job(id: &str) -> Result<bool, String> {
    let changed = with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET state = 'queued', stage = 'discovered', attempt_count = 0,
                recover_count = 0, error_code = '', error_message = '', finished_at = 0,
                run_started_at = 0, updated_at = ?2
             WHERE id = ?1 AND state IN ('failed','cancelled','skipped','needs_attention')",
            params![id, now_ms()],
        )
        .map_err(|e| format!("重试压缩任务失败: {}", e))
        .map(|value| value > 0)
    })?;
    if changed {
        bump_data_version();
    }
    Ok(changed)
}

pub fn retry_directory(directory_id: &str) -> Result<i64, String> {
    let changed = with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET state = 'queued', stage = 'discovered', attempt_count = 0,
                recover_count = 0, error_code = '', error_message = '', finished_at = 0,
                run_started_at = 0, updated_at = ?2
             WHERE directory_id = ?1 AND state IN ('failed','cancelled','skipped','needs_attention')",
            params![directory_id, now_ms()],
        )
        .map_err(|e| format!("重试目录任务失败: {}", e))
        .map(|value| value as i64)
    })?;
    if changed > 0 {
        bump_data_version();
    }
    Ok(changed)
}

/// 清除终态历史（不删除媒体文件）。`directory_id` 为空表示全部目录。
pub fn clear_finished(directory_id: &str) -> Result<i64, String> {
    let changed = with_conn(|conn| {
        let sql = if directory_id.is_empty() {
            "DELETE FROM jobs WHERE state IN ('completed','skipped','failed','cancelled')
               AND delete_state != 'candidate'"
        } else {
            "DELETE FROM jobs WHERE directory_id = ?1
               AND state IN ('completed','skipped','failed','cancelled')
               AND delete_state != 'candidate'"
        };
        if directory_id.is_empty() {
            conn.execute(sql, [])
        } else {
            conn.execute(sql, params![directory_id])
        }
        .map_err(|e| format!("清除压缩历史失败: {}", e))
        .map(|value| value as i64)
    })?;
    bump_data_version();
    Ok(changed)
}

/// 记录一次崩溃恢复次数，返回累计值。
pub fn bump_recover_count(id: &str) -> i64 {
    with_conn(|conn| {
        conn.execute(
            "UPDATE jobs SET recover_count = recover_count + 1, updated_at = ?2 WHERE id = ?1",
            params![id, now_ms()],
        )
        .map_err(|e| format!("更新恢复次数失败: {}", e))?;
        Ok(conn
            .query_row(
                "SELECT recover_count FROM jobs WHERE id = ?1",
                params![id],
                |row| row.get::<_, i64>(0),
            )
            .unwrap_or(0))
    })
    .unwrap_or(0)
}

/// 记录正在运行的 FFmpeg 进程，供崩溃后核对并清理残留（不持久化 PID 就无法安全恢复）。
pub fn record_process(job_id: &str, pid: u32) {
    let signature = crate::process::process_signature(pid).unwrap_or_default();
    let _ = super::with_conn(|conn| {
        super::set_setting(conn, &format!("job_pid:{job_id}"), &pid.to_string())?;
        super::set_setting(conn, &format!("job_pid_sig:{job_id}"), &signature)
    });
}

pub fn clear_process(job_id: &str) {
    let _ = super::with_conn(|conn| {
        conn.execute(
            "DELETE FROM settings WHERE key IN (?1, ?2)",
            params![format!("job_pid:{job_id}"), format!("job_pid_sig:{job_id}")],
        )
        .map_err(|e| format!("清理进程记录失败: {}", e))?;
        Ok(())
    });
}

/// 仍记录着进程号的任务（重启后据此核对残留 FFmpeg）。
pub fn active_processes() -> Vec<(String, u32, String)> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare("SELECT key, value FROM settings WHERE key LIKE 'job_pid:%'")
            .map_err(|e| format!("查询进程记录失败: {}", e))?;
        let rows = stmt
            .query_map([], |row| {
                let key: String = row.get(0)?;
                let value: String = row.get(1)?;
                Ok((key, value))
            })
            .map_err(|e| format!("查询进程记录失败: {}", e))?
            .collect::<rusqlite::Result<Vec<_>>>()
            .unwrap_or_default();
        let mut result = Vec::new();
        for (key, value) in rows {
            let job_id = key.trim_start_matches("job_pid:").to_string();
            let Ok(pid) = value.parse::<u32>() else {
                continue;
            };
            let signature = super::get_setting(conn, &format!("job_pid_sig:{job_id}")).unwrap_or_default();
            result.push((job_id, pid, signature));
        }
        Ok(result)
    })
    .unwrap_or_default()
}

pub mod summary;
pub use summary::*;
#[cfg(test)]
mod tests;
