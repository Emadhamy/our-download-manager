//! Download queue scheduler for Our Download Manager.
//!
//! Manages one or more download queues. Each queue can have:
//! * A maximum number of concurrent downloads.
//! * A schedule (start immediately, daily at HH:MM, or once at a date/time).
//! * A finish action (do nothing, shutdown/sleep/hibernate the PC, or exit
//!   the app) when all its items are done.
//!
//! The scheduler cooperates with [`crate::Engine`] to start and pause
//! downloads, and with [`crate::odm_db::Database`] to persist queue state.

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use chrono::{DateTime, Timelike, Utc};
use tokio::time::{interval, MissedTickBehavior};
use tracing::{error, info, warn};

use odm_core::models::{Queue, QueueFinishAction, QueueSchedule};
use odm_db::Database;

use crate::{Engine, EngineError, EngineResult};

/// Result of a tick (scheduler loop iteration).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SchedulerAction {
    None,
    StartedQueue(i64),
    StoppedQueue(i64),
    ShutdownDevice,
}

/// The download queue scheduler.
///
/// Runs as a background task (see [`QueueScheduler::run`]) and checks every
/// second whether any queue should start or stop based on its schedule.
pub struct QueueScheduler {
    engine: Arc<Engine>,
    db: Arc<Database>,
    running: Arc<AtomicBool>,
    /// Last trigger key per queue (`startup`, `daily-YYYYMMDDHHMM`, `once`),
    /// so an automatic schedule doesn't re-start/resume a queue on every tick
    /// (e.g. after the user deliberately paused it) and a daily schedule only
    /// fires once during its minute.
    fired: Mutex<HashMap<i64, String>>,
    /// Queues whose finish action already ran (reset when new work appears).
    finished: Mutex<HashSet<i64>>,
}

/// Key identifying one automatic trigger cycle for a queue, or `None` when the
/// queue should not auto-start right now.
fn schedule_trigger_key(queue: &Queue, now: DateTime<Utc>) -> Option<String> {
    match queue.schedule {
        QueueSchedule::Immediate => {
            if queue.start_on_startup {
                Some("startup".to_string())
            } else {
                None
            }
        }
        QueueSchedule::Daily { hour, minute } => {
            if now.hour() == hour && now.minute() == minute {
                Some(format!("daily-{}", now.format("%Y%m%d%H%M")))
            } else if queue.start_on_startup {
                Some("startup".to_string())
            } else {
                None
            }
        }
        QueueSchedule::Once(run_at) => {
            if now >= run_at {
                Some("once".to_string())
            } else if queue.start_on_startup {
                Some("startup".to_string())
            } else {
                None
            }
        }
    }
}

impl QueueScheduler {
    /// Create a scheduler bound to an engine and database.
    pub fn new(engine: Arc<Engine>, db: Arc<Database>) -> Self {
        Self {
            engine,
            db,
            running: Arc::new(AtomicBool::new(false)),
            fired: Mutex::new(HashMap::new()),
            finished: Mutex::new(HashSet::new()),
        }
    }

    /// Whether the scheduler loop is currently running.
    pub fn is_running(&self) -> bool {
        self.running.load(Ordering::SeqCst)
    }

    /// Signal the scheduler to stop.
    pub fn stop(&self) {
        self.running.store(false, Ordering::SeqCst);
    }

    /// Run the scheduler loop until [`stop`] is called.
    ///
    /// This should be spawned on a tokio task. It ticks every second.
    pub async fn run(self: Arc<Self>) {
        self.running.store(true, Ordering::SeqCst);
        let mut tick = interval(Duration::from_secs(1));
        tick.set_missed_tick_behavior(MissedTickBehavior::Skip);

        info!("Queue scheduler started");

        while self.running.load(Ordering::SeqCst) {
            tick.tick().await;

            if let Err(e) = self.tick().await {
                error!("Queue scheduler tick error: {e}");
            }
        }

        info!("Queue scheduler stopped");
    }

    /// Perform one scheduling tick.
    pub async fn tick(&self) -> EngineResult<()> {
        let now = Utc::now();
        let queues = self
            .db
            .get_queues()
            .map_err(|e| EngineError::InvalidState(e.to_string()))?;

        for queue in queues {
            let should_start = self.should_start_queue(&queue, now);

            if should_start {
                info!("Starting queue '{}' (id={})", queue.name, queue.id);
                self.start_queue(&queue).await?;
            }

            // If the queue has a finish action, check whether every item has
            // reached a terminal state; if so, execute the action once (until
            // new unfinished work is added to the queue).
            if !matches!(queue.finish_action, QueueFinishAction::None) {
                let done = self.all_items_terminal(&queue).await?;
                if done {
                    let first_time = {
                        let mut finished = self.finished.lock().unwrap();
                        finished.insert(queue.id)
                    };
                    if first_time {
                        return self.execute_finish_action(queue.finish_action).await;
                    }
                } else {
                    self.finished.lock().unwrap().remove(&queue.id);
                }
            }
        }

        Ok(())
    }

