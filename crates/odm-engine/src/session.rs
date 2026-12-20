//! A single download session: state, resume bookkeeping and lifecycle.
//!
//! Protocol-specific transfer code lives in [`crate::http`] and [`crate::ftp`];
//! this module owns everything they share.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use chrono::Utc;
use odm_core::models::{Download, DownloadHistory, DownloadStatus, Segment};
use serde::{Deserialize, Serialize};
use tokio::sync::{broadcast, RwLock};
use tracing::{info, warn};
use uuid::Uuid;

use crate::checksum::{self, ChecksumAlgorithm};
use crate::limiter::SpeedLimiter;
use crate::retry::RetryPolicy;
use crate::{DownloadOptions, EngineError, EngineEvent, ProbeInfo};

/// Smallest amount of data worth splitting into another connection.
pub const MIN_SEGMENT_SIZE: u64 = 1024 * 1024; // 1 MiB

/// Hard cap on the segment count regardless of user settings.
pub const MAX_SEGMENTS: u64 = 64;

/// Final result of a transfer.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum TransferOutcome {
    /// All bytes were written.
    Completed,
    /// The user cancelled; the part file is kept for resume.
    Cancelled,
}

/// One segment whose cursor is updated lock-free by its worker task.
#[derive(Debug)]
pub(crate) struct SegmentShared {
    pub start: u64,
    /// Exclusive end offset (0 means unknown).
    pub end: u64,
    pub cursor: AtomicU64,
}

impl SegmentShared {
    pub(crate) fn new(start: u64, end: u64, cursor: u64) -> Self {
        Self {
            start,
            end,
            cursor: AtomicU64::new(cursor),
        }
    }

    pub(crate) fn snapshot(&self) -> Segment {
        let cursor = self.cursor.load(Ordering::SeqCst);
        Segment {
            start: self.start,
            cursor,
            end: self.end,
            reserved: cursor,
            receiving: cursor > self.start,
        }
    }
}

/// Persisted resume state for multi-connection downloads.
#[derive(Debug, Serialize, Deserialize)]
struct ResumeState {
    version: u32,
    /// Download this state belongs to — stops a stale `.part` left by an
    /// unrelated download with the same name from being mixed in.
    #[serde(default)]
    download_id: String,
    total_size: u64,
    segments: Vec<SegmentRecord>,
}

#[derive(Debug, Serialize, Deserialize)]
struct SegmentRecord {
    start: u64,
    end: u64,
    cursor: u64,
}

/// A single download session with its own connections and state.
pub(crate) struct DownloadSession {
    pub id: String,
    pub download: RwLock<Download>,
    pub options: DownloadOptions,
    pub probe: RwLock<ProbeInfo>,
    pub segments: RwLock<Vec<Arc<SegmentShared>>>,
    pub bytes_downloaded: AtomicU64,
    pub is_paused: AtomicBool,
    pub is_cancelled: AtomicBool,
    /// Set when one worker fails so its siblings stop; cleared on resume.
    /// Kept separate from `is_cancelled` (which only means user cancel).
    pub abort: AtomicBool,
    /// True while a `run()` task is alive for this session.
    pub running: AtomicBool,
    /// Handle of the current transfer task, used to abort it on pause/cancel.
    pub task: Mutex<Option<tokio::task::JoinHandle<()>>>,
    /// Handle of the periodic progress-reporter task. Owned by the session
    /// (not just by a local variable inside the transfer future) so it can be
    /// aborted and *awaited* on pause/cancel/remove: a detached reporter kept
    /// rewriting `.part.state` after the files had been deleted.
    pub reporter: Mutex<Option<tokio::task::JoinHandle<()>>>,
    pub db: Option<Arc<odm_db::Database>>,
    pub http_client: reqwest::Client,
    pub event_sender: broadcast::Sender<EngineEvent>,
    pub limiter: SpeedLimiter,
    pub retry: RetryPolicy,
    pub last_persist: Mutex<Instant>,
    /// When this session first started — used to record download history
    /// (duration / average speed) when the transfer completes.
    pub started_at: Mutex<Instant>,
}

