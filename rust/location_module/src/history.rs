use anyhow::{Context, Result};
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use std::path::Path;
use std::sync::{Mutex, MutexGuard};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Place {
    pub id: i64,
    pub name: String,
    pub address: String,
    pub latitude: f64,
    pub longitude: f64,
    pub favorite: bool,
    pub use_count: i64,
    pub last_used_at: i64,
    pub created_at: i64,
}

#[derive(Debug, Clone)]
pub struct SavePlaceInput {
    pub name: String,
    pub address: String,
    pub latitude: f64,
    pub longitude: f64,
    pub favorite: bool,
}

pub struct HistoryStore {
    conn: Mutex<Connection>,
}

impl HistoryStore {
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        if let Some(parent) = path.as_ref().parent() {
            std::fs::create_dir_all(parent).context("创建定位数据目录失败")?;
        }
        let conn = Connection::open(path).context("打开定位历史数据库失败")?;
        Self::from_connection(conn)
    }

    pub fn open_in_memory() -> Result<Self> {
        Self::from_connection(Connection::open_in_memory()?)
    }

    fn from_connection(conn: Connection) -> Result<Self> {
        conn.execute_batch(
            r#"
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS location_places (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL DEFAULT '',
                address TEXT NOT NULL DEFAULT '',
                latitude REAL NOT NULL,
                longitude REAL NOT NULL,
                latitude_key INTEGER NOT NULL,
                longitude_key INTEGER NOT NULL,
                favorite INTEGER NOT NULL DEFAULT 0,
                use_count INTEGER NOT NULL DEFAULT 1,
                last_used_at INTEGER NOT NULL,
                created_at INTEGER NOT NULL,
                UNIQUE(latitude_key, longitude_key)
            );
            CREATE INDEX IF NOT EXISTS idx_location_places_recent
                ON location_places(favorite, last_used_at DESC);
            "#,
        )
        .context("初始化定位历史表失败")?;
        Ok(Self {
            conn: Mutex::new(conn),
        })
    }

    fn lock(&self) -> MutexGuard<'_, Connection> {
        self.conn
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    pub fn record_apply(&self, input: SavePlaceInput) -> Result<Place> {
        let now = chrono::Utc::now().timestamp_millis();
        let name = input.name.trim();
        let address = input.address.trim();
        let lat_key = (input.latitude * 100_000_000.0).round() as i64;
        let lon_key = (input.longitude * 100_000_000.0).round() as i64;
        let conn = self.lock();
        conn.execute(
            r#"
            INSERT INTO location_places (
                name, address, latitude, longitude, latitude_key, longitude_key,
                favorite, use_count, last_used_at, created_at
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 1, ?8, ?8)
            ON CONFLICT(latitude_key, longitude_key) DO UPDATE SET
                name = CASE WHEN excluded.name = '' THEN location_places.name ELSE excluded.name END,
                address = CASE WHEN excluded.address = '' THEN location_places.address ELSE excluded.address END,
                favorite = MAX(location_places.favorite, excluded.favorite),
                use_count = location_places.use_count + 1,
                last_used_at = excluded.last_used_at
            "#,
            params![
                name,
                address,
                input.latitude,
                input.longitude,
                lat_key,
                lon_key,
                input.favorite as i64,
                now
            ],
        )?;
        // ON CONFLICT 更新时 last_insert_rowid 不一定是既有行 id，按唯一键回查。
        self.get_by_keys(&conn, lat_key, lon_key)
    }

    fn get_by_keys(&self, conn: &Connection, lat_key: i64, lon_key: i64) -> Result<Place> {
        conn.query_row(
            "SELECT id, name, address, latitude, longitude, favorite, use_count, last_used_at, created_at
             FROM location_places WHERE latitude_key=?1 AND longitude_key=?2",
            params![lat_key, lon_key],
            row_to_place,
        )
        .context("读取刚保存的定位地点失败")
    }

    pub fn get_favorite(&self, id: i64) -> Result<Option<Place>> {
        let conn = self.lock();
        let mut stmt = conn.prepare(
            "SELECT id, name, address, latitude, longitude, favorite, use_count, last_used_at, created_at
             FROM location_places WHERE id=?1 AND favorite=1",
        )?;
        let mut rows = stmt.query(params![id])?;
        match rows.next()? {
            Some(row) => Ok(Some(row_to_place(row)?)),
            None => Ok(None),
        }
    }

    pub fn set_favorite(&self, id: i64, favorite: bool) -> Result<()> {
        let changed = self.lock().execute(
            "UPDATE location_places SET favorite=?1 WHERE id=?2",
            params![favorite as i64, id],
        )?;
        if changed == 0 {
            anyhow::bail!("地点不存在");
        }
        Ok(())
    }

    pub fn delete(&self, id: i64) -> Result<()> {
        let changed = self
            .lock()
            .execute("DELETE FROM location_places WHERE id=?1", params![id])?;
        if changed == 0 {
            anyhow::bail!("地点不存在或已删除");
        }
        Ok(())
    }

    /// 清空使用历史，但保留用户显式收藏的地点。
    pub fn clear_history(&self) -> Result<()> {
        self.lock()
            .execute("DELETE FROM location_places WHERE favorite=0", [])?;
        Ok(())
    }

    /// 同时删除历史与收藏，必须由单独的“清空全部”确认入口调用。
    pub fn clear_all(&self) -> Result<()> {
        self.lock().execute("DELETE FROM location_places", [])?;
        Ok(())
    }

    pub fn list(
        &self,
        limit: u32,
        favorites_only: bool,
        query: Option<&str>,
    ) -> Result<Vec<Place>> {
        let limit = limit.clamp(1, 200);
        let conn = self.lock();
        let query = query.map(str::trim).filter(|value| !value.is_empty());
        let mut sql = String::from(
            "SELECT id, name, address, latitude, longitude, favorite, use_count, last_used_at, created_at
             FROM location_places WHERE 1=1",
        );
        if favorites_only {
            sql.push_str(" AND favorite=1");
        }
        if query.is_some() {
            sql.push_str(" AND (name LIKE ?2 OR address LIKE ?2 ESCAPE '\\')");
        }
        sql.push_str(" ORDER BY favorite DESC, last_used_at DESC LIMIT ?1");
        let mut stmt = conn.prepare(&sql)?;
        let places = if let Some(query) = query {
            let escaped = query.replace('\\', "\\\\").replace(['%', '_'], "\\$0");
            let pattern = format!("%{escaped}%");
            stmt.query_map(params![limit, pattern], row_to_place)?
                .collect::<rusqlite::Result<Vec<_>>>()?
        } else {
            stmt.query_map(params![limit], row_to_place)?
                .collect::<rusqlite::Result<Vec<_>>>()?
        };
        Ok(places)
    }
}

fn row_to_place(row: &rusqlite::Row<'_>) -> rusqlite::Result<Place> {
    Ok(Place {
        id: row.get(0)?,
        name: row.get(1)?,
        address: row.get(2)?,
        latitude: row.get(3)?,
        longitude: row.get(4)?,
        favorite: row.get::<_, i64>(5)? != 0,
        use_count: row.get(6)?,
        last_used_at: row.get(7)?,
        created_at: row.get(8)?,
    })
}
