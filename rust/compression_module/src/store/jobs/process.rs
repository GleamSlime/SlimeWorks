//! 运行中 FFmpeg 进程号持久化，供崩溃后核对并清理残留进程。
use super::*;

/// 记录正在运行的 FFmpeg 进程，供崩溃后核对并清理残留（不持久化 PID 就无法安全恢复）。
pub fn record_process(job_id: &str, pid: u32) {
    let signature = crate::process::process_signature(pid).unwrap_or_default();
    let _ = super::super::with_conn(|conn| {
        super::super::set_setting(conn, &format!("job_pid:{job_id}"), &pid.to_string())?;
        super::super::set_setting(conn, &format!("job_pid_sig:{job_id}"), &signature)
    });
}

/// 清理任务对应的进程记录。
pub fn clear_process(job_id: &str) {
    let _ = super::super::with_conn(|conn| {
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
            let signature = super::super::get_setting(conn, &format!("job_pid_sig:{job_id}")).unwrap_or_default();
            result.push((job_id, pid, signature));
        }
        Ok(result)
    })
    .unwrap_or_default()
}
