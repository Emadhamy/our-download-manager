//! BitTorrent support for Our Download Manager.
//!
//! Wraps [`librqbit`] in a small UI-friendly client: create a session pointing
//! at an output folder, add a magnet link, an HTTP(S) `.torrent` URL or a
//! local `.torrent` file, then poll [`TorrentDownload::stats`] for progress,
//! or await [`TorrentDownload::wait_until_completed`].
//!
//! librqbit is built with its pure-Rust `rust-tls` backend so it works on
//! Android/Termux without OpenSSL.

use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use librqbit::{
    AddTorrent, AddTorrentOptions, DhtSessionConfig, ListenerOptions, ManagedTorrent, Session,
    SessionOptions, TorrentStats, TorrentStatsState,
};
use thiserror::Error;

/// Smallest valid BitTorrent info-hash length (SHA-1, 20 bytes).
const MIN_MAGNET_LEN: usize = 20;

/// Errors from the torrent layer.
#[derive(Error, Debug)]
pub enum TorrentError {
    #[error("invalid torrent source: {0}")]
    InvalidSource(String),
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("torrent session error: {0}")]
    Session(String),
    #[error("torrent error: {0}")]
    Torrent(String),
    #[error("operation cancelled")]
    Cancelled,
}

/// Where a torrent should be loaded from.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TorrentSource {
    /// A `magnet:?xt=urn:btih:…` link.
    Magnet(String),
    /// An HTTP(S) URL to a `.torrent` file.
    Url(String),
    /// A local `.torrent` file path.
    File(PathBuf),
}

impl TorrentSource {
    /// Classify and validate a user-provided source string.
    pub fn parse(raw: &str) -> Result<Self, TorrentError> {
        let raw = raw.trim();
        if raw.is_empty() {
            return Err(TorrentError::InvalidSource("empty torrent source".into()));
        }

        if raw.starts_with("magnet:") {
            if !raw.contains("xt=urn:btih:") && !raw.contains("xt=urn:btmh:") {
                return Err(TorrentError::InvalidSource(
                    "magnet link has no btih/btmh info-hash".into(),
                ));
            }
            // Check the info hash itself looks long enough to be plausible.
            let hash = raw
                .split("urn:bt")
                .nth(1)
                .and_then(|rest| rest.split('&').next())
                .and_then(|rest| rest.split_once(':').map(|(_, value)| value))
                .unwrap_or("");
            if hash.len() < MIN_MAGNET_LEN {
                return Err(TorrentError::InvalidSource(
                    "magnet info-hash is too short".into(),
                ));
            }
            return Ok(TorrentSource::Magnet(raw.to_string()));
        }

        if raw.starts_with("http://") || raw.starts_with("https://") {
            return Ok(TorrentSource::Url(raw.to_string()));
        }

        let path = PathBuf::from(raw);
        if path.is_file() {
            return Ok(TorrentSource::File(path));
        }
        Err(TorrentError::InvalidSource(format!(
            "'{raw}' is not a magnet link, an http(s) URL, or an existing .torrent file"
        )))
    }

    /// Parse a `.torrent` file's path or return a helpful error.
    pub fn from_file(path: impl Into<PathBuf>) -> Result<Self, TorrentError> {
        let path = path.into();
        if path.is_file() {
            Ok(TorrentSource::File(path))
        } else {
            Err(TorrentError::InvalidSource(format!(
                "file not found: {}",
                path.display()
            )))
        }
    }
}

/// Lifecycle state reported by librqbit.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TorrentState {
    Initializing,
    Live,
    Paused,
    Error,
}

/// Snapshot of a torrent's progress.
#[derive(Debug, Clone)]
pub struct TorrentProgress {
    pub state: TorrentState,
    pub name: Option<String>,
    pub total_bytes: u64,
    pub downloaded_bytes: u64,
    pub uploaded_bytes: u64,
    /// Current download speed in bytes per second.
    pub download_speed_bps: u64,
    /// All pieces have been downloaded.
    pub finished: bool,
    pub error: Option<String>,
}

impl TorrentProgress {
    /// Completion fraction in `0.0..=1.0`.
    pub fn progress(&self) -> f64 {
        if self.total_bytes == 0 {
            0.0
        } else {
            (self.downloaded_bytes as f64 / self.total_bytes as f64).clamp(0.0, 1.0)
        }
    }

