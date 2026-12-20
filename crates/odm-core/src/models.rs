//! Core data models for the download manager.
//! Includes downloads, segments, categories, settings, history, and recommendations.

use serde::{Deserialize, Serialize};
use uuid::Uuid;
use chrono::{DateTime, Utc};
use url::Url;
use std::path::{Path, PathBuf};

/// Status of a download.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum DownloadStatus {
    /// Waiting to start (queued).
    Queued,
    /// Currently downloading.
    Downloading,
    /// Paused by user.
    Paused,
    /// Completed successfully.
    Completed,
    /// Failed with an error.
    Failed,
    /// Cancelled by user.
    Cancelled,
    /// Retrying after a failure.
    Retrying,
    /// Checking existing file (resume).
    Checking,
}

/// User-selectable connection counts (4, 8, 16 or 32 parallel connections).
///
/// This is the recommended ladder shown in the UI and accepted by the CLI;
/// the engine also accepts arbitrary custom values up to its hard cap.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
pub enum ConnectionPreset {
    Four,
    #[default]
    Eight,
    Sixteen,
    ThirtyTwo,
}

impl ConnectionPreset {
    /// Presets from smallest to fastest, in display order.
    pub const ALL: [ConnectionPreset; 4] = [
        ConnectionPreset::Four,
        ConnectionPreset::Eight,
        ConnectionPreset::Sixteen,
        ConnectionPreset::ThirtyTwo,
    ];

    /// Number of connections represented by this preset.
    pub const fn connections(self) -> u32 {
        match self {
            ConnectionPreset::Four => 4,
            ConnectionPreset::Eight => 8,
            ConnectionPreset::Sixteen => 16,
            ConnectionPreset::ThirtyTwo => 32,
        }
    }

    /// Short label, e.g. `"16"`.
    pub const fn label(self) -> &'static str {
        match self {
            ConnectionPreset::Four => "4",
            ConnectionPreset::Eight => "8",
            ConnectionPreset::Sixteen => "16",
            ConnectionPreset::ThirtyTwo => "32",
        }
    }

    /// Return the preset matching a connection count, if it is one of the
    /// supported presets.
    pub fn from_connections(value: u32) -> Option<Self> {
        Self::ALL.into_iter().find(|preset| preset.connections() == value)
    }

    /// Pick the preset that matches `value`, or the smallest preset that is at
    /// least `value` (clamped to 32) so custom settings map sensibly to a
    /// preset selector.
    pub fn nearest(value: u32) -> Self {
        Self::ALL
            .into_iter()
            .find(|preset| preset.connections() >= value)
            .unwrap_or(ConnectionPreset::ThirtyTwo)
    }
}

impl std::str::FromStr for ConnectionPreset {
    type Err = String;

    fn from_str(value: &str) -> Result<Self, Self::Err> {
        match value.trim().to_ascii_lowercase().as_str() {
            "4" => Ok(ConnectionPreset::Four),
            "8" => Ok(ConnectionPreset::Eight),
            "16" => Ok(ConnectionPreset::Sixteen),
            "32" => Ok(ConnectionPreset::ThirtyTwo),
            other => Err(format!(
                "invalid connection preset '{other}' (choose 4, 8, 16 or 32)"
            )),
        }
    }
}

impl std::fmt::Display for ConnectionPreset {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.label())
    }
}

/// Category of a download (built-in or custom).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
pub enum DownloadCategory {
    #[default]
    General,
    Compressed,
    Documents,
    Music,
    Programs,
    Video,
    Torrents,
    Custom(u32),
}

/// Priority of a download within a queue.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum DownloadPriority {
    Low,
    Normal,
    High,
}

/// One contiguous segment of a file being downloaded.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Segment {
    /// Start byte offset (inclusive).
    pub start: u64,
    /// Current write position (inclusive).
    pub cursor: u64,
    /// End byte offset (exclusive).
    pub end: u64,
    /// Bytes claimed but not yet written.
    pub reserved: u64,
    /// Whether this segment has received data.
    pub receiving: bool,
}