impl DownloadSession {
    // ------------------------------------------------------------------
    // Lifecycle
    // ------------------------------------------------------------------

    /// Run the session, marking it failed if the transfer errors out.
    pub(crate) async fn run(self: Arc<Self>) -> Result<(), EngineError> {
        let result = self.clone().run_inner().await;
        if let Err(err) = &result {
            self.mark_failed(err).await;
        }
        result
    }

    async fn run_inner(self: Arc<Self>) -> Result<(), EngineError> {
        if self.is_cancelled.load(Ordering::SeqCst) {
            self.mark_cancelled().await;
            return Ok(());
        }

        {
            let mut download = self.download.write().await;
            download.status = DownloadStatus::Downloading;
            download.updated_at = Utc::now();
            if download.total_size == 0 {
                download.total_size = self.probe.read().await.content_length.unwrap_or(0);
            }
        }
        self.persist().await;

        let part_path = self.part_path().await;
        if let Some(parent) = part_path.parent() {
            if !parent.as_os_str().is_empty() {
                tokio::fs::create_dir_all(parent).await?;
            }
        }

        let _ = self.event_sender.send(EngineEvent::Started {
            download_id: self.id.clone(),
        });

        let url = self.download.read().await.final_url.clone();
        let outcome = match url.scheme() {
            "http" | "https" => self.clone().http_download().await?,
            "ftp" | "ftps" => self.clone().ftp_download().await?,
            other => {
                return Err(EngineError::UnsupportedProtocol(other.to_string()));
            }
        };

        match outcome {
            TransferOutcome::Cancelled => {
                self.mark_cancelled().await;
                Ok(())
            }
            TransferOutcome::Completed => self.complete(&part_path).await,
        }
    }

    async fn complete(&self, part_path: &Path) -> Result<(), EngineError> {
        // Verify the checksum before exposing the file under its final name.
        self.verify_checksum(part_path).await?;

        let requested_destination = self.download.read().await.destination.clone();
        let destination = unique_destination(&requested_destination).await;
        tokio::fs::rename(part_path, &destination).await?;
        self.remove_resume_state().await;

        {
            let mut download = self.download.write().await;
            download.destination = destination;
            download.downloaded = download.total_size.max(download.downloaded);
            if download.total_size == 0 {
                download.total_size = download.downloaded;
            }
            download.status = DownloadStatus::Completed;
            download.completed_at = Some(Utc::now());
            download.updated_at = Utc::now();
            download.error_message = None;
            self.bytes_downloaded
                .store(download.downloaded, Ordering::SeqCst);
        }
        self.persist().await;
        self.record_history().await;
        let _ = self.event_sender.send(EngineEvent::Completed {
            download_id: self.id.clone(),
        });
        info!("Download {} completed", self.id);
        Ok(())
    }

    /// Append one row to `download_history` (feature 11: smart
    /// recommendations). Best-effort: a failure here must never fail the
    /// download itself.
    async fn record_history(&self) {
        let Some(db) = &self.db else { return };
        let download = self.download.read().await;
        let elapsed = self.started_at.lock().unwrap().elapsed();
        let duration_secs = elapsed.as_secs().max(1);
        // Sub-second test transfers still need a positive average speed.
        let avg_speed_bps = Some(download.downloaded as f64 / elapsed.as_secs_f64().max(0.001));
        let file_extension = destination_extension(&download.destination);
        let entry = DownloadHistory {
            id: Uuid::new_v4(),
            download_id: download.id,
            url_host: download.final_url.host_str().unwrap_or("").to_string(),
            file_extension,
            file_size: download.total_size,
            category: download.category,
            downloaded_at: Utc::now(),
            duration_secs: Some(duration_secs.max(1)),
            avg_speed_bps,
        };
        if let Err(error) = db.insert_history(&entry) {
            warn!("Could not record download history for {}: {error}", self.id);
        }
    }

