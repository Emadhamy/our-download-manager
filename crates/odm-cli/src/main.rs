//! `odm` — command-line interface for Our Download Manager.
//!
//! Commands:
//! * `download` — HTTP/HTTPS/FTP/FTPS download with 4/8/16/32 connections,
//!   automatic resume, optional speed limit, checksum verification and debrid.
//! * `probe` — inspect a URL (size, range support, protocol, content type).
//! * `debrid` — turn a hoster link into a direct link through a debrid service.
//! * `torrent` — download a magnet link, `.torrent` URL or local `.torrent`.
//! * `queue` — manage download queues (schedules, concurrency, finish actions).
//! * `encrypt` / `decrypt` — AES-256 local file encryption.
//! * `password` — set/check the app encryption password.

use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::Arc;
use std::time::{Duration, Instant};

use chrono::{DateTime, NaiveDate, NaiveDateTime, Utc};
use clap::{Args, Parser, Subcommand};
use indicatif::{ProgressBar, ProgressStyle};
use odm_core::models::{
    ConnectionPreset, Download, DownloadStatus, Queue, QueueFinishAction, QueueItem,
    QueueSchedule,
};
use odm_db::Database;
use odm_debrid::{DebridClient, DebridService};
use odm_engine::{ChecksumAlgorithm, DownloadOptions, Engine, EngineEvent, FileEncryptor, QueueScheduler};
use odm_torrent::{TorrentClient, TorrentSource, TorrentState};
use tokio::time::MissedTickBehavior;
use tracing_subscriber::EnvFilter;
use url::Url;
use uuid::Uuid;

#[derive(Parser)]
#[command(
    name = "mdm",
    version,
    about = "Our Download Manager — fast multi-connection downloader",
    long_about = "Our Download Manager command line.\n\n\
        Downloads resume automatically: if a transfer is interrupted or paused,\n\
        run the same command again and it continues from the .part file."
)]
struct Cli {
    #[command(subcommand)]
    command: Commands,
}

#[derive(Subcommand)]
enum Commands {
    /// Download a file over HTTP(S), FTP or FTPS
    Download(DownloadArgs),
    /// Inspect a URL (size, range support, protocol)
    Probe {
        /// URL to probe (http, https, ftp or ftps)
        url: String,
    },
    /// Convert a hoster link to a direct link using a debrid service
    Debrid {
        /// Debrid service: realdebrid, alldebrid, premiumize, torbox, megadebrid
        service: DebridService,
        /// Hoster link to unrestrict
        link: String,
        /// API key (or set MDM_DEBRID_KEY)
        #[arg(long)]
        key: Option<String>,
    },
    /// Download a BitTorrent magnet link or .torrent file
    Torrent(TorrentArgs),
    /// List all downloads stored in the database
    List,
    /// Manage download queues (schedules, concurrency, finish actions)
    Queue(QueueArgs),
    /// Encrypt a local file with AES-256
    Encrypt(EncryptArgs),
    /// Decrypt a local file encrypted by `odm encrypt`
    Decrypt(DecryptArgs),
    /// Manage the app encryption password
    Password(PasswordArgs),
}

#[derive(Args)]
struct DownloadArgs {
    /// URL to download (http, https, ftp or ftps)
    url: String,
    /// Destination file or folder (default: file name in the current folder)
    #[arg(short, long)]
    output: Option<PathBuf>,
    /// Parallel connections: 4, 8, 16 or 32
    #[arg(short = 'c', long, default_value_t = 8, value_parser = parse_preset)]
    connections: u32,
    /// Speed limit, e.g. 500K, 2M, 1.5MB/s (omit for unlimited)
    #[arg(short = 'l', long, value_parser = parse_speed_limit)]
    limit: Option<u64>,
    /// Verify checksum after download: ALGO:HEX (md5, sha1, sha256, crc32)
    #[arg(long, value_parser = parse_checksum)]
    checksum: Option<(String, String)>,
    /// Unrestrict the link first using this debrid service
    #[arg(long)]
    debrid: Option<DebridService>,
    /// Debrid API key (or set MDM_DEBRID_KEY)
    #[arg(long)]
    debrid_key: Option<String>,
    /// Do not write to the SQLite history database
    #[arg(long)]
    no_db: bool,
    /// Hide the progress bar
    #[arg(short, long)]
    quiet: bool,
}

#[derive(Args)]
struct TorrentArgs {
    /// Magnet link, http(s) .torrent URL or local .torrent file
    source: String,
    /// Folder to save files into (default: current folder)
    #[arg(short, long)]
    output: Option<PathBuf>,
    /// Hide the progress bar
    #[arg(short, long)]
    quiet: bool,
}

#[derive(Args)]
struct QueueArgs {
    #[command(subcommand)]
    command: QueueCommands,
}

#[derive(Subcommand)]
enum QueueCommands {
    /// Create a new download queue
    Create {
        /// Queue name
        name: String,
        /// Maximum downloads running at the same time
        #[arg(short = 'm', long, default_value_t = 2)]
        max_concurrent: u32,
        /// Start daily at HH:MM (24-hour clock)
        #[arg(long)]
        at: Option<String>,
        /// Start once at a date/time: "YYYY-MM-DD HH:MM" or RFC 3339
        #[arg(long)]
        once: Option<String>,
        /// Action when the queue finishes: none, shutdown, sleep, hibernate, exit_app
        #[arg(long, default_value = "none", value_parser = parse_finish_action)]
        on_finish: QueueFinishAction,
        /// Also start these downloads when the app starts
        #[arg(long)]
        startup: bool,
    },
    /// Add a download (by id) to a queue
    Add {
        /// Queue name or id
        queue: String,
        /// Download id (UUID)
        download: String,
    },
    /// Remove one download from a queue (keeps the queue)
    RmItem {
        /// Queue name or id
        queue: String,
        /// Download id (UUID)
        download: String,
    },
    /// Delete a queue and its items
    Rm {
        /// Queue name or id
        queue: String,
    },
    /// List all queues and their items
    List,
    /// Start a queue right now (ignores its schedule)
    Start {
        /// Queue name or id
        queue: String,
    },
    /// Pause every download in a queue
    Stop {
        /// Queue name or id
        queue: String,
    },
    /// Run the queue scheduler in the foreground until Ctrl-C
    Run,
}

#[derive(Args)]
struct EncryptArgs {
    /// File to encrypt (produces <file>.enc by default)
    file: PathBuf,
    /// Output path
    #[arg(short, long)]
    output: Option<PathBuf>,
    /// Delete the original file after encrypting
    #[arg(long)]
    remove: bool,
    #[command(flatten)]
    password: PasswordSource,
}

