//! Download engine for Our Download Manager.
//!
//! Handles HTTP/1.1, HTTP/2, HTTP/3 (QUIC), FTP/FTPS and multi-connection
//! downloads with resume, speed limiting, automatic retries, checksum
//! verification and progress events.
//!
//! The engine is UI-agnostic: a Flutter front-end talks to it through Flutter
//! Rust Bridge, and the CLI uses the same public API.

pub mod checksum;
pub mod crypto;
pub mod ftp;
pub mod http;
pub mod limiter;
pub mod queue;
pub mod retry;
mod session;
pub mod tls;

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock as StdRwLock};
use std::time::Duration;

use odm_core::config::{load_config, load_config_from, save_config, save_config_to, validate_config};
use odm_core::models::{
    AppConfig, ConnectionPreset, Download, DownloadCategory, DownloadHistory, DownloadPriority,
    DownloadSource, DownloadStatus,
};
use thiserror::Error;
use tokio::sync::RwLock;
use tracing::{error, info, warn};
use url::Url;
use uuid::Uuid;

use session::DownloadSession;
use session::numbered_destination;
use session::resume_state_path;

pub use checksum::{ChecksumAlgorithm, ChecksumError};
pub use crypto::{CryptoError, FileEncryptor};
pub use limiter::SpeedLimiter;
pub use session::cleanup_orphan_states;
pub use queue::{QueueScheduler, SchedulerAction};
pub use retry::RetryPolicy;

/// User agent sent with every HTTP request.
pub const USER_AGENT: &str = concat!("OurDownloadManager/", env!("CARGO_PKG_VERSION"));

/// Options for starting a download.
#[derive(Debug, Clone)]
pub struct DownloadOptions {
    /// Maximum number of simultaneous connections (HTTP range requests).
    pub max_connections: u32,
    /// Speed limit in bytes per second (`None` = unlimited).
    pub speed_limit: Option<u64>,
    /// File category.
    pub category: DownloadCategory,
    /// Queue priority.
    pub priority: DownloadPriority,
    /// Expected checksum, verified after the transfer completes.
    pub expected_checksum: Option<String>,
    /// Checksum algorithm (`md5`, `sha1`, `sha256`, `crc32`).
    pub checksum_algorithm: Option<String>,
    /// User-assigned tags.
    pub tags: Vec<String>,
    /// Where the download originated.
    pub source: DownloadSource,
}

impl Default for DownloadOptions {
    fn default() -> Self {
        Self {
            max_connections: 8,
            speed_limit: None,
            category: DownloadCategory::General,
            priority: DownloadPriority::Normal,
            expected_checksum: None,
            checksum_algorithm: None,
            tags: Vec::new(),
            source: DownloadSource::Ui,
        }
    }
}

impl DownloadOptions {
    /// Options with sane defaults for a category.
    pub fn for_category(category: DownloadCategory) -> Self {
        Self {
            category,
            ..Self::default()
        }
    }

    /// Options using one of the connection presets.
    pub fn for_preset(preset: ConnectionPreset) -> Self {
        Self::default().with_preset(preset)
    }

    /// Set the maximum number of connections.
    pub fn with_connections(mut self, connections: u32) -> Self {
        self.max_connections = connections.max(1);
        self
    }

    /// Set the connection count from one of the UI presets (4, 8, 16, 32).
    pub fn with_preset(mut self, preset: ConnectionPreset) -> Self {
        self.max_connections = preset.connections();
        self
    }

    /// The preset matching the configured connection count, if any.
    pub fn preset(&self) -> Option<ConnectionPreset> {
        ConnectionPreset::from_connections(self.max_connections)
    }

    /// Set the speed limit in bytes per second.
    pub fn with_speed_limit(mut self, bytes_per_second: Option<u64>) -> Self {
        self.speed_limit = bytes_per_second;
        self
    }

    /// Require a checksum to match after the download finishes.
    pub fn with_checksum(
        mut self,
        algorithm: impl Into<String>,
        expected: impl Into<String>,
    ) -> Self {
        self.checksum_algorithm = Some(algorithm.into());
        self.expected_checksum = Some(expected.into());
        self
    }
}

/// Result of a probe request (checks server capabilities).
#[derive(Debug, Clone, Default)]
pub struct ProbeInfo {
    /// Server accepts `Range` requests.
    pub supports_ranges: bool,
    /// Total size in bytes, if known.
    pub content_length: Option<u64>,
    /// `Content-Type` header value, if present.
    pub content_type: Option<String>,
    /// Connection negotiated HTTP/2.
    pub supports_http2: bool,
    /// Connection negotiated HTTP/3.
    pub supports_http3: bool,
    /// The engine should use its HTTP/3 client for this download.
    pub use_http3: bool,
}

/// Event emitted by the engine during a download.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EngineEvent {
    Started {
        download_id: String,
    },
    Progress {
        download_id: String,
        downloaded: u64,
        total: u64,
        speed_bps: u64,
    },
    Paused {
        download_id: String,
    },
    Resumed {
        download_id: String,
    },
    Retrying {
        download_id: String,
        attempt: u32,
        delay_ms: u64,
        error: String,
    },
    Completed {
        download_id: String,
    },
    Failed {
        download_id: String,
        error: String,
    },
    Cancelled {
        download_id: String,
    },
}

