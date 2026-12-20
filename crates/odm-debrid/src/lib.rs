//! Debrid service support for Our Download Manager.
//!
//! A debrid account turns file-hoster links into direct, full-speed download
//! URLs. Five services are supported:
//!
//! * Real-Debrid (`realdebrid`)
//! * AllDebrid (`alldebrid`)
//! * Premiumize (`premiumize`)
//! * TorBox (`torbox`)
//! * Mega-Debrid (`megadebrid`)
//!
//! Each service gets its API key from the caller (stored in the app config or
//! passed through the CLI); nothing is persisted by this crate.

use std::str::FromStr;
use std::time::Duration;

use serde_json::Value;
use thiserror::Error;

/// User agent sent with every debrid API request.
pub const USER_AGENT: &str = concat!("OurDownloadManager/", env!("CARGO_PKG_VERSION"));

/// The debrid services supported out of the box.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum DebridService {
    RealDebrid,
    AllDebrid,
    Premiumize,
    TorBox,
    MegaDebrid,
}

impl DebridService {
    /// All supported services in display order.
    pub const ALL: [DebridService; 5] = [
        DebridService::RealDebrid,
        DebridService::AllDebrid,
        DebridService::Premiumize,
        DebridService::TorBox,
        DebridService::MegaDebrid,
    ];

    /// Canonical identifier used in configuration, CLI and API.
    pub const fn id(self) -> &'static str {
        match self {
            DebridService::RealDebrid => "realdebrid",
            DebridService::AllDebrid => "alldebrid",
            DebridService::Premiumize => "premiumize",
            DebridService::TorBox => "torbox",
            DebridService::MegaDebrid => "megadebrid",
        }
    }

    /// Human-readable name.
    pub const fn display_name(self) -> &'static str {
        match self {
            DebridService::RealDebrid => "Real-Debrid",
            DebridService::AllDebrid => "AllDebrid",
            DebridService::Premiumize => "Premiumize",
            DebridService::TorBox => "TorBox",
            DebridService::MegaDebrid => "Mega-Debrid",
        }
    }

    /// Default API base URL.
    pub const fn api_base(self) -> &'static str {
        match self {
            DebridService::RealDebrid => "https://api.real-debrid.com",
            DebridService::AllDebrid => "https://api.alldebrid.com",
            DebridService::Premiumize => "https://www.premiumize.me",
            DebridService::TorBox => "https://api.torbox.app",
            DebridService::MegaDebrid => "https://www.mega-debrid.eu",
        }
    }
}

impl FromStr for DebridService {
    type Err = DebridError;

    fn from_str(value: &str) -> Result<Self, Self::Err> {
        let normalized: String = value
            .trim()
            .to_ascii_lowercase()
            .chars()
            .filter(|c| c.is_ascii_alphanumeric())
            .collect();
        match normalized.as_str() {
            "realdebrid" | "rd" => Ok(DebridService::RealDebrid),
            "alldebrid" | "ad" => Ok(DebridService::AllDebrid),
            "premiumize" | "premiumize.me" | "pm" => Ok(DebridService::Premiumize),
            "torbox" | "tb" => Ok(DebridService::TorBox),
            "megadebrid" | "md" => Ok(DebridService::MegaDebrid),
            _ => Err(DebridError::UnknownService(value.to_string())),
        }
    }
}

impl std::fmt::Display for DebridService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.id())
    }
}

/// A direct download link returned by a debrid service.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnrestrictedLink {
    /// Direct URL that can be handed to the download engine.
    pub url: String,
    /// Suggested file name, when the service provides one.
    pub filename: Option<String>,
    /// File size in bytes, when the service provides one.
    pub filesize: Option<u64>,
}

/// Errors returned by the debrid client.
#[derive(Error, Debug)]
pub enum DebridError {
    #[error("unknown debrid service: {0}")]
    UnknownService(String),
    #[error("API key is empty")]
    MissingApiKey,
    #[error("network error talking to {service}: {message}")]
    Network {
        service: &'static str,
        message: String,
    },
    #[error("{service} returned HTTP {status}: {body}")]
    HttpStatus {
        service: &'static str,
        status: u16,
        body: String,
    },
    #[error("{service} rejected the link: {message}")]
    Api {
        service: &'static str,
        message: String,
    },
    #[error("could not parse {service} response: {message}")]
    Parse {
        service: &'static str,
        message: String,
    },
}

