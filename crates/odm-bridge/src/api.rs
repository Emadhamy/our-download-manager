//! The bridge API — the functions Flutter calls through generated bindings.
//!
//! Conventions used here (so `flutter_rust_bridge_codegen` works directly on
//! this module):
//! * Plain types only in signatures (`String`, integers, `bool`, `Option`,
//!   `Vec`, DTO structs/enums from [`crate::dto`]).
//! * Errors implement `std::error::Error` via [`BridgeError`].
//! * Engine work runs on the bridge's own tokio runtime via
//!   [`crate::state::run_on_runtime_async`] — spawned and awaited through a
//!   oneshot channel, never `block_on` (FRB polls these futures on its own
//!   tokio executor, where blocking would panic).
//!
//! For live progress events, see the `subscribe_events` snippet in the crate
//! README — it uses the `StreamSink` type that code generation provides.

use std::sync::Arc;

use odm_core::models::{Queue, QueueItem};
use odm_debrid::{DebridClient, DebridService};
use odm_engine::{ChecksumAlgorithm, Engine};
use url::Url;

use crate::conv::finish_action_from_string;
use crate::dto::{
    BridgeDownload, BridgeDownloadOptions, BridgeError, BridgeEvent, BridgeProbeInfo, BridgeQueue,
    BridgeQueueItem, BridgeSchedule,
};
// `StreamSink` is defined by the code generator inside `frb_generated`
// (see the `frb_generated_stream_sink!` invocation at its top).
use crate::frb_generated::StreamSink;
use crate::state::{self, db, engine, run_on_runtime_async};

// ----------------------------------------------------------------------
// lifecycle
// ----------------------------------------------------------------------

/// Initialise the bridge (call once from Dart at startup).
///
/// `db_path` — SQLite file; `None` uses the default data directory.
/// `start_scheduler` — run the queue scheduler in the background.
pub fn bridge_init(
    db_path: Option<String>,
    start_scheduler: bool,
    config_path: Option<String>,
) -> Result<(), BridgeError> {
    state::init(db_path, start_scheduler, config_path)
}

/// The live configuration as JSON (theme, language, folder, proxy, …).
pub fn bridge_config_json() -> Result<String, BridgeError> {
    let engine = engine()?;
    serde_json::to_string(&engine.config_snapshot())
        .map_err(|e| BridgeError::new(format!("cannot serialize config: {e}")))
}

/// Apply a partial config patch (JSON object, e.g. `{"theme":"light"}`),
/// validate + persist it, and return the full updated config as JSON.
pub fn bridge_update_config(patch_json: String) -> Result<String, BridgeError> {
    let engine = engine()?;
    let current = engine.config_snapshot();
    let mut merged = serde_json::to_value(&current)
        .map_err(|e| BridgeError::new(format!("cannot serialize config: {e}")))?;
    let patch: serde_json::Value = serde_json::from_str(&patch_json)
        .map_err(|e| BridgeError::new(format!("invalid patch JSON: {e}")))?;
    match (&mut merged, patch) {
        (serde_json::Value::Object(base), serde_json::Value::Object(extra)) => {
            for (key, value) in extra {
                base.insert(key, value);
            }
        }
        _ => {
            return Err(BridgeError::new(
                "patch must be a JSON object of settings",
            ))
        }
    }
    let next: odm_core::models::AppConfig = serde_json::from_value(merged)
        .map_err(|e| BridgeError::new(format!("invalid config: {e}")))?;
    engine
        .update_config(next)
        .map_err(BridgeError::new)?;
    serde_json::to_string(&engine.config_snapshot())
        .map_err(|e| BridgeError::new(format!("cannot serialize config: {e}")))
}

/// Whether [`bridge_init`] succeeded.
pub fn bridge_is_initialized() -> bool {
    state::state().is_ok()
}

/// Stop the background queue scheduler (call on app shutdown).
pub fn bridge_stop_scheduler() {
    state::stop_scheduler();
}