    async fn verify_checksum(&self, path: &Path) -> Result<(), EngineError> {
        let (Some(algorithm), Some(expected)) = (
            self.options.checksum_algorithm.as_deref(),
            self.options.expected_checksum.as_deref(),
        ) else {
            return Ok(());
        };

        let algorithm = ChecksumAlgorithm::parse(algorithm)?;
        checksum::verify_file(path, algorithm, expected).await?;
        info!("Checksum verified for download {}", self.id);
        Ok(())
    }

    pub(crate) async fn mark_failed(&self, error: &EngineError) {
        self.save_progress().await;
        {
            let mut download = self.download.write().await;
            download.status = DownloadStatus::Failed;
            download.error_message = Some(error.to_string());
            download.updated_at = Utc::now();
        }
        self.persist().await;
        let _ = self.event_sender.send(EngineEvent::Failed {
            download_id: self.id.clone(),
            error: error.to_string(),
        });
        warn!("Download {} failed: {}", self.id, error);
    }

    pub(crate) async fn mark_cancelled(&self) {
        let already_cancelled = {
            let mut download = self.download.write().await;
            let was_cancelled = download.status == DownloadStatus::Cancelled;
            download.downloaded = self.bytes_downloaded.load(Ordering::SeqCst);
            download.status = DownloadStatus::Cancelled;
            download.updated_at = Utc::now();
            was_cancelled
        };
        self.persist().await;

        if !already_cancelled {
            let _ = self.event_sender.send(EngineEvent::Cancelled {
                download_id: self.id.clone(),
            });
            info!("Download {} cancelled", self.id);
        }
    }

    pub(crate) async fn set_status(&self, status: DownloadStatus) {
        {
            let mut download = self.download.write().await;
            download.status = status;
            download.updated_at = Utc::now();
        }
        self.persist().await;
    }

    // ------------------------------------------------------------------
    // Shared helpers for protocol modules
    // ------------------------------------------------------------------

    pub(crate) async fn part_path(&self) -> PathBuf {
        self.download.read().await.part_path.clone()
    }

    pub(crate) fn is_cancelled(&self) -> bool {
        self.is_cancelled.load(Ordering::SeqCst)
    }

    /// True when either the user cancelled or a sibling worker failed.
    pub(crate) fn should_stop(&self) -> bool {
        self.is_cancelled() || self.abort.load(Ordering::SeqCst)
    }