/// Client for the five supported debrid services.
pub struct DebridClient {
    http: reqwest::Client,
    base_url: Option<String>,
}

impl Default for DebridClient {
    fn default() -> Self {
        Self::new()
    }
}

impl DebridClient {
    /// Create a client that talks to the real service endpoints.
    pub fn new() -> Self {
        let http = reqwest::Client::builder()
            .user_agent(USER_AGENT)
            .connect_timeout(Duration::from_secs(15))
            .timeout(Duration::from_secs(60))
            .build()
            .unwrap_or_else(|_| reqwest::Client::new());
        Self {
            http,
            base_url: None,
        }
    }

    /// Create a client that sends every request to `base_url` instead of the
    /// real services. Useful for tests and local proxies.
    pub fn with_base_url(base_url: impl Into<String>) -> Self {
        let mut client = Self::new();
        client.base_url = Some(base_url.into().trim_end_matches('/').to_string());
        client
    }

    fn base(&self, service: DebridService) -> String {
        self.base_url
            .clone()
            .unwrap_or_else(|| service.api_base().to_string())
    }

    /// Turn a hoster link into a direct download URL.
    pub async fn unrestrict(
        &self,
        service: DebridService,
        api_key: &str,
        link: &str,
    ) -> Result<UnrestrictedLink, DebridError> {
        let api_key = api_key.trim();
        if api_key.is_empty() {
            return Err(DebridError::MissingApiKey);
        }
        let link = link.trim();
        if link.is_empty() {
            return Err(DebridError::Api {
                service: service.display_name(),
                message: "empty link".to_string(),
            });
        }

        let result = match service {
            DebridService::RealDebrid => self.realdebrid(api_key, link).await,
            DebridService::AllDebrid => self.alldebrid(api_key, link).await,
            DebridService::Premiumize => self.premiumize(api_key, link).await,
            DebridService::TorBox => self.torbox(api_key, link).await,
            DebridService::MegaDebrid => self.megadebrid(api_key, link).await,
        }?;

        if result.url.is_empty() {
            return Err(DebridError::Api {
                service: service.display_name(),
                message: "service returned an empty download URL".to_string(),
            });
        }
        Ok(result)
    }

    async fn realdebrid(
        &self,
        api_key: &str,
        link: &str,
    ) -> Result<UnrestrictedLink, DebridError> {
        let service = DebridService::RealDebrid;
        let response = self
            .http
            .post(format!("{}/rest/1.0/unrestrict/link", self.base(service)))
            .bearer_auth(api_key)
            .form(&[("link", link)])
            .send()
            .await
            .map_err(|e| network_error(service, e))?;
        let value = json_or_error(service, response).await?;

        let url = field_str(&value, &["download"]).unwrap_or_default();
        if url.is_empty() {
            return Err(api_error(service, &value, "no download link in response"));
        }
        Ok(UnrestrictedLink {
            url,
            filename: field_str(&value, &["filename"]),
            filesize: field_u64(&value, &["filesize", "file_size"]),
        })
    }

    async fn alldebrid(&self, api_key: &str, link: &str) -> Result<UnrestrictedLink, DebridError> {
        let service = DebridService::AllDebrid;
        let response = self
            .http
            .post(format!("{}/v4/link/unlock", self.base(service)))
            .query(&[
                ("agent", "our-download-manager"),
                ("apikey", api_key),
            ])
            .form(&[("link", link)])
            .send()
            .await
            .map_err(|e| network_error(service, e))?;
        let value = json_or_error(service, response).await?;

        let status = field_str(&value, &["status"]).unwrap_or_default();
        let data = value.get("data").cloned().unwrap_or(Value::Null);
        let url = field_str(&data, &["link", "download"]).unwrap_or_default();

        if status.eq_ignore_ascii_case("error") || url.is_empty() {
            return Err(api_error(
                service,
                &value,
                "unlock did not return a link",
            ));
        }
        Ok(UnrestrictedLink {
            url,
            filename: field_str(&data, &["filename", "name"]),
            filesize: field_u64(&data, &["filesize", "size"]),
        })
    }