#[derive(Args)]
struct DecryptArgs {
    /// Encrypted file to decrypt
    file: PathBuf,
    /// Output path (default: <file> without the .enc suffix)
    #[arg(short, long)]
    output: Option<PathBuf>,
    /// Delete the encrypted file after decrypting
    #[arg(long)]
    remove: bool,
    #[command(flatten)]
    password: PasswordSource,
}

#[derive(Args)]
struct PasswordArgs {
    #[command(subcommand)]
    command: PasswordCommands,
}

#[derive(Subcommand)]
enum PasswordCommands {
    /// Set or change the encryption password
    Set {
        #[command(flatten)]
        password: PasswordSource,
    },
    /// Check whether a password matches the stored one
    Check {
        #[command(flatten)]
        password: PasswordSource,
    },
    /// Show the encryption status (whether a password is configured)
    Status,
}

/// Where the encryption password comes from, in priority order:
/// `--password`, `--password-file`, `ODM_ENCRYPTION_PASSWORD`, interactive
/// prompt.
#[derive(Args)]
struct PasswordSource {
    /// Encryption password (prefer the prompt or ODM_ENCRYPTION_PASSWORD)
    #[arg(long)]
    password: Option<String>,
    /// Read the password from this file
    #[arg(long)]
    password_file: Option<PathBuf>,
}

#[tokio::main]
async fn main() -> ExitCode {
    init_tracing();
    let cli = Cli::parse();

    let result = match cli.command {
        Commands::Download(args) => cmd_download(args).await,
        Commands::Probe { url } => cmd_probe(&url).await,
        Commands::Debrid { service, link, key } => cmd_debrid(service, &link, key.as_deref()).await,
        Commands::Torrent(args) => cmd_torrent(args).await,
        Commands::List => cmd_list(),
        Commands::Queue(args) => cmd_queue(args).await,
        Commands::Encrypt(args) => cmd_encrypt(args),
        Commands::Decrypt(args) => cmd_decrypt(args),
        Commands::Password(args) => cmd_password(args),
    };

    match result {
        Ok(code) => code,
        Err(message) => {
            eprintln!("error: {message}");
            ExitCode::FAILURE
        }
    }
}

fn init_tracing() {
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("error"));
    let _ = tracing_subscriber::fmt()
        .with_env_filter(filter)
        .with_writer(std::io::stderr)
        .try_init();
}

// ----------------------------------------------------------------------
// download
// ----------------------------------------------------------------------

async fn cmd_download(args: DownloadArgs) -> Result<ExitCode, String> {
    let requested_url = Url::parse(&args.url).map_err(|e| format!("invalid URL: {e}"))?;

    let mut url = requested_url.clone();
    if let Some(service) = args.debrid {
        let key = resolve_debrid_key(args.debrid_key.as_deref())?;
        let client = DebridClient::new();
        let link = client
            .unrestrict(service, &key, url.as_str())
            .await
            .map_err(|e| e.to_string())?;
        if !args.quiet {
            println!("Unrestricted via {}: {}", service.display_name(), link.url);
        }
        url = Url::parse(&link.url).map_err(|e| format!("debrid returned an invalid URL: {e}"))?;
    }

    let destination = resolve_destination(&url, args.output.as_deref());
    if let Some(parent) = destination.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
        }
    }

    let db = open_db(args.no_db)?;
    let engine = Engine::new(db);

    let mut options = DownloadOptions::default().with_connections(args.connections);
    if let Some(limit) = args.limit {
        options = options.with_speed_limit(Some(limit));
    }
    if let Some((algorithm, expected)) = &args.checksum {
        options = options.with_checksum(algorithm.clone(), expected.clone());
    }

    let started = Instant::now();
    let id = engine
        .start_download(url, destination.clone(), options)
        .await
        .map_err(|e| e.to_string())?;

    if !args.quiet {
        // Printed up front so the id can be used with `odm queue add`.
        println!("Download id: {id}");
    }

    let initial = engine
        .get_download(&id)
        .await
        .ok_or_else(|| "download disappeared after starting".to_string())?;

    let pb = if args.quiet {
        ProgressBar::hidden()
    } else {
        let pb = if initial.total_size > 0 {
            ProgressBar::new(initial.total_size)
        } else {
            ProgressBar::new_spinner()
        };
        pb.set_style(download_style(initial.total_size > 0));
        pb.enable_steady_tick(Duration::from_millis(200));
        pb
    };
    pb.set_position(initial.downloaded);

    let mut events = engine
        .subscribe_events(&id)
        .await
        .ok_or_else(|| "download disappeared after starting".to_string())?;
    let mut ticker = tokio::time::interval(Duration::from_millis(150));
    ticker.set_missed_tick_behavior(MissedTickBehavior::Skip);
    let mut sigint = Box::pin(tokio::signal::ctrl_c());

    let mut interrupted = false;
    let mut final_download: Option<Download> = None;

    loop {
        tokio::select! {
            _ = &mut sigint => {
                let _ = engine.pause_download(&id).await;
                // Give the worker a moment to observe the pause and flush state.
                tokio::time::sleep(Duration::from_millis(250)).await;
                interrupted = true;
                break;
            }
            _ = ticker.tick() => {
                if let Some(download) = engine.get_download(&id).await {
                    update_download_bar(&pb, &download);
                    if download.is_terminal() {
                        final_download = Some(download);
                        break;
                    }
                } else {
                    break;
                }
            }
            event = events.recv() => {
                match event {
                    Ok(EngineEvent::Progress { downloaded, total, .. }) => {
                        if total > 0 && pb.length() != Some(total) {
                            pb.set_length(total);
                        }
                        pb.set_position(downloaded);
                    }
                    Ok(EngineEvent::Retrying { attempt, delay_ms, error, .. }) => {
                        pb.println(format!("retry #{attempt} in {delay_ms} ms: {error}"));
                    }
                    Ok(EngineEvent::Failed { error, .. }) => {
                        pb.println(format!("failed: {error}"));
                    }
                    Ok(_) | Err(_) => {}
                }
            }
        }
    }

    if interrupted {
        let snapshot = engine.get_download(&id).await;
        let downloaded = snapshot.as_ref().map(|d| d.downloaded).unwrap_or(0);
        let total = snapshot.as_ref().map(|d| d.total_size).unwrap_or(0);
        pb.abandon_with_message("paused");
        if !args.quiet {
            println!(
                "Paused at {} of {}{}. Run the same command again to resume.",
                format_bytes(downloaded),
                if total > 0 { format_bytes(total) } else { "?".into() },
                if total > 0 {
                    format!(" ({:.1}%)", downloaded as f64 / total as f64 * 100.0)
                } else {
                    String::new()
                }
            );
        }
        return Ok(ExitCode::from(130));
    }

    let download = match final_download {
        Some(download) => download,
        None => engine
            .get_download(&id)
            .await
            .ok_or_else(|| "download disappeared".to_string())?,
    };

    match download.status {
        DownloadStatus::Completed => {
            update_download_bar(&pb, &download);
            pb.finish_with_message("done");
            let elapsed = started.elapsed().as_secs_f64().max(0.001);
            let avg_speed = download.downloaded as f64 / elapsed;
            if !args.quiet {
                println!("Saved: {}", download.destination.display());
                println!(
                    "Size: {} · Time: {:.2}s · Average speed: {}/s · Connections: {}",
                    format_bytes(download.downloaded),
                    elapsed,
                    format_bytes(avg_speed as u64),
                    download.max_connections
                );
                if let Some(algorithm) = &download.checksum_algorithm {
                    println!("Checksum verified ({algorithm})");
                }
            }
            Ok(ExitCode::SUCCESS)
        }
        DownloadStatus::Cancelled => {
            pb.abandon_with_message("cancelled");
            Err("download cancelled".to_string())
        }
        other => {
            let message = download
                .error_message
                .clone()
                .unwrap_or_else(|| format!("download ended with status {other:?}"));
            pb.abandon_with_message("failed");
            Err(message)
        }
    }
}

