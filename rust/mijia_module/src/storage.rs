use anyhow::{Context, Result};
use lazy_static::lazy_static;
use rusqlite::{params, Connection};
use std::path::PathBuf;
use std::sync::Mutex;

use crate::types::{MijiaSample, MijiaSession};

lazy_static! {
    static ref DB_CONN: Mutex<Option<Connection>> = Mutex::new(None);
}

/// 初始化SQLite：采样表 + KV 表（会话令牌、设备列表快照）
pub fn init_db(db_path: &str) -> Result<()> {
    let path = PathBuf::from(db_path);
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).context("创建米家数据库目录失败")?;
    }
    let conn = Connection::open(path).context("打开米家数据库失败")?;
    conn.execute_batch(
        r#"
        CREATE TABLE IF NOT EXISTS mijia_samples (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            did TEXT NOT NULL,
            timestamp INTEGER NOT NULL,
            power_w REAL NOT NULL,
            cumulative_kwh REAL NOT NULL,
            today_kwh REAL NOT NULL,
            voltage REAL NOT NULL,
            current_a REAL NOT NULL,
            temperature REAL NOT NULL,
            switch_on INTEGER NOT NULL,
            UNIQUE(did, timestamp)
        );
        CREATE TABLE IF NOT EXISTS mijia_kv (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        "#,
    )
    .context("初始化米家表失败")?;

    let mut guard = DB_CONN.lock().unwrap();
    *guard = Some(conn);
    Ok(())
}

pub fn is_ready() -> bool {
    DB_CONN.lock().unwrap().is_some()
}

pub fn close_db() {
    let mut guard = DB_CONN.lock().unwrap();
    *guard = None;
}

/// 写入单条采样（同分钟覆盖）
pub fn insert_sample(did: &str, sample: &MijiaSample) -> Result<()> {
    let guard = DB_CONN.lock().unwrap();
    let conn = guard.as_ref().context("米家数据库未初始化")?;
    conn.execute(
        "INSERT OR REPLACE INTO mijia_samples
         (did, timestamp, power_w, cumulative_kwh, today_kwh, voltage, current_a, temperature, switch_on)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
        params![
            did,
            sample.timestamp,
            sample.power_w,
            sample.cumulative_kwh,
            sample.today_kwh,
            sample.voltage,
            sample.current_a,
            sample.temperature,
            sample.switch_on as i64
        ],
    )?;
    Ok(())
}

/// 窗口查询：锚定该设备最新采样时间，附带窗口前最后一条基准行（耗电量差值需要它）
pub fn get_samples_window(did: &str, range_secs: i64) -> Result<Vec<MijiaSample>> {
    let guard = DB_CONN.lock().unwrap();
    let conn = guard.as_ref().context("米家数据库未初始化")?;
    let last_ts: Option<i64> = conn
        .query_row(
            "SELECT MAX(timestamp) FROM mijia_samples WHERE did = ?1",
            params![did],
            |row| row.get(0),
        )
        .ok()
        .flatten();
    let Some(last_ts) = last_ts else {
        return Ok(Vec::new());
    };
    let start_ts = last_ts - range_secs;
    let mut stmt = conn.prepare(
        "SELECT timestamp, power_w, cumulative_kwh, today_kwh, voltage, current_a, temperature, switch_on
         FROM mijia_samples
         WHERE did = ?1
           AND (timestamp >= ?2
                OR id = (SELECT id FROM mijia_samples
                         WHERE did = ?1 AND timestamp < ?2
                         ORDER BY timestamp DESC LIMIT 1))
         ORDER BY timestamp ASC",
    )?;
    let rows = stmt.query_map(params![did, start_ts], |row| {
        Ok(MijiaSample {
            timestamp: row.get(0)?,
            power_w: row.get(1)?,
            cumulative_kwh: row.get(2)?,
            today_kwh: row.get(3)?,
            voltage: row.get(4)?,
            current_a: row.get(5)?,
            temperature: row.get(6)?,
            switch_on: row.get::<_, i64>(7)? != 0,
        })
    })?;
    let mut samples = Vec::new();
    for row in rows {
        samples.push(row?);
    }
    Ok(samples)
}