    /// Whether every download in the queue has finished (completed, failed or
    /// cancelled). Downloads missing from the engine fall back to the
    /// database so the check still works after an application restart.
    async fn all_items_terminal(&self, queue: &Queue) -> EngineResult<bool> {
        let items = self
            .db
            .get_queue_items(queue.id)
            .map_err(|e| EngineError::InvalidState(e.to_string()))?;
        if items.is_empty() {
            return Ok(false);
        }

        for item in &items {
            let id_str = item.download_id.to_string();
            let terminal = match self.engine.get_download(&id_str).await {
                Some(download) => download.status.is_terminal(),
                None => self
                    .db
                    .get_download(item.download_id)
                    .map_err(|e| EngineError::InvalidState(e.to_string()))?
                    .map(|d| d.status.is_terminal())
                    .unwrap_or(true),
            };
            if !terminal {
                return Ok(false);
            }
        }
        Ok(true)
    }

    /// Start all pending downloads in a queue, up to `max_concurrent`.
    ///
    /// Called automatically by [`QueueScheduler::tick`] when the queue's
    /// schedule says so, and directly by `odm queue start`.
    pub async fn start_queue(&self, queue: &Queue) -> EngineResult<()> {
        let items = self
            .db
            .get_queue_items(queue.id)
            .map_err(|e| EngineError::InvalidState(e.to_string()))?;
        if items.is_empty() {
            return Ok(());
        }

        // Classify from the engine's live state rather than counting all
        // engine ids (a queue's active slots must only count its own items),
        // and skip terminal items *before* taking `slots` — previously the
        // first completed rows consumed the slots and later rows never ran.
        let mut active_in_queue: u32 = 0;
        let mut pending = Vec::new();
        for item in items {
            let id = item.download_id.to_string();
            match self.engine.get_download(&id).await {
                Some(download) => {
                    if download.status.is_terminal() {
                        continue;
                    }
                    if matches!(
                        download.status,
                        odm_core::models::DownloadStatus::Downloading
                            | odm_core::models::DownloadStatus::Retrying
                            | odm_core::models::DownloadStatus::Checking
                    ) {
                        active_in_queue += 1;
                    } else {
                        // Paused, queued, failed or cancelled → resume this
                        // same download record (keeps its `.part`, database
                        // row and queue item consistent).
                        pending.push(id);
                    }
                }
                None => {
                    warn!("Queue item references missing download {}", item.download_id);
                }
            }
        }

        let slots = queue.max_concurrent.saturating_sub(active_in_queue) as usize;
        for id in pending.into_iter().take(slots) {
            self.engine.resume_download(&id).await?;
        }

        Ok(())
    }

    /// Stop (pause) all active downloads in a queue.
    pub async fn stop_queue(&self, queue_id: i64) -> EngineResult<()> {
        let items = self
            .db
            .get_queue_items(queue_id)
            .map_err(|e| EngineError::InvalidState(e.to_string()))?;
        for item in items {
            let _ = self
                .engine
                .pause_download(&item.download_id.to_string())
                .await;
        }
        Ok(())
    }

    /// Decide whether a queue should start now based on its schedule.
    ///
    /// Every automatic trigger is de-duplicated in `self.fired`: a queue with
    /// `start_on_startup` fires once per scheduler run, a daily schedule once
    /// per matching minute, and a one-off schedule once after its time passes.
    fn should_start_queue(&self, queue: &Queue, now: DateTime<Utc>) -> bool {
        let Some(key) = schedule_trigger_key(queue, now) else {
            return false;
        };
        let mut fired = self.fired.lock().unwrap();
        if fired.get(&queue.id).map(|k| k == &key).unwrap_or(false) {
            return false;
        }
        fired.insert(queue.id, key);
        true
    }

    /// Execute the queue's finish action (shutdown, sleep, etc.).
    async fn execute_finish_action(&self, action: QueueFinishAction) -> EngineResult<()> {
        match action {
            QueueFinishAction::Shutdown => {
                info!("Executing shutdown action: powering off the device");
                shutdown_device().await?;
            }
            QueueFinishAction::Sleep => {
                info!("Executing sleep action: suspending the device");
                sleep_device().await?;
            }
            QueueFinishAction::Hibernate => {
                info!("Executing hibernate action: hibernating the device");
                hibernate_device().await?;
            }
            QueueFinishAction::ExitApp => {
                info!("Executing exit-app action");
                std::process::exit(0);
            }
            QueueFinishAction::None => {}
        }
        Ok(())
    }
}

