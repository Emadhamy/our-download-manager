//! Trust roots for TLS.
//!
//! # Why this module exists
//!
//! `reqwest` 0.13 always routes rustls through `rustls-platform-verifier`, and
//! on **Android** that verifier calls into the JVM (`TrustManager`). Unless the
//! app calls `rustls_platform_verifier::android::init_*()` first, the first
//! HTTPS request panics with:
//!
//! ```text
//! Expect rustls-platform-verifier to be initialized
//! ```
//!
//! That panic happened inside a spawned bridge task and surfaced to Dart as an
//! opaque "channel closed" (see PROGRESS.md, phase 9.2). Instead of wiring JNI
//! init for every platform, we hand reqwest an explicit root store via
//! `ClientBuilder::tls_certs_only()`: rustls then builds a plain WebPKI
//! verifier and never touches the platform verifier.
//!
//! Root sources, best first:
//!  1. Android: the system CA store (`/apex/com.android.conscrypt/cacerts`
//!     on Android 14+, `/system/etc/security/cacerts` before that) — this
//!     honours user-installed and enterprise CAs.
//!  2. Desktop/mobile: `rustls-native-certs` (reads the OS store).
//!  3. Fallback: Mozilla's compiled-in roots (`webpki-root-certs`), so HTTPS
//!     still works when the OS store cannot be read.
//!
//! Certificate *validation* stays fully enabled — this only changes where the
//! trust anchors come from. Every root is sanity-checked with rustls' own
//! `RootCertStore` before being handed to reqwest: a single unparsable file in
//! the system store would otherwise make `ClientBuilder::build()` fail as a
//! whole (and reqwest would silently fall back to the panicking verifier).

use rustls::pki_types::CertificateDer;
#[cfg(target_os = "android")]
use rustls::pki_types::pem::PemObject;
use rustls::RootCertStore;
use tracing::{debug, warn};

/// Android directories holding PEM-encoded system CAs (one file per cert).
#[cfg(target_os = "android")]
const ANDROID_CA_DIRS: &[&str] = &[
    "/apex/com.android.conscrypt/cacerts",
    "/system/etc/security/cacerts",
    "/system/etc/security/cacerts_google",
];

/// Load the trust anchors used for every HTTPS request.
pub fn root_certificates() -> Vec<reqwest::Certificate> {
    let mut roots = native_roots();
    if roots.is_empty() {
        debug!("no native TLS roots usable; falling back to Mozilla's bundled roots");
        roots = bundled_roots();
    }
    debug!("TLS: using {} trust anchors", roots.len());
    roots
}

/// The operating system's certificate store.
fn native_roots() -> Vec<reqwest::Certificate> {
    #[cfg(target_os = "android")]
    {
        let mut ders = Vec::new();
        for dir in ANDROID_CA_DIRS {
            ders.extend(load_pem_dir(std::path::Path::new(dir)));
        }
        let roots = validated(&ders);
        if !roots.is_empty() {
            return roots;
        }
        // Reading the system store can fail on hardened ROMs; fall through to
        // rustls-native-certs (which also probes well-known paths) and then to
        // the bundled roots.
    }

    let native = rustls_native_certs::load_native_certs();
    for error in &native.errors {
        debug!("TLS: native cert store warning: {error}");
    }
    validated(&native.certs)
}

/// Keep only certificates that rustls' root store accepts.
///
/// `reqwest::Certificate::from_der` is a shallow wrapper; the real X.509 check
/// happens when reqwest inserts the certificate into a `RootCertStore`, and a
/// single bad entry aborts the whole client build. Validating here first keeps
/// one stray file in `/system/etc/security/cacerts` from disabling HTTPS.
fn validated(ders: &[CertificateDer<'static>]) -> Vec<reqwest::Certificate> {
    let mut probe = RootCertStore::empty();
    let mut roots = Vec::with_capacity(ders.len());
    for der in ders {
        match probe.add(der.clone()) {
            Ok(()) => match reqwest::Certificate::from_der(der.as_ref()) {
                Ok(cert) => roots.push(cert),
                Err(error) => debug!("TLS: root rejected by reqwest: {error}"),
            },
            Err(error) => debug!("TLS: skipping unusable root certificate: {error}"),
        }
    }
    roots
}

/// Read every file in `dir` that parses as one or more PEM certificates.
#[cfg(target_os = "android")]
fn load_pem_dir(dir: &std::path::Path) -> Vec<CertificateDer<'static>> {
    let entries = match std::fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(error) => {
            debug!("TLS: cannot read {}: {error}", dir.display());
            return Vec::new();
        }
    };
    let mut ders = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let bytes = match std::fs::read(&path) {
            Ok(bytes) => bytes,
            Err(error) => {
                debug!("TLS: cannot read {}: {error}", path.display());
                continue;
            }
        };
        // Android's CA files are PEM certificate(s) plus text labels — the
        // PEM iterator picks out the certificate blocks and ignores the rest.
        let mut found = 0usize;
        for parsed in CertificateDer::pem_slice_iter(&bytes) {
            match parsed {
                Ok(der) => {
                    ders.push(der.into_owned());
                    found += 1;
                }
                Err(error) => debug!("TLS: bad PEM in {}: {error}", path.display()),
            }
        }
        if found == 0 {
            debug!("TLS: no certificate found in {}", path.display());
        }
    }
    ders
}

/// Mozilla's roots, compiled into the binary.
fn bundled_roots() -> Vec<reqwest::Certificate> {
    let mut roots = Vec::with_capacity(webpki_root_certs::TLS_SERVER_ROOT_CERTS.len());
    for der in webpki_root_certs::TLS_SERVER_ROOT_CERTS {
        match reqwest::Certificate::from_der(der.as_ref()) {
            Ok(cert) => roots.push(cert),
            Err(error) => warn!("TLS: bundled root rejected: {error}"),
        }
    }
    roots
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bundled_roots_are_never_empty() {
        // The fallback must always produce trust anchors, otherwise HTTPS
        // would become unusable on a device with no readable store.
        let mut store = RootCertStore::empty();
        let count = webpki_root_certs::TLS_SERVER_ROOT_CERTS.len();
        assert!(count > 50, "expected the full Mozilla bundle, got {count}");
        assert!(bundled_roots().len() > 50);
        for der in webpki_root_certs::TLS_SERVER_ROOT_CERTS {
            let _ = store.add(der.clone());
        }
        assert!(!store.is_empty());
    }

    #[test]
    fn root_certificates_prefers_something() {
        assert!(!root_certificates().is_empty());
    }
}
