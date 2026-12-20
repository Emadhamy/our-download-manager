//! FTP and FTPS (explicit AUTH TLS) support.
//!
//! Plain `ftp://` uses a TCP control connection; `ftps://` upgrades it with
//! rustls. Transfers are binary, resume with the FTP `REST` command, and reuse
//! the session-wide speed limiter and progress reporter.

use std::sync::atomic::Ordering;
use std::sync::Arc;

use suppaftp::tokio::{
    AsyncFtpStream, AsyncRustlsConnector, AsyncRustlsFtpStream, ImplAsyncFtpStream, TokioTlsStream,
};
use suppaftp::types::FileType;
use suppaftp::FtpError;
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tracing::debug;
use url::Url;

use crate::session::TransferOutcome;
use crate::{DownloadSession, EngineError, ProbeInfo};

/// Default control port for FTP and implicit FTPS.
const FTP_PORT: u16 = 21;

/// Probe an FTP/FTPS URL with `SIZE`.
pub(crate) async fn probe(url: &Url) -> Result<ProbeInfo, EngineError> {
    let host = host_of(url)?;
    let port = url.port().unwrap_or(FTP_PORT);

    if url.scheme() == "ftps" {
        let stream = connect_tls(&host, port).await?;
        probe_on(stream, url).await
    } else {
        let stream = AsyncFtpStream::connect((host.as_str(), port))
            .await
            .map_err(map_ftp_error)?;
        probe_on(stream, url).await
    }
}

async fn probe_on<T>(
    mut stream: ImplAsyncFtpStream<T>,
    url: &Url,
) -> Result<ProbeInfo, EngineError>
where
    T: TokioTlsStream + Send,
{
    login(&mut stream, url).await?;
    let path = remote_path(url)?;
    let size = stream.size(&path).await.ok().map(|size| size as u64);
    let _ = stream.quit().await;
    debug!("FTP probe {:?}: size={size:?}", url);

    Ok(ProbeInfo {
        supports_ranges: true, // via the REST command
        content_length: size,
        ..ProbeInfo::default()
    })
}

impl DownloadSession {
    /// Run an FTP or FTPS download.
    pub(crate) async fn ftp_download(
        self: Arc<Self>,
    ) -> Result<TransferOutcome, EngineError> {
        let url = self.download.read().await.final_url.clone();
        let total = self.probe.read().await.content_length.unwrap_or(0);
        let offset = self.prepare_single(total, true).await?;

        if total > 0 && offset >= total {
            return Ok(TransferOutcome::Completed);
        }

        self.spawn_progress_reporter(total).await;
        let mut attempt = 0u32;

        let result = loop {
            if self.is_cancelled() {
                break Ok(TransferOutcome::Cancelled);
            }

            match self.ftp_attempt(&url).await {
                Ok(outcome) => break Ok(outcome),
                Err(err) => {
                    if self.is_cancelled() {
                        break Ok(TransferOutcome::Cancelled);
                    }
                    if !err.is_retryable() || !self.retry.allows(attempt) {
                        break Err(err);
                    }

                    attempt += 1;
                    self.emit_retry(attempt, &err);
                    self.retry.wait(attempt).await;

                    let part = self.part_path().await;
                    let current = tokio::fs::metadata(part)
                        .await
                        .map(|meta| meta.len())
                        .unwrap_or(0);
                    if total > 0 && current >= total {
                        break Ok(TransferOutcome::Completed);
                    }
                }
            }
        };

        self.stop_reporter().await;
        result
    }

    async fn ftp_attempt(&self, url: &Url) -> Result<TransferOutcome, EngineError> {
        let host = host_of(url)?;
        let port = url.port().unwrap_or(FTP_PORT);

        if url.scheme() == "ftps" {
            let stream = connect_tls(&host, port).await?;
            self.transfer_on(stream, url).await
        } else {
            let stream = AsyncFtpStream::connect((host.as_str(), port))
                .await
                .map_err(map_ftp_error)?;
            self.transfer_on(stream, url).await
        }
    }