    /// Wait while paused. Returns `false` if the download was cancelled.
    pub(crate) async fn wait_while_paused(&self) -> bool {
        while self.is_paused.load(Ordering::SeqCst) {
            if self.should_stop() {
                return false;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        !self.should_stop()
    }

    /// Add `bytes` to the global progress counter.
    pub(crate) fn add_downloaded(&self, bytes: u64) {
        self.bytes_downloaded.fetch_add(bytes, Ordering::SeqCst);
    }

    pub(crate) fn downloaded(&self) -> u64 {
        self.bytes_downloaded.load(Ordering::SeqCst)
    }

    pub(crate) fn emit_retry(&self, attempt: u32, error: &EngineError) {
        let delay = self.retry.delay_for(attempt);
        let _ = self.event_sender.send(EngineEvent::Retrying {
            download_id: self.id.clone(),
            attempt,
            delay_ms: delay.as_millis() as u64,
            error: error.to_string(),
        });
        warn!(
            "Download {} retry {}/{} in {} ms: {}",
            self.id,
            attempt,
            self.retry.max_retries,
            delay.as_millis(),
            error
        );
    }

    /// Spawn the periodic progress reporter. The session owns its handle;
    /// the transfer code must call [`Self::stop_reporter`] when it finishes
    /// (and `stop_task` awaits it on pause/cancel/remove).
    pub(crate) async fn spawn_progress_reporter(self: &Arc<Self>, total: u64) {
        // A previous run's reporter must be completely gone before a new one
        // starts, otherwise two reporters would write the sidecar and emit
        // duplicate progress events.
        self.stop_reporter().await;
        let session = self.clone();
        let handle = tokio::spawn(async move {
            let mut last_bytes = session.downloaded();
            let mut last_tick = Instant::now();

            loop {
                tokio::time::sleep(Duration::from_millis(250)).await;
                // The owning transfer task ended (normally, aborted or
                // panicked): never touch state after that point.
                if !session.running.load(Ordering::SeqCst) || session.should_stop() {
                    break;
                }

                let now_bytes = session.downloaded();
                let elapsed = last_tick.elapsed().as_secs_f64().max(0.001);
                let speed = if session.is_paused.load(Ordering::SeqCst) {
                    0
                } else {
                    ((now_bytes.saturating_sub(last_bytes)) as f64 / elapsed) as u64
                };
                last_bytes = now_bytes;
                last_tick = Instant::now();

                {
                    let mut download = session.download.write().await;
                    download.downloaded = now_bytes;
                    download.updated_at = Utc::now();
                }

                let _ = session.event_sender.send(EngineEvent::Progress {
                    download_id: session.id.clone(),
                    downloaded: now_bytes,
                    total,
                    speed_bps: speed,
                });

                if !session.running.load(Ordering::SeqCst) || session.should_stop() {
                    break;
                }
                session.persist_tick().await;
            }
        });
        if let Ok(mut slot) = self.reporter.lock() {
            *slot = Some(handle);
        }
    }

    /// Abort the progress reporter without waiting (safe from `Drop`).
    pub(crate) fn abort_reporter(&self) {
        if let Ok(slot) = self.reporter.lock() {
            if let Some(handle) = slot.as_ref() {
                handle.abort();
            }
        }
    }

    /// Abort the progress reporter and wait until it can no longer write
    /// `.part.state` or emit progress events.
    pub(crate) async fn stop_reporter(&self) {
        let handle = self.reporter.lock().ok().and_then(|mut slot| slot.take());
        if let Some(handle) = handle {
            handle.abort();
            let _ = handle.await;
        }
    }

    /// Persist at most once per second (the reporter ticks every 250 ms).
    pub(crate) async fn persist_tick(&self) {
        {
            let mut last = self.last_persist.lock().expect("persist clock poisoned");
            if last.elapsed() < Duration::from_secs(1) {
                return;
            }
            *last = Instant::now();
        }
        self.save_progress().await;
    }

    /// Write the current counters and segment cursors to memory, the database
    /// and (for multi-connection downloads) the resume sidecar.
    pub(crate) async fn save_progress(&self) {
        let downloaded = self.downloaded();
        let segment_snapshots = {
            let segments = self.segments.read().await;
            if segments.is_empty() {
                None
            } else {
                Some(segments.iter().map(|segment| segment.snapshot()).collect::<Vec<_>>())
            }
        };

        let (total_size, part_path) = {
            let mut download = self.download.write().await;
            download.downloaded = downloaded;
            download.updated_at = Utc::now();
            if let Some(snapshots) = &segment_snapshots {
                download.segments = snapshots.clone();
            }
            (download.total_size, download.part_path.clone())
        };

        if let Some(snapshots) = segment_snapshots {
            let state = ResumeState {
                version: 1,
                download_id: self.id.clone(),
                total_size,
                segments: snapshots
                    .iter()
                    .map(|segment| SegmentRecord {
                        start: segment.start,
                        end: segment.end,
                        cursor: segment.cursor,
                    })
                    .collect(),
            };

            if let Ok(json) = serde_json::to_vec(&state) {
                let path = resume_state_path(&part_path);
                let tmp = path.with_extension("state.tmp");
                if tokio::fs::write(&tmp, json).await.is_ok() {
                    let _ = tokio::fs::rename(&tmp, &path).await;
                }
            }
        }

        self.persist().await;
    }

    pub(crate) async fn persist(&self) {
        if let Some(db) = &self.db {
            let download = self.download.read().await;
            if let Err(e) = db.update_download(&download) {
                warn!("Failed to persist download {}: {}", self.id, e);
            }
        }
    }

    pub(crate) async fn remove_resume_state(&self) {
        let part_path = self.part_path().await;
        let state_path = resume_state_path(&part_path);
        let _ = tokio::fs::remove_file(&state_path).await;
        // Also drop a temp sidecar left behind by an interrupted write.
        let _ = tokio::fs::remove_file(state_path.with_extension("state.tmp")).await;
    }

    // ------------------------------------------------------------------
    // Multi-connection setup / resume
    // ------------------------------------------------------------------

    /// Prepare the part file and segment map for a multi-connection transfer.
    ///
    /// Returns `false` when the plan yields a single segment; the caller should
    /// then use the single-connection path.
    pub(crate) async fn prepare_multi(&self, total: u64) -> Result<bool, EngineError> {
        let plan = plan_segments(total, self.options.max_connections);
        if plan.len() <= 1 {
            return Ok(false);
        }

        let part_path = self.part_path().await;
        let state_path = resume_state_path(&part_path);
        let part_len = tokio::fs::metadata(&part_path)
            .await
            .map(|m| m.len())
            .unwrap_or(0);

        let restored = if part_len == total {
            load_resume_state(&state_path).await.filter(|state| {
                state.total_size == total && !state.download_id.is_empty() && state.download_id == self.id
            })
        } else {
            None
        };

        let (records, fresh) = match restored {
            Some(state) if state_matches_plan(&state, &plan) => (state.segments, false),
            _ => (
                plan.iter()
                    .map(|&(start, end)| SegmentRecord {
                        start,
                        end,
                        cursor: start,
                    })
                    .collect(),
                true,
            ),
        };

        let file = tokio::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .read(true)
            .write(true)
            .open(&part_path)
            .await?;
        if fresh {
            file.set_len(0).await?;
        }
        file.set_len(total).await?;
        drop(file);

        let already_downloaded = records
            .iter()
            .map(|record| record.cursor.saturating_sub(record.start))
            .sum::<u64>();

        {
            let mut segments = self.segments.write().await;
            *segments = records
                .into_iter()
                .map(|record| Arc::new(SegmentShared::new(record.start, record.end, record.cursor)))
                .collect();
        }
        self.bytes_downloaded
            .store(already_downloaded, Ordering::SeqCst);

        if already_downloaded == 0 || fresh {
            let _ = tokio::fs::remove_file(&state_path).await;
        }

        Ok(true)
    }

    /// Prepare the part file for a single-connection transfer.
    ///
    /// Returns the byte offset to resume from (0 when starting over).
    pub(crate) async fn prepare_single(
        &self,
        total: u64,
        can_resume: bool,
    ) -> Result<u64, EngineError> {
        let part_path = self.part_path().await;
        let part_len = tokio::fs::metadata(&part_path)
            .await
            .map(|m| m.len())
            .unwrap_or(0);

        // A stale multi-connection sidecar must not be applied to a single
        // connection transfer.
        self.remove_resume_state().await;

        // Only resume from a *shorter* part file. A part file that is already
        // `total` bytes long may be a preallocated (sparse) multi-connection
        // part — treating its length as "done" would expose a zero-filled
        // file as a completed download.
        let offset = if part_len > 0 && can_resume && (total == 0 || part_len < total) {
            part_len
        } else {
            0
        };

        if offset == 0 {
            let file = tokio::fs::OpenOptions::new()
                .create(true)
                .write(true)
                .truncate(true)
                .open(&part_path)
                .await?;
            drop(file);
        }

        self.bytes_downloaded.store(offset, Ordering::SeqCst);
        Ok(offset)
    }
}

/// Split `total` bytes into balanced segments.
///
/// Returns `(start, end)` pairs with an exclusive `end`. Tiny files stay on a
/// single connection to avoid more overhead than savings.
pub(crate) fn plan_segments(total: u64, max_connections: u32) -> Vec<(u64, u64)> {
    if total == 0 {
        return vec![(0, 0)];
    }

    let wanted = u64::from(max_connections.max(1));
    let affordable = (total / MIN_SEGMENT_SIZE).max(1);
    let count = wanted.min(affordable).clamp(1, MAX_SEGMENTS);

    let chunk = total.div_ceil(count);
    let mut segments = Vec::with_capacity(count as usize);
    let mut start = 0;
    while start < total {
        let end = (start + chunk).min(total);
        segments.push((start, end));
        start = end;
    }
    segments
}

fn state_matches_plan(state: &ResumeState, plan: &[(u64, u64)]) -> bool {
    state.segments.len() == plan.len()
        && state
            .segments
            .iter()
            .zip(plan)
            .all(|(record, &(start, end))| {
                record.start == start
                    && record.end == end
                    && record.cursor >= record.start
                    && record.cursor <= record.end
            })
}

async fn load_resume_state(path: &Path) -> Option<ResumeState> {
    let bytes = tokio::fs::read(path).await.ok()?;
    serde_json::from_slice(&bytes).ok()
}

pub(crate) fn resume_state_path(part_path: &Path) -> PathBuf {
    let mut os = part_path.as_os_str().to_os_string();
    os.push(".state");
    PathBuf::from(os)
}

/// Delete orphan resume sidecars in `dir` — `.part.state` / `.part.state.tmp`
/// files whose `.part` file no longer exists. They belong to no resumable
/// download (e.g. left behind by an older build whose progress reporter kept
/// running after removal; see phase 9.8). Returns how many files were removed.
pub fn cleanup_orphan_states(dir: &Path) -> u32 {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return 0;
    };
    let mut removed = 0;
    for entry in entries.flatten() {
        let path = entry.path();
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        let Some(stem) = name
            .strip_suffix(".part.state.tmp")
            .or_else(|| name.strip_suffix(".part.state"))
        else {
            continue;
        };
        if dir.join(format!("{stem}.part")).exists() {
            continue; // a real partial download still owns this sidecar
        }
        if std::fs::remove_file(&path).is_ok() {
            removed += 1;
        }
    }
    removed
}

/// File extension (lowercase, without the dot) for history records.
fn destination_extension(path: &Path) -> String {
    path.extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| ext.to_lowercase())
        .unwrap_or_default()
}