/// Platform-specific device shutdown.
async fn shutdown_device() -> EngineResult<()> {
    #[cfg(target_os = "windows")]
    {
        let _ = std::process::Command::new("shutdown").args(["/s", "/t", "0"]).status();
    }
    #[cfg(target_os = "linux")]
    {
        let _ = std::process::Command::new("systemctl").args(["poweroff"]).status();
        let _ = std::process::Command::new("poweroff").status();
    }
    #[cfg(target_os = "macos")]
    {
        let _ = std::process::Command::new("osascript")
            .args(["-e", "tell app \"System Events\" to shut down"])
            .status();
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux", target_os = "macos")))]
    {
        warn!("Shutdown not supported on this platform");
    }
    Ok(())
}

/// Platform-specific sleep/suspend.
async fn sleep_device() -> EngineResult<()> {
    #[cfg(target_os = "windows")]
    {
        let _ = std::process::Command::new("rundll32.exe")
            .args(["powrprof.dll,SetSuspendState", "0", "1", "0"])
            .status();
    }
    #[cfg(target_os = "linux")]
    {
        let _ = std::process::Command::new("systemctl").args(["suspend"]).status();
    }
    #[cfg(target_os = "macos")]
    {
        let _ = std::process::Command::new("pmset").args(["sleep"]).status();
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux", target_os = "macos")))]
    {
        warn!("Sleep not supported on this platform");
    }
    Ok(())
}

/// Platform-specific hibernate.
async fn hibernate_device() -> EngineResult<()> {
    #[cfg(target_os = "windows")]
    {
        let _ = std::process::Command::new("shutdown").args(["/h"]).status();
    }
    #[cfg(target_os = "linux")]
    {
        let _ = std::process::Command::new("systemctl").args(["hibernate"]).status();
    }
    #[cfg(target_os = "macos")]
    {
        warn!("Hibernate not directly supported on macOS");
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux", target_os = "macos")))]
    {
        warn!("Hibernate not supported on this platform");
    }
    Ok(())
}


#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;
    use odm_core::models::QueueFinishAction;

    fn queue(schedule: QueueSchedule, start_on_startup: bool) -> Queue {
        Queue::new(
            "night".into(),
            2,
            schedule,
            QueueFinishAction::None,
            start_on_startup,
        )
    }

    #[test]
    fn immediate_only_auto_starts_with_startup_flag() {
        let now = Utc.with_ymd_and_hms(2026, 12, 18, 2, 30, 0).unwrap();
        assert_eq!(
            schedule_trigger_key(&queue(QueueSchedule::Immediate, true), now).as_deref(),
            Some("startup")
        );
        assert_eq!(
            schedule_trigger_key(&queue(QueueSchedule::Immediate, false), now),
            None
        );
    }

    #[test]
    fn daily_fires_once_in_its_minute_and_again_next_day() {
        let q = queue(QueueSchedule::Daily { hour: 2, minute: 30 }, false);
        let due = Utc.with_ymd_and_hms(2026, 12, 18, 2, 30, 5).unwrap();
        let key = schedule_trigger_key(&q, due).unwrap();
        assert_eq!(key, "daily-202612180230");
        let next_minute = Utc.with_ymd_and_hms(2026, 12, 18, 2, 31, 0).unwrap();
        assert_eq!(schedule_trigger_key(&q, next_minute), None);
        let next_day = Utc.with_ymd_and_hms(2026, 12, 19, 2, 30, 0).unwrap();
        assert_ne!(schedule_trigger_key(&q, next_day).unwrap(), key);
    }

    #[test]
    fn once_fires_after_due_time_but_never_before() {
        let run_at = Utc.with_ymd_and_hms(2026, 12, 18, 5, 0, 0).unwrap();
        let q = queue(QueueSchedule::Once(run_at), false);
        let before = Utc.with_ymd_and_hms(2026, 12, 18, 4, 59, 59).unwrap();
        assert_eq!(schedule_trigger_key(&q, before), None);
        let after = Utc.with_ymd_and_hms(2026, 12, 18, 5, 0, 1).unwrap();
        assert_eq!(schedule_trigger_key(&q, after).as_deref(), Some("once"));
    }

    #[test]
    fn start_on_startup_also_fires_outside_daily_time() {
        let q = queue(QueueSchedule::Daily { hour: 2, minute: 30 }, true);
        let outside = Utc.with_ymd_and_hms(2026, 12, 18, 10, 0, 0).unwrap();
        assert_eq!(
            schedule_trigger_key(&q, outside).as_deref(),
            Some("startup")
        );
    }
}