pub fn bridge_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// The connection counts the UI should offer (4, 8, 16, 32).
/// Test a candidate proxy URL (e.g. `http://127.0.0.1:8080`) by fetching a
/// small page through it. Returns a status string like `HTTP 200`, or a
/// human-readable error the settings UI can show verbatim.
pub async fn bridge_test_proxy(url: String) -> Result<String, BridgeError> {
    let engine = engine()?;
    let target = "https://example.com";
    let result = run_on_runtime_async(async move {
        engine.test_proxy(&url, target).await
    })
    .await;
    match result {
        Ok(Ok(status)) => Ok(status),
        Ok(Err(e)) => Err(BridgeError::new(e.to_string())),
        Err(e) => Err(BridgeError::new(e.to_string())),
    }
}

pub fn bridge_connection_presets() -> Vec<u32> {
    odm_core::models::ConnectionPreset::ALL
        .iter()
        .map(|preset| preset.connections())
        .collect()
}

// ----------------------------------------------------------------------
// downloads
// ----------------------------------------------------------------------

/// Start a download. Returns the download id (UUID string).
///
/// The transfer runs in the background; poll [`bridge_get_download`] or use
/// the event stream (README) to follow progress.
pub async fn bridge_start_download(
    url: String,
    destination: String,
    options: BridgeDownloadOptions,
) -> Result<String, BridgeError> {
    let url = parse_user_url(&url)?;
    let destination = std::path::PathBuf::from(destination);
    if let Some(parent) = destination.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| BridgeError::new(format!("cannot create folder: {e}")))?;
        }
    }

    let engine = engine()?;
    Ok(run_on_runtime_async(async move {
        engine
            .start_download(url, destination, options.to_options())
            .await
    })
    .await??)
}

/// Pause an active download (the `.part` file is kept for resume).
pub async fn bridge_pause_download(id: String) -> Result<(), BridgeError> {
    let engine = engine()?;
    run_on_runtime_async(async move { engine.pause_download(&id).await })
        .await??;
    Ok(())
}

/// Resume a paused download.
pub async fn bridge_resume_download(id: String) -> Result<(), BridgeError> {
    let engine = engine()?;
    run_on_runtime_async(async move { engine.resume_download(&id).await })
        .await??;
    Ok(())
}

/// Cancel a download. The `.part` file stays so it can be resumed later.
pub async fn bridge_cancel_download(id: String) -> Result<(), BridgeError> {
    let engine = engine()?;
    run_on_runtime_async(async move { engine.cancel_download(&id).await })
        .await??;
    Ok(())
}

/// Stop (if active) and remove a download from the app. With `deleteFiles`
/// its partial files (or the finished file) are deleted from storage too.
pub async fn bridge_remove_download(id: String, delete_files: bool) -> Result<bool, BridgeError> {
    let engine = engine()?;
    let removed =
        run_on_runtime_async(async move { engine.remove_download(&id, delete_files).await })
            .await??;
    Ok(removed)
}
/// Delete orphan `.part.state` / `.part.state.tmp` sidecars in `dir` whose
/// `.part` file no longer exists. Returns the number of files removed.
pub async fn bridge_cleanup_orphan_states(dir: String) -> Result<u32, BridgeError> {
    Ok(odm_engine::cleanup_orphan_states(std::path::Path::new(&dir)))
}

/// Rename a download and move its file on disk (the finished file, or the
/// `.part` + `.part.state` pair for an unfinished one). Returns the new path.
pub async fn bridge_rename_download(id: String, name: String) -> Result<String, BridgeError> {
    let engine = engine()?;
    let path =
        run_on_runtime_async(async move { engine.rename_download(&id, &name).await }).await??;
    Ok(path)
}

/// Update the URL of an existing download (e.g. an expired signed link) and
/// continue from the same partial file.
pub async fn bridge_update_download_url(id: String, url: String) -> Result<(), BridgeError> {
    let url = parse_user_url(&url)?;
    let engine = engine()?;
    run_on_runtime_async(async move { engine.update_download_url(&id, url).await }).await??;
    Ok(())
}

/// Remove a finished download from the in-memory registry (files and database
/// rows are kept).
pub async fn bridge_forget_download(id: String) -> Result<bool, BridgeError> {
    let engine = engine()?;
    run_on_runtime_async(async move { engine.forget_download(&id).await }).await
}