    /// Completion percentage in `0.0..=100.0`.
    pub fn progress_percent(&self) -> f64 {
        self.progress() * 100.0
    }
}

/// A torrent added to a [`TorrentClient`] session.
pub struct TorrentDownload {
    handle: Arc<ManagedTorrent>,
    session: Arc<Session>,
}

impl TorrentDownload {
    /// Current stats snapshot.
    pub fn stats(&self) -> TorrentProgress {
        let stats: TorrentStats = self.handle.stats();
        let state = match stats.state {
            TorrentStatsState::Initializing { .. } => TorrentState::Initializing,
            TorrentStatsState::Live => TorrentState::Live,
            TorrentStatsState::Paused => TorrentState::Paused,
            TorrentStatsState::Error => TorrentState::Error,
        };
        let download_speed_bps = stats
            .live
            .as_ref()
            .map(|live| live.download_speed.as_bytes())
            .unwrap_or(0);

        TorrentProgress {
            state,
            name: self.handle.name(),
            total_bytes: stats.total_bytes,
            downloaded_bytes: stats.progress_bytes,
            uploaded_bytes: stats.uploaded_bytes,
            download_speed_bps,
            finished: stats.finished,
            error: stats.error,
        }
    }

    /// Info-hash (hex).
    pub fn info_hash(&self) -> String {
        self.handle.info_hash().as_string()
    }

    /// The folder the torrent is written to.
    pub fn output_folder(&self) -> PathBuf {
        self.handle.output_folder().to_path_buf()
    }

    /// Pause downloading (seeding stops too).
    pub async fn pause(&self) -> Result<(), TorrentError> {
        self.session
            .pause(&self.handle)
            .await
            .map_err(|e| TorrentError::Torrent(e.to_string()))
    }

    /// Resume a paused torrent.
    pub async fn resume(&self) -> Result<(), TorrentError> {
        self.session
            .unpause(&self.handle)
            .await
            .map_err(|e| TorrentError::Torrent(e.to_string()))
    }

    /// Wait until every piece has been downloaded.
    pub async fn wait_until_completed(&self) -> Result<(), TorrentError> {
        self.handle
            .wait_until_completed()
            .await
            .map_err(|e| TorrentError::Torrent(e.to_string()))
    }

    /// Manually poll until completion; useful for progress callbacks and UIs.
    pub async fn wait_with_progress<F>(&self, mut on_progress: F) -> Result<(), TorrentError>
    where
        F: FnMut(&TorrentProgress),
    {
        loop {
            let progress = self.stats();
            on_progress(&progress);
            if progress.error.is_some() && !progress.finished {
                return Err(TorrentError::Torrent(
                    progress.error.unwrap_or_else(|| "torrent failed".into()),
                ));
            }
            if progress.finished {
                return Ok(());
            }
            tokio::time::sleep(std::time::Duration::from_millis(500)).await;
        }
    }
}

/// A BitTorrent session rooted at an output directory.
pub struct TorrentClient {
    session: Arc<Session>,
    output_dir: PathBuf,
}

impl TorrentClient {
    /// Start a torrent session that writes under `output_dir`.
    pub async fn new(output_dir: impl Into<PathBuf>) -> Result<Self, TorrentError> {
        let output_dir = output_dir.into();
        std::fs::create_dir_all(&output_dir)?;
        let output_dir = std::fs::canonicalize(&output_dir).unwrap_or(output_dir);

        let listen = ListenerOptions {
            listen_addr: SocketAddr::from(([0, 0, 0, 0], 0)),
            ..Default::default()
        };
        let options = SessionOptions {
            // In-memory DHT only: no stray files outside the download folder.
            dht: Some(DhtSessionConfig {
                bootstrap_addrs: None,
                port: None,
                persistence: None,
            }),
            listen: Some(listen),
            fastresume: true,
            persistence: None,
            client_name_and_version: Some(format!(
                "OurDownloadManager/{}",
                env!("CARGO_PKG_VERSION")
            )),
            ..Default::default()
        };

        let session = Session::new_with_opts(output_dir.clone(), options)
            .await
            .map_err(|e| TorrentError::Session(e.to_string()))?;
        Ok(Self {
            session,
            output_dir,
        })
    }

