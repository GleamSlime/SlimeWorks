//! 目录/批次表的读写。

use super::{bump_data_version, now_ms, with_conn};
use crate::types::{DirectoryConfig, DirectoryRow, Preset, SourcePolicy};
use rusqlite::{params, Connection, Row};

const COLUMNS: &str = "id, root_path, preset, include_audio, include_video, resize_enabled, \
     max_long_edge, video_bitrate_bps, source_policy, batch_id, scan_state, scan_error, \
     created_at, sort_order, total_files, total_bytes, ignored_files, removed, delete_confirm_state";

fn row_to_directory(row: &Row<'_>) -> rusqlite::Result<DirectoryRow> {
    let preset: String = row.get(2)?;
    let policy: String = row.get(8)?;
    Ok(DirectoryRow {
        id: row.get(0)?,
        root_path: row.get(1)?,
        preset: Preset::parse(&preset).unwrap_or(Preset::Quality),
        include_audio: row.get::<_, i64>(3)? != 0,
        include_video: row.get::<_, i64>(4)? != 0,
        resize_enabled: row.get::<_, i64>(5)? != 0,
        max_long_edge: row.get::<_, i64>(6)?.max(0) as u32,
        video_bitrate_bps: row.get(7)?,
        source_policy: SourcePolicy::parse(&policy).unwrap_or(SourcePolicy::Keep),
        batch_id: row.get(9)?,
        scan_state: row.get(10)?,
        scan_error: row.get(11)?,
        created_at: row.get(12)?,
        sort_order: row.get(13)?,
        total_files: row.get(14)?,
        total_bytes: row.get(15)?,
        ignored_files: row.get(16)?,
        removed: row.get::<_, i64>(17)? != 0,
        delete_confirm_state: row.get(18)?,
    })
}

fn query_directories(conn: &Connection, include_removed: bool) -> Result<Vec<DirectoryRow>, String> {
    let sql = format!(
        "SELECT {COLUMNS} FROM directories {} ORDER BY sort_order ASC, created_at ASC",
        if include_removed { "" } else { "WHERE removed = 0" }
    );
    let mut stmt = conn
        .prepare(&sql)
        .map_err(|e| format!("查询压缩目录失败: {}", e))?;
    let rows = stmt
        .query_map([], row_to_directory)
        .map_err(|e| format!("查询压缩目录失败: {}", e))?
        .collect::<rusqlite::Result<Vec<_>>>()
        .map_err(|e| format!("读取压缩目录失败: {}", e))?;
    Ok(rows)
}

pub fn list_directories() -> Result<Vec<DirectoryRow>, String> {
    with_conn(|conn| query_directories(conn, false))
}

pub fn list_all_directories() -> Result<Vec<DirectoryRow>, String> {
    with_conn(|conn| query_directories(conn, true))
}

pub fn get_directory(id: &str) -> Result<Option<DirectoryRow>, String> {
    with_conn(|conn| {
        let sql = format!("SELECT {COLUMNS} FROM directories WHERE id = ?1");
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| format!("查询压缩目录失败: {}", e))?;
        let mut rows = stmt
            .query_map(params![id], row_to_directory)
            .map_err(|e| format!("查询压缩目录失败: {}", e))?;
        match rows.next() {
            Some(Ok(row)) => Ok(Some(row)),
            Some(Err(err)) => Err(format!("读取压缩目录失败: {}", err)),
            None => Ok(None),
        }
    })
}

pub fn find_by_path(root_path: &str) -> Result<Option<DirectoryRow>, String> {
    with_conn(|conn| {
        let sql = format!(
            "SELECT {COLUMNS} FROM directories WHERE root_path = ?1 AND removed = 0"
        );
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| format!("查询压缩目录失败: {}", e))?;
        let mut rows = stmt
            .query_map(params![root_path], row_to_directory)
            .map_err(|e| format!("查询压缩目录失败: {}", e))?;
        match rows.next() {
            Some(Ok(row)) => Ok(Some(row)),
            Some(Err(err)) => Err(format!("读取压缩目录失败: {}", err)),
            None => Ok(None),
        }
    })
}

