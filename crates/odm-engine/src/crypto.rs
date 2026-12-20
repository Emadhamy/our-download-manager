//! Local file encryption for Our Download Manager.
//!
//! Encrypts `.part` files and finished downloads using AES-256-CTR with a key
//! derived from a user-supplied password via iterated SHA-256. The encryption
//! key is never stored on disk; it must be provided (or unlocked) each time
//! the app needs to read/write encrypted files.

use std::fs;
use std::io::{Read, Write};
use std::path::Path;

use aes::Aes256;
use cipher::crypto_common::Key;
use cipher::{generic_array::GenericArray, BlockEncrypt, KeyInit};
use rand::thread_rng;
use rand::RngCore;
use sha2::{Digest, Sha256};
use thiserror::Error;
use zeroize::Zeroizing;

/// Size of the random salt prepended to encrypted files.
const SALT_LEN: usize = 16;
/// Size of the initial counter (nonce) prepended to encrypted files.
const NONCE_LEN: usize = 16;
/// AES block size (128 bits).
const BLOCK_LEN: usize = 16;
/// Number of key-derivation iterations.
const KEY_ITERS: u32 = 100_000;
/// Chunk size for streaming encryption/decryption (1 MiB).
const CHUNK_SIZE: usize = 1024 * 1024;

/// Errors from the encryption layer.
#[derive(Error, Debug)]
pub enum CryptoError {
    #[error("encryption not initialized: set a password first")]
    NotInitialized,
    #[error("invalid password")]
    InvalidPassword,
    #[error("corrupt or tampered encrypted data")]
    DataCorrupt,
    #[error("I/O error: {0}")]
    Io(#[from] std::io::Error),
    #[error("crypto error: {0}")]
    Crypto(String),
}

/// Encrypts and decrypts files using AES-256-CTR.
///
/// The key is derived from a password using iterated SHA-256 with a random
/// salt. The salt and initial counter are stored alongside the ciphertext;
/// the password is never stored.
pub struct FileEncryptor {
    key: Zeroizing<[u8; 32]>,
    initialized: bool,
}

impl FileEncryptor {
    /// Create a new (uninitialized) encryptor. Call [`set_password`] before
    /// using it.
    pub fn new() -> Self {
        Self {
            key: Zeroizing::new([0u8; 32]),
            initialized: false,
        }
    }

    /// Derive a 256-bit key from `password` and store it in memory.
    ///
    /// A random salt is generated internally and returned; the caller must
    /// persist it (e.g. in the app settings) so the same password can be
    /// verified later with [`verify_password`].
    pub fn set_password(&mut self, password: &str) -> Result<[u8; SALT_LEN], CryptoError> {
        let mut salt = [0u8; SALT_LEN];
        thread_rng().fill_bytes(&mut salt);

        let key = derive_key(password, &salt);
        self.key = Zeroizing::new(key);
        self.initialized = true;
        Ok(salt)
    }

    /// Derive and store the key from `password` and a previously persisted
    /// `salt` (the value returned by [`set_password`]). This is the unlock
    /// path used on every application start: the salt is kept in the app
    /// database, the password is typed by the user.
    pub fn unlock(&mut self, password: &str, salt: &[u8; SALT_LEN]) -> Result<(), CryptoError> {
        if password.is_empty() {
            return Err(CryptoError::InvalidPassword);
        }
        let key = derive_key(password, salt);
        self.key = Zeroizing::new(key);
        self.initialized = true;
        Ok(())
    }

    /// Verify that `password` matches the previously derived key.
    ///
    /// `salt` must be the salt returned by a previous [`set_password`] call.
    /// Unlike [`unlock`], this never replaces the stored key.
    pub fn verify_password(
        &mut self,
        password: &str,
        salt: &[u8; SALT_LEN],
    ) -> Result<(), CryptoError> {
        if !self.initialized {
            return Err(CryptoError::NotInitialized);
        }
        let key = derive_key(password, salt);
        let expected = &self.key;
        if key.as_slice() == expected.as_slice() {
            Ok(())
        } else {
            Err(CryptoError::InvalidPassword)
        }
    }