/// Pick a final destination that does not overwrite an existing file.
///
/// Used at completion time, when this download's own `.part` file still exists
/// — so only the *final* path is checked here; the temp-file checks live in
/// [`destination_is_free`] and run when a download is first created.
async fn unique_destination(path: &Path) -> PathBuf {
    if tokio::fs::metadata(path).await.is_err() {
        return path.to_path_buf();
    }
    for index in 1..10_000u32 {
        let candidate = numbered_destination(path, index);
        if tokio::fs::metadata(&candidate).await.is_err() {
            return candidate;
        }
    }
    path.to_path_buf()
}

/// `payload.bin` + 1 → `payload (1).bin`; `README` + 2 → `README (2)`.
pub(crate) fn numbered_destination(path: &Path, index: u32) -> PathBuf {
    let parent = path.parent().unwrap_or_else(|| Path::new(""));
    let stem = path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("download");
    let extension = path.extension().and_then(|s| s.to_str());
    let name = match extension {
        Some(ext) => format!("{stem} ({index}).{ext}"),
        None => format!("{stem} ({index})"),
    };
    parent.join(name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plan_keeps_tiny_files_on_one_connection() {
        assert_eq!(plan_segments(0, 8), vec![(0, 0)]);
        assert_eq!(plan_segments(1, 8), vec![(0, 1)]);
        assert_eq!(plan_segments(1024, 8), vec![(0, 1024)]);
        assert_eq!(
            plan_segments(MIN_SEGMENT_SIZE, 8),
            vec![(0, MIN_SEGMENT_SIZE)]
        );
    }

    #[test]
    fn plan_balances_segments_and_covers_whole_file() {
        let total = 10 * MIN_SEGMENT_SIZE + 123;
        let plan = plan_segments(total, 8);
        let expected_chunk = total.div_ceil(8);
        assert_eq!(plan.len(), 8);
        assert_eq!(plan.first().unwrap().0, 0);
        assert_eq!(plan.last().unwrap().1, total);
        for window in plan.windows(2) {
            assert_eq!(window[0].1, window[1].0, "segments must be contiguous");
        }
        for (start, end) in plan {
            assert!(end > start);
            assert!(end - start <= expected_chunk);
        }
    }

    #[test]
    fn plan_respects_connection_limit_and_cap() {
        let total = 512 * MIN_SEGMENT_SIZE;
        assert_eq!(plan_segments(total, 0).len(), 1);
        assert_eq!(plan_segments(total, 1).len(), 1);
        assert_eq!(plan_segments(total, 4).len(), 4);
        assert_eq!(plan_segments(total, 1000).len(), MAX_SEGMENTS as usize);
    }

    #[test]
    fn plan_honours_every_preset_ladder() {
        // With plenty of data each preset yields exactly that many segments.
        let total = 64 * MIN_SEGMENT_SIZE;
        for preset in odm_core::models::ConnectionPreset::ALL {
            assert_eq!(
                plan_segments(total, preset.connections()).len(),
                preset.connections() as usize,
                "preset {preset}"
            );
        }
        // Small files degrade gracefully instead of creating 1-byte chunks.
        assert_eq!(plan_segments(4 * MIN_SEGMENT_SIZE, 32).len(), 4);
    }

    #[test]
    fn state_matching_rejects_stale_plans() {
        let plan = plan_segments(4 * MIN_SEGMENT_SIZE, 4);
        let mut state = ResumeState {
            version: 1,
            download_id: "test".to_string(),
            total_size: 4 * MIN_SEGMENT_SIZE,
            segments: plan
                .iter()
                .map(|&(start, end)| SegmentRecord {
                    start,
                    end,
                    cursor: start + 1,
                })
                .collect(),
        };
        assert!(state_matches_plan(&state, &plan));

        state.segments[0].cursor = state.segments[0].end + 1;
        assert!(!state_matches_plan(&state, &plan));

        state.segments[0].cursor = state.segments[0].start;
        state.segments[0].end -= 1;
        assert!(!state_matches_plan(&state, &plan));
    }

    #[test]
    fn resume_state_path_appends_suffix() {
        let part = Path::new("/tmp/movie.mp4.part");
        assert_eq!(
            resume_state_path(part),
            PathBuf::from("/tmp/movie.mp4.part.state")
        );
    }

    #[tokio::test]
    async fn unique_destination_adds_counter() {
        let dir = std::env::temp_dir().join(format!("odm-unique-{}", uuid::Uuid::new_v4()));
        tokio::fs::create_dir_all(&dir).await.unwrap();
        let first = dir.join("file.txt");
        tokio::fs::write(&first, b"one").await.unwrap();

        let second = unique_destination(&first).await;
        assert_eq!(second, dir.join("file (1).txt"));
        tokio::fs::write(&second, b"two").await.unwrap();

        let third = unique_destination(&first).await;
        assert_eq!(third, dir.join("file (2).txt"));

        tokio::fs::remove_dir_all(&dir).await.unwrap();
    }

    #[test]
    fn segment_snapshot_reflects_cursor() {
        let segment = SegmentShared::new(10, 20, 15);
        let snapshot = segment.snapshot();
        assert_eq!(snapshot.start, 10);
        assert_eq!(snapshot.cursor, 15);
        assert_eq!(snapshot.end, 20);
        assert!(snapshot.receiving);
        assert_eq!(snapshot.reserved, 15);
    }
}
