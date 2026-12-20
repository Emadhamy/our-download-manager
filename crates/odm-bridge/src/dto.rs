//! Plain data types that cross the Flutter ↔ Rust boundary.
//!
//! Every field uses a type Flutter Rust Bridge can convert automatically
//! (`String`, integers, `bool`, `Option`, `Vec`, nested structs and enums).
//! No `PathBuf`, `Url`, `Uuid` or `DateTime` crosses the boundary — they are
//! represented as strings here.
//!
//! This module is scanned by `flutter_rust_bridge_codegen`: it must contain
//! **type definitions only** — no functions and no impls that mention engine
//! types. All conversions and trait impls live in [`crate::conv`].

/// Errors returned across the bridge. Implements `std::error::Error` (which
/// Flutter Rust Bridge requires); the `From` impls live in [`crate::conv`].
#[derive(Debug, thiserror::Error)]
#[error("{message}")]
pub struct BridgeError {
    pub message: String,
}

/// One download, flattened for the UI.
#[derive(Debug, Clone, PartialEq)]
pub struct BridgeDownload {
    pub id: String,
    pub url: String,
    pub final_url: String,
    pub destination: String,
    pub part_path: String,
    pub total_size: u64,
    pub downloaded: u64,
    /// One of: queued, downloading, paused, completed, failed, cancelled,
    /// retrying, checking.
    pub status: String,
    /// One of: general, compressed, documents, music, programs, video,
    /// torrents, custom:<n>.
    pub category: String,
    /// One of: low, normal, high.
    pub priority: String,
    pub max_connections: u32,
    pub speed_limit: Option<u64>,
    pub error_message: Option<String>,
    pub expected_checksum: Option<String>,
    pub checksum_algorithm: Option<String>,
    pub tags: Vec<String>,
    /// RFC 3339 timestamps.
    pub created_at: String,
    pub updated_at: String,
    pub completed_at: Option<String>,
    /// 0.0 … 100.0
    pub progress_percent: f64,
    /// True when the download finished, failed or was cancelled.
    pub is_terminal: bool,
    /// True when the download can be resumed.
    pub is_resumable: bool,
}

/// Options for [`crate::api::bridge_start_download`].
#[derive(Debug, Clone, Default)]
pub struct BridgeDownloadOptions {
    /// Parallel connections. The UI offers the presets 4 / 8 / 16 / 32
    /// (see [`crate::api::bridge_connection_presets`]); any value ≥ 1 works.
    pub connections: u32,
    /// Speed limit in bytes per second (`None` = unlimited).
    pub speed_limit: Option<u64>,
    /// Category string (see [`BridgeDownload::category`]).
    pub category: String,
    /// Priority string: low / normal / high.
    pub priority: String,
    /// Checksum as `ALGO:HEX` (md5, sha1, sha256, crc32).
    pub checksum: Option<String>,
    /// Debrid service name (realdebrid, alldebrid, premiumize, torbox,
    /// megadebrid) — the link is unrestricteded before downloading.
    pub debrid: Option<String>,
    /// Debrid API key (used only when `debrid` is set).
    pub debrid_key: Option<String>,
}

/// Lifecycle event for the UI (progress bars, notifications).
#[derive(Debug, Clone, PartialEq)]
pub enum BridgeEvent {
    Started { download_id: String },
    Progress {
        download_id: String,
        downloaded: u64,
        total: u64,
        speed_bps: u64,
    },
    Paused { download_id: String },
    Resumed { download_id: String },
    Retrying {
        download_id: String,
        attempt: u32,
        delay_ms: u64,
        error: String,
    },
    Completed { download_id: String },
    Failed { download_id: String, error: String },
    Cancelled { download_id: String },
}

/// When a queue starts processing.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BridgeSchedule {
    Immediate,
    /// Daily at HH:MM (24-hour).
    Daily { hour: u32, minute: u32 },
    /// Once at an RFC 3339 date/time.
    Once { at: String },
}

/// One download queue, flattened for the UI.
#[derive(Debug, Clone)]
pub struct BridgeQueue {
    pub id: i64,
    pub name: String,
    pub max_concurrent: u32,
    pub schedule: BridgeSchedule,
    /// One of: none, shutdown, sleep, hibernate, exit_app.
    pub finish_action: String,
    pub start_on_startup: bool,
    pub created_at: String,
    pub items: Vec<BridgeQueueItem>,
}

/// One item inside a queue.
#[derive(Debug, Clone)]
pub struct BridgeQueueItem {
    pub id: i64,
    pub queue_id: i64,
    pub download_id: String,
    pub position: i32,
    /// Current download status, or `None` when the download row is gone.
    pub download_status: Option<String>,
    /// Destination file name, when known.
    pub file_name: Option<String>,
}

/// Result of [`crate::api::bridge_probe`].
#[derive(Debug, Clone)]
pub struct BridgeProbeInfo {
    pub protocol: String,
    pub size_bytes: Option<u64>,
    pub supports_ranges: bool,
    pub content_type: Option<String>,
    pub supports_http3: bool,
}