/// A download entry — the central record in the system.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Download {
    /// Unique identifier for this download.
    pub id: Uuid,
    /// Original URL requested by the user.
    pub url: Url,
    /// Final URL after redirects (actual source of bytes).
    pub final_url: Url,
    /// Where to save the finished file.
    pub destination: PathBuf,
    /// Path to the `.part` file during download.
    pub part_path: PathBuf,
    /// Total file size in bytes (0 if unknown).
    pub total_size: u64,
    /// Bytes downloaded so far.
    pub downloaded: u64,
    /// Current status.
    pub status: DownloadStatus,
    /// File category.
    pub category: DownloadCategory,
    /// Download priority.
    pub priority: DownloadPriority,
    /// When this download was created.
    pub created_at: DateTime<Utc>,
    /// When this download was last updated.
    pub updated_at: DateTime<Utc>,
    /// When this download completed (if completed).
    pub completed_at: Option<DateTime<Utc>>,
    /// Error message if failed.
    pub error_message: Option<String>,
    /// Checksum to verify after completion (optional).
    pub expected_checksum: Option<String>,
    /// Checksum algorithm (md5, sha1, sha256, crc32).
    pub checksum_algorithm: Option<String>,
    /// Maximum simultaneous connections.
    pub max_connections: u32,
    /// Speed limit in bytes per second (None = unlimited).
    pub speed_limit: Option<u64>,
    /// Segments for resumable download.
    pub segments: Vec<Segment>,
    /// User-assigned tags.
    pub tags: Vec<String>,
    /// Source of the download (browser, cli, api, etc.).
    pub source: DownloadSource,
}

/// Where the download originated.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum DownloadSource {
    Browser,
    CommandLine,
    Api,
    Ui,
    Import,
}

/// An event in the lifecycle of a download (for logging and history).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DownloadEvent {
    pub id: Uuid,
    pub download_id: Uuid,
    pub event_type: DownloadEventType,
    pub timestamp: DateTime<Utc>,
    pub detail: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum DownloadEventType {
    Started,
    Paused,
    Resumed,
    Completed,
    Failed,
    Cancelled,
    Retried,
    SegmentCompleted,
}

/// Application-wide configuration.
///
/// `#[serde(default)]` keeps old config files (without the newer keys)
/// loadable: missing fields fall back to [`AppConfig::default`].
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct AppConfig {
    /// Default download folder.
    pub default_download_folder: PathBuf,
    /// Maximum concurrent downloads globally.
    pub max_concurrent_downloads: u32,
    /// Default max connections per download.
    pub default_max_connections: u32,
    /// Default speed limit (bytes/s, None = unlimited).
    pub default_speed_limit: Option<u64>,
    /// Save interval for resume state (seconds).
    pub save_interval_secs: u64,
    /// Enable HTTP/3 (QUIC).
    pub enable_http3: bool,
    /// Enable HTTP/2.
    pub enable_http2: bool,
    /// Language code (e.g., "en", "ar").
    pub language: String,
    /// Interface theme ("light", "dark", "system").
    pub theme: String,
    /// Custom categories defined by user.
    pub custom_categories: Vec<CustomCategory>,
    /// Save downloads into per-type sub-folders (Programs/Video/Audio/…).
    #[serde(default = "default_true")]
    pub organize_by_category: bool,
    /// Ask what "remove" means before deleting files.
    #[serde(default = "default_true")]
    pub confirm_before_delete: bool,
    /// Pick up links from the clipboard when the app opens.
    #[serde(default)]
    pub clipboard_capture: bool,
    /// Send anonymous crash reports.
    #[serde(default)]
    pub crash_reports: bool,
    /// Launch the app at system start (desktop only).
    #[serde(default)]
    pub start_on_boot: bool,
    /// Play a short sound when a download completes or fails.
    #[serde(default)]
    pub notification_sounds: bool,
    /// Extract archives right after downloading them (planned; stored now).
    #[serde(default)]
    pub auto_extract_archives: bool,
    /// Proxy for all traffic, e.g. `http://127.0.0.1:8080` or
    /// `socks5://127.0.0.1:1080`.
    #[serde(default)]
    pub proxy_url: Option<String>,
    /// Sites excluded from browser link capture (planned; stored now).
    #[serde(default)]
    pub excluded_sites: Vec<String>,
    /// Accent colour preset id (`blue`, `cyan`, `violet`, `green`,
    /// `orange`, `rose`).
    #[serde(default = "default_accent_color")]
    pub accent_color: String,
    /// Digit shape: `western` (0123) or `arabic` (٠١٢٣), independent of the
    /// UI language.
    #[serde(default = "default_number_format")]
    pub number_format: String,
    /// App backdrop: `aurora`, `waves`, `stars` or `image`.
    #[serde(default = "default_wallpaper")]
    pub wallpaper: String,
    /// Absolute path of the user's own wallpaper (when `wallpaper = "image"`).
    #[serde(default)]
    pub wallpaper_path: Option<String>,
    /// Preferred video quality: `best`, `1080`, `720`, `480` or `audio`.
    #[serde(default = "default_video_quality")]
    pub video_quality: String,
    /// Audio extraction format: `mp3`, `m4a`, `opus` or `flac`.
    #[serde(default = "default_video_audio_format")]
    pub video_audio_format: String,
    /// Download + embed Arabic/English subtitles when available.
    #[serde(default)]
    pub video_subtitles: bool,
    /// Download the whole playlist when the link is a playlist.
    #[serde(default)]
    pub video_playlist: bool,
}