    async fn transfer_on<T>(
        &self,
        mut stream: ImplAsyncFtpStream<T>,
        url: &Url,
    ) -> Result<TransferOutcome, EngineError>
    where
        T: TokioTlsStream + Send,
    {
        login(&mut stream, url).await?;
        let path = remote_path(url)?;
        let part_path = self.part_path().await;

        let offset = tokio::fs::metadata(&part_path)
            .await
            .map(|meta| meta.len())
            .unwrap_or(0);

        if offset > 0 {
            stream
                .resume_transfer(usize::try_from(offset).unwrap_or(usize::MAX))
                .await
                .map_err(map_ftp_error)?;
        }

        let mut data = stream
            .retr_as_stream(&path)
            .await
            .map_err(map_ftp_error)?;

        let mut file = tokio::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(&part_path)
            .await?;

        if offset == 0 {
            file.set_len(0).await?;
        }
        file.seek(std::io::SeekFrom::Start(offset)).await?;

        let mut position = offset;
        let mut buffer = vec![0u8; 64 * 1024];

        loop {
            let read = data.read(&mut buffer).await?;
            if read == 0 {
                break;
            }

            if !self.wait_while_paused().await {
                return Ok(TransferOutcome::Cancelled);
            }

            self.limiter.acquire(read as u64).await;

            if self.is_cancelled() {
                return Ok(TransferOutcome::Cancelled);
            }

            file.write_all(&buffer[..read]).await?;
            position += read as u64;
            self.bytes_downloaded.store(position, Ordering::SeqCst);
        }

        file.flush().await?;
        drop(file);

        data.finish().await.map_err(map_ftp_error)?;
        let _ = stream.quit().await;

        Ok(TransferOutcome::Completed)
    }
}

async fn connect_tls(
    host: &str,
    port: u16,
) -> Result<ImplAsyncFtpStream<suppaftp::tokio::AsyncRustlsStream>, EngineError> {
    let connector = build_tls_connector()?;
    let stream = AsyncRustlsFtpStream::connect((host, port))
        .await
        .map_err(map_ftp_error)?;
    stream
        .into_secure(connector, host)
        .await
        .map_err(map_ftp_error)
}

fn build_tls_connector() -> Result<AsyncRustlsConnector, EngineError> {
    use suppaftp::rustls::{ClientConfig, RootCertStore};

    let mut roots = RootCertStore::empty();
    roots.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());

    let provider = Arc::new(suppaftp::rustls::crypto::aws_lc_rs::default_provider());
    let config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(|e| EngineError::Ftp(e.to_string()))?
        .with_root_certificates(roots)
        .with_no_client_auth();

    let connector = suppaftp::tokio_rustls::TlsConnector::from(Arc::new(config));
    Ok(AsyncRustlsConnector::from(connector))
}

async fn login<T>(stream: &mut ImplAsyncFtpStream<T>, url: &Url) -> Result<(), EngineError>
where
    T: TokioTlsStream + Send,
{
    let username = percent_decode(url.username());
    let password = match url.password() {
        Some(password) => percent_decode(password),
        None => String::new(),
    };
    let (username, password) = if username.is_empty() {
        ("anonymous".to_string(), "anonymous@".to_string())
    } else {
        (username, password)
    };

    stream
        .login(&username, &password)
        .await
        .map_err(map_ftp_error)?;
    stream
        .transfer_type(FileType::Binary)
        .await
        .map_err(map_ftp_error)?;
    Ok(())
}

fn host_of(url: &Url) -> Result<String, EngineError> {
    url.host_str()
        .map(|host| host.to_string())
        .ok_or_else(|| EngineError::InvalidState("FTP URL has no host".to_string()))
}

fn remote_path(url: &Url) -> Result<String, EngineError> {
    let path = percent_decode(url.path());
    if path.is_empty() || path == "/" {
        return Err(EngineError::InvalidState(
            "FTP URL has no file path".to_string(),
        ));
    }
    Ok(path)
}

fn percent_decode(value: &str) -> String {
    percent_encoding::percent_decode_str(value)
        .decode_utf8_lossy()
        .into_owned()
}

fn map_ftp_error(error: FtpError) -> EngineError {
    let message = error.to_string();
    match error {
        FtpError::ConnectionError(_) | FtpError::InvalidAddress(_) => {
            EngineError::Network(message)
        }
        _ => EngineError::Ftp(message),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_host_and_default_port() {
        let url = Url::parse("ftp://user:pass@example.com/pub/file.zip").unwrap();
        assert_eq!(host_of(&url).unwrap(), "example.com");
        assert_eq!(url.port().unwrap_or(FTP_PORT), 21);

        let url = Url::parse("ftps://example.com:2121/file.zip").unwrap();
        assert_eq!(host_of(&url).unwrap(), "example.com");
        assert_eq!(url.port().unwrap_or(FTP_PORT), 2121);
    }

    #[test]
    fn decodes_remote_path() {
        let url = Url::parse("ftp://example.com/pub/my%20file.zip").unwrap();
        assert_eq!(remote_path(&url).unwrap(), "/pub/my file.zip");

        let url = Url::parse("ftp://example.com/").unwrap();
        assert!(remote_path(&url).is_err());
    }

    #[test]
    fn decodes_credentials() {
        assert_eq!(percent_decode("user%40name"), "user@name");
        assert_eq!(percent_decode("p%20w"), "p w");
    }

    #[test]
    fn protocol_errors_are_not_retryable() {
        let err = map_ftp_error(FtpError::BadResponse);
        assert!(!matches!(err, EngineError::Network(_)));
    }
}
