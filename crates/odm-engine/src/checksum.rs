//! Checksum algorithms and streaming file verification.
//!
//! Supports MD5, SHA-1, SHA-256 and CRC-32. Hashing is streamed in fixed-size
//! chunks so that verifying a multi-gigabyte download never loads the whole
//! file into memory.

use std::fmt::Write as _;
use std::io;
use std::path::Path;

use thiserror::Error;
use tokio::io::AsyncReadExt;

use md5::Digest as _;

/// Size of the buffer used while streaming a file through a hasher.
pub const HASH_BUFFER_SIZE: usize = 64 * 1024;

/// A checksum algorithm supported by the engine.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChecksumAlgorithm {
    Md5,
    Sha1,
    Sha256,
    Crc32,
}

impl ChecksumAlgorithm {
    /// Parse a user-supplied algorithm name.
    ///
    /// Accepts the common spellings (`md5`, `md-5`, `sha1`, `sha-1`,
    /// `sha256`, `sha-256`, `sha2`, `crc32`) in any letter case.
    pub fn parse(name: &str) -> Result<Self, ChecksumError> {
        let normalized = name.trim().to_ascii_lowercase().replace('-', "");
        match normalized.as_str() {
            "md5" => Ok(Self::Md5),
            "sha1" => Ok(Self::Sha1),
            "sha256" | "sha2" => Ok(Self::Sha256),
            "crc32" => Ok(Self::Crc32),
            _ => Err(ChecksumError::UnknownAlgorithm(name.to_string())),
        }
    }

    /// Canonical lowercase name, suitable for storing in the database.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Md5 => "md5",
            Self::Sha1 => "sha1",
            Self::Sha256 => "sha256",
            Self::Crc32 => "crc32",
        }
    }

    /// Expected length of the hex digest (CRC-32 is zero padded to 8 chars).
    pub fn hex_len(self) -> usize {
        match self {
            Self::Md5 => 32,
            Self::Sha1 => 40,
            Self::Sha256 => 64,
            Self::Crc32 => 8,
        }
    }
}

/// Errors returned while parsing or verifying a checksum.
#[derive(Debug, Error)]
pub enum ChecksumError {
    #[error("unknown checksum algorithm: {0}")]
    UnknownAlgorithm(String),
    #[error("checksum mismatch for {algorithm}: expected {expected}, got {got}")]
    Mismatch {
        algorithm: &'static str,
        expected: String,
        got: String,
    },
    #[error("I/O error while hashing: {0}")]
    Io(#[from] io::Error),
}

enum Hasher {
    Md5(md5::Md5),
    Sha1(sha1::Sha1),
    Sha256(sha2::Sha256),
    Crc32(crc32fast::Hasher),
}

impl Hasher {
    fn new(algorithm: ChecksumAlgorithm) -> Self {
        match algorithm {
            ChecksumAlgorithm::Md5 => Self::Md5(md5::Md5::new()),
            ChecksumAlgorithm::Sha1 => Self::Sha1(sha1::Sha1::new()),
            ChecksumAlgorithm::Sha256 => Self::Sha256(sha2::Sha256::new()),
            ChecksumAlgorithm::Crc32 => Self::Crc32(crc32fast::Hasher::new()),
        }
    }

    fn update(&mut self, data: &[u8]) {
        match self {
            Self::Md5(h) => h.update(data),
            Self::Sha1(h) => sha1::Digest::update(h, data),
            Self::Sha256(h) => sha2::Digest::update(h, data),
            Self::Crc32(h) => h.update(data),
        }
    }

    fn finalize_hex(self) -> String {
        match self {
            Self::Md5(h) => hex(&md5::Digest::finalize(h)),
            Self::Sha1(h) => hex(&sha1::Digest::finalize(h)),
            Self::Sha256(h) => hex(&sha2::Digest::finalize(h)),
            Self::Crc32(h) => format!("{:08x}", h.finalize()),
        }
    }
}

fn hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        let _ = write!(out, "{byte:02x}");
    }
    out
}

/// Hash an in-memory buffer and return the lowercase hex digest.
pub fn hash_bytes(algorithm: ChecksumAlgorithm, data: &[u8]) -> String {
    let mut hasher = Hasher::new(algorithm);
    hasher.update(data);
    hasher.finalize_hex()
}