fn default_true() -> bool {
    true
}

fn default_accent_color() -> String {
    "blue".to_string()
}

fn default_number_format() -> String {
    "western".to_string()
}

fn default_wallpaper() -> String {
    "aurora".to_string()
}

fn default_video_quality() -> String {
    "best".to_string()
}

fn default_video_audio_format() -> String {
    "mp3".to_string()
}

impl Default for AppConfig {
    fn default() -> Self {
        AppConfig {
            default_download_folder: dirs::download_dir()
                .unwrap_or_else(|| PathBuf::from(".")),
            max_concurrent_downloads: 5,
            default_max_connections: 8,
            default_speed_limit: None,
            save_interval_secs: 30,
            enable_http3: true,
            enable_http2: true,
            language: "en".to_string(),
            theme: "system".to_string(),
            custom_categories: Vec::new(),
            organize_by_category: true,
            confirm_before_delete: true,
            clipboard_capture: false,
            crash_reports: false,
            start_on_boot: false,
            notification_sounds: false,
            auto_extract_archives: false,
            proxy_url: None,
            excluded_sites: Vec::new(),
            accent_color: default_accent_color(),
            number_format: default_number_format(),
            wallpaper: default_wallpaper(),
            wallpaper_path: None,
            video_quality: default_video_quality(),
            video_audio_format: default_video_audio_format(),
            video_subtitles: false,
            video_playlist: false,
        }
    }
}

/// A custom category created by the user.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CustomCategory {
    pub id: u32,
    pub name: String,
    pub file_types: String,       // e.g. "MP4 MKV AVI"
    pub sites: String,            // space-separated hosts, empty = all
    pub folder: Option<PathBuf>,  // None = Downloads/<name>
}

/// User settings (key-value pairs stored in DB).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UserSettings {
    pub key: String,
    pub value: String,
}

/// Download history entry — used for smart recommendations (feature 11).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DownloadHistory {
    pub id: Uuid,
    pub download_id: Uuid,
    pub url_host: String,
    pub file_extension: String,
    pub file_size: u64,
    pub category: DownloadCategory,
    pub downloaded_at: DateTime<Utc>,
    pub duration_secs: Option<u64>,
    pub avg_speed_bps: Option<f64>,
}

/// Smart recommendation based on download history (feature 11).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Recommendation {
    pub id: Uuid,
    pub suggested_url: String,
    pub reason: String,
    pub confidence: f32,  // 0.0 to 1.0
    pub based_on_download_id: Option<Uuid>,
    pub created_at: DateTime<Utc>,
}

impl Download {
    /// Create a new download record.
    pub fn new(
        url: Url,
        final_url: Url,
        destination: PathBuf,
        category: DownloadCategory,
        source: DownloadSource,
    ) -> Self {
        let now = Utc::now();
        let id = Uuid::new_v4();
        // Keep the original extension: `movie.mp4` -> `movie.mp4.part`.
        // Using `with_extension("part")` would produce `movie.part` and could
        // collide with an unrelated file that happens to end in `.part`.
        let mut part_os = destination.as_os_str().to_os_string();
        part_os.push(".part");
        let part_path = PathBuf::from(part_os);

        Download {
            id,
            url,
            final_url,
            destination,
            part_path,
            total_size: 0,
            downloaded: 0,
            status: DownloadStatus::Queued,
            category,
            priority: DownloadPriority::Normal,
            created_at: now,
            updated_at: now,
            completed_at: None,
            error_message: None,
            expected_checksum: None,
            checksum_algorithm: None,
            max_connections: 8,
            speed_limit: None,
            segments: Vec::new(),
            tags: Vec::new(),
            source,
        }
    }