fn update_download_bar(pb: &ProgressBar, download: &Download) {
    if download.total_size > 0 && pb.length() != Some(download.total_size) {
        pb.set_length(download.total_size);
    }
    pb.set_position(download.downloaded);
    if download.total_size == 0 {
        pb.set_message(format!("{} conn", download.max_connections));
    }
}

fn download_style(with_length: bool) -> ProgressStyle {
    let template = if with_length {
        "{spinner:.green} [{elapsed_precise}] [{wide_bar:.cyan/blue}] {bytes}/{total_bytes} ({percent}%) {binary_bytes_per_sec}"
    } else {
        "{spinner:.green} [{elapsed_precise}] {bytes} downloaded {msg}"
    };
    ProgressStyle::with_template(template)
        .unwrap_or_else(|_| ProgressStyle::default_bar())
        .progress_chars("█▉▊▋▌▍▎▏  ")
}

// ----------------------------------------------------------------------
// probe
// ----------------------------------------------------------------------

async fn cmd_probe(raw_url: &str) -> Result<ExitCode, String> {
    let url = Url::parse(raw_url).map_err(|e| format!("invalid URL: {e}"))?;
    let engine = Engine::new(None);
    let info = engine.probe(&url).await.map_err(|e| e.to_string())?;

    let protocol = match url.scheme() {
        "ftp" => "FTP",
        "ftps" => "FTPS (AUTH TLS)",
        _ => {
            if info.use_http3 || info.supports_http3 {
                "HTTP/3 (QUIC)"
            } else if info.supports_http2 {
                "HTTP/2"
            } else {
                "HTTP/1.1"
            }
        }
    };

    println!("URL: {url}");
    println!("Protocol: {protocol}");
    println!(
        "Size: {}",
        match info.content_length {
            Some(size) => format!("{size} bytes ({})", format_bytes(size)),
            None => "unknown".to_string(),
        }
    );
    println!(
        "Range requests: {}",
        if info.supports_ranges {
            "supported (multi-connection ready)"
        } else {
            "not supported (single connection)"
        }
    );
    println!(
        "Content-Type: {}",
        info.content_type.as_deref().unwrap_or("unknown")
    );
    Ok(ExitCode::SUCCESS)
}

// ----------------------------------------------------------------------
// debrid
// ----------------------------------------------------------------------

async fn cmd_debrid(
    service: DebridService,
    link: &str,
    key: Option<&str>,
) -> Result<ExitCode, String> {
    let key = resolve_debrid_key(key)?;
    let client = DebridClient::new();
    let result = client
        .unrestrict(service, &key, link)
        .await
        .map_err(|e| e.to_string())?;

    println!("Service: {}", service.display_name());
    println!("URL: {}", result.url);
    if let Some(name) = result.filename {
        println!("Filename: {name}");
    }
    if let Some(size) = result.filesize {
        println!("Size: {size} bytes ({})", format_bytes(size));
    }
    Ok(ExitCode::SUCCESS)
}

// ----------------------------------------------------------------------
// torrent
// ----------------------------------------------------------------------

async fn cmd_torrent(args: TorrentArgs) -> Result<ExitCode, String> {
    let source = TorrentSource::parse(&args.source).map_err(|e| e.to_string())?;
    let output_dir = args.output.unwrap_or_else(|| PathBuf::from("."));

    let client = TorrentClient::new(&output_dir)
        .await
        .map_err(|e| e.to_string())?;
    let download = client.add(&source).await.map_err(|e| e.to_string())?;

    let pb = if args.quiet {
        ProgressBar::hidden()
    } else {
        let pb = ProgressBar::new(0);
        pb.set_style(
            ProgressStyle::with_template(
                "{spinner:.green} [{elapsed_precise}] [{wide_bar:.magenta/blue}] {bytes}/{total_bytes} ({percent}%) {msg}",
            )
            .unwrap_or_else(|_| ProgressStyle::default_bar())
            .progress_chars("█▉▊▋▌▍▎▏  "),
        );
        pb.enable_steady_tick(Duration::from_millis(200));
        pb
    };

    let started = Instant::now();
    let mut ticker = tokio::time::interval(Duration::from_millis(250));
    ticker.set_missed_tick_behavior(MissedTickBehavior::Skip);
    let mut sigint = Box::pin(tokio::signal::ctrl_c());

    let mut interrupted = false;
    let mut failure: Option<String> = None;
    let mut finished = false;

    loop {
        tokio::select! {
            _ = &mut sigint => {
                let _ = download.pause().await;
                interrupted = true;
                break;
            }
            _ = ticker.tick() => {
                let progress = download.stats();
                if progress.total_bytes > 0 {
                    pb.set_length(progress.total_bytes);
                }
                pb.set_position(progress.downloaded_bytes);
                pb.set_message(format!(
                    "{} · {} down · {} up",
                    match progress.state {
                        TorrentState::Initializing => "checking",
                        TorrentState::Live => "downloading",
                        TorrentState::Paused => "paused",
                        TorrentState::Error => "error",
                    },
                    format_bytes(progress.download_speed_bps) + "/s",
                    format_bytes(progress.uploaded_bytes),
                ));

                if let Some(error) = &progress.error {
                    failure = Some(error.clone());
                    break;
                }
                if progress.finished {
                    finished = true;
                    break;
                }
            }
        }
    }

    if interrupted {
        pb.abandon_with_message("paused");
        if !args.quiet {
            println!("Torrent paused. Run the same command again to resume.");
        }
        client.stop().await;
        return Ok(ExitCode::from(130));
    }

    client.stop().await;

    if let Some(error) = failure {
        pb.abandon_with_message("failed");
        return Err(error);
    }

    if !finished {
        pb.abandon_with_message("ended");
        return Err("torrent ended unexpectedly".to_string());
    }

    let progress = download.stats();
    pb.finish_with_message("done");
    if !args.quiet {
        let elapsed = started.elapsed().as_secs_f64().max(0.001);
        println!(
            "Saved in: {}",
            download.output_folder().display()
        );
        println!(
            "Size: {} · Time: {:.2}s · Average speed: {}/s · Info hash: {}",
            format_bytes(progress.total_bytes),
            elapsed,
            format_bytes((progress.total_bytes as f64 / elapsed) as u64),
            download.info_hash()
        );
    }
    Ok(ExitCode::SUCCESS)
}