/// Hash a file by streaming it through the requested algorithm.
pub async fn hash_file(
    path: &Path,
    algorithm: ChecksumAlgorithm,
) -> Result<String, ChecksumError> {
    let mut file = tokio::fs::File::open(path).await?;
    let mut hasher = Hasher::new(algorithm);
    let mut buffer = vec![0u8; HASH_BUFFER_SIZE];

    loop {
        let read = file.read(&mut buffer).await?;
        if read == 0 {
            break;
        }
        hasher.update(&buffer[..read]);
    }

    Ok(hasher.finalize_hex())
}

/// Hash `path` and compare it with `expected`.
///
/// Comparison is case-insensitive and tolerates surrounding whitespace.
pub async fn verify_file(
    path: &Path,
    algorithm: ChecksumAlgorithm,
    expected: &str,
) -> Result<(), ChecksumError> {
    let got = hash_file(path, algorithm).await?;
    let expected = expected.trim();

    let matches = if algorithm == ChecksumAlgorithm::Crc32 {
        // CRC-32 is often written as `0x...`, with different letter case and
        // sometimes without leading zeroes.
        normalize_crc32(&got) == normalize_crc32(expected)
    } else {
        got.eq_ignore_ascii_case(expected)
    };

    if matches {
        Ok(())
    } else {
        Err(ChecksumError::Mismatch {
            algorithm: algorithm.as_str(),
            expected: expected.to_string(),
            got,
        })
    }
}

fn normalize_crc32(value: &str) -> String {
    let value = value.trim();
    let value = value
        .strip_prefix("0x")
        .or_else(|| value.strip_prefix("0X"))
        .unwrap_or(value);
    let value = value.trim_start_matches('0');
    if value.is_empty() {
        "0".to_string()
    } else {
        value.to_ascii_lowercase()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HELLO: &[u8] = b"hello";

    #[test]
    fn known_digests() {
        assert_eq!(
            hash_bytes(ChecksumAlgorithm::Md5, HELLO),
            "5d41402abc4b2a76b9719d911017c592"
        );
        assert_eq!(
            hash_bytes(ChecksumAlgorithm::Sha1, HELLO),
            "aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d"
        );
        assert_eq!(
            hash_bytes(ChecksumAlgorithm::Sha256, HELLO),
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        );
        assert_eq!(hash_bytes(ChecksumAlgorithm::Crc32, HELLO), "3610a686");
    }

    #[test]
    fn parses_algorithm_aliases() {
        assert_eq!(
            ChecksumAlgorithm::parse("SHA-256").unwrap(),
            ChecksumAlgorithm::Sha256
        );
        assert_eq!(
            ChecksumAlgorithm::parse(" sha1 ").unwrap(),
            ChecksumAlgorithm::Sha1
        );
        assert_eq!(
            ChecksumAlgorithm::parse("MD-5").unwrap(),
            ChecksumAlgorithm::Md5
        );
        assert_eq!(
            ChecksumAlgorithm::parse("CRC32").unwrap(),
            ChecksumAlgorithm::Crc32
        );
        assert!(ChecksumAlgorithm::parse("sha512").is_err());
    }

    #[tokio::test]
    async fn hashes_and_verifies_file() {
        let dir = std::env::temp_dir().join(format!("odm-checksum-{}", uuid::Uuid::new_v4()));
        tokio::fs::create_dir_all(&dir).await.unwrap();
        let path = dir.join("hello.txt");
        tokio::fs::write(&path, HELLO).await.unwrap();

        assert_eq!(
            hash_file(&path, ChecksumAlgorithm::Sha256).await.unwrap(),
            hash_bytes(ChecksumAlgorithm::Sha256, HELLO)
        );

        verify_file(
            &path,
            ChecksumAlgorithm::Sha256,
            "2CF24DBA5FB0A30E26E83B2AC5B9E29E1B161E5C1FA7425E73043362938B9824",
        )
        .await
        .unwrap();

        let err = verify_file(&path, ChecksumAlgorithm::Md5, "deadbeef")
            .await
            .unwrap_err();
        assert!(matches!(err, ChecksumError::Mismatch { .. }));

        tokio::fs::remove_dir_all(&dir).await.unwrap();
    }

    #[tokio::test]
    async fn crc32_accepts_short_and_prefixed_forms() {
        let dir = std::env::temp_dir().join(format!("odm-crc-{}", uuid::Uuid::new_v4()));
        tokio::fs::create_dir_all(&dir).await.unwrap();
        let path = dir.join("hello.txt");
        tokio::fs::write(&path, HELLO).await.unwrap();

        verify_file(&path, ChecksumAlgorithm::Crc32, "0x3610A686")
            .await
            .unwrap();

        tokio::fs::remove_dir_all(&dir).await.unwrap();
    }
}