    /// Progress as a fraction (0.0 to 1.0).
    pub fn progress(&self) -> f64 {
        if self.total_size == 0 {
            0.0
        } else {
            self.downloaded as f64 / self.total_size as f64
        }
    }

    /// Progress as a percentage (0 to 100).
    pub fn progress_percent(&self) -> f64 {
        self.progress() * 100.0
    }

    /// Check if the download is in a terminal state.
    pub fn is_terminal(&self) -> bool {
        matches!(
            self.status,
            DownloadStatus::Completed | DownloadStatus::Failed | DownloadStatus::Cancelled
        )
    }

    /// Check if the download can be resumed.
    pub fn is_resumable(&self) -> bool {
        matches!(self.status, DownloadStatus::Paused | DownloadStatus::Failed)
            && !self.part_path.as_path().to_string_lossy().is_empty()
    }

    /// String representation of status for database storage.
    pub fn status_as_str(&self) -> &str {
        match self.status {
            DownloadStatus::Queued => "queued",
            DownloadStatus::Downloading => "downloading",
            DownloadStatus::Paused => "paused",
            DownloadStatus::Completed => "completed",
            DownloadStatus::Failed => "failed",
            DownloadStatus::Cancelled => "cancelled",
            DownloadStatus::Retrying => "retrying",
            DownloadStatus::Checking => "checking",
        }
    }

    /// String representation of category for database storage.
    pub fn category_as_str(&self) -> String {
        self.category.as_str()
    }

    /// String representation of priority for database storage.
    pub fn priority_as_str(&self) -> &str {
        match self.priority {
            DownloadPriority::Low => "low",
            DownloadPriority::Normal => "normal",
            DownloadPriority::High => "high",
        }
    }

    /// String representation of source for database storage.
    pub fn source_as_str(&self) -> &str {
        match self.source {
            DownloadSource::Browser => "browser",
            DownloadSource::CommandLine => "cli",
            DownloadSource::Api => "api",
            DownloadSource::Ui => "ui",
            DownloadSource::Import => "import",
        }
    }
}

impl DownloadStatus {
    /// String representation for database storage.
    pub fn as_str(&self) -> &str {
        match self {
            DownloadStatus::Queued => "queued",
            DownloadStatus::Downloading => "downloading",
            DownloadStatus::Paused => "paused",
            DownloadStatus::Completed => "completed",
            DownloadStatus::Failed => "failed",
            DownloadStatus::Cancelled => "cancelled",
            DownloadStatus::Retrying => "retrying",
            DownloadStatus::Checking => "checking",
        }
    }

    /// Whether this is a terminal (finished) status.
    pub fn is_terminal(&self) -> bool {
        matches!(
            self,
            DownloadStatus::Completed | DownloadStatus::Failed | DownloadStatus::Cancelled
        )
    }
}

impl DownloadCategory {
    /// String representation for database storage.
    ///
    /// Custom categories keep their id (`custom:7`) so they round-trip.
    pub fn as_str(&self) -> String {
        match self {
            DownloadCategory::General => "general".to_string(),
            DownloadCategory::Compressed => "compressed".to_string(),
            DownloadCategory::Documents => "documents".to_string(),
            DownloadCategory::Music => "music".to_string(),
            DownloadCategory::Programs => "programs".to_string(),
            DownloadCategory::Video => "video".to_string(),
            DownloadCategory::Torrents => "torrents".to_string(),
            DownloadCategory::Custom(id) => format!("custom:{id}"),
        }
    }
}

impl DownloadPriority {
    /// String representation for database storage.
    pub fn as_str(&self) -> &str {
        match self {
            DownloadPriority::Low => "low",
            DownloadPriority::Normal => "normal",
            DownloadPriority::High => "high",
        }
    }
}

impl DownloadSource {
    /// String representation for database storage.
    pub fn as_str(&self) -> &str {
        match self {
            DownloadSource::Browser => "browser",
            DownloadSource::CommandLine => "cli",
            DownloadSource::Api => "api",
            DownloadSource::Ui => "ui",
            DownloadSource::Import => "import",
        }
    }
}