/// 幂等插入：同一路径已有活动目录时直接返回旧记录（不重复建批次）。
pub fn insert_directory(
    config: &DirectoryConfig,
    canonical_path: &str,
    batch_id: &str,
) -> Result<(DirectoryRow, bool), String> {
    if let Some(existing) = find_by_path(canonical_path)? {
        return Ok((existing, false));
    }
    with_conn(|conn| {
        let now = now_ms();
        let sort_order: i64 = conn
            .query_row(
                "SELECT COALESCE(MAX(sort_order), 0) + 1 FROM directories",
                [],
                |row| row.get(0),
            )
            .unwrap_or(1);
        let id = format!("dir_{}", uuid::Uuid::new_v4().simple());
        conn.execute(
            "INSERT INTO directories(
                id, root_path, preset, include_audio, include_video, resize_enabled,
                max_long_edge, video_bitrate_bps, source_policy, batch_id, scan_state,
                scan_error, created_at, sort_order, total_files, total_bytes, ignored_files,
                removed, delete_confirm_state
             ) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, 'scanning', '', ?11, ?12, 0, 0, 0, 0, 'none')",
            params![
                id,
                canonical_path,
                config.preset.as_str(),
                config.include_audio as i64,
                config.include_video as i64,
                config.resize_enabled as i64,
                config.max_long_edge as i64,
                config.video_bitrate_bps,
                config.source_policy.as_str(),
                batch_id,
                now,
                sort_order
            ],
        )
        .map_err(|e| format!("保存压缩目录失败: {}", e))?;
        let sql = format!("SELECT {COLUMNS} FROM directories WHERE id = ?1");
        let row = conn
            .query_row(&sql, params![id], row_to_directory)
            .map_err(|e| format!("读取新建压缩目录失败: {}", e))?;
        Ok((row, true))
    })
    .map(|result| {
        bump_data_version();
        result
    })
}

/// 修改目录偏好：只影响尚未开始的文件，运行中的文件继续使用入队时快照。
pub fn update_directory_config(id: &str, config: &DirectoryConfig) -> Result<(), String> {
    with_conn(|conn| {
        let changed = conn
            .execute(
                "UPDATE directories SET preset = ?2, include_audio = ?3, include_video = ?4,
                    resize_enabled = ?5, max_long_edge = ?6, video_bitrate_bps = ?7,
                    source_policy = ?8
                 WHERE id = ?1 AND removed = 0",
                params![
                    id,
                    config.preset.as_str(),
                    config.include_audio as i64,
                    config.include_video as i64,
                    config.resize_enabled as i64,
                    config.max_long_edge as i64,
                    config.video_bitrate_bps,
                    config.source_policy.as_str()
                ],
            )
            .map_err(|e| format!("更新压缩目录失败: {}", e))?;
        if changed == 0 {
            return Err("压缩目录不存在".to_string());
        }
        // 未开始的任务用新快照；已开始/已完成的保持原参数，避免结果与展示不一致
        conn.execute(
            "UPDATE jobs SET preset = ?2, rule_fingerprint = '', updated_at = ?3
             WHERE directory_id = ?1 AND state = 'queued'",
            params![id, config.preset.as_str(), now_ms()],
        )
        .map_err(|e| format!("更新排队任务参数失败: {}", e))?;
        Ok(())
    })?;
    bump_data_version();
    Ok(())
}

pub fn set_scan_state(
    id: &str,
    state: &str,
    error: &str,
    total_files: i64,
    total_bytes: i64,
    ignored_files: i64,
) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE directories SET scan_state = ?2, scan_error = ?3, total_files = ?4,
                total_bytes = ?5, ignored_files = ?6 WHERE id = ?1",
            params![id, state, error, total_files, total_bytes, ignored_files],
        )
        .map_err(|e| format!("更新扫描状态失败: {}", e))?;
        Ok(())
    })?;
    bump_data_version();
    Ok(())
}

pub fn set_delete_confirm_state(id: &str, state: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE directories SET delete_confirm_state = ?2 WHERE id = ?1",
            params![id, state],
        )
        .map_err(|e| format!("更新删除确认状态失败: {}", e))?;
        Ok(())
    })?;
    bump_data_version();
    Ok(())
}

