//! SQLite database layer for Our Download Manager.
//! Stores downloads, segments, settings, categories, history, and recommendations.

use std::path::{Path, PathBuf};
use std::sync::Mutex;

use odm_core::models::{
    Download, DownloadStatus, DownloadEvent, DownloadHistory, Recommendation, Queue, QueueItem,
    status_from_str, category_from_str, priority_from_str, source_from_str,
    event_type_from_str, queue_finish_action_from_str,
};
use rusqlite::{Connection, OpenFlags, params, OptionalExtension};
use url::Url;
use uuid::Uuid;
use chrono::{DateTime, Utc};
use thiserror::Error;

#[derive(Error, Debug)]
pub enum DbError {
    #[error("SQLite error: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("Serialization error: {0}")]
    Serialization(#[from] serde_json::Error),
    #[error("UUID error: {0}")]
    Uuid(#[from] uuid::Error),
    #[error("Download not found: {0}")]
    NotFound(Uuid),
}

/// Wrapper around a SQLite connection.
pub struct Database {
    conn: Mutex<Connection>,
}

impl Database {
    /// Open or create the database at the given path.
    pub fn open<P: AsRef<Path>>(path: P) -> Result<Self, DbError> {
        let conn = Connection::open_with_flags(
            path.as_ref(),
            OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_CREATE,
        )?;

        // Enable WAL mode for better concurrent read performance
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "synchronous", "NORMAL")?;
        conn.pragma_update(None, "foreign_keys", "ON")?;

        Self::create_schema(&conn)?;

        Ok(Database {
            conn: Mutex::new(conn),
        })
    }

    /// Create all tables if they don't exist.
    fn create_schema(conn: &Connection) -> Result<(), DbError> {
        conn.execute_batch(
            r#"
            CREATE TABLE IF NOT EXISTS downloads (
                id TEXT PRIMARY KEY,
                url TEXT NOT NULL,
                final_url TEXT NOT NULL,
                destination TEXT NOT NULL,
                part_path TEXT NOT NULL,
                total_size INTEGER NOT NULL DEFAULT 0,
                downloaded INTEGER NOT NULL DEFAULT 0,
                status TEXT NOT NULL DEFAULT 'queued',
                category TEXT NOT NULL DEFAULT 'general',
                priority TEXT NOT NULL DEFAULT 'normal',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                completed_at TEXT,
                error_message TEXT,
                expected_checksum TEXT,
                checksum_algorithm TEXT,
                max_connections INTEGER NOT NULL DEFAULT 8,
                speed_limit INTEGER,
                segments TEXT NOT NULL DEFAULT '[]',
                tags TEXT NOT NULL DEFAULT '[]',
                source TEXT NOT NULL DEFAULT 'ui'
            );

            CREATE TABLE IF NOT EXISTS download_segments (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                download_id TEXT NOT NULL,
                start_byte INTEGER NOT NULL,
                cursor INTEGER NOT NULL DEFAULT 0,
                end_byte INTEGER NOT NULL,
                reserved INTEGER NOT NULL DEFAULT 0,
                receiving INTEGER NOT NULL DEFAULT 0,
                FOREIGN KEY (download_id) REFERENCES downloads(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS download_events (
                id TEXT PRIMARY KEY,
                download_id TEXT NOT NULL,
                event_type TEXT NOT NULL,
                timestamp TEXT NOT NULL,
                detail TEXT,
                FOREIGN KEY (download_id) REFERENCES downloads(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS categories (
                id INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                file_types TEXT NOT NULL DEFAULT '',
                sites TEXT NOT NULL DEFAULT '',
                folder TEXT
            );

            CREATE TABLE IF NOT EXISTS queues (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                max_concurrent INTEGER NOT NULL DEFAULT 1,
                start_on_startup INTEGER NOT NULL DEFAULT 0,
                schedule TEXT NOT NULL DEFAULT '"Immediate"',
                finish_action TEXT NOT NULL DEFAULT 'none',
                created_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS queue_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                queue_id INTEGER NOT NULL,
                download_id TEXT NOT NULL,
                position INTEGER NOT NULL DEFAULT 0,
                FOREIGN KEY (queue_id) REFERENCES queues(id) ON DELETE CASCADE,
                FOREIGN KEY (download_id) REFERENCES downloads(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS download_history (
                id TEXT PRIMARY KEY,
                download_id TEXT NOT NULL,
                url_host TEXT NOT NULL,
                file_extension TEXT NOT NULL,
                file_size INTEGER NOT NULL,
                category TEXT NOT NULL,
                downloaded_at TEXT NOT NULL,
                duration_secs INTEGER,
                avg_speed_bps REAL,
                FOREIGN KEY (download_id) REFERENCES downloads(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS recommendations (
                id TEXT PRIMARY KEY,
                suggested_url TEXT NOT NULL,
                reason TEXT NOT NULL,
                confidence REAL NOT NULL,
                based_on_download_id TEXT,
                created_at TEXT NOT NULL,
                FOREIGN KEY (based_on_download_id) REFERENCES downloads(id) ON DELETE SET NULL
            );

            CREATE INDEX IF NOT EXISTS idx_downloads_status ON downloads(status);
            CREATE INDEX IF NOT EXISTS idx_downloads_category ON downloads(category);
            CREATE INDEX IF NOT EXISTS idx_downloads_created_at ON downloads(created_at);
            CREATE INDEX IF NOT EXISTS idx_segments_download_id ON download_segments(download_id);
            CREATE INDEX IF NOT EXISTS idx_events_download_id ON download_events(download_id);
            CREATE INDEX IF NOT EXISTS idx_history_download_id ON download_history(download_id);
            CREATE INDEX IF NOT EXISTS idx_history_host ON download_history(url_host);
            CREATE INDEX IF NOT EXISTS idx_recommendations_created_at ON recommendations(created_at);
            "#,
        )?;

        Ok(())
    }

    /// Insert a new download record.
    pub fn insert_download(&self, download: &Download) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        let segments_json = serde_json::to_string(&download.segments)?;
        let tags_json = serde_json::to_string(&download.tags)?;

        conn.execute(
            r#"
            INSERT INTO downloads (
                id, url, final_url, destination, part_path, total_size, downloaded,
                status, category, priority, created_at, updated_at, completed_at,
                error_message, expected_checksum, checksum_algorithm,
                max_connections, speed_limit, segments, tags, source
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13,
                      ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21)
            "#,
            params![
                download.id.to_string(),
                download.url.to_string(),
                download.final_url.to_string(),
                download.destination.to_string_lossy(),
                download.part_path.to_string_lossy(),
                download.total_size,
                download.downloaded,
                download.status_as_str(),
                download.category_as_str(),
                download.priority_as_str(),
                download.created_at.to_rfc3339(),
                download.updated_at.to_rfc3339(),
                download.completed_at.map(|t| t.to_rfc3339()),
                download.error_message,
                download.expected_checksum,
                download.checksum_algorithm,
                download.max_connections,
                download.speed_limit,
                segments_json,
                tags_json,
                download.source_as_str(),
            ],
        )?;

        Ok(())
    }

    /// Update an existing download record.
    pub fn update_download(&self, download: &Download) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        let segments_json = serde_json::to_string(&download.segments)?;
        let tags_json = serde_json::to_string(&download.tags)?;

        let rows = conn.execute(
            r#"
            UPDATE downloads SET
                url = ?2, final_url = ?3, destination = ?4, part_path = ?5,
                total_size = ?6, downloaded = ?7, status = ?8, category = ?9,
                priority = ?10, updated_at = ?11, completed_at = ?12,
                error_message = ?13, expected_checksum = ?14,
                checksum_algorithm = ?15, max_connections = ?16,
                speed_limit = ?17, segments = ?18, tags = ?19, source = ?20
            WHERE id = ?1
            "#,
            params![
                download.id.to_string(),
                download.url.to_string(),
                download.final_url.to_string(),
                download.destination.to_string_lossy(),
                download.part_path.to_string_lossy(),
                download.total_size,
                download.downloaded,
                download.status_as_str(),
                download.category_as_str(),
                download.priority_as_str(),
                download.updated_at.to_rfc3339(),
                download.completed_at.map(|t| t.to_rfc3339()),
                download.error_message,
                download.expected_checksum,
                download.checksum_algorithm,
                download.max_connections,
                download.speed_limit,
                segments_json,
                tags_json,
                download.source_as_str(),
            ],
        )?;

        if rows == 0 {
            return Err(DbError::NotFound(download.id));
        }

        Ok(())
    }

    /// Get a download by ID.
    pub fn get_download(&self, id: Uuid) -> Result<Option<Download>, DbError> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT * FROM downloads WHERE id = ?1"
        )?;
        let result = stmt.query_row(params![id.to_string()], |row| {
            row_to_download(row)
        });
        match result {
            Ok(d) => Ok(Some(d)),
            Err(rusqlite::Error::QueryReturnedNoRows) => Ok(None),
            Err(e) => Err(DbError::Sqlite(e)),
        }
    }

    /// Get all downloads (optionally filtered by status).
    pub fn get_downloads(&self, status: Option<DownloadStatus>) -> Result<Vec<Download>, DbError> {
        let conn = self.conn.lock().unwrap();
        let query = match status {
            Some(_) => "SELECT * FROM downloads WHERE status = ?1 ORDER BY created_at DESC".to_string(),
            None => "SELECT * FROM downloads ORDER BY created_at DESC".to_string(),
        };

        let mut stmt = conn.prepare(&query)?;
        let rows: Vec<Download> = match status {
            Some(s) => {
                stmt.query_map(params![s.as_str().to_string()], row_to_download)?
                    .collect::<Result<_, _>>()?
            }
            None => {
                stmt.query_map([], row_to_download)?
                    .collect::<Result<_, _>>()?
            }
        };
        Ok(rows)
    }

    /// Delete a download and its segments.
    pub fn delete_download(&self, id: Uuid) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        let rows = conn.execute("DELETE FROM downloads WHERE id = ?1", params![id.to_string()])?;
        if rows == 0 {
            return Err(DbError::NotFound(id));
        }
        Ok(())
    }

    /// Insert a download event (for logging/history).
    pub fn insert_event(&self, event: &DownloadEvent) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            r#"
            INSERT INTO download_events (id, download_id, event_type, timestamp, detail)
            VALUES (?1, ?2, ?3, ?4, ?5)
            "#,
            params![
                event.id.to_string(),
                event.download_id.to_string(),
                event.event_type_as_str(),
                event.timestamp.to_rfc3339(),
                event.detail,
            ],
        )?;
        Ok(())
    }

    /// Get events for a download.
    pub fn get_events(&self, download_id: Uuid) -> Result<Vec<DownloadEvent>, DbError> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT * FROM download_events WHERE download_id = ?1 ORDER BY timestamp ASC"
        )?;
        let rows: Vec<DownloadEvent> = stmt
            .query_map(params![download_id.to_string()], |row| {
                let id_str: String = row.get(0)?;
                let dl_id_str: String = row.get(1)?;
                let et_str: String = row.get(2)?;
                let ts_str: String = row.get(3)?;
                let ts = DateTime::parse_from_rfc3339(&ts_str)
                    .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?
                    .with_timezone(&Utc);
                Ok(DownloadEvent {
                    id: Uuid::parse_str(&id_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
                    download_id: Uuid::parse_str(&dl_id_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
                    event_type: event_type_from_str(&et_str),
                    timestamp: ts,
                    detail: row.get(4)?,
                })
            })?
            .collect::<Result<_, _>>()?;
        Ok(rows)
    }

    /// Save a setting (key-value).
    pub fn set_setting(&self, key: &str, value: &str) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            "INSERT INTO settings (key, value) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = ?2",
            params![key, value],
        )?;
        Ok(())
    }