impl DownloadEvent {
    /// String representation of event type for database storage.
    pub fn event_type_as_str(&self) -> &str {
        match self.event_type {
            DownloadEventType::Started => "started",
            DownloadEventType::Paused => "paused",
            DownloadEventType::Resumed => "resumed",
            DownloadEventType::Completed => "completed",
            DownloadEventType::Failed => "failed",
            DownloadEventType::Cancelled => "cancelled",
            DownloadEventType::Retried => "retried",
            DownloadEventType::SegmentCompleted => "segment_completed",
        }
    }
}

/// Parse status from string.
pub fn status_from_str(s: &str) -> DownloadStatus {
    match s {
        "queued" => DownloadStatus::Queued,
        "downloading" => DownloadStatus::Downloading,
        "paused" => DownloadStatus::Paused,
        "completed" => DownloadStatus::Completed,
        "failed" => DownloadStatus::Failed,
        "cancelled" => DownloadStatus::Cancelled,
        "retrying" => DownloadStatus::Retrying,
        "checking" => DownloadStatus::Checking,
        _ => DownloadStatus::Queued,
    }
}

/// Parse category from string.
pub fn category_from_str(s: &str) -> DownloadCategory {
    match s {
        "general" => DownloadCategory::General,
        "compressed" => DownloadCategory::Compressed,
        "documents" => DownloadCategory::Documents,
        "music" => DownloadCategory::Music,
        "programs" => DownloadCategory::Programs,
        "video" => DownloadCategory::Video,
        "torrents" => DownloadCategory::Torrents,
        s if s.starts_with("custom:") => {
            let n: u32 = s[7..].parse().unwrap_or(0);
            DownloadCategory::Custom(n)
        }
        _ => DownloadCategory::General,
    }
}

/// Parse priority from string.
pub fn priority_from_str(s: &str) -> DownloadPriority {
    match s {
        "low" => DownloadPriority::Low,
        "normal" => DownloadPriority::Normal,
        "high" => DownloadPriority::High,
        _ => DownloadPriority::Normal,
    }
}

/// Parse source from string.
pub fn source_from_str(s: &str) -> DownloadSource {
    match s {
        "browser" => DownloadSource::Browser,
        "cli" => DownloadSource::CommandLine,
        "api" => DownloadSource::Api,
        "ui" => DownloadSource::Ui,
        "import" => DownloadSource::Import,
        _ => DownloadSource::Ui,
    }
}

/// Parse event type from string.
pub fn event_type_from_str(s: &str) -> DownloadEventType {
    match s {
        "started" => DownloadEventType::Started,
        "paused" => DownloadEventType::Paused,
        "resumed" => DownloadEventType::Resumed,
        "completed" => DownloadEventType::Completed,
        "failed" => DownloadEventType::Failed,
        "cancelled" => DownloadEventType::Cancelled,
        "retried" => DownloadEventType::Retried,
        "segment_completed" => DownloadEventType::SegmentCompleted,
        _ => DownloadEventType::Started,
    }
}

/// Validate that a path is safe to write (no traversal, no absolute paths).
pub fn validate_relative_path(path: &Path) -> Result<(), String> {
    if path.is_absolute() {
        return Err("path must be relative".to_string());
    }
    for component in path.components() {
        match component {
            std::path::Component::Normal(_) => {}
            _ => return Err(format!("invalid path component: {:?}", component)),
        }
    }
    Ok(())
}

/// What to do when the queue finishes all its downloads.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum QueueFinishAction {
    /// Do nothing.
    #[default]
    None,
    /// Shut down the computer.
    Shutdown,
    /// Sleep / suspend the computer.
    Sleep,
    /// Hibernate the computer.
    Hibernate,
    /// Exit the application only.
    ExitApp,
}

impl QueueFinishAction {
    pub fn as_str(&self) -> &str {
        match self {
            QueueFinishAction::None => "none",
            QueueFinishAction::Shutdown => "shutdown",
            QueueFinishAction::Sleep => "sleep",
            QueueFinishAction::Hibernate => "hibernate",
            QueueFinishAction::ExitApp => "exit_app",
        }
    }
}

pub fn queue_finish_action_from_str(s: &str) -> QueueFinishAction {
    match s {
        "shutdown" => QueueFinishAction::Shutdown,
        "sleep" => QueueFinishAction::Sleep,
        "hibernate" => QueueFinishAction::Hibernate,
        "exit_app" => QueueFinishAction::ExitApp,
        _ => QueueFinishAction::None,
    }
}

