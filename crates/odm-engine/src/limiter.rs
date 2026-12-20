//! Global download speed limiter.
//!
//! A token bucket shared by every connection of a download. The bucket holds
//! at most one second worth of tokens, so a download may briefly burst to
//! `limit` bytes/s but its long-term average never exceeds the configured
//! limit.

use std::sync::{Arc, Mutex};
use std::time::Duration;

use tokio::time::Instant;

/// A cloneable handle to a shared token bucket.
///
/// `SpeedLimiter::unlimited()` is a no-op limiter; cloning either variant is
/// cheap and both share the same budget.
#[derive(Debug, Clone, Default)]
pub struct SpeedLimiter {
    inner: Option<Arc<Inner>>,
}

#[derive(Debug)]
struct Inner {
    /// Bytes per second.
    rate: f64,
    /// Maximum tokens the bucket can hold (one second of traffic).
    capacity: f64,
    state: Mutex<Bucket>,
}

#[derive(Debug)]
struct Bucket {
    tokens: f64,
    last_refill: Instant,
}

impl SpeedLimiter {
    /// Create a limiter for `bytes_per_second`.
    ///
    /// `None` or `Some(0)` means unlimited.
    pub fn new(bytes_per_second: Option<u64>) -> Self {
        match bytes_per_second {
            Some(rate) if rate > 0 => {
                let rate = rate as f64;
                Self {
                    inner: Some(Arc::new(Inner {
                        rate,
                        capacity: rate,
                        state: Mutex::new(Bucket {
                            tokens: rate,
                            last_refill: Instant::now(),
                        }),
                    })),
                }
            }
            _ => Self::unlimited(),
        }
    }

    /// A limiter that never throttles.
    pub fn unlimited() -> Self {
        Self { inner: None }
    }

    /// Configured limit in bytes per second, if any.
    pub fn limit(&self) -> Option<u64> {
        self.inner.as_ref().map(|inner| inner.rate as u64)
    }

    /// Whether this limiter throttles traffic.
    pub fn is_limited(&self) -> bool {
        self.inner.is_some()
    }

    /// Wait until `bytes` may be transferred.
    ///
    /// The returned future is cancel-safe: dropping it never corrupts the
    /// bucket, it only means tokens were not consumed.
    pub async fn acquire(&self, bytes: u64) {
        let Some(inner) = &self.inner else {
            return;
        };
        if bytes == 0 {
            return;
        }

        // A request can be larger than the bucket (for example a 64 KiB chunk
        // with a 16 KiB/s limit). Consume it in capacity-sized pieces so the
        // bucket never has to hold more than one second of tokens.
        let capacity = inner.capacity;
        let mut remaining = bytes as f64;
        while remaining > capacity {
            self.take(inner, capacity).await;
            remaining -= capacity;
        }
        self.take(inner, remaining).await;
    }

    async fn take(&self, inner: &Inner, bytes: f64) {
        loop {
            let wait = {
                let mut bucket = inner.state.lock().expect("speed limiter poisoned");
                let now = Instant::now();
                let elapsed = now.duration_since(bucket.last_refill).as_secs_f64();
                bucket.last_refill = now;
                bucket.tokens = (bucket.tokens + elapsed * inner.rate).min(inner.capacity);

                if bucket.tokens >= bytes {
                    bucket.tokens -= bytes;
                    return;
                }

                Duration::from_secs_f64((bytes - bucket.tokens) / inner.rate)
            };

            tokio::time::sleep(wait).await;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test(start_paused = true)]
    async fn unlimited_never_waits() {
        let limiter = SpeedLimiter::unlimited();
        assert!(!limiter.is_limited());
        let start = Instant::now();
        limiter.acquire(500 * 1024 * 1024).await;
        assert!(start.elapsed() < Duration::from_millis(1));
    }

    #[tokio::test(start_paused = true)]
    async fn bursts_up_to_one_second_then_throttles() {
        let limiter = SpeedLimiter::new(Some(1_000));
        assert_eq!(limiter.limit(), Some(1_000));

        // Initial bucket holds one second of tokens.
        let start = Instant::now();
        limiter.acquire(1_000).await;
        assert!(start.elapsed() < Duration::from_millis(1));

        // The next kilobyte has to wait ~1 second.
        limiter.acquire(1_000).await;
        assert!(start.elapsed() >= Duration::from_secs(1));
    }

    #[tokio::test(start_paused = true)]
    async fn chunks_larger_than_bucket_eventually_complete() {
        let limiter = SpeedLimiter::new(Some(1_000));
        let start = Instant::now();
        limiter.acquire(2_500).await;
        // One second of burst plus 1.5 seconds at 1 000 B/s.
        assert!(start.elapsed() >= Duration::from_millis(1_400));
        assert!(start.elapsed() < Duration::from_secs(3));
    }

    #[tokio::test(start_paused = true)]
    async fn zero_means_unlimited() {
        let limiter = SpeedLimiter::new(Some(0));
        assert!(!limiter.is_limited());
    }
}