    /// Folder where torrent data is written.
    pub fn output_dir(&self) -> &Path {
        &self.output_dir
    }

    /// Underlying librqbit session (for advanced integrations).
    pub fn session(&self) -> &Arc<Session> {
        &self.session
    }

    /// Add a torrent from a classified source.
    pub async fn add(&self, source: &TorrentSource) -> Result<TorrentDownload, TorrentError> {
        let add = match source {
            TorrentSource::Magnet(link) | TorrentSource::Url(link) => {
                AddTorrent::from_url(link.as_str())
            }
            TorrentSource::File(path) => {
                let name = path.to_string_lossy().into_owned();
                AddTorrent::from_local_filename(&name)
                    .map_err(|e| TorrentError::InvalidSource(e.to_string()))?
            }
        };

        let options = AddTorrentOptions {
            // Existing files are verified and reused so interrupted torrents
            // resume instead of failing.
            overwrite: true,
            ..Default::default()
        };

        let response = self
            .session
            .add_torrent(add, Some(options))
            .await
            .map_err(|e| TorrentError::Torrent(e.to_string()))?;

        let handle = response.into_handle().ok_or_else(|| {
            TorrentError::Session("torrent was not started by the session".to_string())
        })?;

        Ok(TorrentDownload {
            handle,
            session: Arc::clone(&self.session),
        })
    }

    /// Add a torrent from a raw user string (magnet, URL or local file).
    pub async fn add_str(&self, source: &str) -> Result<TorrentDownload, TorrentError> {
        let parsed = TorrentSource::parse(source)?;
        self.add(&parsed).await
    }

    /// Stop the session and all torrents without deleting files.
    pub async fn stop(&self) {
        self.session.stop().await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HASH: &str = "0123456789abcdef0123456789abcdef01234567";

    #[test]
    fn parses_magnet_links() {
        let magnet = format!("magnet:?xt=urn:btih:{HASH}&dn=ubuntu.iso");
        let source = TorrentSource::parse(&magnet).unwrap();
        assert_eq!(source, TorrentSource::Magnet(magnet));

        // v2 magnet (`btmh`) must have a long enough multihash as well.
        let v2 = format!("magnet:?xt=urn:btmh:1220{HASH}{HASH}{HASH}{HASH}");
        assert!(matches!(
            TorrentSource::parse(&v2),
            Ok(TorrentSource::Magnet(_))
        ));
    }

    #[test]
    fn rejects_invalid_sources() {
        assert!(TorrentSource::parse("").is_err());
        assert!(TorrentSource::parse("not a torrent").is_err());
        assert!(TorrentSource::parse("magnet:?dn=no-hash").is_err());
        assert!(TorrentSource::parse("magnet:?xt=urn:btih:short").is_err());
        assert!(TorrentSource::parse("/nonexistent/file.torrent").is_err());
    }

    #[test]
    fn accepts_http_urls_and_existing_files() {
        let url = "https://example.com/ubuntu.torrent";
        assert_eq!(
            TorrentSource::parse(url).unwrap(),
            TorrentSource::Url(url.to_string())
        );

        let dir = std::env::temp_dir().join(format!(
            "odm-torrent-test-{}",
            std::process::id()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("sample.torrent");
        std::fs::write(&file, b"d4:infod4:name1:xe").unwrap();
        assert_eq!(
            TorrentSource::parse(file.to_str().unwrap()).unwrap(),
            TorrentSource::File(file.clone())
        );
        assert_eq!(
            TorrentSource::from_file(&file).unwrap(),
            TorrentSource::File(file.clone())
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn progress_helpers_handle_zero_total() {
        let empty = TorrentProgress {
            state: TorrentState::Initializing,
            name: None,
            total_bytes: 0,
            downloaded_bytes: 10,
            uploaded_bytes: 0,
            download_speed_bps: 0,
            finished: false,
            error: None,
        };
        assert_eq!(empty.progress(), 0.0);
        assert_eq!(empty.progress_percent(), 0.0);

        let half = TorrentProgress {
            total_bytes: 200,
            downloaded_bytes: 50,
            ..empty
        };
        assert!((half.progress() - 0.25).abs() < f64::EPSILON);
        assert!((half.progress_percent() - 25.0).abs() < f64::EPSILON);
    }
}