/// When a queue should start processing its items.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum QueueSchedule {
    /// Start immediately when added.
    #[default]
    Immediate,
    /// Start at a specific clock time each day (HH:MM).
    Daily { hour: u32, minute: u32 },
    /// Start once at a specific date/time.
    Once(DateTime<Utc>),
}

/// A download queue — a group of downloads with shared scheduling rules.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Queue {
    pub id: i64,
    pub name: String,
    /// Maximum downloads running at the same time from this queue.
    pub max_concurrent: u32,
    /// When the queue should start processing.
    pub schedule: QueueSchedule,
    /// What to do when the last item finishes.
    pub finish_action: QueueFinishAction,
    /// Whether downloads in this queue should start on application startup.
    pub start_on_startup: bool,
    pub created_at: DateTime<Utc>,
}

impl Queue {
    pub fn new(
        name: String,
        max_concurrent: u32,
        schedule: QueueSchedule,
        finish_action: QueueFinishAction,
        start_on_startup: bool,
    ) -> Self {
        Self {
            id: 0,
            name,
            max_concurrent,
            schedule,
            finish_action,
            start_on_startup,
            created_at: Utc::now(),
        }
    }
}

/// One download placed inside a queue.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct QueueItem {
    pub id: i64,
    pub queue_id: i64,
    pub download_id: Uuid,
    /// Position in the queue (lower = earlier).
    pub position: i32,
}

