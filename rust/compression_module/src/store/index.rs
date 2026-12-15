//! 内容指纹缓存、成品身份索引与 request_id 幂等表。

use super::{now_ms, with_conn};
use rusqlite::{params, OptionalExtension};

/// 命中缓存时才返回内容指纹。
pub fn cached_content_fingerprint(
    path_key: &str,
    size: i64,
    mtime: i64,
    file_id: &str,
) -> Option<String> {
    with_conn(|conn| {
        let found: Option<(i64, i64, String, String)> = conn
            .query_row(
                "SELECT size, mtime, file_id, content_fingerprint FROM fingerprint_cache WHERE path = ?1",
                params![path_key],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?)),
            )
            .optional()
            .map_err(|e| format!("读取内容指纹缓存失败: {}", e))?;
        Ok(found.and_then(|(cached_size, cached_mtime, cached_id, fingerprint)| {
            if cached_size == size && cached_mtime == mtime && cached_id == file_id {
                Some(fingerprint)
            } else {
                None
            }
        }))
    })
    .unwrap_or(None)
}

pub fn store_content_fingerprint(
    path_key: &str,
    size: i64,
    mtime: i64,
    file_id: &str,
    fingerprint: &str,
) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "INSERT INTO fingerprint_cache(path, size, mtime, file_id, content_fingerprint, updated_at)
             VALUES(?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT(path) DO UPDATE SET size = excluded.size, mtime = excluded.mtime,
                file_id = excluded.file_id, content_fingerprint = excluded.content_fingerprint,
                updated_at = excluded.updated_at",
            params![path_key, size, mtime, file_id, fingerprint, now_ms()],
        )
        .map_err(|e| format!("写入内容指纹缓存失败: {}", e))?;
        Ok(())
    })
}

#[derive(Debug, Clone)]
pub struct OutputRef {
    pub final_path: String,
    pub directory_id: String,
    pub job_id: String,
}

/// 按「成品内容指纹 + 规则指纹」查成品身份索引。
pub fn lookup_outputs(output_fingerprint: &str, rule_fingerprint: &str) -> Vec<OutputRef> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT final_path, directory_id, job_id FROM output_index
                 WHERE output_fingerprint = ?1 AND rule_fingerprint = ?2",
            )
            .map_err(|e| format!("查询成品索引失败: {}", e))?;
        let rows = stmt
            .query_map(params![output_fingerprint, rule_fingerprint], |row| {
                Ok(OutputRef {
                    final_path: row.get(0)?,
                    directory_id: row.get(1)?,
                    job_id: row.get(2)?,
                })
            })
            .map_err(|e| format!("查询成品索引失败: {}", e))?
            .collect::<rusqlite::Result<Vec<_>>>()
            .unwrap_or_default();
        Ok(rows)
    })
    .unwrap_or_default()
}

/// 某个路径是否是本工具按某规则生成的成品。
pub fn lookup_output_by_path(path_key: &str) -> Option<(String, String, String)> {
    with_conn(|conn| {
        conn.query_row(
            "SELECT output_fingerprint, rule_fingerprint, directory_id FROM output_index
             WHERE final_path = ?1 LIMIT 1",
            params![path_key],
            |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
        )
        .optional()
        .map_err(|e| format!("查询成品索引失败: {}", e))
    })
    .unwrap_or(None)
}

pub fn insert_output(
    output_fingerprint: &str,
    rule_fingerprint: &str,
    final_path: &str,
    directory_id: &str,
    job_id: &str,
) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "INSERT INTO output_index(output_fingerprint, rule_fingerprint, final_path,
                directory_id, job_id, created_at)
             VALUES(?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT(output_fingerprint, rule_fingerprint, final_path) DO UPDATE SET
                directory_id = excluded.directory_id, job_id = excluded.job_id,
                created_at = excluded.created_at",
            params![
                output_fingerprint,
                rule_fingerprint,
                final_path,
                directory_id,
                job_id,
                now_ms()
            ],
        )
        .map_err(|e| format!("写入成品索引失败: {}", e))?;
        Ok(())
    })
}

pub fn remove_output_by_path(path_key: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "DELETE FROM output_index WHERE final_path = ?1",
            params![path_key],
        )
        .map_err(|e| format!("删除成品索引失败: {}", e))?;
        Ok(())
    })
}

pub fn remove_output_by_job(job_id: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM output_index WHERE job_id = ?1", params![job_id])
            .map_err(|e| format!("删除成品索引失败: {}", e))?;
        Ok(())
    })
}

