//! Conversions between engine/core types and the bridge DTOs.
//!
//! This module is deliberately **not** passed to `flutter_rust_bridge_codegen`
//! (see `--rust-input` in the README): it mentions engine types
//! (`Download`, `EngineEvent`, `Queue`, …) which must not appear in scanned
//! signatures.

use odm_core::models::{
    ConnectionPreset, Download, DownloadCategory, DownloadPriority, DownloadSource,
    DownloadStatus, Queue, QueueFinishAction, QueueSchedule,
};
use odm_engine::EngineEvent;

use crate::dto::{
    BridgeDownload, BridgeDownloadOptions, BridgeError, BridgeEvent, BridgeQueue, BridgeQueueItem,
    BridgeSchedule,
};

impl BridgeError {
    pub fn new(message: impl Into<String>) -> Self {
        Self {
            message: message.into(),
        }
    }
}

impl From<odm_engine::EngineError> for BridgeError {
    fn from(error: odm_engine::EngineError) -> Self {
        BridgeError::new(error.to_string())
    }
}

impl From<odm_db::DbError> for BridgeError {
    fn from(error: odm_db::DbError) -> Self {
        BridgeError::new(error.to_string())
    }
}

impl From<odm_engine::CryptoError> for BridgeError {
    fn from(error: odm_engine::CryptoError) -> Self {
        BridgeError::new(error.to_string())
    }
}

impl BridgeDownload {
    pub fn from_download(download: &Download) -> Self {
        Self {
            id: download.id.to_string(),
            url: download.url.to_string(),
            final_url: download.final_url.to_string(),
            destination: download.destination.to_string_lossy().into_owned(),
            part_path: download.part_path.to_string_lossy().into_owned(),
            total_size: download.total_size,
            downloaded: download.downloaded,
            status: download.status.as_str().to_string(),
            category: download.category.as_str(),
            priority: download.priority.as_str().to_string(),
            max_connections: download.max_connections,
            speed_limit: download.speed_limit,
            error_message: download.error_message.clone(),
            expected_checksum: download.expected_checksum.clone(),
            checksum_algorithm: download.checksum_algorithm.clone(),
            tags: download.tags.clone(),
            created_at: download.created_at.to_rfc3339(),
            updated_at: download.updated_at.to_rfc3339(),
            completed_at: download.completed_at.map(|t| t.to_rfc3339()),
            progress_percent: download.progress_percent(),
            is_terminal: download.is_terminal(),
            is_resumable: download.is_resumable(),
        }
    }
}

impl BridgeDownloadOptions {
    /// Parse `ALGO:HEX` into `(algorithm, hex)`.
    pub fn parsed_checksum(&self) -> Option<(String, String)> {
        let (algorithm, expected) = self.checksum.as_deref()?.split_once(':')?;
        let algorithm = odm_engine::ChecksumAlgorithm::parse(algorithm.trim()).ok()?;
        let expected = expected.trim();
        if expected.is_empty() {
            return None;
        }
        Some((algorithm.as_str().to_string(), expected.to_string()))
    }

    /// Build the engine options (without debrid, which the API resolves).
    pub fn to_options(&self) -> odm_engine::DownloadOptions {
        let mut options = match ConnectionPreset::from_connections(self.connections.max(1)) {
            Some(preset) => {
                odm_engine::DownloadOptions::for_preset(preset)
            }
            None => odm_engine::DownloadOptions::default()
                .with_connections(self.connections.max(1)),
        };
        options = options.with_speed_limit(self.speed_limit);
        options.category = category_from_string(&self.category);
        options.priority = priority_from_string(&self.priority);
        if let Some((algorithm, expected)) = self.parsed_checksum() {
            options = options.with_checksum(algorithm, expected);
        }
        options
    }
}

pub fn category_from_string(value: &str) -> DownloadCategory {
    match value.trim().to_ascii_lowercase().as_str() {
        "general" => DownloadCategory::General,
        "compressed" => DownloadCategory::Compressed,
        "documents" => DownloadCategory::Documents,
        "music" => DownloadCategory::Music,
        "programs" => DownloadCategory::Programs,
        "video" => DownloadCategory::Video,
        "torrents" => DownloadCategory::Torrents,
        other => other
            .strip_prefix("custom:")
            .and_then(|id| id.parse::<u32>().ok())
            .map(DownloadCategory::Custom)
            .unwrap_or(DownloadCategory::General),
    }
}