/// 移除目录：只允许在没有任何活动任务时执行；同时清掉成品索引。
pub fn remove_directory(id: &str) -> Result<(), String> {
    with_conn(|conn| {
        let active: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM jobs WHERE directory_id = ?1
                 AND state IN ('queued','running','verifying','finalizing','deleting_source',
                               'restoring_name','pending_delete_confirmation','interrupted')",
                params![id],
                |row| row.get(0),
            )
            .unwrap_or(0);
        if active > 0 {
            return Err("目录还有未完成任务，不能移除".to_string());
        }
        conn.execute(
            "DELETE FROM output_index WHERE directory_id = ?1",
            params![id],
        )
        .map_err(|e| format!("清理成品索引失败: {}", e))?;
        conn.execute("DELETE FROM jobs WHERE directory_id = ?1", params![id])
            .map_err(|e| format!("清理目录任务失败: {}", e))?;
        let changed = conn
            .execute("DELETE FROM directories WHERE id = ?1", params![id])
            .map_err(|e| format!("移除压缩目录失败: {}", e))?;
        if changed == 0 {
            return Err("压缩目录不存在".to_string());
        }
        Ok(())
    })?;
    bump_data_version();
    Ok(())
}

/// 目录是否还有未进入终态的任务。
pub fn has_active_jobs(conn: &Connection, directory_id: &str) -> Result<bool, String> {
    let count: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM jobs WHERE directory_id = ?1
             AND state IN ('queued','running','verifying','finalizing','deleting_source',
                           'restoring_name','interrupted')",
            params![directory_id],
            |row| row.get(0),
        )
        .map_err(|e| format!("统计目录活动任务失败: {}", e))?;
    Ok(count > 0)
}

#[cfg(test)]
mod tests {
    use super::super::tests::with_test_store;
    use super::*;

    fn config(path: &str) -> DirectoryConfig {
        DirectoryConfig {
            path: path.to_string(),
            preset: Preset::Speed,
            include_audio: true,
            include_video: true,
            resize_enabled: false,
            max_long_edge: 0,
            video_bitrate_bps: 0,
            source_policy: SourcePolicy::Keep,
        }
    }

    #[test]
    fn insert_is_idempotent_by_path() {
        with_test_store(|| {
            let (first, created) = insert_directory(&config("/media/a"), "/media/a", "batch1").unwrap();
            assert!(created);
            let (second, created) = insert_directory(&config("/media/a"), "/media/a", "batch2").unwrap();
            assert!(!created);
            assert_eq!(first.id, second.id);
            assert_eq!(list_directories().unwrap().len(), 1);
        });
    }

    #[test]
    fn update_changes_prefs_and_removes_directory() {
        with_test_store(|| {
            let (dir, _) = insert_directory(&config("/media/a"), "/media/a", "b").unwrap();
            let mut next = config("/media/a");
            next.preset = Preset::Small;
            next.source_policy = SourcePolicy::Trash;
            update_directory_config(&dir.id, &next).unwrap();
            let stored = get_directory(&dir.id).unwrap().unwrap();
            assert_eq!(stored.preset, Preset::Small);
            assert_eq!(stored.source_policy, SourcePolicy::Trash);
            set_scan_state(&dir.id, "done", "", 3, 100, 1).unwrap();
            let stored = get_directory(&dir.id).unwrap().unwrap();
            assert_eq!(stored.total_files, 3);
            remove_directory(&dir.id).unwrap();
            assert!(list_directories().unwrap().is_empty());
            assert!(get_directory(&dir.id).unwrap().is_none());
        });
    }

    #[test]
    fn remove_rejects_directory_with_active_jobs() {
        with_test_store(|| {
            let (dir, _) = insert_directory(&config("/media/a"), "/media/a", "b").unwrap();
            super::super::jobs::insert_job(super::super::jobs::NewJob {
                directory_id: dir.id.clone(),
                rel_path: "a.mp4".into(),
                source_path: "/media/a/a.mp4".into(),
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
            .unwrap();
            assert!(remove_directory(&dir.id).is_err());
        });
    }
}
