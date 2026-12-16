//! 目录级显式重试：只重置仍有源文件、可安全重新处理的终态记录。
use super::{bump_data_version, now_ms, with_conn};
use rusqlite::params;

pub fn retry_directory(directory_id: &str) -> Result<i64, String> {
    let candidates = with_conn(|conn| {
        let mut stmt = conn.prepare(
            "SELECT id, source_path FROM jobs
             WHERE directory_id = ?1
               AND state IN ('completed','failed','cancelled','skipped','needs_attention')
               AND delete_state != 'candidate'
               AND source_path <> ''",
        )
        .map_err(|e| format!("准备目录重试查询失败: {}", e))?;
        let rows = stmt
            .query_map(params![directory_id], |row| {
                Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
            })
            .map_err(|e| format!("查询目录重试任务失败: {}", e))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("读取目录重试任务失败: {}", e))
    })?;
    // SQL 不能跨平台判断文件是否仍存在；已删除源文件的完成记录必须保留，
    // 否则重试只会批量制造“源文件不存在”，而不是真正重新压缩。
    let existing_ids: Vec<String> = candidates
        .into_iter()
        .filter(|(_, path)| std::path::Path::new(path).is_file())
        .map(|(id, _)| id)
        .collect();
    let changed = with_conn(|conn| {
        let now = now_ms();
        let mut changed = 0;
        for id in &existing_ids {
            changed += conn.execute(
                "UPDATE jobs SET state = 'queued', stage = 'discovered', attempt_count = 0,
                    recover_count = 0, error_code = '', error_message = '', finished_at = 0,
                    run_started_at = 0, updated_at = ?2
                 WHERE id = ?1
                   AND state IN ('completed','failed','cancelled','skipped','needs_attention')
                   AND delete_state != 'candidate'",
                params![id, now],
            )
            .map_err(|e| format!("重置任务 {} 失败: {}", id, e))?;
        }
        Ok(changed as i64)
    })?;
    if changed > 0 {
        bump_data_version();
    }
    Ok(changed)
}
