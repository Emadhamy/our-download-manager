//! Process-wide state shared by every bridge call: the tokio runtime, the
//! download engine, its database and the queue scheduler.
//!
//! Flutter calls [`crate::api::bridge_init`] once at startup; every other
//! bridge function reads from [`state`].

use std::path::PathBuf;
use std::sync::{Arc, OnceLock};

use odm_db::Database;
use odm_engine::{Engine, QueueScheduler};

use crate::dto::BridgeError;

/// The shared state. Fields are private; access through [`state`],
/// [`engine`], [`db`] and [`run_on_runtime_async`].
pub struct BridgeState {
    runtime: tokio::runtime::Runtime,
    engine: Arc<Engine>,
    db: Arc<Database>,
    scheduler: Option<Arc<QueueScheduler>>,
}

static STATE: OnceLock<Result<BridgeState, BridgeError>> = OnceLock::new();

/// Initialise the bridge. Safe to call more than once — later calls are
/// ignored (the first initialisation wins).
///
/// * `db_path` — SQLite file. `None` uses the default data directory
///   (`<data dir>/our-download-manager/downloads.db`), the same file the CLI
///   uses.
/// * `start_scheduler` — spawn the queue scheduler in the background so
///   scheduled queues run without further calls.
pub fn init(
    db_path: Option<String>,
    start_scheduler: bool,
    config_path: Option<String>,
) -> Result<(), BridgeError> {
    let result = STATE.get_or_init(|| build(db_path, start_scheduler, config_path));
    result
        .as_ref()
        .map(|_| ())
        .map_err(|error| BridgeError::new(error.message.clone()))
}

fn build(
    db_path: Option<String>,
    start_scheduler: bool,
    config_path: Option<String>,
) -> Result<BridgeState, BridgeError> {
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .map_err(|e| BridgeError::new(format!("cannot build tokio runtime: {e}")))?;

    let path = match db_path {
        Some(path) if !path.trim().is_empty() => PathBuf::from(path),
        _ => default_db_path(),
    };
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| BridgeError::new(format!("cannot create {}: {e}", path.display())))?;
        }
    }

    let engine = Arc::new(Engine::new(Some(
        Database::open(&path)
            .map_err(|e| BridgeError::new(format!("cannot open {}: {e}", path.display())))?,
    )));
    // Explicit config file (Android has no `dirs::config_dir()`): load it and
    // keep saving settings there.
    if let Some(cfg) = config_path {
        if !cfg.trim().is_empty() {
            let cfg_path = PathBuf::from(cfg);
            if let Some(parent) = cfg_path.parent() {
                if !parent.as_os_str().is_empty() {
                    std::fs::create_dir_all(parent)
                        .map_err(|e| BridgeError::new(format!("cannot create config dir: {e}")))?;
                }
            }
            engine.set_config_path(cfg_path);
        }
    }
    let db = engine
        .db()
        .ok_or_else(|| BridgeError::new("engine lost its database handle"))?;

    let scheduler = if start_scheduler {
        let scheduler = Arc::new(QueueScheduler::new(Arc::clone(&engine), Arc::clone(&db)));
        let task_scheduler = Arc::clone(&scheduler);
        runtime.spawn(async move { task_scheduler.run().await });
        Some(scheduler)
    } else {
        None
    };

    Ok(BridgeState {
        runtime,
        engine,
        db,
        scheduler,
    })
}

fn default_db_path() -> PathBuf {
    dirs::data_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join("our-download-manager")
        .join("downloads.db")
}

/// The shared state, initialising lazily with defaults when [`init`] was
/// never called (handy for tests and simple embedders).
pub fn state() -> Result<&'static BridgeState, BridgeError> {
    if STATE.get().is_none() {
        init(None, false, None)?;
    }
    match STATE.get() {
        Some(Ok(state)) => Ok(state),
        Some(Err(error)) => Err(BridgeError::new(error.message.clone())),
        None => Err(BridgeError::new("bridge not initialised")),
    }
}

pub fn engine() -> Result<Arc<Engine>, BridgeError> {
    Ok(Arc::clone(&state()?.engine))
}

pub fn db() -> Result<Arc<Database>, BridgeError> {
    Ok(Arc::clone(&state()?.db))
}

/// Run a future on the bridge's tokio runtime **without blocking**.
///
/// FRB polls async bridge functions on its own tokio executor, so
/// `Runtime::block_on` would panic ("cannot start a runtime from within a
/// runtime"). Instead the work is spawned on the bridge runtime and awaited
/// through its `JoinHandle` — fully async, UI-thread safe.
///
/// Using the `JoinHandle` (instead of a bare oneshot) lets us surface a task
/// **panic** with its real message: a panicking task otherwise just drops the
/// channel and every caller saw the useless "channel closed".
pub async fn run_on_runtime_async<T, F>(future: F) -> Result<T, BridgeError>
where
    F: std::future::Future<Output = T> + Send + 'static,
    T: Send + 'static,
{
    let handle = state()?.runtime.spawn(future);
    match handle.await {
        Ok(value) => Ok(value),
        Err(join_err) => {
            if join_err.is_panic() {
                let payload = join_err.into_panic();
                let message = if let Some(s) = payload.downcast_ref::<&str>() {
                    (*s).to_string()
                } else if let Some(s) = payload.downcast_ref::<String>() {
                    s.clone()
                } else {
                    "unknown panic".to_string()
                };
                Err(BridgeError::new(format!("engine panicked: {message}")))
            } else {
                Err(BridgeError::new(format!(
                    "bridge runtime task failed: {join_err}"
                )))
            }
        }
    }
}

/// Run a future on the bridge's tokio runtime, **blocking the caller**.
///
/// Only call this from a plain thread with no tokio context (e.g. a
/// `std::thread::spawn` closure, as [`crate::api::bridge_subscribe_events`]
/// does). Calling it from an async bridge function would panic — use
/// [`run_on_runtime_async`] there.
pub fn run_blocking<T, F>(future: F) -> Result<T, BridgeError>
where
    F: std::future::Future<Output = T>,
{
    Ok(state()?.runtime.block_on(future))
}

/// Stop the queue scheduler (no-op when it was never started).
pub fn stop_scheduler() {
    if let Some(Ok(state)) = STATE.get() {
        if let Some(scheduler) = &state.scheduler {
            scheduler.stop();
        }
    }
}
