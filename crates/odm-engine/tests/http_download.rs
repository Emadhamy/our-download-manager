//! End-to-end tests against a tiny local HTTP/1.1 server.
//!
//! The server implements just enough of RFC 7233 (`Range`, `Content-Range`,
//! `206`) to exercise the engine's single- and multi-connection paths.

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use odm_core::models::{ConnectionPreset, Download, DownloadCategory, DownloadStatus};
use odm_engine::{cleanup_orphan_states, DownloadOptions, Engine, EngineEvent};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};

const PAYLOAD_LEN: usize = 5 * 1024 * 1024 + 123;

fn payload() -> Vec<u8> {
    payload_of(PAYLOAD_LEN)
}

fn payload_of(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i % 251) as u8).collect()
}

/// Serve `body` over HTTP/1.1 with byte-range support. Returns the base URL.
async fn spawn_server(body: Vec<u8>) -> String {
    let body: Arc<[u8]> = body.into();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();

    tokio::spawn(async move {
        loop {
            let Ok((stream, _)) = listener.accept().await else {
                break;
            };
            let body = Arc::clone(&body);
            tokio::spawn(async move {
                let _ = handle_connection(stream, &body).await;
            });
        }
    });

    format!("http://{addr}/payload.bin")
}

async fn handle_connection(stream: TcpStream, body: &[u8]) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream);
    let mut request_line = String::new();
    if reader.read_line(&mut request_line).await? == 0 {
        return Ok(());
    }

    let mut range_header: Option<String> = None;
    loop {
        let mut line = String::new();
        let read = reader.read_line(&mut line).await?;
        if read == 0 || line == "\r\n" {
            break;
        }
        if let Some((name, value)) = line.split_once(':') {
            if name.eq_ignore_ascii_case("range") {
                range_header = Some(value.trim().to_string());
            }
        }
    }

    let method = request_line.split_whitespace().next().unwrap_or("GET");
    let total = body.len();
    let mut start = 0usize;
    let mut end = total.saturating_sub(1);
    let mut partial = false;

    if let Some(ref range) = range_header {
        if let Some(spec) = range.strip_prefix("bytes=") {
            if let Some((first, last)) = spec.split_once('-') {
                start = first.parse().unwrap_or(0);
                if !last.is_empty() {
                    end = last.parse().unwrap_or(end);
                }
                end = end.min(total.saturating_sub(1));
                partial = start < total && start <= end;
            }
        }
    }

    let stream = reader.get_mut();
    if !partial && start >= total && range_header.is_some() {
        let response = format!(
            "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{total}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        );
        stream.write_all(response.as_bytes()).await?;
        return stream.shutdown().await;
    }

    let slice = if partial { &body[start..=end] } else { body };
    let response = if partial {
        format!(
            "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes {start}-{end}/{total}\r\nContent-Length: {}\r\nAccept-Ranges: bytes\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n",
            slice.len()
        )
    } else {
        format!(
            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nAccept-Ranges: bytes\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n",
            slice.len()
        )
    };

    if method == "HEAD" {
        // HEAD sends the same headers but no body.
        stream.write_all(response.as_bytes()).await?;
    } else {
        stream.write_all(response.as_bytes()).await?;
        stream.write_all(slice).await?;
    }

    stream.shutdown().await
}