/// All downloads known to the engine (active and finished).
pub async fn bridge_get_downloads() -> Result<Vec<BridgeDownload>, BridgeError> {
    let engine = engine()?;
    let ids = {
        let engine = Arc::clone(&engine);
        run_on_runtime_async(async move { engine.get_all_downloads().await }).await?
    };
    let mut result = Vec::new();
    for id in ids {
        if let Some(download) = bridge_get_download_inner(&engine, &id).await? {
            result.push(download);
        }
    }
    Ok(result)
}

/// One download by id, or `None` when unknown.
pub async fn bridge_get_download(id: String) -> Result<Option<BridgeDownload>, BridgeError> {
    let engine = engine()?;
    bridge_get_download_inner(&engine, &id).await
}

async fn bridge_get_download_inner(
    engine: &Arc<Engine>,
    id: &str,
) -> Result<Option<BridgeDownload>, BridgeError> {
    let engine = Arc::clone(engine);
    let id = id.to_string();
    let download =
        run_on_runtime_async(async move { engine.get_download(&id).await }).await?;
    Ok(download.as_ref().map(BridgeDownload::from_download))
}

/// Clean up pasted URLs before parsing: strip whitespace / zero-width / bidi
/// control characters (clipboards and RTL keyboards add them) and prepend
/// `https://` when the scheme was dropped (e.g. `example.com/file.zip`).
/// Mirrors `normalizeUrl` in the Flutter app (`lib/utils/url.dart`).
fn parse_user_url(raw: &str) -> Result<Url, BridgeError> {
    let cleaned: String = raw
        .chars()
        .filter(|c| {
            !c.is_whitespace()
                && !matches!(
                    c,
                    '\u{200B}'..='\u{200F}'
                        | '\u{202A}'..='\u{202E}'
                        | '\u{2066}'..='\u{2069}'
                        | '\u{FEFF}'
                )
        })
        .collect();
    if cleaned.is_empty() {
        return Err(BridgeError::new("invalid URL: الرابط فارغ"));
    }
    let candidate = match cleaned.find("://") {
        Some(_) => cleaned,
        None => {
            // Fix a single-slash typo: `https:/example.com` → `https://…`.
            let fixed = cleaned
                .strip_prefix("https:/")
                .map(|rest| format!("https://{rest}"))
                .or_else(|| {
                    cleaned
                        .strip_prefix("http:/")
                        .map(|rest| format!("http://{rest}"))
                });
            match fixed {
                Some(f) => f,
                None if looks_like_host(&cleaned) => format!("https://{cleaned}"),
                None => cleaned,
            }
        }
    };
    Url::parse(&candidate).map_err(|e| BridgeError::new(format!("invalid URL: {e}")))
}

/// Heuristic: `host.tld/...` looks like a URL missing its scheme.
fn looks_like_host(s: &str) -> bool {
    let host = s.split(['/', '?', '#']).next().unwrap_or("");
    !host.is_empty() && host.contains('.') && !host.starts_with('.')
}

/// Probe a URL without downloading (size, ranges, protocol, content type).
pub async fn bridge_probe(url: String) -> Result<BridgeProbeInfo, BridgeError> {
    let url = parse_user_url(&url)?;
    let scheme = url.scheme().to_string();
    let engine = engine()?;
    let info = run_on_runtime_async(async move { engine.probe(&url).await })
        .await??;

    let protocol = match scheme.as_str() {
        "ftp" => "FTP",
        "ftps" => "FTPS (AUTH TLS)",
        _ if info.use_http3 || info.supports_http3 => "HTTP/3 (QUIC)",
        _ if info.supports_http2 => "HTTP/2",
        _ => "HTTP/1.1",
    };

    Ok(BridgeProbeInfo {
        protocol: protocol.to_string(),
        size_bytes: info.content_length,
        supports_ranges: info.supports_ranges,
        content_type: info.content_type,
        supports_http3: info.supports_http3 || info.use_http3,
    })
}

// ----------------------------------------------------------------------
// queues
// ----------------------------------------------------------------------