    async fn premiumize(&self, api_key: &str, link: &str) -> Result<UnrestrictedLink, DebridError> {
        let service = DebridService::Premiumize;
        let response = self
            .http
            .get(format!("{}/api/transfer/directdl", self.base(service)))
            .query(&[("apikey", api_key), ("src", link)])
            .send()
            .await
            .map_err(|e| network_error(service, e))?;
        let value = json_or_error(service, response).await?;

        // `content` is normally an array of resolved files.
        let content = value.get("content").cloned().unwrap_or(Value::Null);
        let url = field_str(&content, &["link", "stream_link", "download"])
            .or_else(|| field_str(&value, &["link", "download"]))
            .unwrap_or_default();
        if url.is_empty() {
            return Err(api_error(service, &value, "no link in response"));
        }
        let filename = field_str(&content, &["path", "filename", "name"])
            .map(|path| path.rsplit('/').next().unwrap_or(&path).to_string());
        let filesize = field_u64(&content, &["size", "filesize"]);
        Ok(UnrestrictedLink {
            url,
            filename,
            filesize,
        })
    }

    async fn torbox(&self, api_key: &str, link: &str) -> Result<UnrestrictedLink, DebridError> {
        let service = DebridService::TorBox;
        let response = self
            .http
            .post(format!("{}/v1/api/webdl/createwebdownload", self.base(service)))
            .bearer_auth(api_key)
            .form(&[("url", link)])
            .send()
            .await
            .map_err(|e| network_error(service, e))?;
        let value = json_or_error(service, response).await?;

        let success = value
            .get("success")
            .and_then(Value::as_bool)
            .unwrap_or(true);
        let data = value.get("data").cloned().unwrap_or(Value::Null);
        let url = field_str(&data, &["download_url", "download_link", "link", "download", "url"])
            .or_else(|| field_str(&value, &["download_url", "download_link", "link", "download"]))
            .unwrap_or_default();

        if !success || url.is_empty() {
            return Err(api_error(service, &value, "no download URL in response"));
        }
        Ok(UnrestrictedLink {
            url,
            filename: field_str(&data, &["name", "filename"]),
            filesize: field_u64(&data, &["size", "filesize"]),
        })
    }

    async fn megadebrid(&self, api_key: &str, link: &str) -> Result<UnrestrictedLink, DebridError> {
        let service = DebridService::MegaDebrid;
        let response = self
            .http
            .get(format!("{}/api.php", self.base(service)))
            .query(&[
                ("action", "getLink"),
                ("token", api_key),
                ("link", link),
            ])
            .send()
            .await
            .map_err(|e| network_error(service, e))?;
        let value = json_or_error(service, response).await?;

        let nested = value.get("response").cloned().unwrap_or(Value::Null);
        let url = field_str(&nested, &["link", "download", "url"])
            .or_else(|| field_str(&value, &["link", "download", "url"]))
            .or_else(|| match &value {
                Value::String(s) if s.starts_with("http") => Some(s.clone()),
                _ => None,
            })
            .unwrap_or_default();
        if url.is_empty() {
            return Err(api_error(service, &value, "no link in response"));
        }
        Ok(UnrestrictedLink {
            url,
            filename: field_str(&nested, &["filename", "name"]),
            filesize: field_u64(&nested, &["filesize", "size", "file_size"]),
        })
    }
}

fn network_error(service: DebridService, error: reqwest::Error) -> DebridError {
    DebridError::Network {
        service: service.display_name(),
        message: error.to_string(),
    }
}

/// Read a JSON body, turning HTTP errors into `DebridError::HttpStatus`.
async fn json_or_error(
    service: DebridService,
    response: reqwest::Response,
) -> Result<Value, DebridError> {
    let status = response.status();
    let text = response.text().await.map_err(|e| DebridError::Network {
        service: service.display_name(),
        message: e.to_string(),
    })?;

    if !status.is_success() {
        return Err(DebridError::HttpStatus {
            service: service.display_name(),
            status: status.as_u16(),
            body: truncate(&text, 300),
        });
    }

    serde_json::from_str(&text).map_err(|e| DebridError::Parse {
        service: service.display_name(),
        message: format!("{e}: {}", truncate(&text, 200)),
    })
}

/// Build an error from a service JSON payload, picking up its message fields
/// when present.
fn api_error(service: DebridService, value: &Value, fallback: &str) -> DebridError {
    let mut parts: Vec<String> = Vec::new();
    collect_error_text(value, &mut parts);
    let message = if parts.is_empty() {
        fallback.to_string()
    } else {
        parts.join(": ")
    };
    DebridError::Api {
        service: service.display_name(),
        message: truncate(&message, 300),
    }
}