    /// Check whether a password has been set.
    pub fn is_initialized(&self) -> bool {
        self.initialized
    }

    /// Encrypt a single 16-byte block with the key and counter.
    fn encrypt_block(key: &[u8; 32], counter: &[u8; 16]) -> [u8; BLOCK_LEN] {
        let cipher = Aes256::new_from_slice(Key::<Aes256>::from_slice(key)).unwrap();
        let mut block = GenericArray::from_slice(counter).to_owned();
        cipher.encrypt_block(&mut block);
        block.into()
    }

    /// Increment a 128-bit little-endian counter in place.
    fn increment(counter: &mut [u8; NONCE_LEN]) {
        for i in (0..NONCE_LEN).rev() {
            counter[i] = counter[i].wrapping_add(1);
            if counter[i] != 0 {
                break;
            }
        }
    }

    /// XOR `data` with keystream generated from `key` starting at `counter`.
    fn xor_keystream(key: &[u8; 32], counter: &mut [u8; NONCE_LEN], data: &mut [u8]) {
        let mut offset = 0;
        while offset < data.len() {
            let remaining = data.len() - offset;
            let block_len = remaining.min(BLOCK_LEN);
            let keystream = Self::encrypt_block(key, counter);
            for i in 0..block_len {
                data[offset + i] ^= keystream[i];
            }
            offset += block_len;
            Self::increment(counter);
        }
    }

    /// Encrypt a whole file: reads `src`, writes `dst` (or `src.enc`),
    /// then optionally removes the original.
    pub fn encrypt_file<P: AsRef<Path>>(
        &self,
        src: P,
        dst: Option<P>,
        remove_src: bool,
    ) -> Result<(), CryptoError> {
        if !self.initialized {
            return Err(CryptoError::NotInitialized);
        }

        let src = src.as_ref();
        let dst = dst
            .map(|p| p.as_ref().to_path_buf())
            .unwrap_or_else(|| {
                let mut p = src.as_os_str().to_os_string();
                p.push(".enc");
                p.into()
            });

        let mut input = fs::File::open(src)?;
        let mut output = fs::File::create(&dst)?;

        // Write salt header.
        let mut salt = [0u8; SALT_LEN];
        thread_rng().fill_bytes(&mut salt);
        output.write_all(&salt)?;

        // Write initial counter/nonce.
        let mut nonce = [0u8; NONCE_LEN];
        thread_rng().fill_bytes(&mut nonce);
        output.write_all(&nonce)?;

        let mut counter = nonce;
        let mut buffer = [0u8; CHUNK_SIZE];
        loop {
            let n = input.read(&mut buffer)?;
            if n == 0 {
                break;
            }
            Self::xor_keystream(&self.key, &mut counter, &mut buffer[..n]);
            output.write_all(&buffer[..n])?;
        }

        output.flush()?;
        drop(output);
        drop(input);

        if remove_src {
            fs::remove_file(src)?;
        }

        Ok(())
    }

    /// Decrypt an encrypted file produced by [`encrypt_file`] back to plaintext.
    pub fn decrypt_file<P: AsRef<Path>>(
        &self,
        src: P,
        dst: Option<P>,
        remove_src: bool,
    ) -> Result<(), CryptoError> {
        if !self.initialized {
            return Err(CryptoError::NotInitialized);
        }

        let src = src.as_ref();
        let dst = dst
            .map(|p| p.as_ref().to_path_buf())
            .unwrap_or_else(|| {
                let name = src
                    .file_name()
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_else(|| "download".to_string());
                let stripped = name.strip_suffix(".enc").unwrap_or(&name);
                src.with_file_name(stripped)
            });

        let mut input = fs::File::open(src)?;
        let mut output = fs::File::create(&dst)?;

        // Read salt header (consumed to stay format-compatible).
        let mut salt = [0u8; SALT_LEN];
        input.read_exact(&mut salt)?;

        // Read initial counter/nonce.
        let mut nonce = [0u8; NONCE_LEN];
        input.read_exact(&mut nonce)?;

        let mut counter = nonce;
        let mut buffer = [0u8; CHUNK_SIZE];
        loop {
            let n = input.read(&mut buffer)?;
            if n == 0 {
                break;
            }
            Self::xor_keystream(&self.key, &mut counter, &mut buffer[..n]);
            output.write_all(&buffer[..n])?;
        }

        output.flush()?;
        drop(output);
        drop(input);

        if remove_src {
            fs::remove_file(src)?;
        }

        Ok(())
    }