/// Create a queue. Returns its numeric id.
///
/// `schedule` — [`BridgeSchedule`]; `finish_action` — one of `none`,
/// `shutdown`, `sleep`, `hibernate`, `exit_app`.
pub async fn bridge_queue_create(
    name: String,
    max_concurrent: u32,
    schedule: BridgeSchedule,
    finish_action: String,
    start_on_startup: bool,
) -> Result<i64, BridgeError> {
    let name = name.trim().to_string();
    if name.is_empty() {
        return Err(BridgeError::new("queue name must not be empty"));
    }
    if max_concurrent == 0 {
        return Err(BridgeError::new("max_concurrent must be at least 1"));
    }

    let schedule = schedule.to_queue_schedule()?;
    let finish_action = finish_action_from_string(&finish_action)?;

    let db = db()?;
    let queue = Queue::new(name, max_concurrent, schedule, finish_action, start_on_startup);
    Ok(db.insert_queue(&queue)?)
}

/// Add a download (by id) to a queue (by name or numeric id).
pub async fn bridge_queue_add(queue: String, download_id: String) -> Result<(), BridgeError> {
    let db = db()?;
    let queue = find_queue(&db, &queue)?;
    let id = parse_uuid(&download_id)?;

    if db.get_download(id)?.is_none() {
        return Err(BridgeError::new(format!(
            "download {download_id} not found — start it first"
        )));
    }

    let items = db.get_queue_items(queue.id)?;
    if items.iter().any(|item| item.download_id == id) {
        return Err(BridgeError::new("download is already in this queue"));
    }

    let position = items.len() as i32;
    db.insert_queue_item(&QueueItem::new(queue.id, id, position))?;
    Ok(())
}

/// Remove one download from a queue (the queue itself stays).
pub async fn bridge_queue_remove_item(queue: String, download_id: String) -> Result<(), BridgeError> {
    let db = db()?;
    let queue = find_queue(&db, &queue)?;
    let id = parse_uuid(&download_id)?;
    let items = db.get_queue_items(queue.id)?;
    let item = items
        .iter()
        .find(|item| item.download_id == id)
        .ok_or_else(|| BridgeError::new("download is not in this queue"))?;
    db.delete_queue_item(item.id)?;
    Ok(())
}

/// Delete a queue and its items.
pub async fn bridge_queue_remove(queue: String) -> Result<(), BridgeError> {
    let db = db()?;
    let queue = find_queue(&db, &queue)?;
    db.delete_queue(queue.id)?;
    Ok(())
}

/// All queues with their items (positions ordered).
pub async fn bridge_queue_list() -> Result<Vec<BridgeQueue>, BridgeError> {
    let db = db()?;
    let mut result = Vec::new();
    for queue in db.get_queues()? {
        let items = db
            .get_queue_items(queue.id)?
            .into_iter()
            .map(|item| {
                let record = db.get_download(item.download_id).ok().flatten();
                BridgeQueueItem {
                    id: item.id,
                    queue_id: item.queue_id,
                    download_id: item.download_id.to_string(),
                    position: item.position,
                    download_status: record
                        .as_ref()
                        .map(|download| download.status.as_str().to_string()),
                    file_name: record.as_ref().and_then(|download| {
                        download
                            .destination
                            .file_name()
                            .map(|name| name.to_string_lossy().into_owned())
                    }),
                }
            })
            .collect();
        result.push(BridgeQueue::from_queue(&queue, items));
    }
    Ok(result)
}

/// Start a queue right now (ignores its schedule), up to `max_concurrent`.
pub async fn bridge_queue_start(queue: String) -> Result<(), BridgeError> {
    let db = db()?;
    let queue = find_queue(&db, &queue)?;
    let engine = engine()?;
    run_on_runtime_async(async move {
        let scheduler = odm_engine::QueueScheduler::new(engine, db);
        scheduler.start_queue(&queue).await
    })
    .await??;
    Ok(())
}

/// Pause every download in a queue.
pub async fn bridge_queue_stop(queue: String) -> Result<(), BridgeError> {
    let db = db()?;
    let queue = find_queue(&db, &queue)?;
    let engine = engine()?;
    run_on_runtime_async(async move {
        let scheduler = odm_engine::QueueScheduler::new(engine, db);
        scheduler.stop_queue(queue.id).await
    })
    .await??;
    Ok(())
}