/// 按自然时间区间取采样（统计页的日/周/月/年锚定边界用），
/// 同样带回区间前最后一条基准行，供差值/积分补上首段
pub fn get_samples_range(did: &str, from_ts: i64, to_ts: i64) -> Result<Vec<MijiaSample>> {
    let guard = DB_CONN.lock().unwrap();
    let conn = guard.as_ref().context("米家数据库未初始化")?;
    let mut stmt = conn.prepare(
        "SELECT timestamp, power_w, cumulative_kwh, today_kwh, voltage, current_a, temperature, switch_on
         FROM mijia_samples
         WHERE did = ?1
           AND (timestamp >= ?2 AND timestamp <= ?3
                OR id = (SELECT id FROM mijia_samples
                         WHERE did = ?1 AND timestamp < ?2
                         ORDER BY timestamp DESC LIMIT 1))
         ORDER BY timestamp ASC",
    )?;
    let rows = stmt.query_map(params![did, from_ts, to_ts], |row| {
        Ok(MijiaSample {
            timestamp: row.get(0)?,
            power_w: row.get(1)?,
            cumulative_kwh: row.get(2)?,
            today_kwh: row.get(3)?,
            voltage: row.get(4)?,
            current_a: row.get(5)?,
            temperature: row.get(6)?,
            switch_on: row.get::<_, i64>(7)? != 0,
        })
    })?;
    let mut samples = Vec::new();
    for row in rows {
        samples.push(row?);
    }
    Ok(samples)
}

/// 保留期清理，返回删除条数
pub fn purge_samples_before(did: &str, cutoff_ts: i64) -> Result<usize> {
    let guard = DB_CONN.lock().unwrap();
    let conn = guard.as_ref().context("米家数据库未初始化")?;
    Ok(conn.execute(
        "DELETE FROM mijia_samples WHERE did = ?1 AND timestamp < ?2",
        params![did, cutoff_ts],
    )?)
}

/// 某设备全部采样（无年度窗口上限时的兜底读取用不到，仅计数）
pub fn count_samples(did: &str) -> Result<u64> {
    let guard = DB_CONN.lock().unwrap();
    let conn = guard.as_ref().context("米家数据库未初始化")?;
    let count: i64 = conn.query_row(
        "SELECT COUNT(*) FROM mijia_samples WHERE did = ?1",
        params![did],
        |row| row.get(0),
    )?;
    Ok(count as u64)
}

// ── KV：会话与设备快照 ────────────────────────────────────────────────────────

pub fn kv_set(key: &str, value: &str) -> Result<()> {
    let guard = DB_CONN.lock().unwrap();
    let conn = guard.as_ref().context("米家数据库未初始化")?;
    conn.execute(
        "INSERT OR REPLACE INTO mijia_kv (key, value) VALUES (?1, ?2)",
        params![key, value],
    )?;
    Ok(())
}

pub fn kv_get(key: &str) -> Result<Option<String>> {
    let guard = DB_CONN.lock().unwrap();
    let conn = guard.as_ref().context("米家数据库未初始化")?;
    Ok(conn
        .query_row(
            "SELECT value FROM mijia_kv WHERE key = ?1",
            params![key],
            |row| row.get::<_, String>(0),
        )
        .ok())
}

pub fn kv_delete(key: &str) -> Result<()> {
    let guard = DB_CONN.lock().unwrap();
    let conn = guard.as_ref().context("米家数据库未初始化")?;
    conn.execute("DELETE FROM mijia_kv WHERE key = ?1", params![key])?;
    Ok(())
}

/// 会话令牌持久化（token 可落盘，口令绝不落盘）
pub fn save_session(session: &MijiaSession) -> Result<()> {
    let json = serde_json::to_string(session).map_err(|e| anyhow::anyhow!("序列化会话失败: {}", e))?;
    kv_set("session", &json)
}

pub fn load_session() -> Result<Option<MijiaSession>> {
    match kv_get("session")? {
        Some(json) => Ok(serde_json::from_str(&json).ok()),
        None => Ok(None),
    }
}

pub fn clear_session() -> Result<()> {
    kv_delete("session")
}

#[cfg(test)]
mod tests {
    use super::*;

    /// storage 使用进程级全局连接，所有用例串行执行
    static STORAGE_TEST_LOCK: Mutex<()> = Mutex::new(());