    /// Encrypt a buffer in memory.
    pub fn encrypt_bytes(&self, plaintext: &[u8]) -> Result<Vec<u8>, CryptoError> {
        if !self.initialized {
            return Err(CryptoError::NotInitialized);
        }

        let mut nonce = [0u8; NONCE_LEN];
        thread_rng().fill_bytes(&mut nonce);

        let mut counter = nonce;
        let mut out = plaintext.to_vec();
        Self::xor_keystream(&self.key, &mut counter, &mut out);

        let mut result = Vec::with_capacity(nonce.len() + out.len());
        result.extend_from_slice(&nonce);
        result.extend_from_slice(&out);
        Ok(result)
    }

    /// Decrypt a buffer produced by [`encrypt_bytes`].
    pub fn decrypt_bytes(&self, ciphertext: &[u8]) -> Result<Vec<u8>, CryptoError> {
        if !self.initialized {
            return Err(CryptoError::NotInitialized);
        }

        if ciphertext.len() < NONCE_LEN {
            return Err(CryptoError::DataCorrupt);
        }

        let (nonce, body) = ciphertext.split_at(NONCE_LEN);
        let mut counter = [0u8; NONCE_LEN];
        counter.copy_from_slice(nonce);
        let mut out = body.to_vec();
        Self::xor_keystream(&self.key, &mut counter, &mut out);
        Ok(out)
    }

    /// Derive a keyed hash of a password for storage/verification.
    pub fn hash_password(password: &str) -> Result<String, CryptoError> {
        let mut salt = [0u8; SALT_LEN];
        thread_rng().fill_bytes(&mut salt);

        let key = derive_key(password, &salt);

        let salt_b64 = base64_encode(&salt);
        let key_b64 = base64_encode(&key);
        Ok(format!("{salt_b64}${key_b64}"))
    }