/// Result type used throughout the engine.
pub type EngineResult<T> = Result<T, EngineError>;
#[derive(Error, Debug)]
pub enum EngineError {
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("URL parse error: {0}")]
    UrlParse(#[from] url::ParseError),
    #[error("network error: {0}")]
    Network(String),
    #[error("HTTP error {status} from {url}")]
    HttpStatus { status: u16, url: String },
    #[error("FTP error: {0}")]
    Ftp(String),
    #[error("download not found: {0}")]
    NotFound(String),
    #[error("invalid state: {0}")]
    InvalidState(String),
    #[error("unsupported protocol: {0}")]
    UnsupportedProtocol(String),
    #[error(transparent)]
    Checksum(#[from] ChecksumError),
}

impl EngineError {
    /// Whether retrying the same request could reasonably succeed.
    pub fn is_retryable(&self) -> bool {
        match self {
            EngineError::Network(_) => true,
            EngineError::HttpStatus { status, .. } => RetryPolicy::should_retry_status(*status),
            _ => false,
        }
    }
}

/// The download engine — manages all active downloads.
pub struct Engine {
    downloads: Arc<RwLock<HashMap<String, Arc<DownloadSession>>>>,
    db: Option<Arc<odm_db::Database>>,
    /// Live configuration; `update_config` swaps it (and the HTTP clients)
    /// while the engine keeps running.
    config: StdRwLock<AppConfig>,
    /// Where the TOML config lives. `None` = the platform default
    /// (`dirs::config_dir()`), which does not exist on Android — the bridge
    /// passes the app-private path there.
    config_path: StdRwLock<Option<PathBuf>>,
    http_client: StdRwLock<reqwest::Client>,
    /// Built lazily on first HTTPS probe: reqwest's HTTP/3 connector needs a
    /// tokio runtime context to be constructed, and `Engine::new` is called
    /// synchronously (outside any runtime) at bridge init.
    http3_client: StdRwLock<Option<reqwest::Client>>,
}

impl Engine {
    /// Create a new engine instance.
    ///
    /// `db` is optional so the engine can run without persistence (tests, CLI
    /// dry runs). When present, every state transition is written to SQLite.
    pub fn new(db: Option<odm_db::Database>) -> Self {
        let config = load_config();
        Self::with_config(db, config)
    }

    /// Create an engine with an explicit configuration (useful for tests).
    pub fn with_config(db: Option<odm_db::Database>, config: AppConfig) -> Self {
        let http_client = build_http_client(
            false,
            config.proxy_url.as_deref(),
            config.enable_http2,
        )
        .unwrap_or_else(|| {
            // Should not happen now that roots are validated (tls.rs); keep a
            // plain client so the engine still starts and the error is logged.
            error!("HTTP client construction failed; using reqwest default client");
            reqwest::Client::new()
        });
        Self {
            downloads: Arc::new(RwLock::new(HashMap::new())),
            db: db.map(Arc::new),
            config: StdRwLock::new(config),
            config_path: StdRwLock::new(None),
            http_client: StdRwLock::new(http_client),
            http3_client: StdRwLock::new(None),
        }
    }

    /// A snapshot of the live configuration (cheap: the struct is small).
    pub fn config_snapshot(&self) -> AppConfig {
        self.config
            .read()
            .map(|c| c.clone())
            .unwrap_or_else(|e| e.into_inner().clone())
    }

    /// Point the engine at an explicit config file (Android: the app-private
    /// dir, since `dirs::config_dir()` is unavailable there). Loads the file
    /// when it exists so settings survive restarts.
    pub fn set_config_path(&self, path: PathBuf) {
        *self
            .config_path
            .write()
            .unwrap_or_else(|e| e.into_inner()) = Some(path.clone());
        if path.exists() {
            let loaded = load_config_from(&path);
            let old = self
                .config
                .read()
                .map(|c| c.clone())
                .unwrap_or_else(|e| e.into_inner().clone());
            *self.config.write().unwrap_or_else(|e| e.into_inner()) = loaded.clone();
            self.rebuild_clients_if_needed(&old, &loaded);
        }
    }

    /// Validate, persist and swap the configuration live. The proxy /
    /// HTTP2 / HTTP3 toggles rebuild the HTTP clients (existing downloads keep
    /// their old client until they finish; new ones pick the new config up).
    pub fn update_config(&self, next: AppConfig) -> Result<(), String> {
        validate_config(&next)?;
        let path = self
            .config_path
            .read()
            .map(|p| p.clone())
            .unwrap_or_else(|e| e.into_inner().clone());
        match path {
            Some(p) => save_config_to(&p, &next)?,
            None => save_config(&next)?,
        }
        let old = self
            .config
            .read()
            .map(|c| c.clone())
            .unwrap_or_else(|e| e.into_inner().clone());
        *self.config.write().unwrap_or_else(|e| e.into_inner()) = next.clone();
        self.rebuild_clients_if_needed(&old, &next);
        Ok(())
    }

    fn rebuild_clients_if_needed(&self, old: &AppConfig, next: &AppConfig) {
        let network_changed = old.proxy_url != next.proxy_url
            || old.enable_http3 != next.enable_http3
            || old.enable_http2 != next.enable_http2;
        if !network_changed {
            return;
        }
        let client = build_http_client(false, next.proxy_url.as_deref(), next.enable_http2)
            .unwrap_or_default();
        *self.http_client.write().unwrap_or_else(|e| e.into_inner()) = client;
        // The HTTP/3 client is rebuilt lazily on the next HTTPS probe.
        *self.http3_client.write().unwrap_or_else(|e| e.into_inner()) = None;
    }

    /// Test a candidate proxy by fetching [target_url] through it.
    ///
    /// Used by the settings UI before saving: a dead/mis-typed proxy is
    /// reported immediately instead of silently breaking every later probe
    /// and download. Returns a short status string (e.g. `HTTP 200`).
    pub async fn test_proxy(
        &self,
        proxy_url: &str,
        target_url: &str,
    ) -> Result<String, EngineError> {
        let proxy_url = proxy_url.trim();
        reqwest::Proxy::all(proxy_url)
            .map_err(|e| EngineError::Network(format!("invalid proxy: {e}")))?;
        let client = build_http_client(false, Some(proxy_url), true).ok_or_else(|| {
            EngineError::Network("cannot build HTTP client for proxy test".to_string())
        })?;
        let response = client
            .head(target_url)
            .timeout(Duration::from_secs(10))
            .send()
            .await
            .map_err(|e| EngineError::Network(format!("proxy unreachable: {e}")))?;
        Ok(format!("HTTP {}", response.status().as_u16()))
    }

    /// Clone of the engine's database handle, when persistence is enabled.
    ///
    /// Used to share the same database with the queue scheduler.
    pub fn db(&self) -> Option<Arc<odm_db::Database>> {
        self.db.clone()
    }

    /// Start a new download.
    ///
    /// Returns immediately with a download id; the transfer runs in a
    /// background task and reports through [`Engine::subscribe_events`].
    pub async fn start_download(
        &self,
        url: Url,
        destination: PathBuf,
        mut options: DownloadOptions,
    ) -> Result<String, EngineError> {
        if options.max_connections == 0 {
            options.max_connections = 1;
        }
        if options.speed_limit.is_none() {
            options.speed_limit = self.config_snapshot().default_speed_limit;
        }

        let probe = self.probe(&url).await?;

        // Reserve the final name *before* the transfer starts, so two downloads
        // of the same name never share a `.part` file and the UI shows the real
        // name (e.g. `file (1).ext`) from the beginning. Without this a second
        // concurrent/re-download would race the first on the same `.part`.
        let destination = self.reserve_destination(destination).await;

        let mut download = Download::new(
            url.clone(),
            url,
            destination,
            options.category,
            options.source,
        );
        let id = download.id.to_string();
        download.max_connections = options.max_connections;
        download.speed_limit = options.speed_limit;
        download.priority = options.priority;
        download.expected_checksum = options.expected_checksum.clone();
        download.checksum_algorithm = options.checksum_algorithm.clone();
        download.tags = options.tags.clone();
        download.total_size = probe.content_length.unwrap_or(0);

        let client = if probe.use_http3 {
            self.http3_client
                .read()
                .map(|c| c.clone())
                .unwrap_or_else(|e| e.into_inner().clone())
                .unwrap_or_else(|| self.http_client_snapshot())
        } else {
            self.http_client_snapshot()
        };

        let (event_tx, _event_rx) = tokio::sync::broadcast::channel(256);

        let session = Arc::new(DownloadSession {
            id: id.clone(),
            download: RwLock::new(download),
            options: options.clone(),
            probe: RwLock::new(probe),
            segments: RwLock::new(Vec::new()),
            bytes_downloaded: std::sync::atomic::AtomicU64::new(0),
            is_paused: std::sync::atomic::AtomicBool::new(false),
            is_cancelled: std::sync::atomic::AtomicBool::new(false),
            abort: std::sync::atomic::AtomicBool::new(false),
            running: std::sync::atomic::AtomicBool::new(false),
            task: std::sync::Mutex::new(None),
            reporter: std::sync::Mutex::new(None),
            db: self.db.clone(),
            http_client: client,
            event_sender: event_tx,
            limiter: SpeedLimiter::new(options.speed_limit),
            retry: RetryPolicy::default(),
            last_persist: std::sync::Mutex::new(std::time::Instant::now()),
            started_at: std::sync::Mutex::new(std::time::Instant::now()),
        });

        if let Some(db) = &self.db {
            let d = session.download.read().await;
            db.insert_download(&d)
                .map_err(|e| EngineError::InvalidState(e.to_string()))?;
        }

        self.downloads
            .write()
            .await
            .insert(id.clone(), session.clone());

        spawn_run(session.clone());

        info!("Download started: id={} url={}", id, session.download.read().await.url);
        Ok(id)
    }

    /// Pause a download.
    ///
    /// The transfer task is stopped (connections closed) and the exact byte
    /// positions are saved, so resuming starts fresh range requests from the
    /// last committed byte — even if the old connection died while paused.
    pub async fn pause_download(&self, id: &str) -> Result<(), EngineError> {
        let session = self.session(id).await?;
        let status = session.download.read().await.status;
        if matches!(status, DownloadStatus::Completed | DownloadStatus::Cancelled) {
            return Ok(());
        }
        session
            .is_paused
            .store(true, std::sync::atomic::Ordering::SeqCst);
        // Stop the running task first so no worker writes/snapshots race with
        // the progress save below.
        stop_task(&session).await;
        session.save_progress().await;
        session.set_status(DownloadStatus::Paused).await;
        let _ = session.event_sender.send(EngineEvent::Paused {
            download_id: id.to_string(),
        });
        Ok(())
    }

    /// Resume a paused, failed or cancelled download.
    ///
    /// A fresh task is spawned when the old one already ended (failed /
    /// cancelled / paused); resume state is restored from the `.part` file
    /// and its sidecar. Paused and terminal downloads always resume from the
    /// last committed byte.
    pub async fn resume_download(&self, id: &str) -> Result<(), EngineError> {
        let session = self.session(id).await?;
        let status = session.download.read().await.status;
        if status == DownloadStatus::Completed {
            return Ok(());
        }

        let active = matches!(
            status,
            DownloadStatus::Downloading
                | DownloadStatus::Retrying
                | DownloadStatus::Checking
                | DownloadStatus::Queued
        );
        if active && session.running.load(std::sync::atomic::Ordering::SeqCst) {
            session
                .is_paused
                .store(false, std::sync::atomic::Ordering::SeqCst);
            session
                .abort
                .store(false, std::sync::atomic::Ordering::SeqCst);
            session.set_status(DownloadStatus::Downloading).await;
            let _ = session.event_sender.send(EngineEvent::Resumed {
                download_id: id.to_string(),
            });
            return Ok(());
        }

        // Make sure no old task is still alive before clearing its flags.
        for _ in 0..100 {
            if !session.running.load(std::sync::atomic::Ordering::SeqCst) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        if session.running.load(std::sync::atomic::Ordering::SeqCst) {
            stop_task(&session).await;
        }

        session
            .is_paused
            .store(false, std::sync::atomic::Ordering::SeqCst);
        session
            .abort
            .store(false, std::sync::atomic::Ordering::SeqCst);
        session
            .is_cancelled
            .store(false, std::sync::atomic::Ordering::SeqCst);
        session.set_status(DownloadStatus::Downloading).await;
        spawn_run(session.clone());
        let _ = session.event_sender.send(EngineEvent::Resumed {
            download_id: id.to_string(),
        });
        Ok(())
    }

    /// Cancel a download and keep the `.part` file for later resume.
    pub async fn cancel_download(&self, id: &str) -> Result<(), EngineError> {
        let session = self.session(id).await?;
        if session.download.read().await.status == DownloadStatus::Completed {
            return Ok(());
        }
        session
            .is_cancelled
            .store(true, std::sync::atomic::Ordering::SeqCst);
        stop_task(&session).await;
        session.save_progress().await;
        session.mark_cancelled().await;
        Ok(())
    }

    /// Point an existing download at a fresh URL and continue from where it
    /// stopped (same size assumed). Useful when a signed/expiring link broke
    /// mid-download: paste the new link and ODM resumes the same `.part`.
    ///
    /// The new link is probed first. A different total size with existing
    /// progress is rejected so two different files are never mixed.
    pub async fn update_download_url(&self, id: &str, new_url: Url) -> Result<(), EngineError> {
        let session = self.session(id).await?;
        let status = session.download.read().await.status;
        if status == DownloadStatus::Completed {
            return Err(EngineError::InvalidState(
                "download already completed".to_string(),
            ));
        }

        let probe = self.probe(&new_url).await?;
        let (old_total, downloaded) = {
            let d = session.download.read().await;
            (d.total_size, d.downloaded)
        };
        let new_total = probe.content_length;
        if downloaded > 0 && old_total > 0 {
            if let Some(total) = new_total {
                if total != old_total {
                    return Err(EngineError::InvalidState(format!(
                        "new URL has a different file size ({total} bytes instead of {old_total}); refusing to mix partial data"
                    )));
                }
            }
        }

        let was_active = matches!(
            status,
            DownloadStatus::Downloading | DownloadStatus::Retrying | DownloadStatus::Checking
        );
        if was_active {
            stop_task(&session).await;
        }

        // Without range support we cannot resume a partial file from the new
        // link — restart it cleanly from zero instead of mixing bytes.
        let reset = downloaded == 0 || !probe.supports_ranges;

        {
            let mut d = session.download.write().await;
            d.url = new_url.clone();
            d.final_url = new_url.clone();
            d.error_message = None;
            d.updated_at = chrono::Utc::now();
            if reset {
                d.total_size = new_total.unwrap_or(0);
                d.downloaded = 0;
                d.segments.clear();
            } else if let Some(total) = new_total {
                d.total_size = total;
            }
        }
        *session.probe.write().await = probe;

        if reset {
            let part = session.part_path().await;
            let _ = tokio::fs::remove_file(&part).await;
            session.remove_resume_state().await;
            session.bytes_downloaded.store(0, std::sync::atomic::Ordering::SeqCst);
            session.segments.write().await.clear();
        }
        session
            .is_paused
            .store(false, std::sync::atomic::Ordering::SeqCst);
        session
            .abort
            .store(false, std::sync::atomic::Ordering::SeqCst);
        session
            .is_cancelled
            .store(false, std::sync::atomic::Ordering::SeqCst);

        if reset {
            // The old cursor map no longer matches the new file.
            session.bytes_downloaded.store(0, std::sync::atomic::Ordering::SeqCst);
        }

        // Snapshot current cursors before the fresh task reads them.
        session.save_progress().await;
        if was_active {
            session.set_status(DownloadStatus::Downloading).await;
            spawn_run(session.clone());
            let _ = session.event_sender.send(EngineEvent::Resumed {
                download_id: id.to_string(),
            });
            Ok(())
        } else {
            // Paused / failed / cancelled: restart the task the same way
            // resume does (waits for a winding-down task first).
            self.resume_download(id).await
        }
    }

    /// Rename a download and move its file on disk accordingly.
    ///
    /// Only downloads that are not actively transferring can be renamed. A
    /// completed download's finished file is renamed; an unfinished one has
    /// its `.part` file and `.part.state` sidecar renamed so a later resume
    /// keeps working. Nothing is ever overwritten: an existing target name is
    /// rejected with [`EngineError::InvalidState`].
    pub async fn rename_download(
        &self,
        id: &str,
        new_name: &str,
    ) -> Result<String, EngineError> {
        let session = self.session(id).await?;
        let new_name = new_name.trim();
        if new_name.is_empty()
            || new_name == "."
            || new_name == ".."
            || new_name.contains(['/', '\\', '\0'])
        {
            return Err(EngineError::InvalidState("invalid file name".to_string()));
        }
        if new_name.len() > 255 {
            return Err(EngineError::InvalidState("file name too long".to_string()));
        }

        let (status, old_destination, old_part) = {
            let d = session.download.read().await;
            (d.status, d.destination.clone(), d.part_path.clone())
        };
        if matches!(
            status,
            DownloadStatus::Downloading | DownloadStatus::Retrying | DownloadStatus::Checking
        ) {
            return Err(EngineError::InvalidState(
                "stop the download before renaming it".to_string(),
            ));
        }

        let dir = old_destination
            .parent()
            .map(Path::to_path_buf)
            .unwrap_or_default();
        let new_destination = dir.join(new_name);
        if new_destination == old_destination {
            return Ok(new_destination.display().to_string());
        }
        // Keep the original extension convention: `movie.mp4` → `movie.mp4.part`.
        let mut new_part_os = new_destination.as_os_str().to_os_string();
        new_part_os.push(".part");
        let new_part = PathBuf::from(new_part_os);

        // Never clobber another file or another partial download.
        let target_taken = tokio::fs::metadata(&new_destination).await.is_ok()
            || tokio::fs::metadata(&new_part).await.is_ok()
            || tokio::fs::metadata(resume_state_path(&new_part)).await.is_ok();
        if target_taken {
            return Err(EngineError::InvalidState(format!(
                "a file named \"{new_name}\" already exists"
            )));
        }

        if status == DownloadStatus::Completed {
            tokio::fs::rename(&old_destination, &new_destination).await?;
        } else {
            if tokio::fs::metadata(&old_part).await.is_ok() {
                tokio::fs::rename(&old_part, &new_part).await?;
            }
            let old_state = resume_state_path(&old_part);
            let new_state = resume_state_path(&new_part);
            if tokio::fs::metadata(&old_state).await.is_ok() {
                tokio::fs::rename(&old_state, &new_state).await?;
            }
            let old_tmp = old_state.with_extension("state.tmp");
            let new_tmp = new_state.with_extension("state.tmp");
            if tokio::fs::metadata(&old_tmp).await.is_ok() {
                let _ = tokio::fs::rename(&old_tmp, &new_tmp).await;
            }
        }

        {
            let mut d = session.download.write().await;
            d.destination = new_destination.clone();
            d.part_path = new_part;
            d.updated_at = chrono::Utc::now();
        }
        session.persist().await;
        Ok(new_destination.display().to_string())
    }

    /// Get all download ids known to this engine (active and finished).
    pub async fn get_all_downloads(&self) -> Vec<String> {
        self.downloads.read().await.keys().cloned().collect()
    }

    /// Completed-download history (newest first) for the history screen.
    pub fn history(&self, limit: Option<u32>) -> Result<Vec<DownloadHistory>, EngineError> {
        let db = self.db.as_ref().ok_or_else(|| {
            EngineError::InvalidState("database unavailable".to_string())
        })?;
        db.get_history(limit).map_err(|e| EngineError::InvalidState(e.to_string()))
    }

    /// Simple "smart recommendations" derived from download history:
    /// hosts/extensions the user downloads repeatedly. Purely local — no
    /// network access — so the screen stays useful offline.
    pub fn recommendations(&self) -> Result<Vec<odm_core::models::Recommendation>, EngineError> {
        let history = self.history(None)?;
        let mut recs: Vec<odm_core::models::Recommendation> = Vec::new();

        // Hosts downloaded at least twice.
        let mut by_host: std::collections::HashMap<String, (u32, DownloadHistory)> =
            std::collections::HashMap::new();
        for entry in &history {
            if entry.url_host.trim().is_empty() {
                continue;
            }
            let slot = by_host.entry(entry.url_host.clone()).or_insert((0, entry.clone()));
            slot.0 += 1;
            if entry.downloaded_at > slot.1.downloaded_at {
                slot.1 = entry.clone();
            }
        }
        let mut hosts: Vec<_> = by_host.into_iter().collect();
        hosts.sort_by_key(|a| std::cmp::Reverse(a.1.1.downloaded_at));
        for (host, (count, latest)) in hosts {
            if count < 2 {
                continue;
            }
            let confidence = (0.5 + 0.1 * (count - 2) as f32).min(0.95);
            recs.push(odm_core::models::Recommendation {
                id: Uuid::new_v4(),
                suggested_url: format!("https://{host}"),
                reason: format!(
                    "بتحمّل من {host} بشكل متكرر ({count} تحميلات) — افتح الموقع أو ضيف رابط تاني منه"
                ),
                confidence,
                based_on_download_id: Some(latest.download_id),
                created_at: chrono::Utc::now(),
            });
        }

        // File types downloaded at least three times.
        let mut by_ext: std::collections::HashMap<String, (u32, DownloadHistory)> =
            std::collections::HashMap::new();
        for entry in &history {
            let ext = entry.file_extension.trim().to_lowercase();
            if ext.is_empty() {
                continue;
            }
            let slot = by_ext.entry(ext).or_insert((0, entry.clone()));
            slot.0 += 1;
            if entry.downloaded_at > slot.1.downloaded_at {
                slot.1 = entry.clone();
            }
        }
        let mut exts: Vec<_> = by_ext.into_iter().collect();
        exts.sort_by_key(|a| std::cmp::Reverse(a.1.1.downloaded_at));
        for (ext, (count, latest)) in exts {
            if count < 3 {
                continue;
            }
            let confidence = (0.45 + 0.1 * (count - 3) as f32).min(0.9);
            recs.push(odm_core::models::Recommendation {
                id: Uuid::new_v4(),
                suggested_url: String::new(),
                reason: format!(
                    "من النوع {ext} أكتر من 3 مرات في سجلك — ممكن يكون عندك رابط جديد من نفس النوع"
                ),
                confidence,
                based_on_download_id: Some(latest.download_id),
                created_at: chrono::Utc::now(),
            });
        }

        recs.sort_by(|a, b| b.confidence.total_cmp(&a.confidence));
        Ok(recs)
    }

    /// Get a download's current record.
    pub async fn get_download(&self, id: &str) -> Option<Download> {
        let session = self.downloads.read().await.get(id).cloned()?;
        let download = session.download.read().await;
        Some(download.clone())
    }

    /// Remove a finished download from the in-memory registry (does not delete
    /// files or database rows).
    pub async fn forget_download(&self, id: &str) -> bool {
        self.downloads.write().await.remove(id).is_some()
    }

    /// Stop (if active) and remove a download from the app.
    ///
    /// With `delete_files` the owned data on disk is removed too: the final
    /// file for a completed download, or the `.part` + `.part.state` files
    /// for an unfinished one. The database row is deleted as well.
    pub async fn remove_download(&self, id: &str, delete_files: bool) -> Result<bool, EngineError> {
        let Some(session) = self.downloads.read().await.get(id).cloned() else {
            return Ok(false);
        };
        session
            .is_cancelled
            .store(true, std::sync::atomic::Ordering::SeqCst);
        stop_task(&session).await;

        let (status, destination, part_path, uuid) = {
            let d = session.download.read().await;
            (d.status, d.destination.clone(), d.part_path.clone(), d.id)
        };
        if delete_files {
            session.remove_resume_state().await;
            if status == DownloadStatus::Completed {
                let _ = tokio::fs::remove_file(&destination).await;
            } else {
                let _ = tokio::fs::remove_file(&part_path).await;
            }
        } else if status != DownloadStatus::Completed {
            // Removing from the list only keeps the `.part` for a later
            // re-add; store the final cursors alongside it. (`save_progress`
            // is called after the reporter was awaited, so nothing rewrites
            // the sidecar after this point.)
            session.save_progress().await;
        } else {
            session.remove_resume_state().await;
        }

        let removed = self.downloads.write().await.remove(id).is_some();
        if let Some(db) = &self.db {
            if let Err(e) = db.delete_download(uuid) {
                if !matches!(e, odm_db::DbError::NotFound(_)) {
                    warn!("Failed to delete download {} from database: {}", id, e);
                }
            }
        }
        let _ = session.event_sender.send(EngineEvent::Cancelled {
            download_id: id.to_string(),
        });
        Ok(removed)
    }

    /// Subscribe to engine events for a specific download.
    pub async fn subscribe_events(
        &self,
        id: &str,
    ) -> Option<tokio::sync::broadcast::Receiver<EngineEvent>> {
        let session = self.downloads.read().await.get(id).cloned()?;
        Some(session.event_sender.subscribe())
    }

    async fn session(&self, id: &str) -> Result<Arc<DownloadSession>, EngineError> {
        self.downloads
            .read()
            .await
            .get(id)
            .cloned()
            .ok_or_else(|| EngineError::NotFound(id.to_string()))
    }

    /// Pick the first free destination name (`file.ext`, `file (1).ext`, …)
    /// that is not an existing finished file and is not already owned by a live
    /// download in this engine (whose `.part` file would otherwise be shared).
    ///
    /// A leftover `.part` *not* owned by a live session is intentionally left
    /// alone: starting a download with the same name then resumes it (crash /
    /// restart recovery, see `single_connection_download_resumes_from_part_file`).
    async fn reserve_destination(&self, requested: PathBuf) -> PathBuf {
        let mut in_use: Vec<PathBuf> = Vec::new();
        {
            let sessions = self.downloads.read().await;
            for session in sessions.values() {
                let d = session.download.read().await;
                in_use.push(d.destination.clone());
                in_use.push(d.part_path.clone());
            }
        }
        let conflict = |candidate: &PathBuf| in_use.iter().any(|p| p == candidate);

        for index in 0..10_000u32 {
            let candidate = if index == 0 {
                requested.clone()
            } else {
                numbered_destination(&requested, index)
            };
            if conflict(&candidate) {
                continue;
            }
            if tokio::fs::metadata(&candidate).await.is_ok() {
                continue; // finished file already exists — never overwrite it
            }
            return candidate;
        }
        requested
    }

    /// Probe a URL to check protocol capabilities (headers, size, range and
    /// HTTP version support). Used by the CLI and UI before downloading.
    pub async fn probe(&self, url: &Url) -> Result<ProbeInfo, EngineError> {
        match url.scheme() {
            "http" | "https" => self.probe_http(url).await,
            "ftp" | "ftps" => crate::ftp::probe(url).await,
            other => Err(EngineError::UnsupportedProtocol(other.to_string())),
        }
    }

    async fn probe_http(&self, url: &Url) -> Result<ProbeInfo, EngineError> {
        // Prefer HTTP/3 when enabled and available. A QUIC handshake either
        // succeeds quickly or fails fast; a 3 second budget keeps the fallback
        // cheap for servers without HTTP/3.
        let cfg = self.config_snapshot();
        // QUIC (HTTP/3) cannot traverse HTTP/SOCKS proxies, so a configured
        // proxy forces plain TCP probing/downloading through the proxy.
        if url.scheme() == "https" && http3_enabled(&cfg) {
            // Lazy: constructing reqwest's HTTP/3 connector requires a tokio
            // runtime context, so it is built here (inside the async probe)
            // rather than in `Engine::with_config`.
            let proxy = cfg.proxy_url.as_deref();
            let http3 = {
                let mut guard = self
                    .http3_client
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                if guard.is_none() {
                    *guard = build_http3_client(proxy);
                }
                guard.clone()
            };
            if let Some(client) = http3.as_ref() {
                if let Ok(response) = client
                    .head(url.as_str())
                    .timeout(Duration::from_secs(3))
                    .send()
                    .await
                {
                    if response.status().is_success() {
                        let mut info = parse_probe_response(&response);
                        info.use_http3 = true;
                        info.supports_http3 = true;
                        return Ok(info);
                    }
                }
            }
        }

        let mut info = match self
            .http_client_snapshot()
            .head(url.as_str())
            .timeout(Duration::from_secs(15))
            .send()
            .await
        {
            Ok(response) if response.status().is_success() => parse_probe_response(&response),
            // Some servers reject HEAD; fall through to a ranged GET.
            Ok(response)
                if matches!(
                    response.status(),
                    reqwest::StatusCode::METHOD_NOT_ALLOWED
                        | reqwest::StatusCode::NOT_IMPLEMENTED
                        | reqwest::StatusCode::FORBIDDEN
                ) =>
            {
                ProbeInfo::default()
            }
            Ok(response) => {
                return Err(EngineError::HttpStatus {
                    status: response.status().as_u16(),
                    url: url.to_string(),
                })
            }
            // HEAD may fail while a normal GET works (broken servers, CDNs).
            Err(_) => ProbeInfo::default(),
        };

        // Many servers omit `Accept-Ranges` on HEAD but still honour range
        // requests. Confirm with a one-byte ranged GET before deciding to use
        // a single connection.
        if !info.supports_ranges {
            match self.range_probe(url).await {
                Ok(range_info) => {
                    info.supports_ranges = range_info.supports_ranges;
                    if info.content_length.is_none() {
                        info.content_length = range_info.content_length;
                    }
                    if info.content_type.is_none() {
                        info.content_type = range_info.content_type;
                    }
                    info.supports_http2 |= range_info.supports_http2;
                }
                Err(e) => {
                    // If neither probe yielded anything useful, the host is
                    // probably unreachable or the URL is bad.
                    if info.content_length.is_none() && info.content_type.is_none() {
                        return Err(e);
                    }
                }
            }
        }

        Ok(info)
    }

    async fn range_probe(&self, url: &Url) -> Result<ProbeInfo, EngineError> {
        let response = self
            .http_client_snapshot()
            .get(url.as_str())
            .header(reqwest::header::RANGE, "bytes=0-0")
            .timeout(Duration::from_secs(15))
            .send()
            .await
            .map_err(|e| EngineError::Network(e.to_string()))?;

        let mut info = parse_probe_response(&response);
        if response.status() == reqwest::StatusCode::PARTIAL_CONTENT {
            info.supports_ranges = true;
            if info.content_length.is_none() {
                info.content_length = response
                    .headers()
                    .get(reqwest::header::CONTENT_RANGE)
                    .and_then(|value| value.to_str().ok())
                    .and_then(parse_content_range_total);
            }
        }
        // Dropping the response aborts the body; we only needed headers.
        Ok(info)
    }
}

/// Set `running` on drop so an aborted task never leaves the flag stuck.
struct RunGuard {
    session: Arc<DownloadSession>,
}

impl Drop for RunGuard {
    fn drop(&mut self) {
        // Reached on normal exit, panic and `JoinHandle::abort()` alike: the
        // reporter must never outlive the transfer task that spawned it.
        self.session.abort_reporter();
        self.session
            .running
            .store(false, std::sync::atomic::Ordering::SeqCst);
    }
}

/// Spawn a transfer task for a session if none is running.
fn spawn_run(session: Arc<DownloadSession>) {
    if session
        .running
        .swap(true, std::sync::atomic::Ordering::SeqCst)
    {
        return;
    }
    let log_id = session.id.clone();
    let guard_session = session.clone();
    let task_session = session.clone();
    let handle = tokio::spawn(async move {
        let _guard = RunGuard {
            session: guard_session,
        };
        if let Err(e) = task_session.run().await {
            error!("Download {} failed: {}", log_id, e);
        }
    });
    if let Ok(mut slot) = session.task.lock() {
        *slot = Some(handle);
    }
}

/// Abort the running transfer task (if any) and wait until it has stopped.
async fn stop_task(session: &Arc<DownloadSession>) {
    let handle = session
        .task
        .lock()
        .ok()
        .and_then(|mut slot| slot.take());
    if let Some(handle) = handle {
        handle.abort();
        let _ = handle.await;
    }
    // Wait for the progress reporter too: it may otherwise be in the middle
    // of writing `.part.state` after the caller deleted it.
    session.stop_reporter().await;
}

impl Default for Engine {
    fn default() -> Self {
        Self::new(None)
    }
}

/// Build an HTTP client on the shared TLS roots.
///
/// Returns `None` (and logs) when reqwest refuses to build the client; the
/// caller then keeps a client that never touched the panicking platform
/// verifier. Notably, building the HTTP/3 client outside a tokio runtime fails
/// with "no async runtime found", which is why the HTTP/3 client is created
/// lazily from inside an async context (see `http3_client`).
impl Engine {
    /// Clone of the shared HTTP client (proxy / HTTP2 settings applied).
    fn http_client_snapshot(&self) -> reqwest::Client {
        self.http_client
            .read()
            .map(|c| c.clone())
            .unwrap_or_else(|e| e.into_inner().clone())
    }
}

/// HTTP/3 (QUIC) is unusable through a proxy, so any configured proxy
/// disables it (the probe/download then go over proxied TCP).
fn http3_enabled(config: &AppConfig) -> bool {
    if !config.enable_http3 {
        return false;
    }
    !matches!(
        &config.proxy_url,
        Some(proxy) if !proxy.trim().is_empty()
    )
}

fn build_http_client(
    force_http3: bool,
    proxy: Option<&str>,
    http2: bool,
) -> Option<reqwest::Client> {
    let mut builder = reqwest::Client::builder()
        .user_agent(USER_AGENT)
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(Duration::from_secs(60))
        .pool_idle_timeout(Duration::from_secs(30))
        .tcp_nodelay(true)
        .redirect(reqwest::redirect::Policy::limited(10))
        .http2_adaptive_window(true);

    // reqwest's default rustls backend delegates to
    // `rustls-platform-verifier`, which panics on Android unless the JVM side
    // was initialised ("Expect rustls-platform-verifier to be initialized").
    // Supplying the roots explicitly builds a plain WebPKI verifier instead —
    // same validation rules, no JNI dependency. See `tls.rs`.
    let roots = tls::root_certificates();
    if !roots.is_empty() {
        builder = builder.tls_certs_only(roots);
    }

    if force_http3 {
        builder = builder.http3_prior_knowledge();
    } else if !http2 {
        builder = builder.http1_only();
    }

    // Optional proxy for every request (http://, https://, socks5://…).
    if let Some(proxy) = proxy {
        match reqwest::Proxy::all(proxy) {
            Ok(proxy) => builder = builder.proxy(proxy),
            Err(e) => error!("invalid proxy URL {proxy:?}: {e:?}"),
        }
    }

    match builder.build() {
        Ok(client) => Some(client),
        Err(e) => {
            error!(
                "failed to build HTTP client (http3={force_http3}, proxy={proxy:?}): {e:?}"
            );
            None
        }
    }
}

/// Build the HTTP/3-only client. Must be called from inside a tokio runtime.
fn build_http3_client(proxy: Option<&str>) -> Option<reqwest::Client> {
    build_http_client(true, proxy, true)
}

fn parse_probe_response(response: &reqwest::Response) -> ProbeInfo {
    let headers = response.headers();
    let supports_ranges = headers
        .get(reqwest::header::ACCEPT_RANGES)
        .and_then(|value| value.to_str().ok())
        .map(|value| value.eq_ignore_ascii_case("bytes"))
        .unwrap_or(false);

    let content_range_total = headers
        .get(reqwest::header::CONTENT_RANGE)
        .and_then(|value| value.to_str().ok())
        .and_then(parse_content_range_total);

    let content_length = content_range_total.or_else(|| {
        headers
            .get(reqwest::header::CONTENT_LENGTH)
            .and_then(|value| value.to_str().ok())
            .and_then(|value| value.parse::<u64>().ok())
    });

    let content_type = headers
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .map(|value| value.to_string());

    let version = response.version();

    ProbeInfo {
        supports_ranges: supports_ranges || content_range_total.is_some(),
        content_length,
        content_type,
        supports_http2: version == reqwest::Version::HTTP_2,
        supports_http3: version == reqwest::Version::HTTP_3,
        use_http3: false,
    }
}

/// Parse the total size out of `Content-Range: bytes 0-0/12345`.
fn parse_content_range_total(value: &str) -> Option<u64> {
    let (_, total) = value.rsplit_once('/')?;
    let total = total.trim();
    if total == "*" {
        None
    } else {
        total.parse().ok()
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn update_config_persists_validates_and_swaps() {
        let mut dir = std::env::temp_dir();
        dir.push(format!("odm-config-test-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("config.toml");

        let engine = Engine::with_config(None, AppConfig::default());
        engine.set_config_path(path.clone());
        assert!(engine.config_snapshot().organize_by_category);

        let mut next = engine.config_snapshot();
        next.organize_by_category = false;
        next.proxy_url = Some("socks5://127.0.0.1:1080".to_string());
        engine.update_config(next).unwrap();

        let snap = engine.config_snapshot();
        assert!(!snap.organize_by_category);
        assert_eq!(snap.proxy_url.as_deref(), Some("socks5://127.0.0.1:1080"));

        // Persisted to the explicit path (survives a restart).
        let reloaded = odm_core::config::load_config_from(&path);
        assert!(!reloaded.organize_by_category);
        assert_eq!(reloaded.proxy_url.as_deref(), Some("socks5://127.0.0.1:1080"));

        // Invalid configs are rejected before touching disk.
        let mut bad = engine.config_snapshot();
        bad.max_concurrent_downloads = 0;
        assert!(engine.update_config(bad).is_err());

        std::fs::remove_dir_all(&dir).ok();
    }

    use super::*;

    #[test]
    fn parses_content_range_total() {
        assert_eq!(parse_content_range_total("bytes 0-0/12345"), Some(12345));
        assert_eq!(parse_content_range_total("bytes 10-19/20"), Some(20));
        assert_eq!(parse_content_range_total("bytes */0"), Some(0));
        assert_eq!(parse_content_range_total("bytes 0-0/*"), None);
        assert_eq!(parse_content_range_total("garbage"), None);
    }

    #[test]
    fn options_builder_defaults() {
        let options = DownloadOptions::default();
        assert_eq!(options.max_connections, 8);
        assert_eq!(options.speed_limit, None);
        assert_eq!(options.category, DownloadCategory::General);
        assert_eq!(options.source, DownloadSource::Ui);
        assert!(options.tags.is_empty());
    }

    #[test]
    fn options_builder_overrides() {
        let options = DownloadOptions::for_category(DownloadCategory::Video)
            .with_connections(0)
            .with_speed_limit(Some(1024))
            .with_checksum("sha256", "abc");
        assert_eq!(options.category, DownloadCategory::Video);
        assert_eq!(options.max_connections, 1);
        assert_eq!(options.speed_limit, Some(1024));
        assert_eq!(options.checksum_algorithm.as_deref(), Some("sha256"));
        assert_eq!(options.expected_checksum.as_deref(), Some("abc"));
    }

    #[test]
    fn retryable_error_classification() {
        assert!(EngineError::Network("timeout".into()).is_retryable());
        assert!(EngineError::HttpStatus {
            status: 503,
            url: "https://example.com".into()
        }
        .is_retryable());
        assert!(!EngineError::HttpStatus {
            status: 404,
            url: "https://example.com".into()
        }
        .is_retryable());
        assert!(!EngineError::UnsupportedProtocol("gopher".into()).is_retryable());
    }

    #[test]
    fn preset_helpers_map_between_counts_and_presets() {
        for preset in ConnectionPreset::ALL {
            let options = DownloadOptions::for_preset(preset);
            assert_eq!(options.max_connections, preset.connections());
            assert_eq!(options.preset(), Some(preset));
            let options = DownloadOptions::default().with_preset(preset);
            assert_eq!(options.max_connections, preset.connections());
        }

        // Custom values still work for the engine but have no preset at
        // values that are not on the ladder.
        let custom = DownloadOptions::default().with_connections(12);
        assert_eq!(custom.max_connections, 12);
        assert_eq!(custom.preset(), None);
        assert_eq!(ConnectionPreset::nearest(12), ConnectionPreset::Sixteen);
    }
}