// ----------------------------------------------------------------------
// list
// ----------------------------------------------------------------------

fn cmd_list() -> Result<ExitCode, String> {
    let db = open_db_required()?;
    let downloads = db.get_downloads(None).map_err(|e| e.to_string())?;

    if downloads.is_empty() {
        println!("No downloads yet. Start one with: odm download <url>");
        return Ok(ExitCode::SUCCESS);
    }

    println!("{:<38}  {:<12}  {:>7}  {:>10}  FILE", "ID", "STATUS", "PROGRESS", "SIZE");
    for download in &downloads {
        let name = download
            .destination
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "?".to_string());
        let progress = if download.total_size > 0 {
            format!("{:>5.1}%", download.progress_percent())
        } else {
            format!("{:>5}%", "—")
        };
        let size = if download.total_size > 0 {
            format!("{}/{}", format_bytes(download.downloaded), format_bytes(download.total_size))
        } else {
            format_bytes(download.downloaded)
        };
        println!(
            "{:<38}  {:<12}  {:>7}  {:>10}  {}",
            download.id,
            download.status.as_str(),
            progress,
            size,
            name,
        );
    }
    println!("\n{} download(s). Use an id with `odm queue add <queue> <id>`.", downloads.len());
    Ok(ExitCode::SUCCESS)
}

// ----------------------------------------------------------------------
// queue
// ----------------------------------------------------------------------

async fn cmd_queue(args: QueueArgs) -> Result<ExitCode, String> {
    match args.command {
        QueueCommands::Create {
            name,
            max_concurrent,
            at,
            once,
            on_finish,
            startup,
        } => {
            if at.is_some() && once.is_some() {
                return Err("--at and --once cannot be combined".to_string());
            }
            let schedule = match (at, once) {
                (Some(time), None) => {
                    let (hour, minute) = parse_daily_time(&time)?;
                    QueueSchedule::Daily { hour, minute }
                }
                (None, Some(when)) => QueueSchedule::Once(parse_once_datetime(&when)?),
                (None, None) => QueueSchedule::Immediate,
                (Some(_), Some(_)) => unreachable!("handled above"),
            };

            let db = open_db_required()?;
            let queue = Queue::new(name.clone(), max_concurrent, schedule, on_finish, startup);
            let id = db.insert_queue(&queue).map_err(|e| e.to_string())?;
            println!("Created queue '{name}' (id {id}).");
            println!("Add downloads with: odm queue add {name} <download-id>");
            Ok(ExitCode::SUCCESS)
        }

        QueueCommands::Add { queue, download } => {
            let db = open_db_required()?;
            let queue = find_queue(&db, &queue)?;
            let id = parse_download_id(&download)?;

            let exists = db
                .get_download(id)
                .map_err(|e| e.to_string())?
                .is_some();
            if !exists {
                return Err(format!(
                    "download {download} not found in the database — start it with `odm download` first"
                ));
            }

            let items = db.get_queue_items(queue.id).map_err(|e| e.to_string())?;
            if items.iter().any(|item| item.download_id == id) {
                return Err("this download is already in the queue".to_string());
            }

            let position = items.len() as i32;
            db.insert_queue_item(&QueueItem::new(queue.id, id, position))
                .map_err(|e| e.to_string())?;
            println!(
                "Added {download} to queue '{}' (position {position}).",
                queue.name
            );
            println!("Run `odm queue run` to let the scheduler process it, or `odm queue start {}` to start now.", queue.name);
            Ok(ExitCode::SUCCESS)
        }

        QueueCommands::RmItem { queue, download } => {
            let db = open_db_required()?;
            let queue = find_queue(&db, &queue)?;
            let id = parse_download_id(&download)?;
            let items = db.get_queue_items(queue.id).map_err(|e| e.to_string())?;
            let item = items
                .iter()
                .find(|item| item.download_id == id)
                .ok_or_else(|| "download is not in this queue".to_string())?;
            db.delete_queue_item(item.id).map_err(|e| e.to_string())?;
            println!("Removed {download} from queue '{}'.", queue.name);
            Ok(ExitCode::SUCCESS)
        }

        QueueCommands::Rm { queue } => {
            let db = open_db_required()?;
            let queue = find_queue(&db, &queue)?;
            db.delete_queue(queue.id).map_err(|e| e.to_string())?;
            println!("Deleted queue '{}' and its items.", queue.name);
            Ok(ExitCode::SUCCESS)
        }

        QueueCommands::List => {
            let db = open_db_required()?;
            let queues = db.get_queues().map_err(|e| e.to_string())?;
            if queues.is_empty() {
                println!("No queues yet. Create one with: odm queue create <name>");
                return Ok(ExitCode::SUCCESS);
            }
            for queue in &queues {
                println!(
                    "Queue #{} '{}' — max {} concurrent · schedule: {} · on finish: {} · start on startup: {}",
                    queue.id,
                    queue.name,
                    queue.max_concurrent,
                    describe_schedule(&queue.schedule),
                    queue.finish_action.as_str(),
                    if queue.start_on_startup { "yes" } else { "no" },
                );
                let items = db.get_queue_items(queue.id).map_err(|e| e.to_string())?;
                if items.is_empty() {
                    println!("    (empty)");
                    continue;
                }
                for item in &items {
                    let record = db
                        .get_download(item.download_id)
                        .map_err(|e| e.to_string())?;
                    match record {
                        Some(download) => {
                            let name = download
                                .destination
                                .file_name()
                                .map(|n| n.to_string_lossy().into_owned())
                                .unwrap_or_else(|| "?".to_string());
                            println!(
                                "    {:>3}. {} · {} · {}",
                                item.position,
                                short_id(&download.id.to_string()),
                                download.status.as_str(),
                                name,
                            );
                        }
                        None => {
                            println!(
                                "    {:>3}. {} · missing",
                                item.position,
                                short_id(&item.download_id.to_string()),
                            );
                        }
                    }
                }
            }
            Ok(ExitCode::SUCCESS)
        }

        QueueCommands::Start { queue } => {
            let db = open_db_required()?;
            let queue = find_queue(&db, &queue)?;
            let scheduler = build_scheduler(db)?;
            scheduler
                .start_queue(&queue)
                .await
                .map_err(|e| e.to_string())?;
            println!("Queue '{}' started (up to {} concurrent).", queue.name, queue.max_concurrent);
            Ok(ExitCode::SUCCESS)
        }

        QueueCommands::Stop { queue } => {
            let db = open_db_required()?;
            let queue = find_queue(&db, &queue)?;
            let scheduler = build_scheduler(db)?;
            scheduler
                .stop_queue(queue.id)
                .await
                .map_err(|e| e.to_string())?;
            println!("Queue '{}' stopped (all its downloads are paused).", queue.name);
            Ok(ExitCode::SUCCESS)
        }

        QueueCommands::Run => {
            let db = open_db_required()?;
            let scheduler = build_scheduler(db)?;
            println!("Queue scheduler running — press Ctrl-C to stop.");
            // `run` consumes its Arc, so keep a clone to signal a graceful stop.
            let stopper = Arc::clone(&scheduler);
            let handle = tokio::spawn(async move { scheduler.run().await });
            let _ = tokio::signal::ctrl_c().await;
            println!("Stopping scheduler…");
            stopper.stop();
            let _ = handle.await;
            println!("Scheduler stopped.");
            Ok(ExitCode::SUCCESS)
        }
    }
}