    /// Verify a password against a stored hash string (`salt$key`).
    pub fn verify_password_hash(password: &str, encoded_hash: &str) -> Result<(), CryptoError> {
        let parts: Vec<&str> = encoded_hash.split('$').collect();
        if parts.len() != 2 {
            return Err(CryptoError::InvalidPassword);
        }
        let salt = base64_decode(parts[0]).map_err(|_| CryptoError::InvalidPassword)?;
        let expected_key = base64_decode(parts[1]).map_err(|_| CryptoError::InvalidPassword)?;

        if salt.len() != SALT_LEN || expected_key.len() != 32 {
            return Err(CryptoError::InvalidPassword);
        }

        let key = derive_key(password, &salt);

        if key.as_slice() == expected_key.as_slice() {
            Ok(())
        } else {
            Err(CryptoError::InvalidPassword)
        }
    }
}

fn derive_key(password: &str, salt: &[u8]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(password.as_bytes());
    hasher.update(salt);
    let mut digest: Vec<u8> = hasher.finalize_reset().as_slice().to_vec();
    for _ in 1..KEY_ITERS {
        hasher.update(&digest);
        hasher.update(password.as_bytes());
        hasher.update(salt);
        digest = hasher.finalize_reset().as_slice().to_vec();
    }
    let mut key = [0u8; 32];
    key.copy_from_slice(&digest);
    key
}

fn base64_encode(input: &[u8]) -> String {
    const CHARS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in input.chunks(3) {
        let b0 = chunk[0];
        let b1 = chunk.get(1).copied().unwrap_or(0);
        let b2 = chunk.get(2).copied().unwrap_or(0);
        let triple = ((b0 as u32) << 16) | ((b1 as u32) << 8) | (b2 as u32);
        out.push(CHARS[((triple >> 18) & 63) as usize] as char);
        out.push(CHARS[((triple >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 {
            CHARS[((triple >> 6) & 63) as usize] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            CHARS[(triple & 63) as usize] as char
        } else {
            '='
        });
    }
    out
}

fn base64_decode(input: &str) -> Result<Vec<u8>, ()> {
    let mut out = Vec::new();
    for chunk in input.as_bytes().chunks(4) {
        if chunk.len() < 4 {
            return Err(());
        }
        let v0 = b64_val(chunk[0])?;
        let v1 = b64_val(chunk[1])?;
        let v2 = b64_val(chunk[2]).unwrap_or(0);
        let v3 = b64_val(chunk[3]).unwrap_or(0);
        let triple = ((v0 as u32) << 18) | ((v1 as u32) << 12) | ((v2 as u32) << 6) | (v3 as u32);
        out.push((triple >> 16) as u8);
        if chunk[2] != b'=' {
            out.push((triple >> 8) as u8);
        }
        if chunk[3] != b'=' {
            out.push(triple as u8);
        }
    }
    Ok(out)
}

fn b64_val(b: u8) -> Result<u8, ()> {
    match b {
        b'A'..=b'Z' => Ok(b - b'A'),
        b'a'..=b'z' => Ok(b - b'a' + 26),
        b'0'..=b'9' => Ok(b - b'0' + 52),
        b'+' => Ok(62),
        b'/' => Ok(63),
        _ => Err(()),
    }
}

impl Default for FileEncryptor {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;
    use std::path::PathBuf;

    fn temp_dir() -> PathBuf {
        env::temp_dir().join(format!("odm-crypto-test-{}", std::process::id()))
    }

    #[test]
    fn encrypt_decrypt_round_trip() {
        let dir = temp_dir();
        std::fs::create_dir_all(&dir).unwrap();
        let src = dir.join("secret.bin");
        let data = b"Hello, Our Download Manager! This is a test payload.";
        std::fs::write(&src, data).unwrap();

        let mut enc = FileEncryptor::new();
        let salt = enc.set_password("correct-horse-battery-staple").unwrap();
        enc.encrypt_file(&src, None, true).unwrap();
        assert!(!src.exists());

        let enc_path = dir.join("secret.bin.enc");
        assert!(enc_path.exists());

        // Wrong password produces garbage (CTR has no authentication).
        let mut wrong = FileEncryptor::new();
        wrong.set_password("wrong-password").unwrap();
        let out = dir.join("secret.wrong");
        wrong.decrypt_file(&enc_path, Some(&out), false).unwrap();
        assert_ne!(std::fs::read(&out).unwrap(), data);

        // Right password unlocks and decrypts.
        let mut dec = FileEncryptor::new();
        dec.unlock("correct-horse-battery-staple", &salt).unwrap();
        assert!(dec.verify_password("correct-horse-battery-staple", &salt).is_ok());
        assert!(dec.verify_password("wrong-password", &salt).is_err());
        let out = dir.join("secret.decrypted");
        dec.decrypt_file(&enc_path, Some(&out), false).unwrap();
        assert_eq!(std::fs::read(&out).unwrap(), data);

        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn encrypt_decrypt_bytes() {
        let mut enc = FileEncryptor::new();
        enc.set_password("test").unwrap();
        let payload = b"some sensitive bytes";
        let ct = enc.encrypt_bytes(payload).unwrap();
        assert_ne!(ct, payload);
        let pt = enc.decrypt_bytes(&ct).unwrap();
        assert_eq!(&pt, payload);
    }

    #[test]
    fn password_hash_verify() {
        let hash = FileEncryptor::hash_password("s3cr3t").unwrap();
        assert!(FileEncryptor::verify_password_hash("s3cr3t", &hash).is_ok());
        assert!(FileEncryptor::verify_password_hash("wrong", &hash).is_err());
    }
}
