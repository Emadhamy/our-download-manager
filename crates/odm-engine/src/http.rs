//! HTTP/1.1, HTTP/2 and HTTP/3 transfer implementation.
//!
//! Single-connection downloads resume from the length of the `.part` file.
//! Multi-connection downloads split the file into byte ranges and run one
//! tokio task per range, each writing to its own region of the same file.

use std::sync::atomic::Ordering;
use std::sync::Arc;

use tokio::io::{AsyncSeekExt, AsyncWriteExt};
use tokio::task::JoinSet;

use crate::session::{plan_segments, SegmentShared, TransferOutcome};
use crate::{DownloadSession, EngineError};

impl DownloadSession {
    /// Run an HTTP(S) download, choosing single or multi-connection mode.
    pub(crate) async fn http_download(
        self: Arc<Self>,
    ) -> Result<TransferOutcome, EngineError> {
        let (total, supports_ranges) = {
            let probe = self.probe.read().await;
            (probe.content_length.unwrap_or(0), probe.supports_ranges)
        };
        let use_multi = supports_ranges
            && total > 0
            && plan_segments(total, self.options.max_connections).len() > 1;

        if use_multi {
            self.clone().http_download_multi(total).await
        } else {
            self.http_download_single(total).await
        }
    }

    // ------------------------------------------------------------------
    // Single connection
    // ------------------------------------------------------------------

    async fn http_download_single(
        self: Arc<Self>,
        total: u64,
    ) -> Result<TransferOutcome, EngineError> {
        let supports_ranges = self.probe.read().await.supports_ranges;
        let mut offset = self.prepare_single(total, supports_ranges).await?;

        if total > 0 && offset >= total {
            return Ok(TransferOutcome::Completed);
        }

        self.spawn_progress_reporter(total).await;
        let mut attempt = 0u32;

        let result = loop {
            if self.should_stop() {
                break Ok(TransferOutcome::Cancelled);
            }
            if !self.wait_while_paused().await {
                break Ok(TransferOutcome::Cancelled);
            }

            let attempt_start = offset;
            match self.http_single_attempt(&mut offset, total).await {
                Ok(outcome) => break Ok(outcome),
                Err(err) => {
                    if self.should_stop() {
                        break Ok(TransferOutcome::Cancelled);
                    }
                    // A connection that delivered bytes before breaking gets a
                    // fresh retry budget (the retry counter only guards a
                    // server that keeps failing without progress).
                    if offset > attempt_start {
                        attempt = 0;
                    }
                    if !err.is_retryable() || !self.retry.allows(attempt) {
                        break Err(err);
                    }

                    attempt += 1;
                    self.emit_retry(attempt, &err);
                    self.retry.wait(attempt).await;

                    // Pick up bytes written before the failure and resume.
                    offset = tokio::fs::metadata(self.part_path().await)
                        .await
                        .map(|meta| meta.len())
                        .unwrap_or(0);
                    if total > 0 && offset >= total {
                        break Ok(TransferOutcome::Completed);
                    }
                }
            }
        };

        self.stop_reporter().await;
        result
    }

    async fn http_single_attempt(
        &self,
        offset: &mut u64,
        total: u64,
    ) -> Result<TransferOutcome, EngineError> {
        let url = self.download.read().await.final_url.clone();
        let mut request = self.http_client.get(url.as_str());
        if *offset > 0 {
            request = request.header(reqwest::header::RANGE, format!("bytes={}-", *offset));
        }

        let mut response = request
            .send()
            .await
            .map_err(|e| EngineError::Network(e.to_string()))?;
        let status = response.status();

        if status == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
            if total > 0 && *offset >= total {
                return Ok(TransferOutcome::Completed);
            }
            return Err(EngineError::HttpStatus {
                status: status.as_u16(),
                url: url.to_string(),
            });
        }

        if !status.is_success() {
            return Err(EngineError::HttpStatus {
                status: status.as_u16(),
                url: url.to_string(),
            });
        }

        // A server that ignores `Range` replies 200 with the full body.
        // Restart the file from the beginning instead of appending duplicate
        // bytes after a resume attempt.
        if *offset > 0 && status == reqwest::StatusCode::OK {
            *offset = 0;
            self.bytes_downloaded.store(0, Ordering::SeqCst);
        }

        let part_path = self.part_path().await;
        let mut file = tokio::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(&part_path)
            .await?;

        if *offset == 0 {
            file.set_len(0).await?;
        }
        file.seek(std::io::SeekFrom::Start(*offset)).await?;