/// Build a [`QueueScheduler`] sharing the engine's database handle.
fn build_scheduler(db: Database) -> Result<Arc<QueueScheduler>, String> {
    let engine = Arc::new(Engine::new(Some(db)));
    let db_arc = engine
        .db()
        .ok_or_else(|| "queue scheduler requires the database".to_string())?;
    Ok(Arc::new(QueueScheduler::new(Arc::clone(&engine), db_arc)))
}

fn find_queue(db: &Database, name_or_id: &str) -> Result<Queue, String> {
    let queues = db.get_queues().map_err(|e| e.to_string())?;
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
        .ok_or_else(|| format!("queue '{name_or_id}' not found"))
}

fn parse_download_id(value: &str) -> Result<Uuid, String> {
    Uuid::parse_str(value.trim())
        .map_err(|_| format!("'{value}' is not a valid download id (UUID)"))
}

fn short_id(id: &str) -> String {
    id.chars().take(8).collect()
}

fn describe_schedule(schedule: &QueueSchedule) -> String {
    match schedule {
        QueueSchedule::Immediate => "immediately".to_string(),
        QueueSchedule::Daily { hour, minute } => format!("daily at {hour:02}:{minute:02}"),
        QueueSchedule::Once(run_at) => {
            format!("once at {}", run_at.format("%Y-%m-%d %H:%M UTC"))
        }
    }
}

fn parse_daily_time(value: &str) -> Result<(u32, u32), String> {
    let (hour, minute) = value
        .split_once(':')
        .ok_or_else(|| format!("time '{value}' must look like HH:MM"))?;
    let hour: u32 = hour
        .trim()
        .parse()
        .map_err(|_| format!("invalid hour in '{value}'"))?;
    let minute: u32 = minute
        .trim()
        .parse()
        .map_err(|_| format!("invalid minute in '{value}'"))?;
    if hour > 23 {
        return Err(format!("hour must be 0-23 (got {hour})"));
    }
    if minute > 59 {
        return Err(format!("minute must be 0-59 (got {minute})"));
    }
    Ok((hour, minute))
}

fn parse_once_datetime(value: &str) -> Result<DateTime<Utc>, String> {
    let trimmed = value.trim();

    if let Ok(parsed) = DateTime::parse_from_rfc3339(trimmed) {
        return Ok(parsed.with_timezone(&Utc));
    }
    for format in ["%Y-%m-%d %H:%M", "%Y-%m-%dT%H:%M", "%Y-%m-%d %H:%M:%S"] {
        if let Ok(naive) = NaiveDateTime::parse_from_str(trimmed, format) {
            return Ok(naive.and_utc());
        }
    }
    if let Ok(date) = NaiveDate::parse_from_str(trimmed, "%Y-%m-%d") {
        return Ok(date
            .and_hms_opt(0, 0, 0)
            .ok_or_else(|| format!("invalid date '{value}'"))?
            .and_utc());
    }
    Err(format!(
        "cannot parse '{value}' — use \"YYYY-MM-DD HH:MM\" or RFC 3339"
    ))
}

fn parse_finish_action(value: &str) -> Result<QueueFinishAction, String> {
    match value.trim().to_ascii_lowercase().as_str() {
        "none" => Ok(QueueFinishAction::None),
        "shutdown" => Ok(QueueFinishAction::Shutdown),
        "sleep" => Ok(QueueFinishAction::Sleep),
        "hibernate" => Ok(QueueFinishAction::Hibernate),
        "exit_app" | "exit-app" | "exitapp" => Ok(QueueFinishAction::ExitApp),
        other => Err(format!(
            "unknown finish action '{other}' (choose: none, shutdown, sleep, hibernate, exit_app)"
        )),
    }
}

// ----------------------------------------------------------------------
// encryption
// ----------------------------------------------------------------------

const SALT_SETTING_KEY: &str = "encryption.salt";
const VERIFIER_SETTING_KEY: &str = "encryption.verifier";

