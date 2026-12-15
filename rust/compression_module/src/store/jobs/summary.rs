//! 汇总查询：目录/全局统计、删除候选、ETA 历史速度与调度器累计耗时。
//!
//! 只读聚合与少量累加计数，单独成文件保持 `jobs` 主模块聚焦于任务状态机。

use super::{row_to_job, with_conn, COLUMNS};
use crate::store::{get_setting, set_setting};
use crate::types::{DirectorySummary, JobRow, Preset};
use rusqlite::{params, Connection, Row};

/// 目录/全局汇总。
pub fn summarize(conn: &Connection, directory_id: Option<&str>) -> Result<DirectorySummary, String> {
    let where_clause = if directory_id.is_some() {
        "WHERE directory_id = ?1"
    } else {
        ""
    };
    let sql = format!(
        "SELECT
            COUNT(*),
            SUM(CASE WHEN state = 'queued' THEN 1 ELSE 0 END),
            SUM(CASE WHEN state IN ('running','verifying','finalizing','deleting_source','restoring_name') THEN 1 ELSE 0 END),
            SUM(CASE WHEN state = 'completed' THEN 1 ELSE 0 END),
            SUM(CASE WHEN state = 'skipped' THEN 1 ELSE 0 END),
            SUM(CASE WHEN state = 'failed' THEN 1 ELSE 0 END),
            SUM(CASE WHEN state = 'cancelled' THEN 1 ELSE 0 END),
            SUM(CASE WHEN state = 'needs_attention' THEN 1 ELSE 0 END),
            SUM(CASE WHEN state = 'pending_delete_confirmation' THEN 1 ELSE 0 END),
            SUM(source_size),
            SUM(CASE WHEN state IN ('completed','pending_delete_confirmation') AND output_size > 0 AND source_size > output_size
                     THEN source_size - output_size ELSE 0 END),
            SUM(active_ms)
         FROM jobs {where_clause}"
    );
    let map = |row: &Row<'_>| -> rusqlite::Result<DirectorySummary> {
        Ok(DirectorySummary {
            total: row.get::<_, Option<i64>>(0)?.unwrap_or(0),
            queued: row.get::<_, Option<i64>>(1)?.unwrap_or(0),
            running: row.get::<_, Option<i64>>(2)?.unwrap_or(0),
            completed: row.get::<_, Option<i64>>(3)?.unwrap_or(0),
            skipped: row.get::<_, Option<i64>>(4)?.unwrap_or(0),
            failed: row.get::<_, Option<i64>>(5)?.unwrap_or(0),
            cancelled: row.get::<_, Option<i64>>(6)?.unwrap_or(0),
            needs_attention: row.get::<_, Option<i64>>(7)?.unwrap_or(0),
            pending_delete: row.get::<_, Option<i64>>(8)?.unwrap_or(0),
            total_bytes: row.get::<_, Option<i64>>(9)?.unwrap_or(0),
            saved_bytes: row.get::<_, Option<i64>>(10)?.unwrap_or(0),
            active_ms: row.get::<_, Option<i64>>(11)?.unwrap_or(0),
            ..Default::default()
        })
    };
    let mut stmt = conn
        .prepare(&sql)
        .map_err(|e| format!("汇总压缩任务失败: {}", e))?;
    let result = if let Some(id) = directory_id {
        stmt.query_row(params![id], map)
    } else {
        stmt.query_row([], map)
    };
    result.map_err(|e| format!("汇总压缩任务失败: {}", e))
}

pub fn summary(directory_id: Option<&str>) -> Result<DirectorySummary, String> {
    with_conn(|conn| summarize(conn, directory_id))
}

/// 某目录下可提交「全量二次确认」的候选。
pub fn delete_candidates(directory_id: &str) -> Result<Vec<JobRow>, String> {
    with_conn(|conn| {
        let sql = format!(
            "SELECT {COLUMNS} FROM jobs WHERE directory_id = ?1
             AND state = 'pending_delete_confirmation' AND delete_state = 'candidate'
             ORDER BY created_at ASC"
        );
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| format!("查询待删除候选失败: {}", e))?;
        let rows = stmt
            .query_map(params![directory_id], row_to_job)
            .map_err(|e| format!("查询待删除候选失败: {}", e))?
            .collect::<rusqlite::Result<Vec<_>>>()
            .map_err(|e| format!("读取待删除候选失败: {}", e))?;
        Ok(rows)
    })
}

/// 已完成任务的平均实际耗时（毫秒），用于总 ETA 的历史速度估算。
pub fn average_active_ms() -> i64 {
    with_conn(|conn| {
        conn.query_row(
            "SELECT CAST(AVG(active_ms) AS INTEGER) FROM jobs
             WHERE state = 'completed' AND active_ms > 0",
            [],
            |row| row.get::<_, Option<i64>>(0),
        )
        .map_err(|e| format!("统计平均耗时失败: {}", e))
    })
    .ok()
    .flatten()
    .unwrap_or(0)
}


/// 调度器累计实际运行墙钟毫秒（并发时只算并集，不把多文件耗时相加）。
pub fn add_scheduler_active_ms(ms: i64) {
    if ms <= 0 {
        return;
    }
    let _ = with_conn(|conn| {
        let current = get_setting(conn, "scheduler_active_ms")
            .and_then(|raw| raw.parse::<i64>().ok())
            .unwrap_or(0);
        set_setting(conn, "scheduler_active_ms", &(current + ms).to_string())
    });
}

pub fn scheduler_active_ms() -> i64 {
    with_conn(|conn| {
        Ok(get_setting(conn, "scheduler_active_ms")
            .and_then(|raw| raw.parse::<i64>().ok())
            .unwrap_or(0))
    })
    .unwrap_or(0)
}

/// 终态目录（没有任何活动任务）用于「全量确认」批次判断。
pub fn directory_all_terminal(conn: &Connection, directory_id: &str) -> Result<bool, String> {
    let active: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM jobs WHERE directory_id = ?1
             AND state IN ('queued','running','verifying','finalizing','deleting_source',
                           'restoring_name','interrupted')",
            params![directory_id],
            |row| row.get(0),
        )
        .map_err(|e| format!("统计目录活动任务失败: {}", e))?;
    Ok(active == 0)
}

/// 目录里是否有需要全量确认的候选。
pub fn directory_has_candidates(conn: &Connection, directory_id: &str) -> Result<bool, String> {
    let count: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM jobs WHERE directory_id = ?1
             AND state = 'pending_delete_confirmation' AND delete_state = 'candidate'",
            params![directory_id],
            |row| row.get(0),
        )
        .map_err(|e| format!("统计待确认删除失败: {}", e))?;
    Ok(count > 0)
}

/// 任务使用的预设（展示用）。
pub fn preset_of(job: &JobRow) -> Preset {
    Preset::parse(&job.preset).unwrap_or(Preset::Quality)
}