fn collect_error_text(value: &Value, out: &mut Vec<String>) {
    match value {
        Value::Object(map) => {
            for key in ["error", "error_code", "message", "detail", "reason"] {
                if let Some(found) = map.get(key) {
                    match found {
                        Value::String(s) if !s.is_empty() && !out.contains(s) => {
                            out.push(s.clone())
                        }
                        Value::Number(n) => out.push(n.to_string()),
                        Value::Object(_) => collect_error_text(found, out),
                        _ => {}
                    }
                }
            }
        }
        Value::String(s) if !s.is_empty() => out.push(s.clone()),
        _ => {}
    }
}

fn truncate(text: &str, max: usize) -> String {
    let trimmed = text.trim();
    if trimmed.chars().count() <= max {
        trimmed.to_string()
    } else {
        let cut: String = trimmed.chars().take(max).collect();
        format!("{cut}…")
    }
}

/// Look up a string field, first on the value itself and then recursively in
/// nested objects/arrays. Service responses wrap data inconsistently, so a
/// bounded recursive search is more robust than five separate mirrors.
fn field_str(value: &Value, keys: &[&str]) -> Option<String> {
    match value {
        Value::Object(map) => {
            for key in keys {
                if let Some(Value::String(s)) = map.get(*key) {
                    if !s.is_empty() {
                        return Some(s.clone());
                    }
                }
            }
            map.values().find_map(|child| field_str(child, keys))
        }
        Value::Array(items) => items.iter().find_map(|child| field_str(child, keys)),
        _ => None,
    }
}