fn cmd_encrypt(args: EncryptArgs) -> Result<ExitCode, String> {
    let db = open_db_required()?;
    let encryptor = unlocked_encryptor(&db, &args.password)?;

    if !args.file.is_file() {
        return Err(format!("{} is not a file", args.file.display()));
    }

    let output = args.output.clone().unwrap_or_else(|| {
        let mut path = args.file.as_os_str().to_os_string();
        path.push(".enc");
        path.into()
    });
    if let Some(parent) = output.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
        }
    }

    encryptor
        .encrypt_file(args.file.as_path(), Some(output.as_path()), args.remove)
        .map_err(|e| e.to_string())?;

    println!("Encrypted: {}", args.file.display());
    println!("Into:      {}", output.display());
    if args.remove {
        println!("Original removed.");
    }
    Ok(ExitCode::SUCCESS)
}

fn cmd_decrypt(args: DecryptArgs) -> Result<ExitCode, String> {
    let db = open_db_required()?;
    let encryptor = unlocked_encryptor(&db, &args.password)?;

    if !args.file.is_file() {
        return Err(format!("{} is not a file", args.file.display()));
    }

    let output = args.output.clone().unwrap_or_else(|| {
        let name = args
            .file
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "download".to_string());
        let stripped = name.strip_suffix(".enc").unwrap_or(&name);
        args.file.with_file_name(stripped)
    });
    if let Some(parent) = output.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
        }
    }

    encryptor
        .decrypt_file(args.file.as_path(), Some(output.as_path()), args.remove)
        .map_err(|e| e.to_string())?;

    println!("Decrypted: {}", args.file.display());
    println!("Into:      {}", output.display());
    if args.remove {
        println!("Encrypted copy removed.");
    }
    Ok(ExitCode::SUCCESS)
}

fn cmd_password(args: PasswordArgs) -> Result<ExitCode, String> {
    match args.command {
        PasswordCommands::Set { password } => {
            let db = open_db_required()?;
            let value = match password_from_source(&password)? {
                Some(value) => value,
                None => {
                    let first = prompt_password("New encryption password: ")?;
                    if first.is_empty() {
                        return Err("password must not be empty".to_string());
                    }
                    let second = prompt_password("Confirm password: ")?;
                    if first != second {
                        return Err("passwords do not match".to_string());
                    }
                    first
                }
            };

            // Fresh encryptor: generates the salt and derives the key.
            let mut probe = FileEncryptor::new();
            let salt = probe.set_password(&value).map_err(|e| e.to_string())?;
            let verifier = FileEncryptor::hash_password(&value).map_err(|e| e.to_string())?;

            db.set_setting(SALT_SETTING_KEY, &hex_encode(&salt))
                .map_err(|e| e.to_string())?;
            db.set_setting(VERIFIER_SETTING_KEY, &verifier)
                .map_err(|e| e.to_string())?;

            println!("Encryption password set (salt stored in the database).");
            println!("Remember this password — encrypted files cannot be recovered without it.");
            Ok(ExitCode::SUCCESS)
        }

        PasswordCommands::Check { password } => {
            let db = open_db_required()?;
            let salt = read_stored_salt(&db)?;
            let verifier = read_stored_verifier(&db)?;
            let value = resolve_password(&password)?;

            FileEncryptor::verify_password_hash(&value, &verifier)
                .map_err(|_| "wrong password".to_string())?;
            // Also make sure the salt still derives a working key.
            let mut probe = FileEncryptor::new();
            probe.unlock(&value, &salt).map_err(|e| e.to_string())?;
            println!("Password OK — encryption is configured correctly.");
            Ok(ExitCode::SUCCESS)
        }

        PasswordCommands::Status => {
            let db = open_db_required()?;
            let salt = db.get_setting(SALT_SETTING_KEY).map_err(|e| e.to_string())?;
            let verifier = db
                .get_setting(VERIFIER_SETTING_KEY)
                .map_err(|e| e.to_string())?;
            match (salt, verifier) {
                (Some(_), Some(_)) => {
                    println!("Encryption password: configured.");
                    println!("Salt: stored · Verifier: stored.");
                    println!("Use `odm password check` to verify a password.");
                }
                _ => {
                    println!("Encryption password: not configured.");
                    println!("Run `odm password set` to configure it.");
                }
            }
            Ok(ExitCode::SUCCESS)
        }
    }
}

/// Build a [`FileEncryptor`] unlocked with the password from `source`,
/// verifying it against the stored verifier first.
fn unlocked_encryptor(db: &Database, source: &PasswordSource) -> Result<FileEncryptor, String> {
    let salt = read_stored_salt(db)?;
    let verifier = read_stored_verifier(db)?;
    let value = resolve_password(source)?;

    FileEncryptor::verify_password_hash(&value, &verifier)
        .map_err(|_| "wrong password".to_string())?;

    let mut encryptor = FileEncryptor::new();
    encryptor.unlock(&value, &salt).map_err(|e| e.to_string())?;
    Ok(encryptor)
}

fn read_stored_salt(db: &Database) -> Result<[u8; 16], String> {
    let stored = db
        .get_setting(SALT_SETTING_KEY)
        .map_err(|e| e.to_string())?
        .ok_or_else(|| {
            "no encryption password set yet — run `odm password set` first".to_string()
        })?;
    hex_decode_16(&stored)
}

fn read_stored_verifier(db: &Database) -> Result<String, String> {
    db.get_setting(VERIFIER_SETTING_KEY)
        .map_err(|e| e.to_string())?
        .ok_or_else(|| {
            "no encryption password set yet — run `odm password set` first".to_string()
        })
}

fn resolve_password(source: &PasswordSource) -> Result<String, String> {
    match password_from_source(source)? {
        Some(value) => Ok(value),
        None => prompt_password("Encryption password: "),
    }
}

fn password_from_source(source: &PasswordSource) -> Result<Option<String>, String> {
    if let Some(value) = source
        .password
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty())
    {
        return Ok(Some(value.to_string()));
    }
    if let Some(path) = &source.password_file {
        let content = std::fs::read_to_string(path)
            .map_err(|e| format!("cannot read {}: {e}", path.display()))?;
        let value = content.trim().to_string();
        if value.is_empty() {
            return Err(format!("{} is empty", path.display()));
        }
        return Ok(Some(value));
    }
    if let Ok(value) = std::env::var("ODM_ENCRYPTION_PASSWORD") {
        if !value.is_empty() {
            return Ok(Some(value));
        }
    }
    Ok(None)
}