    /// Get a setting by key.
    pub fn get_setting(&self, key: &str) -> Result<Option<String>, DbError> {
        let conn = self.conn.lock().unwrap();
        let row: Option<String> = conn.query_row(
            "SELECT value FROM settings WHERE key = ?1",
            params![key],
            |r| r.get(0),
        ).optional()?;
        Ok(row)
    }

    /// Insert a download history entry (for recommendations - feature 11).
    pub fn insert_history(&self, history: &DownloadHistory) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            r#"
            INSERT INTO download_history (
                id, download_id, url_host, file_extension, file_size,
                category, downloaded_at, duration_secs, avg_speed_bps
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
            "#,
            params![
                history.id.to_string(),
                history.download_id.to_string(),
                history.url_host,
                history.file_extension,
                history.file_size,
                history.category.as_str(),
                history.downloaded_at.to_rfc3339(),
                history.duration_secs,
                history.avg_speed_bps,
            ],
        )?;
        Ok(())
    }

    /// Get download history (most recent first).
    pub fn get_history(&self, limit: Option<u32>) -> Result<Vec<DownloadHistory>, DbError> {
        let conn = self.conn.lock().unwrap();
        let query = match limit {
            Some(n) => format!(
                "SELECT * FROM download_history ORDER BY downloaded_at DESC LIMIT {}",
                n
            ),
            None => "SELECT * FROM download_history ORDER BY downloaded_at DESC".to_string(),
        };
        let mut stmt = conn.prepare(&query)?;
        let rows: Vec<DownloadHistory> = stmt.query_map([], |row| {
            let id_str: String = row.get(0)?;
            let dl_id_str: String = row.get(1)?;
            let ts_str: String = row.get(6)?;
            let ts = DateTime::parse_from_rfc3339(&ts_str)
                .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?
                .with_timezone(&Utc);
            Ok(DownloadHistory {
                id: Uuid::parse_str(&id_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
                download_id: Uuid::parse_str(&dl_id_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
                url_host: row.get(2)?,
                file_extension: row.get(3)?,
                file_size: row.get(4)?,
                category: category_from_str(&row.get::<_, String>(5)?),
                downloaded_at: ts,
                duration_secs: row.get(7)?,
                avg_speed_bps: row.get(8)?,
            })
        })?.collect::<Result<_, _>>()?;
        Ok(rows)
    }

    /// Insert a recommendation (feature 11).
    pub fn insert_recommendation(&self, rec: &Recommendation) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            r#"
            INSERT INTO recommendations (
                id, suggested_url, reason, confidence, based_on_download_id, created_at
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            "#,
            params![
                rec.id.to_string(),
                rec.suggested_url,
                rec.reason,
                rec.confidence,
                rec.based_on_download_id.map(|u| u.to_string()),
                rec.created_at.to_rfc3339(),
            ],
        )?;
        Ok(())
    }

    /// Get all recommendations (most recent first).
    pub fn get_recommendations(&self) -> Result<Vec<Recommendation>, DbError> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT * FROM recommendations ORDER BY created_at DESC"
        )?;
        let rows: Vec<Recommendation> = stmt.query_map([], |row| {
            let id_str: String = row.get(0)?;
            let based_on_opt: Option<String> = row.get(4)?;
            let based_on = match based_on_opt {
                Some(s) => Some(Uuid::parse_str(&s).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?),
                None => None,
            };
            let ts_str: String = row.get(5)?;
            let ts = DateTime::parse_from_rfc3339(&ts_str)
                .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?
                .with_timezone(&Utc);
            Ok(Recommendation {
                id: Uuid::parse_str(&id_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
                suggested_url: row.get(1)?,
                reason: row.get(2)?,
                confidence: row.get(3)?,
                based_on_download_id: based_on,
                created_at: ts,
            })
        })?.collect::<Result<_, _>>()?;
        Ok(rows)
    }

    // ------------------------------------------------------------------
    // Queue CRUD
    // ------------------------------------------------------------------

    /// Insert a new queue.
    pub fn insert_queue(&self, queue: &Queue) -> Result<i64, DbError> {
        let conn = self.conn.lock().unwrap();
        let schedule_json = serde_json::to_string(&queue.schedule)?;

        conn.execute(
            r#"
            INSERT INTO queues (
                name, max_concurrent, start_on_startup, schedule, finish_action, created_at
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            "#,
            params![
                queue.name,
                queue.max_concurrent,
                queue.start_on_startup,
                schedule_json,
                queue.finish_action.as_str(),
                queue.created_at.to_rfc3339(),
            ],
        )?;

        let id: i64 = conn.last_insert_rowid();
        Ok(id)
    }

    /// Get all queues.
    pub fn get_queues(&self) -> Result<Vec<Queue>, DbError> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, name, max_concurrent, start_on_startup,
                    schedule, finish_action, created_at
             FROM queues ORDER BY id ASC"
        )?;
        let rows: Vec<Queue> = stmt.query_map([], |row| {
            let schedule_json: String = row.get(4)?;
            let finish_action: String = row.get(5)?;
            let created_str: String = row.get(6)?;
            let created = DateTime::parse_from_rfc3339(&created_str)
                .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?
                .with_timezone(&Utc);

            Ok(Queue {
                id: row.get(0)?,
                name: row.get(1)?,
                max_concurrent: row.get(2)?,
                start_on_startup: row.get(3)?,
                schedule: serde_json::from_str(&schedule_json)
                    .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
                finish_action: queue_finish_action_from_str(&finish_action),
                created_at: created,
            })
        })?.collect::<Result<_, _>>()?;
        Ok(rows)
    }

    /// Get queue items for a queue, ordered by position.
    pub fn get_queue_items(&self, queue_id: i64) -> Result<Vec<QueueItem>, DbError> {
        let conn = self.conn.lock().unwrap();
        let mut stmt = conn.prepare(
            "SELECT id, queue_id, download_id, position FROM queue_items WHERE queue_id = ?1 ORDER BY position ASC"
        )?;
        let rows: Vec<QueueItem> = stmt.query_map(params![queue_id], |row| {
            let id_str: String = row.get(2)?;
            Ok(QueueItem {
                id: row.get(0)?,
                queue_id: row.get(1)?,
                download_id: Uuid::parse_str(&id_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
                position: row.get(3)?,
            })
        })?.collect::<Result<_, _>>()?;
        Ok(rows)
    }

    /// Add a download to a queue at the given position.
    pub fn insert_queue_item(&self, item: &QueueItem) -> Result<i64, DbError> {
        let conn = self.conn.lock().unwrap();
        conn.execute(
            r#"
            INSERT INTO queue_items (queue_id, download_id, position)
            VALUES (?1, ?2, ?3)
            "#,
            params![item.queue_id, item.download_id.to_string(), item.position],
        )?;
        Ok(conn.last_insert_rowid())
    }

    /// Remove a download from a queue.
    pub fn delete_queue_item(&self, item_id: i64) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        let rows = conn.execute("DELETE FROM queue_items WHERE id = ?1", params![item_id])?;
        if rows == 0 {
            return Err(DbError::NotFound(Uuid::nil()));
        }
        Ok(())
    }

    /// Delete a queue and all its items.
    pub fn delete_queue(&self, queue_id: i64) -> Result<(), DbError> {
        let conn = self.conn.lock().unwrap();
        let rows = conn.execute("DELETE FROM queues WHERE id = ?1", params![queue_id])?;
        if rows == 0 {
            return Err(DbError::NotFound(Uuid::nil()));
        }
        Ok(())
    }

    /// Close the database connection.
    pub fn close(self) -> Result<(), DbError> {
        let conn = self.conn.into_inner().expect("database mutex poisoned");
        match conn.close() {
            Ok(_) => Ok(()),
            Err((_conn, e)) => Err(DbError::Sqlite(e)),
        }
    }
}