/// Look up a numeric field (accepting numeric strings), first directly and
/// then recursively.
fn field_u64(value: &Value, keys: &[&str]) -> Option<u64> {
    match value {
        Value::Object(map) => {
            for key in keys {
                match map.get(*key) {
                    Some(Value::Number(n)) => {
                        if let Some(v) = n.as_u64() {
                            return Some(v);
                        }
                    }
                    Some(Value::String(s)) => {
                        if let Ok(v) = s.parse::<u64>() {
                            return Some(v);
                        }
                    }
                    _ => {}
                }
            }
            map.values().find_map(|child| field_u64(child, keys))
        }
        Value::Array(items) => items.iter().find_map(|child| field_u64(child, keys)),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;
    use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
    use tokio::net::TcpListener;

    #[derive(Debug, Clone)]
    struct RecordedRequest {
        method: String,
        target: String,
        authorization: Option<String>,
        body: String,
    }

    /// Start a tiny one-response-per-connection HTTP server.
    async fn spawn_mock(
        body: String,
        status: &'static str,
    ) -> (String, Arc<Mutex<Vec<RecordedRequest>>>) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let recorded = Arc::new(Mutex::new(Vec::new()));
        let recorded_clone = Arc::clone(&recorded);

        tokio::spawn(async move {
            loop {
                let Ok((stream, _)) = listener.accept().await else {
                    break;
                };
                let body = body.clone();
                let recorded = Arc::clone(&recorded_clone);
                tokio::spawn(async move {
                    let mut reader = BufReader::new(stream);
                    let mut request_line = String::new();
                    if reader.read_line(&mut request_line).await.unwrap_or(0) == 0 {
                        return;
                    }
                    let method = request_line.split_whitespace().next().unwrap_or("").to_string();
                    let target = request_line
                        .split_whitespace()
                        .nth(1)
                        .unwrap_or("")
                        .to_string();

                    let mut content_length = 0usize;
                    let mut authorization = None;
                    loop {
                        let mut line = String::new();
                        if reader.read_line(&mut line).await.unwrap_or(0) == 0 || line == "\r\n" {
                            break;
                        }
                        if let Some((name, value)) = line.split_once(':') {
                            if name.eq_ignore_ascii_case("content-length") {
                                content_length = value.trim().parse().unwrap_or(0);
                            } else if name.eq_ignore_ascii_case("authorization") {
                                authorization = Some(value.trim().to_string());
                            }
                        }
                    }
                    let mut request_body = vec![0u8; content_length];
                    let _ = reader.read_exact(&mut request_body).await;

                    recorded.lock().unwrap().push(RecordedRequest {
                        method,
                        target,
                        authorization,
                        body: String::from_utf8_lossy(&request_body).into_owned(),
                    });

                    let response = format!(
                        "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        body.len(),
                        body
                    );
                    let stream = reader.get_mut();
                    let _ = stream.write_all(response.as_bytes()).await;
                    let _ = stream.shutdown().await;
                });
            }
        });

        (format!("http://{addr}"), recorded)
    }

    use std::sync::Arc;

    #[test]
    fn parses_service_aliases() {
        assert_eq!("realdebrid".parse::<DebridService>().unwrap(), DebridService::RealDebrid);
        assert_eq!("real-debrid".parse::<DebridService>().unwrap(), DebridService::RealDebrid);
        assert_eq!("AllDebrid".parse::<DebridService>().unwrap(), DebridService::AllDebrid);
        assert_eq!("premiumize".parse::<DebridService>().unwrap(), DebridService::Premiumize);
        assert_eq!("torbox".parse::<DebridService>().unwrap(), DebridService::TorBox);
        assert_eq!("mega-debrid".parse::<DebridService>().unwrap(), DebridService::MegaDebrid);
        assert!("unknown".parse::<DebridService>().is_err());
        assert_eq!(DebridService::ALL.len(), 5);
        for service in DebridService::ALL {
            assert_eq!(service.id().parse::<DebridService>().unwrap(), service);
            assert_eq!(service.to_string(), service.id());
            assert!(service.api_base().starts_with("https://"));
        }
    }

    #[tokio::test]
    async fn realdebrid_unrestricts_and_sends_bearer_token() {
        let (base, requests) = spawn_mock(
            r#"{"id":"x","filename":"movie.mkv","filesize":123456,"download":"https://cdn.example/movie.mkv"}"#.to_string(),
            "200 OK",
        )
        .await;
        let client = DebridClient::with_base_url(base);
        let link = client
            .unrestrict(DebridService::RealDebrid, "secret", "https://hoster.example/file")
            .await
            .unwrap();
        assert_eq!(link.url, "https://cdn.example/movie.mkv");
        assert_eq!(link.filename.as_deref(), Some("movie.mkv"));
        assert_eq!(link.filesize, Some(123456));

        let recorded = requests.lock().unwrap();
        assert_eq!(recorded.len(), 1);
        assert_eq!(recorded[0].method, "POST");
        assert_eq!(recorded[0].target, "/rest/1.0/unrestrict/link");
        assert_eq!(recorded[0].authorization.as_deref(), Some("Bearer secret"));
        assert!(recorded[0].body.contains("link=https%3A%2F%2Fhoster.example%2Ffile"));
    }

    #[tokio::test]
    async fn alldebrid_unrestricts_through_query_and_form() {
        let (base, requests) = spawn_mock(
            r#"{"status":"success","data":{"link":"https://cdn.example/a.zip","filename":"a.zip","filesize":42}}"#.to_string(),
            "200 OK",
        )
        .await;
        let client = DebridClient::with_base_url(base);
        let link = client
            .unrestrict(DebridService::AllDebrid, "key-1", "https://hoster.example/a.zip")
            .await
            .unwrap();
        assert_eq!(link.url, "https://cdn.example/a.zip");
        assert_eq!(link.filename.as_deref(), Some("a.zip"));
        assert_eq!(link.filesize, Some(42));

        let recorded = requests.lock().unwrap();
        assert!(recorded[0].target.starts_with("/v4/link/unlock?"));
        assert!(recorded[0].target.contains("apikey=key-1"));
        assert!(recorded[0].target.contains("agent=our-download-manager"));
        assert!(recorded[0].body.contains("link=https%3A%2F%2Fhoster.example%2Fa.zip"));
    }

    #[tokio::test]
    async fn premiumize_reads_first_content_entry() {
        let (base, requests) = spawn_mock(
            r#"{"status":"success","content":[{"link":"https://cdn.example/direct.bin","path":"/folder/direct.bin","size":77}]}"#.to_string(),
            "200 OK",
        )
        .await;
        let client = DebridClient::with_base_url(base);
        let link = client
            .unrestrict(DebridService::Premiumize, "pm-key", "https://hoster.example/direct.bin")
            .await
            .unwrap();
        assert_eq!(link.url, "https://cdn.example/direct.bin");
        assert_eq!(link.filename.as_deref(), Some("direct.bin"));
        assert_eq!(link.filesize, Some(77));

        let recorded = requests.lock().unwrap();
        assert_eq!(recorded[0].method, "GET");
        assert!(recorded[0].target.starts_with("/api/transfer/directdl?"));
        assert!(recorded[0].target.contains("apikey=pm-key"));
        assert!(recorded[0].target.contains("src=https%3A%2F%2Fhoster.example%2Fdirect.bin"));
    }

    #[tokio::test]
    async fn torbox_reads_download_url() {
        let (base, requests) = spawn_mock(
            r#"{"success":true,"data":{"download_url":"https://cdn.example/tb.iso","name":"tb.iso","size":999}}"#.to_string(),
            "200 OK",
        )
        .await;
        let client = DebridClient::with_base_url(base);
        let link = client
            .unrestrict(DebridService::TorBox, "tb-key", "https://hoster.example/tb.iso")
            .await
            .unwrap();
        assert_eq!(link.url, "https://cdn.example/tb.iso");
        assert_eq!(link.filename.as_deref(), Some("tb.iso"));
        assert_eq!(link.filesize, Some(999));

        let recorded = requests.lock().unwrap();
        assert_eq!(recorded[0].method, "POST");
        assert_eq!(recorded[0].target, "/v1/api/webdl/createwebdownload");
        assert_eq!(recorded[0].authorization.as_deref(), Some("Bearer tb-key"));
        assert!(recorded[0].body.contains("url=https%3A%2F%2Fhoster.example%2Ftb.iso"));
    }

    #[tokio::test]
    async fn megadebrid_reads_nested_response_link() {
        let (base, requests) = spawn_mock(
            r#"{"response":{"link":"https://cdn.example/mega.rar","filename":"mega.rar"}}"#.to_string(),
            "200 OK",
        )
        .await;
        let client = DebridClient::with_base_url(base);
        let link = client
            .unrestrict(DebridService::MegaDebrid, "md-token", "https://hoster.example/mega.rar")
            .await
            .unwrap();
        assert_eq!(link.url, "https://cdn.example/mega.rar");
        assert_eq!(link.filename.as_deref(), Some("mega.rar"));

        let recorded = requests.lock().unwrap();
        assert_eq!(recorded[0].method, "GET");
        assert!(recorded[0].target.starts_with("/api.php?"));
        assert!(recorded[0].target.contains("action=getLink"));
        assert!(recorded[0].target.contains("token=md-token"));
        assert!(recorded[0].target.contains("link=https%3A%2F%2Fhoster.example%2Fmega.rar"));
    }

    #[tokio::test]
    async fn service_errors_are_reported_with_messages() {
        let (base, _) = spawn_mock(
            r#"{"status":"error","error":{"message":"bad link"}}"#.to_string(),
            "200 OK",
        )
        .await;
        let client = DebridClient::with_base_url(base.clone());
        let err = client
            .unrestrict(DebridService::AllDebrid, "key", "https://bad.example")
            .await
            .unwrap_err();
        assert!(matches!(err, DebridError::Api { .. }), "got {err:?}");
        assert!(err.to_string().contains("bad link"), "{err}");

        let (base, _) = spawn_mock(r#"{"error":"invalid_token"}"#.to_string(), "401 Unauthorized").await;
        let client = DebridClient::with_base_url(base);
        let err = client
            .unrestrict(DebridService::RealDebrid, "key", "https://bad.example")
            .await
            .unwrap_err();
        assert!(matches!(err, DebridError::HttpStatus { status: 401, .. }), "got {err:?}");
    }

    #[tokio::test]
    async fn rejects_empty_api_key_and_empty_link() {
        let client = DebridClient::new();
        let err = client
            .unrestrict(DebridService::RealDebrid, "  ", "https://x.example")
            .await
            .unwrap_err();
        assert!(matches!(err, DebridError::MissingApiKey));

        let err = client
            .unrestrict(DebridService::RealDebrid, "key", " ")
            .await
            .unwrap_err();
        assert!(matches!(err, DebridError::Api { .. }));

        assert!(matches!(
            "nope".parse::<DebridService>(),
            Err(DebridError::UnknownService(_))
        ));
    }
}