fn prompt_password(prompt: &str) -> Result<String, String> {
    rpassword::prompt_password(prompt).map_err(|e| format!("cannot read password: {e}"))
}

fn open_db_required() -> Result<Database, String> {
    let path = default_db_path();
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
    }
    Database::open(&path).map_err(|e| format!("cannot open {}: {e}", path.display()))
}

fn hex_encode(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn hex_decode_16(value: &str) -> Result<[u8; 16], String> {
    if value.len() != 32 {
        return Err(format!(
            "stored encryption salt is corrupt (expected 32 hex chars, got {})",
            value.len()
        ));
    }
    let mut out = [0u8; 16];
    for (index, chunk) in value.as_bytes().chunks(2).enumerate() {
        let hex =
            std::str::from_utf8(chunk).map_err(|_| "stored salt is not valid UTF-8".to_string())?;
        out[index] = u8::from_str_radix(hex, 16)
            .map_err(|_| "stored salt is not hexadecimal".to_string())?;
    }
    Ok(out)
}

// ----------------------------------------------------------------------
// Helpers
// ----------------------------------------------------------------------

fn parse_preset(value: &str) -> Result<u32, String> {
    value
        .parse::<ConnectionPreset>()
        .map(|preset| preset.connections())
}

fn parse_speed_limit(value: &str) -> Result<u64, String> {
    let text = value.trim().to_ascii_lowercase();
    if text.is_empty() {
        return Err("empty speed limit".to_string());
    }
    let split = text
        .find(|c: char| !(c.is_ascii_digit() || c == '.'))
        .unwrap_or(text.len());
    let (number, suffix) = text.split_at(split);
    let number: f64 = number
        .parse()
        .map_err(|_| format!("invalid speed limit '{value}'"))?;
    let multiplier: f64 = match suffix.trim() {
        "" | "b" | "b/s" | "bps" => 1.0,
        "k" | "kb" | "kib" | "k/s" | "kb/s" | "kbps" => 1024.0,
        "m" | "mb" | "mib" | "m/s" | "mb/s" | "mbps" => 1024.0 * 1024.0,
        "g" | "gb" | "gib" | "g/s" | "gb/s" | "gbps" => 1024.0 * 1024.0 * 1024.0,
        other => return Err(format!("unknown speed unit '{other}'")),
    };
    let bytes = number * multiplier;
    if !bytes.is_finite() || bytes < 1.0 {
        return Err(format!("speed limit must be at least 1 byte/s (got '{value}')"));
    }
    Ok(bytes as u64)
}

fn parse_checksum(value: &str) -> Result<(String, String), String> {
    let (algorithm, expected) = value
        .split_once(':')
        .ok_or_else(|| "checksum must look like ALGO:HEX (e.g. sha256:abc123…)".to_string())?;
    let algorithm = ChecksumAlgorithm::parse(algorithm).map_err(|e| e.to_string())?;
    let expected = expected.trim();
    if expected.is_empty() {
        return Err("checksum value is empty".to_string());
    }
    let hex = expected
        .strip_prefix("0x")
        .or_else(|| expected.strip_prefix("0X"))
        .unwrap_or(expected);
    if !hex.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err("checksum value must be hexadecimal".to_string());
    }
    Ok((algorithm.as_str().to_string(), expected.to_string()))
}

fn resolve_debrid_key(provided: Option<&str>) -> Result<String, String> {
    let key = provided
        .map(|key| key.trim().to_string())
        .filter(|key| !key.is_empty())
        .or_else(|| {
            std::env::var("MDM_DEBRID_KEY")
                .ok()
                .map(|key| key.trim().to_string())
                .filter(|key| !key.is_empty())
        })
        .ok_or_else(|| {
            "debrid API key missing: pass --key/--debrid-key or set MDM_DEBRID_KEY".to_string()
        })?;
    Ok(key)
}

fn resolve_destination(url: &Url, output: Option<&Path>) -> PathBuf {
    let filename = filename_from_url(url);
    match output {
        Some(path) => {
            let looks_like_dir = path.is_dir()
                || path
                    .to_str()
                    .map(|s| s.ends_with('/') || s.ends_with('\\'))
                    .unwrap_or(false);
            if looks_like_dir {
                path.join(filename)
            } else {
                path.to_path_buf()
            }
        }
        None => PathBuf::from(filename),
    }
}

fn filename_from_url(url: &Url) -> String {
    let raw = url
        .path_segments()
        .and_then(|mut segments| segments.next_back())
        .filter(|segment| !segment.is_empty())
        .unwrap_or("download.bin");
    let decoded = percent_encoding::percent_decode_str(raw)
        .decode_utf8_lossy()
        .into_owned();
    let cleaned: String = decoded
        .chars()
        .map(|c| if c == '/' || c == '\\' || c == '\0' { '_' } else { c })
        .collect();
    if cleaned.is_empty() {
        "download.bin".to_string()
    } else {
        cleaned
    }
}

fn open_db(no_db: bool) -> Result<Option<Database>, String> {
    if no_db {
        return Ok(None);
    }
    let path = default_db_path();
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
    }
    let db = Database::open(&path).map_err(|e| format!("cannot open {}: {e}", path.display()))?;
    Ok(Some(db))
}

fn default_db_path() -> PathBuf {
    dirs::data_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join("our-download-manager")
        .join("downloads.db")
}