fn find_queue(db: &odm_db::Database, name_or_id: &str) -> Result<Queue, BridgeError> {
    let queues = db.get_queues()?;
    let trimmed = name_or_id.trim();
    if let Ok(id) = trimmed.parse::<i64>() {
        if let Some(queue) = queues.iter().find(|queue| queue.id == id) {
            return Ok(queue.clone());
        }
    }
    let wanted = trimmed.to_ascii_lowercase();
    queues
        .into_iter()
        .find(|queue| queue.name.to_ascii_lowercase() == wanted)
        .ok_or_else(|| BridgeError::new(format!("queue '{name_or_id}' not found")))
}

fn parse_uuid(value: &str) -> Result<uuid::Uuid, BridgeError> {
    uuid::Uuid::parse_str(value.trim())
        .map_err(|_| BridgeError::new(format!("'{value}' is not a valid download id")))
}

// ----------------------------------------------------------------------
// encryption
// ----------------------------------------------------------------------

const SALT_SETTING_KEY: &str = "encryption.salt";
const VERIFIER_SETTING_KEY: &str = "encryption.verifier";

/// Set (or change) the app encryption password. The salt and a verifier are
/// stored in the database; the password itself never touches disk.
pub fn bridge_password_set(password: String) -> Result<(), BridgeError> {
    if password.is_empty() {
        return Err(BridgeError::new("password must not be empty"));
    }
    let db = db()?;

    let mut probe = odm_engine::FileEncryptor::new();
    let salt = probe.set_password(&password)?;
    let verifier = odm_engine::FileEncryptor::hash_password(&password)?;

    db.set_setting(SALT_SETTING_KEY, &hex_encode(&salt))?;
    db.set_setting(VERIFIER_SETTING_KEY, &verifier)?;
    Ok(())
}

/// Check whether `password` matches the stored one.
pub fn bridge_password_check(password: String) -> Result<bool, BridgeError> {
    let db = db()?;
    let verifier = db
        .get_setting(VERIFIER_SETTING_KEY)?
        .ok_or_else(|| BridgeError::new("no encryption password set yet"))?;
    Ok(odm_engine::FileEncryptor::verify_password_hash(&password, &verifier).is_ok())
}

/// Whether an encryption password is configured.
pub fn bridge_password_configured() -> Result<bool, BridgeError> {
    let db = db()?;
    Ok(db.get_setting(SALT_SETTING_KEY)?.is_some())
}

/// Encrypt a file (AES-256). Returns the output path.
///
/// `output` — destination path; `None` appends `.enc` to the input name.
/// `remove_original` — delete the plaintext file after encrypting.
pub fn bridge_encrypt_file(
    path: String,
    password: String,
    output: Option<String>,
    remove_original: bool,
) -> Result<String, BridgeError> {
    let encryptor = unlocked_encryptor(&password)?;
    let source = std::path::PathBuf::from(&path);
    if !source.is_file() {
        return Err(BridgeError::new(format!("{path} is not a file")));
    }
    let target = match output {
        Some(path) => std::path::PathBuf::from(path),
        None => {
            let mut name = source.as_os_str().to_os_string();
            name.push(".enc");
            name.into()
        }
    };
    if let Some(parent) = target.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| BridgeError::new(format!("cannot create folder: {e}")))?;
        }
    }
    encryptor.encrypt_file(source.as_path(), Some(target.as_path()), remove_original)?;
    Ok(target.to_string_lossy().into_owned())
}

/// Decrypt a file encrypted by [`bridge_encrypt_file`]. Returns the output
/// path.
pub fn bridge_decrypt_file(
    path: String,
    password: String,
    output: Option<String>,
    remove_encrypted: bool,
) -> Result<String, BridgeError> {
    let encryptor = unlocked_encryptor(&password)?;
    let source = std::path::PathBuf::from(&path);
    if !source.is_file() {
        return Err(BridgeError::new(format!("{path} is not a file")));
    }
    let target = match output {
        Some(path) => std::path::PathBuf::from(path),
        None => {
            let name = source
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_else(|| "download".to_string());
            let stripped = name.strip_suffix(".enc").unwrap_or(&name);
            source.with_file_name(stripped)
        }
    };
    if let Some(parent) = target.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| BridgeError::new(format!("cannot create folder: {e}")))?;
        }
    }
    encryptor.decrypt_file(source.as_path(), Some(target.as_path()), remove_encrypted)?;
    Ok(target.to_string_lossy().into_owned())
}