pub fn priority_from_string(value: &str) -> DownloadPriority {
    match value.trim().to_ascii_lowercase().as_str() {
        "low" => DownloadPriority::Low,
        "high" => DownloadPriority::High,
        _ => DownloadPriority::Normal,
    }
}

impl BridgeEvent {
    pub fn from_engine_event(event: EngineEvent) -> Self {
        match event {
            EngineEvent::Started { download_id } => BridgeEvent::Started { download_id },
            EngineEvent::Progress {
                download_id,
                downloaded,
                total,
                speed_bps,
            } => BridgeEvent::Progress {
                download_id,
                downloaded,
                total,
                speed_bps,
            },
            EngineEvent::Paused { download_id } => BridgeEvent::Paused { download_id },
            EngineEvent::Resumed { download_id } => BridgeEvent::Resumed { download_id },
            EngineEvent::Retrying {
                download_id,
                attempt,
                delay_ms,
                error,
            } => BridgeEvent::Retrying {
                download_id,
                attempt,
                delay_ms,
                error,
            },
            EngineEvent::Completed { download_id } => BridgeEvent::Completed { download_id },
            EngineEvent::Failed { download_id, error } => {
                BridgeEvent::Failed { download_id, error }
            }
            EngineEvent::Cancelled { download_id } => BridgeEvent::Cancelled { download_id },
        }
    }

    pub fn download_id(&self) -> &str {
        match self {
            BridgeEvent::Started { download_id }
            | BridgeEvent::Progress { download_id, .. }
            | BridgeEvent::Paused { download_id }
            | BridgeEvent::Resumed { download_id }
            | BridgeEvent::Retrying { download_id, .. }
            | BridgeEvent::Completed { download_id }
            | BridgeEvent::Failed { download_id, .. }
            | BridgeEvent::Cancelled { download_id } => download_id,
        }
    }
}

impl BridgeSchedule {
    pub fn to_queue_schedule(&self) -> Result<QueueSchedule, BridgeError> {
        match self {
            BridgeSchedule::Immediate => Ok(QueueSchedule::Immediate),
            BridgeSchedule::Daily { hour, minute } => {
                if *hour > 23 || *minute > 59 {
                    return Err(BridgeError::new("hour must be 0-23 and minute 0-59"));
                }
                Ok(QueueSchedule::Daily {
                    hour: *hour,
                    minute: *minute,
                })
            }
            BridgeSchedule::Once { at } => {
                let parsed = chrono::DateTime::parse_from_rfc3339(at)
                    .map_err(|_| BridgeError::new(format!("'{at}' is not RFC 3339")))?;
                Ok(QueueSchedule::Once(parsed.with_timezone(&chrono::Utc)))
            }
        }
    }

    pub fn from_queue_schedule(schedule: &QueueSchedule) -> Self {
        match schedule {
            QueueSchedule::Immediate => BridgeSchedule::Immediate,
            QueueSchedule::Daily { hour, minute } => BridgeSchedule::Daily {
                hour: *hour,
                minute: *minute,
            },
            QueueSchedule::Once(at) => BridgeSchedule::Once {
                at: at.to_rfc3339(),
            },
        }
    }
}

impl BridgeQueue {
    pub fn from_queue(queue: &Queue, items: Vec<BridgeQueueItem>) -> Self {
        Self {
            id: queue.id,
            name: queue.name.clone(),
            max_concurrent: queue.max_concurrent,
            schedule: BridgeSchedule::from_queue_schedule(&queue.schedule),
            finish_action: queue.finish_action.as_str().to_string(),
            start_on_startup: queue.start_on_startup,
            created_at: queue.created_at.to_rfc3339(),
            items,
        }
    }
}