fn row_to_download(row: &rusqlite::Row<'_>) -> Result<Download, rusqlite::Error> {
    let id_str: String = row.get(0)?;
    let url_str: String = row.get(1)?;
    let final_url_str: String = row.get(2)?;
    let segments_json: String = row.get(18)?;
    let tags_json: String = row.get(19)?;

    let created_str: String = row.get(10)?;
    let created = DateTime::parse_from_rfc3339(&created_str)
        .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?
        .with_timezone(&Utc);

    let updated_str: String = row.get(11)?;
    let updated = DateTime::parse_from_rfc3339(&updated_str)
        .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?
        .with_timezone(&Utc);

    let completed = row.get::<_, Option<String>>(12)?
        .map(|s| DateTime::parse_from_rfc3339(&s)
            .map(|dt| dt.with_timezone(&Utc)))
        .transpose()
        .map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?;

    Ok(Download {
        id: Uuid::parse_str(&id_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
        url: Url::parse(&url_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
        final_url: Url::parse(&final_url_str).map_err(|e| rusqlite::Error::ToSqlConversionFailure(Box::new(e)))?,
        destination: PathBuf::from(row.get::<_, String>(3)?),
        part_path: PathBuf::from(row.get::<_, String>(4)?),
        total_size: row.get(5)?,
        downloaded: row.get(6)?,
        status: status_from_str(&row.get::<_, String>(7)?),
        category: category_from_str(&row.get::<_, String>(8)?),
        priority: priority_from_str(&row.get::<_, String>(9)?),
        created_at: created,
        updated_at: updated,
        completed_at: completed,
        error_message: row.get(13)?,
        expected_checksum: row.get(14)?,
        checksum_algorithm: row.get(15)?,
        max_connections: row.get(16)?,
        speed_limit: row.get(17)?,
        segments: serde_json::from_str(&segments_json).unwrap_or_default(),
        tags: serde_json::from_str(&tags_json).unwrap_or_default(),
        source: source_from_str(&row.get::<_, String>(20)?),
    })
}