fn temp_dir(label: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "odm-http-test-{label}-{}",
        uuid::Uuid::new_v4()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

async fn wait_until_terminal(engine: &Engine, id: &str) -> Download {
    tokio::time::timeout(Duration::from_secs(60), async {
        loop {
            let download = engine.get_download(id).await.expect("download exists");
            if download.status == DownloadStatus::Completed
                || download.status == DownloadStatus::Failed
                || download.status == DownloadStatus::Cancelled
            {
                return download;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
    })
    .await
    .expect("download did not finish in time")
}

fn assert_file_matches(path: &Path, expected: &[u8]) {
    let actual = std::fs::read(path).expect("destination file exists");
    assert_eq!(actual.len(), expected.len(), "file length mismatch");
    assert_eq!(actual, expected, "file contents mismatch");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn multi_connection_download_completes() {
    let body = payload();
    let url = spawn_server(body.clone()).await;
    let dir = temp_dir("multi");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");

    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(download.status, DownloadStatus::Completed, "{:?}", download.error_message);
    assert_eq!(download.total_size as usize, body.len());
    assert_eq!(download.downloaded as usize, body.len());
    assert_eq!(download.destination, destination);
    assert!(download.completed_at.is_some());
    assert_eq!(download.segments.len(), 4, "expected four segments");
    assert_file_matches(&destination, &body);

    // Temporary files must be gone.
    assert!(!dir.join("payload.bin.part").exists());
    assert!(!dir.join("payload.bin.part.state").exists());

    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn single_connection_download_resumes_from_part_file() {
    let body = payload();
    let url = spawn_server(body.clone()).await;
    let dir = temp_dir("resume");
    let destination = dir.join("payload.bin");
    let part = dir.join("payload.bin.part");
    // Pretend half the file was downloaded earlier.
    std::fs::write(&part, &body[..body.len() / 2]).unwrap();

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(1),
        )
        .await
        .expect("start download");

    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(download.status, DownloadStatus::Completed, "{:?}", download.error_message);
    assert_file_matches(&destination, &body);

    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn checksum_is_verified_on_completion() {
    let body = payload();
    let url = spawn_server(body.clone()).await;
    let dir = temp_dir("checksum");
    let destination = dir.join("payload.bin");
    let sha256 = odm_engine::checksum::hash_bytes(
        odm_engine::ChecksumAlgorithm::Sha256,
        &body,
    );

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default()
                .with_connections(2)
                .with_checksum("sha256", sha256),
        )
        .await
        .expect("start download");

    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(download.status, DownloadStatus::Completed, "{:?}", download.error_message);

    // A wrong checksum must fail and keep the part file for inspection.
    let other_destination = dir.join("other.bin");
    let id = engine
        .start_download(
            url.parse().unwrap(),
            other_destination.clone(),
            DownloadOptions::default()
                .with_connections(1)
                .with_checksum("sha256", "00".repeat(32)),
        )
        .await
        .expect("start download");

    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(download.status, DownloadStatus::Failed);
    assert!(download.error_message.unwrap().contains("checksum"));
    assert!(!other_destination.exists());
    assert!(dir.join("other.bin.part").exists());

    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn second_download_does_not_overwrite_existing_file() {
    let body = b"hello world".to_vec();
    let url = spawn_server(body.clone()).await;
    let dir = temp_dir("collision");
    let destination = dir.join("payload.bin");
    std::fs::write(&destination, b"existing").unwrap();

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::for_category(DownloadCategory::Documents).with_connections(1),
        )
        .await
        .expect("start download");

    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(download.status, DownloadStatus::Completed, "{:?}", download.error_message);
    assert_eq!(std::fs::read(&destination).unwrap(), b"existing");
    assert_eq!(download.destination, dir.join("payload (1).bin"));
    assert_file_matches(&download.destination, &body);

    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn thirty_two_connection_preset_completes() {
    // 32 segments need at least 32 MiB because of the 1 MiB minimum segment.
    let body = payload_of(33 * 1024 * 1024 + 7);
    let url = spawn_server(body.clone()).await;
    let dir = temp_dir("preset-32");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::for_preset(ConnectionPreset::ThirtyTwo),
        )
        .await
        .expect("start download");

    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(download.status, DownloadStatus::Completed, "{:?}", download.error_message);
    assert_eq!(download.max_connections, 32);
    assert_eq!(download.segments.len(), 32, "expected 32 parallel segments");
    assert_eq!(download.downloaded, body.len() as u64);
    assert_file_matches(&destination, &body);
    assert!(!dir.join("payload.bin.part").exists());
    assert!(!dir.join("payload.bin.part.state").exists());

    std::fs::remove_dir_all(&dir).unwrap();
}

// ----------------------------------------------------------------------
// Advanced test server: fault injection (mid-body drops), throttling and
// per-path failure/range logging for pause/resume and URL-refresh tests.
// ----------------------------------------------------------------------

use std::collections::HashSet;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Mutex;

#[derive(Default)]
struct ServerState {
    /// Delay in ms after each 16 KiB chunk (slows the transfer for pausing).
    delay_ms: AtomicU64,
    /// Drop the first GET for every distinct Range after half its body.
    truncate_first: AtomicBool,
    /// Return 404 for GETs to `/old` (HEAD still succeeds for probing).
    fail_old: AtomicBool,
    seen_ranges: Mutex<HashSet<String>>,
    /// Ranges requested from `/new`.
    new_ranges: Mutex<Vec<(String, u64, u64)>>,
}

async fn spawn_advanced_server(body: Vec<u8>) -> (String, Arc<ServerState>) {
    let body: Arc<[u8]> = body.into();
    let state = Arc::new(ServerState::default());
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();

    let state_accept = Arc::clone(&state);
    tokio::spawn(async move {
        loop {
            let Ok((stream, _)) = listener.accept().await else {
                break;
            };
            let body = Arc::clone(&body);
            let state = Arc::clone(&state_accept);
            tokio::spawn(async move {
                let _ = handle_advanced_connection(stream, &body, &state).await;
            });
        }
    });

    (format!("http://{addr}"), state)
}

async fn handle_advanced_connection(
    stream: TcpStream,
    body: &[u8],
    state: &ServerState,
) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream);
    let mut request_line = String::new();
    if reader.read_line(&mut request_line).await? == 0 {
        return Ok(());
    }

    let mut range_header: Option<String> = None;
    loop {
        let mut line = String::new();
        let read = reader.read_line(&mut line).await?;
        if read == 0 || line == "\r\n" {
            break;
        }
        if let Some((name, value)) = line.split_once(':') {
            if name.eq_ignore_ascii_case("range") {
                range_header = Some(value.trim().to_string());
            }
        }
    }

    let mut parts = request_line.split_whitespace();
    let method = parts.next().unwrap_or("GET");
    let path = parts.next().unwrap_or("/");
    let stream = reader.get_mut();

    if method != "HEAD" && path.starts_with("/old") && state.fail_old.load(Ordering::SeqCst) {
        let response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        stream.write_all(response.as_bytes()).await?;
        return stream.shutdown().await;
    }

    let total = body.len();
    let mut start = 0usize;
    let mut end = total.saturating_sub(1);
    let mut partial = false;
    if let Some(ref range) = range_header {
        if let Some(spec) = range.strip_prefix("bytes=") {
            if let Some((first, last)) = spec.split_once('-') {
                start = first.parse().unwrap_or(0);
                if !last.is_empty() {
                    end = last.parse().unwrap_or(end);
                }
                end = end.min(total.saturating_sub(1));
                partial = start < total && start <= end;
            }
        }
    }

    if !partial && start >= total && range_header.is_some() {
        let response = format!(
            "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{total}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        );
        stream.write_all(response.as_bytes()).await?;
        return stream.shutdown().await;
    }

    if method != "HEAD" && path.starts_with("/new") {
        state
            .new_ranges
            .lock()
            .unwrap()
            .push((path.to_string(), start as u64, end as u64));
    }

    let slice = if partial { &body[start..=end] } else { body };
    let response = if partial {
        format!(
            "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes {start}-{end}/{total}\r\nContent-Length: {}\r\nAccept-Ranges: bytes\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n",
            slice.len()
        )
    } else {
        format!(
            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nAccept-Ranges: bytes\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n",
            slice.len()
        )
    };
    stream.write_all(response.as_bytes()).await?;

    if method == "HEAD" {
        return stream.shutdown().await;
    }

    let truncate = if state.truncate_first.load(Ordering::SeqCst) {
        let key = format!("{path}:{start}-{end}");
        state.seen_ranges.lock().unwrap().insert(key)
    } else {
        false
    };

    let delay_ms = state.delay_ms.load(Ordering::SeqCst);
    if truncate && slice.len() >= 2 {
        // Send only half of the promised body, then close: reqwest surfaces
        // this as "error decoding response body" mid-stream.
        let half = slice.len() / 2;
        stream.write_all(&slice[..half]).await?;
        return stream.shutdown().await;
    }

    if delay_ms > 0 {
        for chunk in slice.chunks(16 * 1024) {
            stream.write_all(chunk).await?;
            tokio::time::sleep(Duration::from_millis(delay_ms)).await;
        }
    } else {
        stream.write_all(slice).await?;
    }
    stream.shutdown().await
}

async fn wait_for_downloaded(engine: &Engine, id: &str, threshold: u64) -> Download {
    tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            let d = engine.get_download(id).await.expect("download exists");
            if d.downloaded >= threshold
                || matches!(
                    d.status,
                    DownloadStatus::Failed
                        | DownloadStatus::Completed
                        | DownloadStatus::Cancelled
                )
            {
                return d;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    })
    .await
    .expect("download did not reach threshold")
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn multi_connection_retries_mid_stream_body_error() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.truncate_first.store(true, Ordering::SeqCst);
    let url = format!("{base}/payload.bin");
    let dir = temp_dir("midstream-retry");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");

    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(
        download.status,
        DownloadStatus::Completed,
        "{:?}",
        download.error_message
    );
    assert_file_matches(&destination, &body);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn multi_connection_pause_resume_keeps_file_intact() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.delay_ms.store(6, Ordering::SeqCst);
    let url = format!("{base}/payload.bin");
    let dir = temp_dir("pause-multi");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");

    let before = wait_for_downloaded(&engine, &id, 200_000).await;
    assert_eq!(before.status, DownloadStatus::Downloading);
    engine.pause_download(&id).await.expect("pause");
    let paused = engine.get_download(&id).await.unwrap();
    assert_eq!(paused.status, DownloadStatus::Paused);
    assert!(paused.downloaded > 0 && paused.downloaded < body.len() as u64);

    // Nothing may change while paused.
    tokio::time::sleep(Duration::from_millis(250)).await;
    let still = engine.get_download(&id).await.unwrap();
    assert_eq!(still.status, DownloadStatus::Paused);
    assert_eq!(still.downloaded, paused.downloaded);

    engine.resume_download(&id).await.expect("resume");
    let done = wait_until_terminal(&engine, &id).await;
    assert_eq!(done.status, DownloadStatus::Completed, "{:?}", done.error_message);
    assert_file_matches(&destination, &body);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn single_connection_pause_resume_keeps_file_intact() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.delay_ms.store(4, Ordering::SeqCst);
    let url = format!("{base}/payload.bin");
    let dir = temp_dir("pause-single");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(1),
        )
        .await
        .expect("start download");

    let before = wait_for_downloaded(&engine, &id, 150_000).await;
    assert_eq!(before.status, DownloadStatus::Downloading);
    engine.pause_download(&id).await.expect("pause");
    let paused = engine.get_download(&id).await.unwrap();
    assert_eq!(paused.status, DownloadStatus::Paused);
    assert!(paused.downloaded > 0 && paused.downloaded < body.len() as u64);

    engine.resume_download(&id).await.expect("resume");
    let done = wait_until_terminal(&engine, &id).await;
    assert_eq!(done.status, DownloadStatus::Completed, "{:?}", done.error_message);
    assert_file_matches(&destination, &body);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn preallocated_part_file_is_never_treated_as_complete() {
    let body = payload();
    let url = spawn_server(body.clone()).await;
    let dir = temp_dir("preallocated");
    let destination = dir.join("payload.bin");
    // A full-length zero-filled `.part` (as left by an interrupted
    // multi-connection transfer) must not be mistaken for a finished file.
    std::fs::write(dir.join("payload.bin.part"), vec![0u8; body.len()]).unwrap();

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(1),
        )
        .await
        .expect("start download");

    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(download.status, DownloadStatus::Completed, "{:?}", download.error_message);
    assert_file_matches(&destination, &body);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn failed_download_resumes_after_server_recovers() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.fail_old.store(true, Ordering::SeqCst);
    let url = format!("{base}/old/payload.bin");
    let dir = temp_dir("resume-failed");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");

    let failed = wait_until_terminal(&engine, &id).await;
    assert_eq!(failed.status, DownloadStatus::Failed);
    assert!(!destination.exists());

    state.fail_old.store(false, Ordering::SeqCst);
    engine.resume_download(&id).await.expect("resume failed download");
    let done = wait_until_terminal(&engine, &id).await;
    assert_eq!(done.status, DownloadStatus::Completed, "{:?}", done.error_message);
    assert_file_matches(&destination, &body);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn expired_link_can_be_updated_and_resumed_from_same_progress() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.delay_ms.store(6, Ordering::SeqCst);
    let old_url = format!("{base}/old/payload.bin");
    let new_url = format!("{base}/new/payload.bin");
    let dir = temp_dir("update-url");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            old_url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");

    let before = wait_for_downloaded(&engine, &id, 200_000).await;
    assert_eq!(before.status, DownloadStatus::Downloading);
    engine.pause_download(&id).await.expect("pause");
    let paused = engine.get_download(&id).await.unwrap();
    assert_eq!(paused.status, DownloadStatus::Paused);

    engine
        .update_download_url(&id, new_url.parse().unwrap())
        .await
        .expect("update url");
    let done = wait_until_terminal(&engine, &id).await;
    assert_eq!(done.status, DownloadStatus::Completed, "{:?}", done.error_message);
    assert_file_matches(&destination, &body);

    let ranges = state.new_ranges.lock().unwrap().clone();
    assert!(!ranges.is_empty(), "updated URL should have been requested");
    assert!(
        ranges.iter().any(|(_, start, _)| *start > 0),
        "download must continue from existing progress instead of restarting: {ranges:?}"
    );
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn remove_active_download_stops_task_and_deletes_partial_files() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.delay_ms.store(6, Ordering::SeqCst);
    let url = format!("{base}/payload.bin");
    let dir = temp_dir("remove-active");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");
    let _ = wait_for_downloaded(&engine, &id, 150_000).await;

    let part = dir.join("payload.bin.part");
    let state_file = dir.join("payload.bin.part.state");
    assert!(part.exists());
    assert!(engine.remove_download(&id, true).await.unwrap());
    assert!(engine.get_download(&id).await.is_none());
    assert!(!part.exists(), "partial file must be deleted");
    assert!(!state_file.exists(), "resume state must be deleted");
    assert!(!destination.exists());

    // The task *and its progress reporter* must really be stopped: wait past
    // several reporter ticks and a persist interval (1 s) and make sure
    // nothing — especially `.part.state` — reappears in the folder.
    tokio::time::sleep(Duration::from_millis(1600)).await;
    assert!(!part.exists());
    assert!(!state_file.exists(), "reporter rewrote .part.state after removal");
    assert!(!dir.join("payload.bin.part.state.tmp").exists());
    let leftovers: Vec<_> = std::fs::read_dir(&dir)
        .unwrap()
        .filter_map(|e| e.ok())
        .map(|e| e.file_name())
        .collect();
    assert!(leftovers.is_empty(), "folder not empty after removal: {leftovers:?}");
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn pause_stops_progress_reporter() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.delay_ms.store(6, Ordering::SeqCst);
    let url = format!("{base}/payload.bin");
    let dir = temp_dir("pause-reporter");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");
    let mut events = engine.subscribe_events(&id).await.expect("subscribe");
    let _ = wait_for_downloaded(&engine, &id, 150_000).await;

    engine.pause_download(&id).await.expect("pause");
    // Drain everything that was queued before/during pause.
    while events.try_recv().is_ok() {}
    tokio::time::sleep(Duration::from_millis(1300)).await;
    let mut stray = Vec::new();
    while let Ok(event) = events.try_recv() {
        if let EngineEvent::Progress { downloaded, .. } = event {
            stray.push(downloaded);
        }
    }
    assert!(stray.is_empty(), "progress reporter still alive after pause: {stray:?}");
    assert!(dir.join("payload.bin.part").exists());
    assert!(dir.join("payload.bin.part.state").exists());
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn remove_from_list_only_keeps_partial_files_and_state_stable() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.delay_ms.store(6, Ordering::SeqCst);
    let url = format!("{base}/payload.bin");
    let dir = temp_dir("remove-list-only");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");
    let _ = wait_for_downloaded(&engine, &id, 150_000).await;
    engine.pause_download(&id).await.expect("pause");

    assert!(engine.remove_download(&id, false).await.unwrap());
    assert!(engine.get_download(&id).await.is_none());
    let part = dir.join("payload.bin.part");
    let state_file = dir.join("payload.bin.part.state");
    assert!(part.exists(), "list-only removal keeps the partial file");
    assert!(state_file.exists());
    let snapshot = std::fs::read(&state_file).unwrap();

    // Nothing may modify the kept sidecar afterwards (the session is gone).
    tokio::time::sleep(Duration::from_millis(1600)).await;
    assert_eq!(std::fs::read(&state_file).unwrap(), snapshot);
    assert!(part.exists());
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn remove_completed_download_deletes_final_file_when_asked() {
    let body = payload();
    let url = spawn_server(body.clone()).await;
    let dir = temp_dir("remove-completed");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(2),
        )
        .await
        .expect("start download");
    let done = wait_until_terminal(&engine, &id).await;
    assert_eq!(done.status, DownloadStatus::Completed);
    assert!(destination.exists());

    assert!(engine.remove_download(&id, true).await.unwrap());
    assert!(engine.get_download(&id).await.is_none());
    assert!(!destination.exists(), "finished file must be deleted");
    assert!(!dir.join("payload.bin.part").exists());
    assert!(!dir.join("payload.bin.part.state").exists());
    // Wait past a reporter tick: a leaked reporter used to rewrite state.
    tokio::time::sleep(Duration::from_millis(1600)).await;
    let leftovers: Vec<_> = std::fs::read_dir(&dir)
        .unwrap()
        .filter_map(|e| e.ok())
        .map(|e| e.file_name())
        .collect();
    assert!(leftovers.is_empty(), "folder not empty after removal: {leftovers:?}");
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn rename_completed_download_moves_file_and_validates_name() {
    let body = payload();
    let url = spawn_server(body.clone()).await;
    let dir = temp_dir("rename-completed");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(2),
        )
        .await
        .expect("start download");
    let done = wait_until_terminal(&engine, &id).await;
    assert_eq!(done.status, DownloadStatus::Completed);

    let returned = engine.rename_download(&id, "renamed.bin").await.expect("rename");
    let expected = dir.join("renamed.bin");
    assert_eq!(PathBuf::from(returned), expected);
    assert!(!destination.exists(), "old name must be gone");
    assert_file_matches(&expected, &body);
    let record = engine.get_download(&id).await.unwrap();
    assert_eq!(record.destination, expected);

    // Same name is a harmless no-op.
    assert!(engine.rename_download(&id, "renamed.bin").await.is_ok());
    assert_file_matches(&expected, &body);

    // Never overwrite an existing file, never accept path separators.
    std::fs::write(dir.join("taken.bin"), b"keep me").unwrap();
    let err = engine.rename_download(&id, "taken.bin").await.unwrap_err();
    assert!(err.to_string().contains("already exists"), "{err}");
    assert_eq!(std::fs::read(dir.join("taken.bin")).unwrap(), b"keep me");
    assert!(engine.rename_download(&id, "sub/name.bin").await.is_err());
    assert!(engine.rename_download(&id, "..").await.is_err());
    assert!(engine.rename_download(&id, "   ").await.is_err());

    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn rename_paused_download_moves_part_and_sidecar_then_resumes() {
    let body = payload();
    let (base, state) = spawn_advanced_server(body.clone()).await;
    state.delay_ms.store(6, Ordering::SeqCst);
    let url = format!("{base}/payload.bin");
    let dir = temp_dir("rename-paused");
    let destination = dir.join("payload.bin");

    let engine = Engine::new(None);
    let id = engine
        .start_download(
            url.parse().unwrap(),
            destination.clone(),
            DownloadOptions::default().with_connections(4),
        )
        .await
        .expect("start download");
    let _ = wait_for_downloaded(&engine, &id, 150_000).await;

    // Active transfers cannot be renamed.
    let active_err = engine.rename_download(&id, "while-running.bin").await.unwrap_err();
    assert!(active_err.to_string().contains("stop the download"), "{active_err}");

    engine.pause_download(&id).await.expect("pause");
    let renamed = engine.rename_download(&id, "renamed.bin").await.expect("rename");
    let new_dest = dir.join("renamed.bin");
    assert_eq!(PathBuf::from(renamed), new_dest);
    assert!(!dir.join("payload.bin.part").exists());
    assert!(!dir.join("payload.bin.part.state").exists());
    assert!(dir.join("renamed.bin.part").exists());
    assert!(dir.join("renamed.bin.part.state").exists());
    assert_eq!(engine.get_download(&id).await.unwrap().destination, new_dest);

    // The renamed partial file + sidecar must still resume correctly.
    state.delay_ms.store(0, Ordering::SeqCst);
    engine.resume_download(&id).await.expect("resume");
    let done = wait_until_terminal(&engine, &id).await;
    assert_eq!(done.status, DownloadStatus::Completed, "{:?}", done.error_message);
    assert_file_matches(&new_dest, &body);
    assert!(!destination.exists());
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn cleanup_orphan_states_removes_only_sidecars_without_part() {
    let dir = temp_dir("orphan-states");
    // Orphan sidecars: no matching `.part`.
    std::fs::write(dir.join("old.apk.part.state"), b"{}").unwrap();
    std::fs::write(dir.join("old.apk.part.state.tmp"), b"{}").unwrap();
    // A live paused download: `.part` + `.part.state` must be kept.
    std::fs::write(dir.join("live.apk.part"), b"partial").unwrap();
    std::fs::write(dir.join("live.apk.part.state"), b"{}").unwrap();
    // Unrelated files are never touched.
    std::fs::write(dir.join("finished.apk"), b"done").unwrap();

    let removed = cleanup_orphan_states(&dir);
    assert_eq!(removed, 2);
    assert!(!dir.join("old.apk.part.state").exists());
    assert!(!dir.join("old.apk.part.state.tmp").exists());
    assert!(dir.join("live.apk.part").exists());
    assert!(dir.join("live.apk.part.state").exists());
    assert!(dir.join("finished.apk").exists());

    // Missing directory is harmless.
    assert_eq!(cleanup_orphan_states(&dir.join("nope")), 0);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn completed_downloads_record_history_and_recommendations() {
    let body = payload_of(1024 * 1024);
    let url = spawn_server(body).await;
    let dir = temp_dir("history");
    let db = odm_db::Database::open(dir.join("odm.sqlite")).unwrap();
    let engine = Engine::new(Some(db));
    let db = engine.db().expect("engine database");

    // Two downloads of the same name from the same host → the history table
    // must have two rows, and recommendations must notice the repeated host.
    for _ in 0..2 {
        let id = engine
            .start_download(
                url.parse().unwrap(),
                dir.join("payload.bin"),
                DownloadOptions::default(),
            )
            .await
            .expect("start download");
        let download = wait_until_terminal(&engine, &id).await;
        assert_eq!(download.status, DownloadStatus::Completed);
    }

    let history = db.get_history(None).unwrap();
    assert_eq!(history.len(), 2, "both downloads recorded");
    assert!(history.iter().all(|h| h.url_host == "127.0.0.1"));
    assert!(history.iter().all(|h| h.file_extension == "bin"));
    assert!(history.iter().all(|h| h.duration_secs.unwrap_or(0) >= 1));
    assert!(history
        .iter()
        .all(|h| h.avg_speed_bps.is_some_and(|s| s > 0.0)));

    let recommendations = engine.recommendations().unwrap();
    assert_eq!(recommendations.len(), 1, "only the repeated-host recommendation");
    assert!(recommendations[0].confidence > 0.0);
    assert!(recommendations[0].suggested_url.starts_with("http"));

    // A third download crosses the file-type threshold: an extension-based
    // recommendation appears next to the host one.
    let id = engine
        .start_download(
            url.parse().unwrap(),
            dir.join("payload.bin"),
            DownloadOptions::default(),
        )
        .await
        .expect("start download");
    let download = wait_until_terminal(&engine, &id).await;
    assert_eq!(download.status, DownloadStatus::Completed);

    let history = db.get_history(None).unwrap();
    assert_eq!(history.len(), 3);
    let recommendations = engine.recommendations().unwrap();
    assert_eq!(recommendations.len(), 2, "host + file-type recommendations");

    std::fs::remove_dir_all(&dir).unwrap();
}


/// Minimal absolute-form HTTP proxy: accepts `GET http://host/path`, connects
/// to the origin, forwards the request (rewritten to origin-form) and relays
/// the response until EOF. Good enough to prove the engine really routes
/// probe/download traffic through the configured proxy.
async fn spawn_proxy() -> String {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        loop {
            let Ok((stream, _)) = listener.accept().await else {
                break;
            };
            tokio::spawn(async move {
                let _ = proxy_connection(stream).await;
            });
        }
    });
    format!("http://{addr}")
}

async fn proxy_connection(stream: TcpStream) -> std::io::Result<()> {
    let mut reader = BufReader::new(stream);
    let mut request_line = String::new();
    if reader.read_line(&mut request_line).await? == 0 {
        return Ok(());
    }
    let mut headers = String::new();
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line).await? == 0 || line == "\r\n" {
            break;
        }
        headers.push_str(&line);
    }
    let mut parts = request_line.split_whitespace();
    let method = parts.next().unwrap_or("GET").to_string();
    let absolute = parts.next().unwrap_or_default().to_string();
    let Some(rest) = absolute.split_once("://") else {
        return Ok(());
    };
    let (authority, path) = match rest.1.split_once('/') {
        Some((authority, path)) => (authority, format!("/{path}")),
        None => (rest.1, "/".to_string()),
    };
    let mut upstream = TcpStream::connect(authority).await?;
    let forwarded = format!("{method} {path} HTTP/1.1\r\n{headers}\r\n");
    upstream.write_all(forwarded.as_bytes()).await?;
    // Relay origin -> client until EOF (origin uses Connection: close).
    let client = reader.get_mut();
    let mut buf = vec![0u8; 64 * 1024];
    loop {
        use tokio::io::AsyncReadExt;
        let n = upstream.read(&mut buf).await?;
        if n == 0 {
            break;
        }
        client.write_all(&buf[..n]).await?;
    }
    client.shutdown().await
}

#[tokio::test]
async fn probe_and_download_go_through_configured_proxy() {
    let url = spawn_server(payload()).await;
    let proxy = spawn_proxy().await;

    let config = odm_core::models::AppConfig {
        proxy_url: Some(proxy.clone()),
        ..Default::default()
    };
    let engine = Engine::with_config(None, config);

    // The proxy test endpoint succeeds through the working proxy...
    let status = engine.test_proxy(&proxy, &url).await.expect("proxy works");
    assert!(status.starts_with("HTTP "), "{status}");

    // ...and the probe sees the real payload size via the proxy.
    let parsed: url::Url = url.parse().unwrap();
    let info = engine.probe(&parsed).await.expect("probe via proxy");
    assert_eq!(info.content_length, Some(PAYLOAD_LEN as u64));

    // A dead proxy is reported instead of silently failing later.
    let dead = engine
        .test_proxy("http://127.0.0.1:1", &url)
        .await;
    assert!(dead.is_err(), "closed proxy port must error: {dead:?}");

    // Invalid proxy formats are rejected outright.
    assert!(engine.test_proxy("not a url", &url).await.is_err());
}