pub fn finish_action_from_string(value: &str) -> Result<QueueFinishAction, BridgeError> {
    match value.trim().to_ascii_lowercase().as_str() {
        "none" => Ok(QueueFinishAction::None),
        "shutdown" => Ok(QueueFinishAction::Shutdown),
        "sleep" => Ok(QueueFinishAction::Sleep),
        "hibernate" => Ok(QueueFinishAction::Hibernate),
        "exit_app" | "exit-app" | "exitapp" => Ok(QueueFinishAction::ExitApp),
        other => Err(BridgeError::new(format!(
            "unknown finish action '{other}' (none, shutdown, sleep, hibernate, exit_app)"
        ))),
    }
}

pub fn status_from_string(value: &str) -> DownloadStatus {
    match value.trim() {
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

pub fn source_for_ui() -> DownloadSource {
    DownloadSource::Ui
}

#[cfg(test)]
mod tests {
    use super::*;
    use url::Url;

    fn sample_download() -> Download {
        let mut download = Download::new(
            Url::parse("https://example.com/file.zip").unwrap(),
            Url::parse("https://example.com/file.zip").unwrap(),
            std::path::PathBuf::from("/tmp/file.zip"),
            DownloadCategory::Compressed,
            DownloadSource::Ui,
        );
        download.total_size = 200;
        download.downloaded = 50;
        download
    }

    #[test]
    fn download_maps_to_bridge_dto() {
        let download = sample_download();
        let bridge = BridgeDownload::from_download(&download);
        assert_eq!(bridge.id, download.id.to_string());
        assert_eq!(bridge.status, "queued");
        assert_eq!(bridge.category, "compressed");
        assert_eq!(bridge.progress_percent, 25.0);
        assert!(!bridge.is_terminal);
    }

    #[test]
    fn engine_events_map_to_bridge_events() {
        let event = BridgeEvent::from_engine_event(EngineEvent::Progress {
            download_id: "abc".into(),
            downloaded: 10,
            total: 100,
            speed_bps: 5,
        });
        assert_eq!(event.download_id(), "abc");
        match event {
            BridgeEvent::Progress {
                downloaded,
                total,
                speed_bps,
                ..
            } => {
                assert_eq!((downloaded, total, speed_bps), (10, 100, 5));
            }
            other => panic!("unexpected variant: {other:?}"),
        }
    }

    #[test]
    fn options_parse_checksum_and_category() {
        let options = BridgeDownloadOptions {
            connections: 16,
            category: "video".into(),
            checksum: Some("sha256:ABCDEF".into()),
            ..Default::default()
        };
        let parsed = options.to_options();
        assert_eq!(parsed.max_connections, 16);
        assert_eq!(parsed.category, DownloadCategory::Video);
        assert_eq!(parsed.checksum_algorithm.as_deref(), Some("sha256"));
        assert_eq!(parsed.expected_checksum.as_deref(), Some("ABCDEF"));

        // Invalid checksums fall back to "no checksum".
        let bad = BridgeDownloadOptions {
            checksum: Some("garbage".into()),
            ..Default::default()
        };
        assert!(bad.to_options().expected_checksum.is_none());

        // Custom categories round-trip through their string form.
        assert_eq!(
            category_from_string("custom:7"),
            DownloadCategory::Custom(7)
        );
    }

    #[test]
    fn schedules_round_trip() {
        let daily = BridgeSchedule::Daily { hour: 2, minute: 30 };
        let queue = daily.to_queue_schedule().unwrap();
        assert_eq!(BridgeSchedule::from_queue_schedule(&queue), daily);

        let once = BridgeSchedule::Once {
            at: "2026-12-20T14:30:00Z".into(),
        };
        let queue = once.to_queue_schedule().unwrap();
        assert!(matches!(queue, QueueSchedule::Once(_)));

        assert!(
            BridgeSchedule::Daily { hour: 24, minute: 0 }
                .to_queue_schedule()
                .is_err()
        );
        assert!(
            BridgeSchedule::Once { at: "soon".into() }
                .to_queue_schedule()
                .is_err()
        );
    }

    #[test]
    fn finish_actions_parse() {
        assert_eq!(
            finish_action_from_string("Shutdown").unwrap(),
            QueueFinishAction::Shutdown
        );
        assert_eq!(
            finish_action_from_string("exit-app").unwrap(),
            QueueFinishAction::ExitApp
        );
        assert!(finish_action_from_string("reboot").is_err());
    }
}