        while let Some(chunk) = response
            .chunk()
            .await
            .map_err(|e| EngineError::Network(e.to_string()))?
        {
            if !self.wait_while_paused().await {
                return Ok(TransferOutcome::Cancelled);
            }

            self.limiter.acquire(chunk.len() as u64).await;

            if self.should_stop() {
                return Ok(TransferOutcome::Cancelled);
            }

            file.write_all(&chunk).await?;
            *offset += chunk.len() as u64;
            self.bytes_downloaded.store(*offset, Ordering::SeqCst);
        }

        file.flush().await?;

        if total > 0 && *offset < total {
            return Err(EngineError::Network(format!(
                "connection closed before the file was complete ({}/{total} bytes)",
                *offset
            )));
        }

        Ok(TransferOutcome::Completed)
    }

    // ------------------------------------------------------------------
    // Multiple connections
    // ------------------------------------------------------------------

    async fn http_download_multi(
        self: Arc<Self>,
        total: u64,
    ) -> Result<TransferOutcome, EngineError> {
        if !self.prepare_multi(total).await? {
            return self.http_download_single(total).await;
        }

        if self.downloaded() >= total {
            return Ok(TransferOutcome::Completed);
        }

        self.spawn_progress_reporter(total).await;
        let segment_count = self.segments.read().await.len();

        let mut workers = JoinSet::new();
        for index in 0..segment_count {
            let session = self.clone();
            workers.spawn(async move { session.http_segment(index).await });
        }

        let mut cancelled = false;
        let mut first_error: Option<EngineError> = None;

        while let Some(joined) = workers.join_next().await {
            match joined {
                Ok(Ok(TransferOutcome::Completed)) => {}
                Ok(Ok(TransferOutcome::Cancelled)) => cancelled = true,
                Ok(Err(err)) => {
                    if first_error.is_none() {
                        first_error = Some(err);
                    }
                    // Stop the other workers; the whole download fails (the
                    // `.part` + state stay valid for a later resume).
                    self.abort.store(true, Ordering::SeqCst);
                    workers.abort_all();
                }
                Err(join_error) => {
                    if !self.abort.load(Ordering::SeqCst) && first_error.is_none() {
                        first_error = Some(EngineError::InvalidState(format!(
                            "segment worker panicked: {join_error}"
                        )));
                    }
                    self.abort.store(true, Ordering::SeqCst);
                    workers.abort_all();
                }
            }
        }

        self.stop_reporter().await;

        if let Some(err) = first_error {
            return Err(err);
        }
        if cancelled || self.is_cancelled() {
            return Ok(TransferOutcome::Cancelled);
        }

        self.save_progress().await;

        let downloaded = self.downloaded();
        if downloaded < total {
            return Err(EngineError::Network(format!(
                "download finished with {downloaded}/{total} bytes"
            )));
        }

        Ok(TransferOutcome::Completed)
    }

    /// Download one byte range, retrying transient failures from the last
    /// written position. A connection that breaks mid-body (common with CDN
    /// resets / HTTP/2 RST_STREAM and expired signed links) is retried from
    /// the exact byte where it stopped instead of failing the download.
    async fn http_segment(self: Arc<Self>, index: usize) -> Result<TransferOutcome, EngineError> {
        let segment = {
            let segments = self.segments.read().await;
            segments[index].clone()
        };

        let mut position = segment.cursor.load(Ordering::SeqCst);
        let end = segment.end;

        if end > 0 && position >= end {
            return Ok(TransferOutcome::Completed);
        }

        let part_path = self.part_path().await;
        let mut file = tokio::fs::OpenOptions::new()
            .read(true)
            .write(true)
            .open(&part_path)
            .await?;

        let mut attempt = 0u32;

        loop {
            if self.should_stop() {
                return Ok(TransferOutcome::Cancelled);
            }
            if !self.wait_while_paused().await {
                return Ok(TransferOutcome::Cancelled);
            }
            if end > 0 && position >= end {
                return Ok(TransferOutcome::Completed);
            }

            // Read the URL every attempt so «تحديث الرابط» takes effect on the
            // next retry without restarting live connections.
            let url = self.download.read().await.final_url.clone();
            let range_end = if end > 0 { end - 1 } else { u64::MAX };
            let range = format!("bytes={position}-{range_end}");
            let attempt_start = position;

            let response = match self
                .http_client
                .get(url.as_str())
                .header(reqwest::header::RANGE, range)
                .send()
                .await
            {
                Ok(response) => response,
                Err(e) => {
                    let err = EngineError::Network(e.to_string());
                    if position > attempt_start {
                        attempt = 0;
                    }
                    if !self.retry_segment(&mut attempt, &err).await {
                        return Err(err);
                    }
                    continue;
                }
            };

            let status = response.status();

            if status == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
                if end > 0 && position >= end {
                    return Ok(TransferOutcome::Completed);
                }
                let err = EngineError::HttpStatus {
                    status: status.as_u16(),
                    url: url.to_string(),
                };
                if position > attempt_start {
                    attempt = 0;
                }
                if !self.retry_segment(&mut attempt, &err).await {
                    return Err(err);
                }
                continue;
            }

            if !status.is_success() {
                let err = EngineError::HttpStatus {
                    status: status.as_u16(),
                    url: url.to_string(),
                };
                if position > attempt_start {
                    attempt = 0;
                }
                if !self.retry_segment(&mut attempt, &err).await {
                    return Err(err);
                }
                continue;
            }

            // Multi-connection mode was only chosen after a successful range
            // probe. A 200 here means the server ignored the Range header and
            // the body starts at byte 0, which would corrupt this segment.
            if status == reqwest::StatusCode::OK {
                return Err(EngineError::Network(
                    "server ignored the Range header during a multi-connection download"
                        .to_string(),
                ));
            }

            let streamed = self
                .stream_segment(&mut file, response, &mut position, end, &segment)
                .await;
            if position > attempt_start {
                // Bytes arrived on this connection: give the next retry a
                // fresh budget instead of counting a long transfer against it.
                attempt = 0;
            }

            match streamed {
                Ok(SegmentResult::Done) => return Ok(TransferOutcome::Completed),
                Ok(SegmentResult::Cancelled) => return Ok(TransferOutcome::Cancelled),
                Ok(SegmentResult::Incomplete) => {
                    let err = EngineError::Network(format!(
                        "connection closed before segment {index} completed"
                    ));
                    if !self.retry_segment(&mut attempt, &err).await {
                        return Err(err);
                    }
                }
                Err(err) => {
                    // Mid-stream read/decode failures (connection reset,
                    // `error decoding response body`, …) are retryable from
                    // the last written byte; never let one kill the download.
                    if !self.retry_segment(&mut attempt, &err).await {
                        return Err(err);
                    }
                }
            }
        }
    }

    async fn stream_segment(
        &self,
        file: &mut tokio::fs::File,
        mut response: reqwest::Response,
        position: &mut u64,
        end: u64,
        segment: &Arc<SegmentShared>,
    ) -> Result<SegmentResult, EngineError> {
        loop {
            let chunk = match response.chunk().await {
                Ok(Some(chunk)) => chunk,
                Ok(None) => break,
                Err(e) => {
                    // Flush what was already written before surfacing the
                    // error so a resume/retry never rewinds committed data.
                    let _ = file.flush().await;
                    return Err(EngineError::Network(e.to_string()));
                }
            };

            if !self.wait_while_paused().await {
                let _ = file.flush().await;
                return Ok(SegmentResult::Cancelled);
            }

            self.limiter.acquire(chunk.len() as u64).await;

            if self.should_stop() {
                let _ = file.flush().await;
                return Ok(SegmentResult::Cancelled);
            }

            // Never write past the segment's exclusive end even if a server
            // sends more bytes than requested.
            let allowed = if end > *position {
                (end - *position) as usize
            } else {
                chunk.len()
            };
            let data = &chunk[..chunk.len().min(allowed)];
            if data.is_empty() {
                break;
            }

            file.seek(std::io::SeekFrom::Start(*position)).await?;
            file.write_all(data).await?;

            *position += data.len() as u64;
            self.add_downloaded(data.len() as u64);
            segment.cursor.store(*position, Ordering::SeqCst);

            if end > 0 && *position >= end {
                file.flush().await?;
                return Ok(SegmentResult::Done);
            }
        }

        file.flush().await?;
        Ok(SegmentResult::Incomplete)
    }

    async fn retry_segment(&self, attempt: &mut u32, err: &EngineError) -> bool {
        if self.should_stop() || !err.is_retryable() || !self.retry.allows(*attempt) {
            return false;
        }
        *attempt += 1;
        self.emit_retry(*attempt, err);
        self.retry.wait(*attempt).await;
        true
    }
}

enum SegmentResult {
    Done,
    Incomplete,
    Cancelled,
}