/// 同内容不同路径的已有成品（用于提示「检测到相同内容已压缩」）。
pub fn find_completed_by_dedupe(
    directory_id: &str,
    source_fingerprint: &str,
    rule_fingerprint: &str,
) -> Option<(String, i64, String, i64, i64, String)> {
    with_conn(|conn| {
        conn.query_row(
            "SELECT id, output_size, final_path, source_size, out_video_bitrate, out_audio_bitrates
             FROM jobs
             WHERE directory_id = ?1 AND source_fingerprint = ?2 AND rule_fingerprint = ?3
               AND state = 'completed' AND verified = 1 AND final_path != ''
             ORDER BY finished_at DESC LIMIT 1",
            params![directory_id, source_fingerprint, rule_fingerprint],
            |row| {
                Ok((
                    row.get(0)?,
                    row.get(1)?,
                    row.get(2)?,
                    row.get(3)?,
                    row.get(4)?,
                    row.get(5)?,
                ))
            },
        )
        .optional()
        .map_err(|e| format!("查询同内容成品失败: {}", e))
    })
    .unwrap_or(None)
}

/// request_id 幂等：返回同一请求上次的结果。
pub fn request_result(request_id: &str) -> Option<String> {
    if request_id.trim().is_empty() {
        return None;
    }
    with_conn(|conn| {
        conn.query_row(
            "SELECT result_json FROM requests WHERE request_id = ?1",
            params![request_id],
            |row| row.get::<_, String>(0),
        )
        .optional()
        .map_err(|e| format!("读取请求幂等记录失败: {}", e))
    })
    .unwrap_or(None)
}

pub fn save_request(request_id: &str, action: &str, result_json: &str) -> Result<(), String> {
    if request_id.trim().is_empty() {
        return Ok(());
    }
    with_conn(|conn| {
        conn.execute(
            "INSERT INTO requests(request_id, action, result_json, created_at)
             VALUES(?1, ?2, ?3, ?4)
             ON CONFLICT(request_id) DO UPDATE SET result_json = excluded.result_json",
            params![request_id, action, result_json, now_ms()],
        )
        .map_err(|e| format!("写入请求幂等记录失败: {}", e))?;
        Ok(())
    })
}

/// 清理 7 天前的请求记录，避免幂等表无限增长。
pub fn purge_requests() {
    let _ = with_conn(|conn| {
        conn.execute(
            "DELETE FROM requests WHERE created_at < ?1",
            params![now_ms() - 7 * 24 * 3600 * 1000],
        )
        .map_err(|e| format!("清理请求幂等记录失败: {}", e))?;
        Ok(())
    });
}

#[cfg(test)]
mod tests {
    use super::super::tests::with_test_store;
    use super::*;

    #[test]
    fn fingerprint_cache_requires_same_size_mtime_and_identity() {
        with_test_store(|| {
            assert!(cached_content_fingerprint("/a.mp4", 10, 20, "dev:1").is_none());
            store_content_fingerprint("/a.mp4", 10, 20, "dev:1", "hash1").unwrap();
            assert_eq!(
                cached_content_fingerprint("/a.mp4", 10, 20, "dev:1").as_deref(),
                Some("hash1")
            );
            // 大小/mtime/身份任一变化都视为缓存失效
            assert!(cached_content_fingerprint("/a.mp4", 11, 20, "dev:1").is_none());
            assert!(cached_content_fingerprint("/a.mp4", 10, 21, "dev:1").is_none());
            assert!(cached_content_fingerprint("/a.mp4", 10, 20, "dev:2").is_none());
        });
    }

    #[test]
    fn output_index_is_keyed_by_content_and_rule() {
        with_test_store(|| {
            insert_output("out", "rule1", "/media/a.compressed.mp4", "dir", "job").unwrap();
            let hits = lookup_outputs("out", "rule1");
            assert_eq!(hits.len(), 1);
            assert_eq!(hits[0].final_path, "/media/a.compressed.mp4");
            // 规则不同 → 不算当前规则成品
            assert!(lookup_outputs("out", "rule2").is_empty());
            assert!(lookup_output_by_path("/media/a.compressed.mp4").is_some());
            remove_output_by_path("/media/a.compressed.mp4").unwrap();
            assert!(lookup_output_by_path("/media/a.compressed.mp4").is_none());
        });
    }

    #[test]
    fn request_results_are_idempotent() {
        with_test_store(|| {
            assert!(request_result("").is_none());
            save_request("req-1", "compression_add_directory", "{\"id\":\"dir\"}").unwrap();
            assert_eq!(
                request_result("req-1").as_deref(),
                Some("{\"id\":\"dir\"}")
            );
            save_request("req-1", "compression_add_directory", "{\"id\":\"dir2\"}").unwrap();
            assert_eq!(
                request_result("req-1").as_deref(),
                Some("{\"id\":\"dir2\"}")
            );
        });
    }
}
