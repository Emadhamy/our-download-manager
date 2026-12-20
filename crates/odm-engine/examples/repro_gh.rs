//! On-device reproduction: real GitHub release download (redirects to a signed
//! CDN URL), multi-connection, with a pause/resume in the middle.
//!
//! ```text
//! cargo run -p odm-engine --example repro_gh -- <url> <connections> <pause_mb>
//! ```

use std::time::Duration;

use odm_core::models::DownloadStatus;
use odm_engine::checksum::{hash_file, ChecksumAlgorithm};
use odm_engine::{DownloadOptions, Engine};
use url::Url;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let url = args
        .get(1)
        .cloned()
        .unwrap_or_else(|| "https://proof.ovh.net/files/10Mb.dat".to_string());
    let connections: u32 = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(8);
    let pause_mb: u64 = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(6);
    let pause_at = pause_mb * 1024 * 1024;

    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .expect("runtime");

    let engine = Engine::new(None);
    let parsed = Url::parse(&url).expect("url");

    let info = rt.block_on(engine.probe(&parsed)).expect("probe");
    println!(
        "PROBE size={:?} ranges={} h2={} h3={} http3={} type={:?}",
        info.content_length,
        info.supports_ranges,
        info.supports_http2,
        info.supports_http3,
        info.use_http3,
        info.content_type
    );

    let dir = std::env::temp_dir().join(format!("odm-repro-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("mkdir");
    let dest = dir.join("repro.bin");

    let options = DownloadOptions {
        max_connections: connections,
        ..DownloadOptions::default()
    };
    let id = rt
        .block_on(engine.start_download(parsed, dest.clone(), options))
        .expect("start");
    println!("STARTED id={id}");

    let mut paused = false;
    let mut resumed = false;
    let mut last_print = 0u64;
    let mut dead = 0;

    for _ in 0..900 {
        std::thread::sleep(Duration::from_millis(200));
        let Some(d) = rt.block_on(engine.get_download(&id)) else {
            println!("VANISHED");
            return;
        };
        match d.status {
            DownloadStatus::Failed => {
                let part = dest.with_extension("bin.part");
                let part_len = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
                println!(
                    "FAILED downloaded={} part_len={} error={:?}",
                    d.downloaded, part_len, d.error_message
                );
                return;
            }
            DownloadStatus::Completed => {
                let size = std::fs::metadata(&dest).map(|m| m.len()).unwrap_or(0);
                let hash = rt
                    .block_on(hash_file(&dest, ChecksumAlgorithm::Sha256))
                    .unwrap_or_default();
                println!(
                    "COMPLETED dest={} size={size} sha256={hash} paused={paused} resumed={resumed}",
                    d.destination.display()
                );
                return;
            }
            other => {
                if d.downloaded != last_print && d.downloaded / (1024 * 1024) != last_print / (1024 * 1024) {
                    last_print = d.downloaded;
                    println!(
                        ".. {:?} {:.1}/{:.1} MiB",
                        other,
                        d.downloaded as f64 / 1048576.0,
                        d.total_size as f64 / 1048576.0
                    );
                }
                if !paused && d.downloaded >= pause_at && pause_at > 0 {
                    rt.block_on(engine.pause_download(&id)).expect("pause");
                    // Wait for workers to notice the pause flag, then read the stable position.
                    std::thread::sleep(Duration::from_millis(1200));
                    let at_pause = rt
                        .block_on(engine.get_download(&id))
                        .map(|x| x.downloaded)
                        .unwrap_or(0);
                    println!("PAUSED at {:.2} MiB", at_pause as f64 / 1048576.0);
                    paused = true;
                } else if paused && !resumed && d.status == DownloadStatus::Paused {
                    dead += 1;
                    if dead >= 5 {
                        println!("RESUMING");
                        rt.block_on(engine.resume_download(&id)).expect("resume");
                        resumed = true;
                    }
                }
            }
        }
    }
    println!("TIMEOUT");
}