/// Human-readable byte size (1024-based).
fn format_bytes(bytes: u64) -> String {
    const UNITS: [&str; 5] = ["B", "KiB", "MiB", "GiB", "TiB"];
    let mut value = bytes as f64;
    let mut unit = 0;
    while value >= 1024.0 && unit < UNITS.len() - 1 {
        value /= 1024.0;
        unit += 1;
    }
    if unit == 0 {
        format!("{bytes} B")
    } else {
        format!("{value:.2} {}", UNITS[unit])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_connection_presets_from_cli() {
        assert_eq!(parse_preset("4").unwrap(), 4);
        assert_eq!(parse_preset("8").unwrap(), 8);
        assert_eq!(parse_preset("16").unwrap(), 16);
        assert_eq!(parse_preset("32").unwrap(), 32);
        assert!(parse_preset("12").is_err());
        assert!(parse_preset("0").is_err());
    }

    #[test]
    fn parses_speed_limits() {
        assert_eq!(parse_speed_limit("1048576").unwrap(), 1_048_576);
        assert_eq!(parse_speed_limit("500K").unwrap(), 512_000);
        assert_eq!(parse_speed_limit("2m").unwrap(), 2 * 1_048_576);
        assert_eq!(parse_speed_limit("1.5 MB/s").unwrap(), (1.5 * 1_048_576.0) as u64);
        assert_eq!(parse_speed_limit("1G").unwrap(), 1024 * 1_048_576);
        assert!(parse_speed_limit("0").is_err());
        assert!(parse_speed_limit("fast").is_err());
        assert!(parse_speed_limit("10XB").is_err());
    }

    #[test]
    fn parses_checksums() {
        let (alg, hex) = parse_checksum("sha256:ABCDEF").unwrap();
        assert_eq!(alg, "sha256");
        assert_eq!(hex, "ABCDEF");
        let (alg, hex) = parse_checksum("SHA-1:0123abcd").unwrap();
        assert_eq!(alg, "sha1");
        assert_eq!(hex, "0123abcd");
        let (alg, hex) = parse_checksum("crc32:0xdeadbeef").unwrap();
        assert_eq!(alg, "crc32");
        assert_eq!(hex, "0xdeadbeef");
        assert!(parse_checksum("sha256").is_err());
        assert!(parse_checksum("nope:abc").is_err());
        assert!(parse_checksum("sha256:xyz").is_err());
    }

    #[test]
    fn resolves_destinations() {
        let url: Url = "https://example.com/files/My%20Video.mp4?token=1".parse().unwrap();
        assert_eq!(filename_from_url(&url), "My Video.mp4");
        assert_eq!(
            resolve_destination(&url, None),
            PathBuf::from("My Video.mp4")
        );
        assert_eq!(
            resolve_destination(&url, Some(Path::new("/tmp/out/"))),
            PathBuf::from("/tmp/out/My Video.mp4")
        );
        assert_eq!(
            resolve_destination(&url, Some(Path::new("/tmp/custom.bin"))),
            PathBuf::from("/tmp/custom.bin")
        );

        let root: Url = "https://example.com/".parse().unwrap();
        assert_eq!(filename_from_url(&root), "download.bin");
    }

    #[test]
    fn formats_byte_sizes() {
        assert_eq!(format_bytes(0), "0 B");
        assert_eq!(format_bytes(512), "512 B");
        assert_eq!(format_bytes(1024), "1.00 KiB");
        assert_eq!(format_bytes(5 * 1024 * 1024), "5.00 MiB");
    }

    #[test]
    fn parses_daily_times() {
        assert_eq!(parse_daily_time("02:30").unwrap(), (2, 30));
        assert_eq!(parse_daily_time("23:59").unwrap(), (23, 59));
        assert_eq!(parse_daily_time(" 0:05 ").unwrap(), (0, 5));
        assert!(parse_daily_time("24:00").is_err());
        assert!(parse_daily_time("12:60").is_err());
        assert!(parse_daily_time("noon").is_err());
        assert!(parse_daily_time("12").is_err());
    }

    #[test]
    fn parses_once_datetimes() {
        let parsed = parse_once_datetime("2026-12-20 14:30").unwrap();
        assert_eq!(parsed.format("%Y-%m-%d %H:%M").to_string(), "2026-12-20 14:30");

        let parsed = parse_once_datetime("2026-12-20T14:30:00Z").unwrap();
        assert_eq!(parsed.format("%Y-%m-%d %H:%M").to_string(), "2026-12-20 14:30");

        let parsed = parse_once_datetime("2026-12-20").unwrap();
        assert_eq!(parsed.format("%Y-%m-%d %H:%M").to_string(), "2026-12-20 00:00");

        assert!(parse_once_datetime("soon").is_err());
    }

    #[test]
    fn parses_finish_actions() {
        assert_eq!(
            parse_finish_action("none").unwrap(),
            QueueFinishAction::None
        );
        assert_eq!(
            parse_finish_action("Shutdown").unwrap(),
            QueueFinishAction::Shutdown
        );
        assert_eq!(
            parse_finish_action(" exit_app ").unwrap(),
            QueueFinishAction::ExitApp
        );
        assert_eq!(
            parse_finish_action("exit-app").unwrap(),
            QueueFinishAction::ExitApp
        );
        assert!(parse_finish_action("reboot").is_err());
    }

    #[test]
    fn describes_schedules() {
        assert_eq!(describe_schedule(&QueueSchedule::Immediate), "immediately");
        assert_eq!(
            describe_schedule(&QueueSchedule::Daily { hour: 3, minute: 5 }),
            "daily at 03:05"
        );
        let when: DateTime<Utc> = "2026-12-20T14:30:00Z".parse().unwrap();
        assert_eq!(
            describe_schedule(&QueueSchedule::Once(when)),
            "once at 2026-12-20 14:30 UTC"
        );
    }

    #[test]
    fn hex_round_trips() {
        let bytes = [0xde, 0xad, 0xbe, 0xef, 0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xaa, 0xbb];
        let encoded = hex_encode(&bytes);
        assert_eq!(encoded.len(), 32);
        assert_eq!(hex_decode_16(&encoded).unwrap(), bytes);
        assert!(hex_decode_16("tooshort").is_err());
        assert!(hex_decode_16(&"zz".repeat(16)).is_err());
    }

    #[test]
    fn queue_crud_round_trips_through_sqlite() {
        let dir = std::env::temp_dir().join(format!("odm-cli-queue-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let db_path = dir.join("queue.db");
        let db = Database::open(&db_path).unwrap();

        let queue = Queue::new(
            "Nightly".to_string(),
            4,
            QueueSchedule::Daily { hour: 2, minute: 30 },
            QueueFinishAction::Shutdown,
            true,
        );
        let id = db.insert_queue(&queue).unwrap();

        let queues = db.get_queues().unwrap();
        assert_eq!(queues.len(), 1);
        assert_eq!(queues[0].id, id);
        assert_eq!(queues[0].name, "Nightly");
        assert_eq!(queues[0].max_concurrent, 4);
        assert_eq!(
            queues[0].schedule,
            QueueSchedule::Daily { hour: 2, minute: 30 }
        );
        assert_eq!(queues[0].finish_action, QueueFinishAction::Shutdown);
        assert!(queues[0].start_on_startup);

        // find_queue resolves by name (case-insensitive) and by id.
        let by_name = find_queue(&db, "nightly").unwrap();
        assert_eq!(by_name.id, id);
        let by_id = find_queue(&db, &id.to_string()).unwrap();
        assert_eq!(by_id.name, "Nightly");
        assert!(find_queue(&db, "missing").is_err());

        std::fs::remove_dir_all(&dir).unwrap();
    }
}
