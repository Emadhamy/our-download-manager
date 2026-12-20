//! End-to-end smoke test runnable on a real Android device (Bionic):
//! probe HTTPS via HTTP/3 + fallback, then perform a real multi-connection
//! download and wait for completion.
//!
//! ```text
//! cargo run -p odm-engine --example probe_https
//! ```

use std::panic::AssertUnwindSafe;
use std::time::Duration;

use odm_core::models::DownloadStatus;
use odm_engine::{DownloadOptions, Engine};
use url::Url;

fn main() {
    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .expect("runtime");

    let engine = match std::panic::catch_unwind(|| Engine::new(None)) {
        Ok(engine) => engine,
        Err(payload) => {
            println!("PANIC in Engine::new: {}", panic_message(&payload));
            return;
        }
    };
    println!(
        "engine built: http3={} roots={}",
        engine.config_snapshot().enable_http3,
        odm_engine::tls::root_certificates().len()
    );

    let probe_urls = ["https://example.com", "https://proof.ovh.net/files/10Mb.dat"];
    for url in probe_urls {
        println!("--- probing {url}");
        let parsed = Url::parse(url).expect("url");
        match std::panic::catch_unwind(AssertUnwindSafe(|| rt.block_on(engine.probe(&parsed)))) {
            Ok(Ok(info)) => println!(
                "OK size={:?} ranges={} http2={} http3={}",
                info.content_length, info.supports_ranges, info.supports_http2, info.supports_http3
            ),
            Ok(Err(e)) => println!("ERR {e}"),
            Err(payload) => println!("PANIC: {}", panic_message(&payload)),
        }
    }

    // Real download: 4 connections, HTTPS, verify the file lands complete.
    let download_url = Url::parse("https://proof.ovh.net/files/10Mb.dat").expect("url");
    let dir = std::env::temp_dir().join("odm-smoke");
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("mkdir");
    let dest = dir.join("10Mb.dat");

    let options = DownloadOptions {
        max_connections: 4,
        ..DownloadOptions::default()
    };

    println!("--- downloading {download_url} -> {}", dest.display());
    let id = match rt.block_on(engine.start_download(download_url, dest.clone(), options)) {
        Ok(id) => id,
        Err(e) => {
            println!("START ERR: {e}");
            return;
        }
    };

    for _ in 0..120 {
        std::thread::sleep(Duration::from_millis(500));
        let Some(d) = rt.block_on(engine.get_download(&id)) else {
            println!("download vanished");
            return;
        };
        match d.status {
            DownloadStatus::Completed => {
                let size = std::fs::metadata(&dest).map(|m| m.len()).unwrap_or(0);
                let ok = size == 10 * 1024 * 1024;
                println!(
                    "COMPLETED: file={} bytes (expected 10485760) -> {}",
                    size,
                    if ok { "PASS" } else { "FAIL" }
                );
                return;
            }
            DownloadStatus::Failed => {
                println!("FAILED (downloaded {})", d.downloaded);
                return;
            }
            other => {
                println!("... {:?} {}/{}", other, d.downloaded, d.total_size);
            }
        }
    }
    println!("TIMEOUT: download did not finish in 60s");
}

fn panic_message(payload: &Box<dyn std::any::Any + Send>) -> String {
    if let Some(s) = payload.downcast_ref::<&str>() {
        (*s).to_string()
    } else if let Some(s) = payload.downcast_ref::<String>() {
        s.clone()
    } else {
        "unknown panic".to_string()
    }
}