fn unlocked_encryptor(password: &str) -> Result<odm_engine::FileEncryptor, BridgeError> {
    if password.is_empty() {
        return Err(BridgeError::new("password must not be empty"));
    }
    let db = db()?;
    let salt_stored = db
        .get_setting(SALT_SETTING_KEY)?
        .ok_or_else(|| BridgeError::new("no encryption password set yet"))?;
    let verifier = db
        .get_setting(VERIFIER_SETTING_KEY)?
        .ok_or_else(|| BridgeError::new("no encryption password set yet"))?;

    let salt = hex_decode_16(&salt_stored)?;
    odm_engine::FileEncryptor::verify_password_hash(password, &verifier)
        .map_err(|_| BridgeError::new("wrong password"))?;

    let mut encryptor = odm_engine::FileEncryptor::new();
    encryptor.unlock(password, &salt)?;
    Ok(encryptor)
}

fn hex_encode(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn hex_decode_16(value: &str) -> Result<[u8; 16], BridgeError> {
    if value.len() != 32 {
        return Err(BridgeError::new("stored encryption salt is corrupt"));
    }
    let mut out = [0u8; 16];
    for (index, chunk) in value.as_bytes().chunks(2).enumerate() {
        let hex = std::str::from_utf8(chunk)
            .map_err(|_| BridgeError::new("stored salt is not valid UTF-8"))?;
        out[index] = u8::from_str_radix(hex, 16)
            .map_err(|_| BridgeError::new("stored salt is not hexadecimal"))?;
    }
    Ok(out)
}

// ----------------------------------------------------------------------
// helpers exposed for the UI
// ----------------------------------------------------------------------

// ----------------------------------------------------------------------
// live events
// ----------------------------------------------------------------------

/// Live event stream for one download.
///
/// On the Dart side this becomes `Stream<BridgeEvent>` (the sink parameter
/// is hidden by the generator). The function returns immediately; a
/// background thread forwards engine events — progress, retries,
/// completion, failure, cancellation — until the download reaches a
/// terminal state, the Dart stream is cancelled (sending then fails) or
/// the broadcast lags.
///
/// Subscribe right after [`bridge_start_download`]; events sent before
/// subscribing are not replayed (poll [`bridge_get_download`] for the
/// current snapshot).
pub fn bridge_subscribe_events(id: String, sink: StreamSink<BridgeEvent>) {
    let engine = match engine() {
        Ok(engine) => engine,
        Err(_) => return, // engine not initialised — stream simply stays empty
    };

    std::thread::spawn(move || {
        // A fresh std::thread has no tokio context, so blocking on the
        // bridge runtime here is safe (unlike inside FRB async fns).
        let _ = state::run_blocking(async move {
            let Some(mut events) = engine.subscribe_events(&id).await else {
                return;
            };
            loop {
                match events.recv().await {
                    Ok(event) => {
                        let mapped = BridgeEvent::from_engine_event(event);
                        let terminal = matches!(
                            mapped,
                            BridgeEvent::Completed { .. }
                                | BridgeEvent::Failed { .. }
                                | BridgeEvent::Cancelled { .. }
                        );
                        // `add` fails once the Dart side cancels the stream.
                        if sink.add(mapped).is_err() {
                            break;
                        }
                        if terminal {
                            break;
                        }
                    }
                    // Skipped events are fine for progress purposes.
                    Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                }
            }
        });
    });
}

/// Validate a `ALGO:HEX` checksum string the same way the CLI does.
pub fn bridge_checksum_valid(value: &str) -> bool {
    let Some((algorithm, expected)) = value.split_once(':') else {
        return false;
    };
    if ChecksumAlgorithm::parse(algorithm.trim()).is_err() {
        return false;
    }
    let hex = expected
        .trim()
        .strip_prefix("0x")
        .or_else(|| expected.trim().strip_prefix("0X"))
        .unwrap_or(expected.trim());
    !hex.is_empty() && hex.chars().all(|c| c.is_ascii_hexdigit())
}

/// Turn a file-hoster link into a direct download link through a debrid
/// service (realdebrid, alldebrid, premiumize, torbox, megadebrid).
///
/// Returns a JSON object: `{"url": "...", "filename": … | null,
/// "filesize": bytes | null}`. The API key is only used for this call and
/// is never stored by the bridge.
pub async fn bridge_debrid_unrestrict(
    service: String,
    api_key: String,
    link: String,
) -> Result<String, BridgeError> {
    let parsed: DebridService = service
        .parse()
        .map_err(|e: odm_debrid::DebridError| BridgeError::new(e.to_string()))?;
    let result = run_on_runtime_async(async move {
        DebridClient::new().unrestrict(parsed, &api_key, &link).await
    })
    .await?
    .map_err(|e| BridgeError::new(e.to_string()))?;
    serde_json::to_string(&serde_json::json!({
        "url": result.url,
        "filename": result.filename,
        "filesize": result.filesize,
    }))
    .map_err(|e| BridgeError::new(format!("cannot serialize debrid result: {e}")))
}

/// Re-exported so the UI can offer the same category list as the CLI.
pub fn bridge_categories() -> Vec<String> {
    [
        "general",
        "compressed",
        "documents",
        "music",
        "programs",
        "video",
        "torrents",
    ]
    .iter()
    .map(|name| name.to_string())
    .collect()
}

// ----------------------------------------------------------------------
// history & recommendations (feature 11)
// ----------------------------------------------------------------------

/// Completed-download history, newest first, as a JSON array.
///
/// The engine records one row whenever a download finishes, so this stays
/// correct even across app restarts. Returning JSON (instead of generated
/// DTOs) keeps the bridge surface small for this read-only screen.
pub fn bridge_history_json(limit: Option<u32>) -> Result<String, BridgeError> {
    let db = db()?;
    let history = db
        .get_history(limit)
        .map_err(|e| BridgeError::new(format!("cannot read history: {e}")))?;
    serde_json::to_string(&history)
        .map_err(|e| BridgeError::new(format!("cannot encode history: {e}")))
}

/// Local "smart recommendations" derived from download history, as a JSON
/// array. Purely local — no network access — so the screen works offline.
pub fn bridge_recommendations_json() -> Result<String, BridgeError> {
    let engine = engine()?;
    let recommendations = engine
        .recommendations()
        .map_err(|e| BridgeError::new(format!("cannot build recommendations: {e}")))?;
    serde_json::to_string(&recommendations)
        .map_err(|e| BridgeError::new(format!("cannot encode recommendations: {e}")))
}


#[cfg(test)]
mod url_tests {
    use super::parse_user_url;

    #[test]
    fn keeps_normal_urls() {
        let u = parse_user_url("https://example.com/a.zip").unwrap();
        assert_eq!(u.as_str(), "https://example.com/a.zip");
    }

    #[test]
    fn adds_missing_scheme() {
        let u = parse_user_url("example.com/files/10Mb.dat").unwrap();
        assert_eq!(u.as_str(), "https://example.com/files/10Mb.dat");
    }

    #[test]
    fn strips_bidi_and_whitespace() {
        // What an RTL keyboard / clipboard paste can produce.
        let u = parse_user_url(" \u{200F}https://example.com/file.zip\u{200E}\n").unwrap();
        assert_eq!(u.as_str(), "https://example.com/file.zip");
    }

    #[test]
    fn fixes_single_slash_typo() {
        let u = parse_user_url("https:/example.com/file.zip").unwrap();
        assert_eq!(u.as_str(), "https://example.com/file.zip");
    }

    #[test]
    fn rejects_empty_and_garbage() {
        assert!(parse_user_url("   ").is_err());
        assert!(parse_user_url("not a url").is_err());
    }
}