impl QueueItem {
    pub fn new(queue_id: i64, download_id: Uuid, position: i32) -> Self {
        Self {
            id: 0,
            queue_id,
            download_id,
            position,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn url(s: &str) -> Url {
        Url::parse(s).expect("valid test URL")
    }

    fn sample_download() -> Download {
        Download::new(
            url("https://example.com/files/archive.zip?token=abc"),
            url("https://cdn.example.com/files/archive.zip?token=abc"),
            PathBuf::from("/downloads/archive.zip"),
            DownloadCategory::Compressed,
            DownloadSource::CommandLine,
        )
    }

    #[test]
    fn new_download_defaults() {
        let download = sample_download();
        assert_eq!(download.status, DownloadStatus::Queued);
        assert_eq!(download.priority, DownloadPriority::Normal);
        assert_eq!(download.downloaded, 0);
        assert_eq!(download.total_size, 0);
        assert!(download.completed_at.is_none());
        assert!(download.segments.is_empty());
        assert_eq!(download.progress(), 0.0);
        assert!(!download.is_terminal());
        assert!(!download.is_resumable());
    }

    #[test]
    fn part_path_keeps_extension() {
        let download = sample_download();
        assert_eq!(download.part_path, PathBuf::from("/downloads/archive.zip.part"));
    }

    #[test]
    fn progress_and_percent() {
        let mut download = sample_download();
        download.total_size = 200;
        download.downloaded = 50;
        assert!((download.progress() - 0.25).abs() < f64::EPSILON);
        assert!((download.progress_percent() - 25.0).abs() < f64::EPSILON);

        download.downloaded = 200;
        assert!((download.progress() - 1.0).abs() < f64::EPSILON);
    }

    #[test]
    fn progress_is_zero_when_total_unknown() {
        let mut download = sample_download();
        download.downloaded = 10;
        assert_eq!(download.progress(), 0.0);
    }

    #[test]
    fn terminal_and_resumable_states() {
        let mut download = sample_download();
        for status in [
            DownloadStatus::Completed,
            DownloadStatus::Failed,
            DownloadStatus::Cancelled,
        ] {
            download.status = status;
            assert!(download.is_terminal(), "{status:?}");
        }

        download.status = DownloadStatus::Downloading;
        assert!(!download.is_terminal());
        assert!(!download.is_resumable());

        download.status = DownloadStatus::Paused;
        assert!(download.is_resumable());
        download.status = DownloadStatus::Failed;
        assert!(download.is_resumable());
    }

    #[test]
    fn status_round_trips() {
        let all = [
            DownloadStatus::Queued,
            DownloadStatus::Downloading,
            DownloadStatus::Paused,
            DownloadStatus::Completed,
            DownloadStatus::Failed,
            DownloadStatus::Cancelled,
            DownloadStatus::Retrying,
            DownloadStatus::Checking,
        ];
        for status in all {
            assert_eq!(status_from_str(status.as_str()), status);
        }
        assert_eq!(status_from_str("nonsense"), DownloadStatus::Queued);
    }

    #[test]
    fn category_round_trips() {
        let all = [
            DownloadCategory::General,
            DownloadCategory::Compressed,
            DownloadCategory::Documents,
            DownloadCategory::Music,
            DownloadCategory::Programs,
            DownloadCategory::Video,
            DownloadCategory::Torrents,
        ];
        for category in all {
            assert_eq!(category_from_str(&category.as_str()), category);
        }
        assert_eq!(
            category_from_str(&DownloadCategory::Custom(7).as_str()),
            DownloadCategory::Custom(7)
        );
        assert_eq!(category_from_str("custom:"), DownloadCategory::Custom(0));
        assert_eq!(category_from_str("unknown"), DownloadCategory::General);
    }

    #[test]
    fn priority_and_source_round_trip() {
        for priority in [
            DownloadPriority::Low,
            DownloadPriority::Normal,
            DownloadPriority::High,
        ] {
            assert_eq!(priority_from_str(priority.as_str()), priority);
        }
        for source in [
            DownloadSource::Browser,
            DownloadSource::CommandLine,
            DownloadSource::Api,
            DownloadSource::Ui,
            DownloadSource::Import,
        ] {
            assert_eq!(source_from_str(source.as_str()), source);
        }
    }

    #[test]
    fn event_type_round_trip() {
        for event_type in [
            DownloadEventType::Started,
            DownloadEventType::Paused,
            DownloadEventType::Resumed,
            DownloadEventType::Completed,
            DownloadEventType::Failed,
            DownloadEventType::Cancelled,
            DownloadEventType::Retried,
            DownloadEventType::SegmentCompleted,
        ] {
            let event = DownloadEvent {
                id: Uuid::new_v4(),
                download_id: Uuid::new_v4(),
                event_type,
                timestamp: Utc::now(),
                detail: None,
            };
            assert_eq!(
                event_type_from_str(event.event_type_as_str()),
                event_type
            );
        }
    }

    #[test]
    fn download_is_serde_round_trippable() {
        let download = sample_download();
        let json = serde_json::to_string(&download).unwrap();
        let parsed: Download = serde_json::from_str(&json).unwrap();
        assert_eq!(parsed.id, download.id);
        assert_eq!(parsed.url, download.url);
        assert_eq!(parsed.category, download.category);
        assert_eq!(parsed.source, download.source);
    }

    #[test]
    fn validates_relative_paths() {
        assert!(validate_relative_path(Path::new("music/song.mp3")).is_ok());
        assert!(validate_relative_path(Path::new("single.txt")).is_ok());
        assert!(validate_relative_path(Path::new("/etc/passwd")).is_err());
        assert!(validate_relative_path(Path::new("../escape.txt")).is_err());
        assert!(validate_relative_path(Path::new("a/../b")).is_err());
    }

    #[test]
    fn connection_presets_cover_supported_ladder() {
        let counts: Vec<u32> = ConnectionPreset::ALL
            .iter()
            .map(|preset| preset.connections())
            .collect();
        assert_eq!(counts, vec![4, 8, 16, 32]);
        assert_eq!(ConnectionPreset::default(), ConnectionPreset::Eight);

        for preset in ConnectionPreset::ALL {
            let parsed: ConnectionPreset = preset.label().parse().unwrap();
            assert_eq!(parsed, preset);
            assert_eq!(ConnectionPreset::from_connections(preset.connections()), Some(preset));
            assert_eq!(ConnectionPreset::nearest(preset.connections()), preset);
            assert_eq!(preset.connections().to_string(), preset.label());
        }

        assert_eq!(ConnectionPreset::from_connections(5), None);
        assert_eq!(ConnectionPreset::nearest(1), ConnectionPreset::Four);
        assert_eq!(ConnectionPreset::nearest(9), ConnectionPreset::Sixteen);
        assert_eq!(ConnectionPreset::nearest(20), ConnectionPreset::ThirtyTwo);
        assert_eq!(ConnectionPreset::nearest(64), ConnectionPreset::ThirtyTwo);
        assert!("5".parse::<ConnectionPreset>().is_err());
        assert!("4".parse::<ConnectionPreset>().unwrap() == ConnectionPreset::Four);
    }
}