    fn lock_serial() -> std::sync::MutexGuard<'static, ()> {
        STORAGE_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn sample(ts: i64, w: f64, cum: f64) -> MijiaSample {
        MijiaSample {
            timestamp: ts,
            power_w: w,
            cumulative_kwh: cum,
            today_kwh: -1.0,
            voltage: 220.0,
            current_a: 0.27,
            temperature: 40.0,
            switch_on: true,
        }
    }

    fn temp_db_path(case: &str) -> (PathBuf, PathBuf) {
        let nanos = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = std::env::temp_dir().join(format!(
            "mijia_storage_{}_{}_{}",
            case,
            std::process::id(),
            nanos
        ));
        (root.join("nested").join("mijia.db"), root)
    }

    #[test]
    fn storage_roundtrip_window_and_kv() {
        let _guard = lock_serial();
        let (db, root) = temp_db_path("roundtrip");
        init_db(db.to_str().unwrap()).unwrap();
        assert!(is_ready());

        for (i, ts) in [100i64, 200, 300, 400, 500].iter().enumerate() {
            insert_sample("D1", &sample(*ts, 60.0 + i as f64, 10.0 + i as f64)).unwrap();
        }
        insert_sample("D2", &sample(250, 30.0, 5.0)).unwrap();

        assert_eq!(count_samples("D1").unwrap(), 5);
        assert_eq!(count_samples("D2").unwrap(), 1);

        // 窗口 150：锚点 500 → start 350，窗口内 400/500 + 基准行 300
        let w = get_samples_window("D1", 150).unwrap();
        assert_eq!(w.iter().map(|s| s.timestamp).collect::<Vec<_>>(), vec![300, 400, 500]);
        assert_eq!(w[2].switch_on, true);

        // 同键覆盖不新增
        insert_sample("D1", &sample(300, 1.0, 1.0)).unwrap();
        assert_eq!(count_samples("D1").unwrap(), 5);
        let replaced = get_samples_window("D1", 100_000)
            .unwrap()
            .into_iter()
            .find(|s| s.timestamp == 300)
            .unwrap();
        assert!((replaced.power_w - 1.0).abs() < 1e-12);

        // purge 按 did 隔离
        assert_eq!(purge_samples_before("D1", 300).unwrap(), 2);
        assert_eq!(count_samples("D2").unwrap(), 1);

        // KV 与会话
        let sess = MijiaSession {
            user_id: "123".into(),
            service_token: "tok".into(),
            ssecurity: "ss".into(),
            saved_at: 9,
            pass_token: "V1:pass".into(),
            c_user_id: "c-user".into(),
            device_id: "abcdef".into(),
        };
        save_session(&sess).unwrap();
        let loaded = load_session().unwrap().unwrap();
        assert_eq!(loaded.service_token, "tok");
        assert_eq!(loaded.pass_token, "V1:pass");
        assert_eq!(loaded.c_user_id, "c-user");
        assert_eq!(loaded.device_id, "abcdef");

        // 旧版本落库的会话没有新增字段，仍必须可读，不能因升级丢失登录态
        kv_set(
            "session",
            r#"{"user_id":"123","service_token":"old-tok","ssecurity":"ss","saved_at":9}"#,
        )
        .unwrap();
        let legacy = load_session().unwrap().unwrap();
        assert_eq!(legacy.service_token, "old-tok");
        assert!(legacy.pass_token.is_empty());
        assert!(legacy.c_user_id.is_empty());
        assert!(legacy.device_id.is_empty());
        save_session(&sess).unwrap();
        clear_session().unwrap();
        assert!(load_session().unwrap().is_none());

        close_db();
        assert!(!is_ready());
        assert!(insert_sample("D1", &sample(1, 1.0, 1.0)).is_err());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn storage_reinit_keeps_data() {
        let _guard = lock_serial();
        let (db, root) = temp_db_path("reinit");
        init_db(db.to_str().unwrap()).unwrap();
        insert_sample("M", &sample(1, 2.0, 2.0)).unwrap();
        close_db();
        init_db(db.to_str().unwrap()).unwrap();
        assert_eq!(count_samples("M").unwrap(), 1);
        close_db();
        let _ = std::fs::remove_dir_all(&root);
    }
}
