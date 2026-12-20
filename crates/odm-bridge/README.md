# odm-bridge — Flutter Rust Bridge layer

The single Rust surface the Flutter app talks to. It wraps:

* the download engine (`odm-engine`),
* the queue scheduler (`QueueScheduler`),
* the SQLite database (`odm-db`),
* AES-256 file encryption (`FileEncryptor`).

All signatures use plain types (`String`, integers, `bool`, `Option`, `Vec`,
DTO structs/enums) so `flutter_rust_bridge_codegen` binds them
automatically — no manual FFI.

## Status: bindings GENERATED ✅

Code generation has been run (codegen **2.13.0**, Dart SDK **3.14.4**):

* Rust side: `src/frb_generated.rs` (generated, committed) — compiles clean.
* Dart side: `mobile/frb_smoke/lib/` (pure-Dart test package) and copied to
  `mobile/flutter_app/lib/bridge/` — `dart analyze` reports **no issues**.
* Freezed part (`dto.freezed.dart`) built with `build_runner --force-jit`.

## Regenerating the bindings

```sh
# 1. Install the generator (once; it is a Rust program now):
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked

# 2. From the repository root:
RUSTFLAGS="--cfg reqwest_unstable" \
flutter_rust_bridge_codegen generate \
    --rust-root crates/odm-bridge \
    --rust-input crate::api,crate::dto \
    --rust-output crates/odm-bridge/src/frb_generated.rs \
    --dart-output mobile/frb_smoke/lib \
    --dart-entrypoint-class-name OdmBridge

# 3. Rebuild the freezed part of the Dart DTOs:
cd mobile/frb_smoke
dart pub get
dart run build_runner build --force-jit

# 4. Copy the generated Dart into the Flutter app:
cp lib/api.dart lib/dto.dart lib/dto.freezed.dart \
   lib/frb_generated.dart lib/frb_generated.io.dart lib/frb_generated.web.dart \
   ../flutter_app/lib/bridge/
```

Notes learned the hard way (kept here so nobody repeats them):

* **`RUSTFLAGS="--cfg reqwest_unstable"` is required** — codegen sets
  `RUSTFLAGS` itself (for `--cfg frb_expand`), which overrides
  `.cargo/config.toml`; pass the cfg through the environment or reqwest's
  HTTP/3 feature fails to compile inside codegen's `cargo expand` step.
* `lib.rs` must keep `pub mod frb_generated;` **commented out during the
  first** generation run (codegen's internal `cargo expand` fails while the
  file is missing); uncomment afterwards.
* `--rust-input` takes **module paths** (`crate::api,crate::dto`), not file
  paths, in codegen 2.13.
* `dto.rs` must contain **type definitions only** — the generator also scans
  impl methods, so any conversion mentioning engine types (`Download`,
  `EngineEvent`, `Queue`, …) lives in `conv.rs`, which is not scanned.
* The generator pins `flutter_rust_bridge = "=2.13.0"` directly in
  `crates/odm-bridge/Cargo.toml` (exact match with the codegen version).
* Dart-side: enums with fields become **freezed sealed classes**
  (`BridgeSchedule.daily(hour: 3, minute: 15)`), `u64` becomes `BigInt`,
  `i64` becomes `PlatformInt64`.

## Dart-side smoke test (no Flutter needed)

`mobile/frb_smoke/` is a pure-Dart package that loads `libodm_bridge.so`
directly and exercises the full stack: init → presets → probe → 8-connection
download from a local Range-capable server → progress polling → byte-for-byte
verification → queue lifecycle → encryption round trip + wrong-password
rejection.

### On a normal Linux/macOS dev machine

```sh
cargo build -p odm-bridge          # produces target/debug/libodm_bridge.so
cd mobile/frb_smoke
dart pub get
dart run bin/smoke.dart            # prints PASS/FAIL per step
```

### On this Android device (verified working ✅ — 28/28 checks)

The host Rust toolchain is Android/Bionic-only (and built from a source
tarball, so it rejects the official dist `rust-std` — E0514), while the Dart
SDK here is glibc. A Bionic `.so` cannot be `dlopen`ed by glibc Dart. The
solution that works on this device: run the **official Rust toolchain inside
the proot Ubuntu 24.04 container** (everything glibc-consistent), producing a
glibc `.so` the Dart VM loads fine:

```sh
# one-time prerequisites already in place:
#   ~/tools/{rustc-gnu.tar,cargo-gnu.tar,rust-std-gnu.tar.gz}
#   official Rust 1.100.1 installed at /opt/rust inside the container

./scripts/build-gnu.sh             # or `build-gnu.sh build` after setup
# → target-gnu/debug/libodm_bridge.so  (glibc ELF)

cd mobile/frb_smoke
ODM_SMOKE_LIB_DIR=$PWD/../../target-gnu/debug/ dart run bin/smoke.dart
```

The Dart launcher (`~/tools/dart`) exports `LD_LIBRARY_PATH` to the host
glibc lib dir (which also holds `libgcc_s.so.1`, needed by the `.so`), so
`dlopen` resolves everything. Result on 2026-12-17: **all 28 smoke checks
passed** — including a real 9 MiB, 8-connection download verified
byte-for-byte through the bridge.

Why the hybrid (host rustc + container linker) does *not* work: build
scripts/proc-macro binaries compiled for `aarch64-unknown-linux-gnu` cannot
be executed directly on the Android host (missing `/lib/ld-linux`), and the
source-tarball rustc rejects dist `rust-std` anyway (E0514 metadata hash
mismatch).

## API surface (quick map)

| Area | Functions |
|------|-----------|
| Lifecycle | `bridge_init`, `bridge_is_initialized`, `bridge_stop_scheduler`, `bridge_version`, `bridge_connection_presets` |
| Downloads | `bridge_start_download`, `bridge_pause_download`, `bridge_resume_download`, `bridge_cancel_download`, `bridge_forget_download`, `bridge_get_downloads`, `bridge_get_download`, `bridge_probe` |
| Queues | `bridge_queue_create`, `bridge_queue_add`, `bridge_queue_remove_item`, `bridge_queue_remove`, `bridge_queue_list`, `bridge_queue_start`, `bridge_queue_stop` |
| Encryption | `bridge_password_set`, `bridge_password_check`, `bridge_password_configured`, `bridge_encrypt_file`, `bridge_decrypt_file` |
| Helpers | `bridge_checksum_valid`, `bridge_categories` |

## Live progress events ✅ (implemented & verified)

`bridge_subscribe_events(id, sink)` in `api.rs` forwards engine events to the
Dart side through a `StreamSink<BridgeEvent>` (the sink is a *parameter* —
the generator hides it and Dart receives a `Stream<BridgeEvent>`):

```rust
pub fn bridge_subscribe_events(id: String, sink: StreamSink<BridgeEvent>) {
    // spawns a background thread that blocks on the bridge runtime (safe
    // there — no tokio context) and forwards events until a terminal state,
    // stream cancellation (send fails) or broadcast lag.
}
```

Dart usage:

```dart
final sub = bridgeSubscribeEvents(id: downloadId).listen((event) {
  switch (event) {
    case BridgeEvent_Progress(:final downloaded, :final total, :final speedBps):
      // update the progress bar
    case BridgeEvent_Retrying(:final attempt, :final delayMs, :final error):
      // show "retry #N in Xms"
    case BridgeEvent_Completed(): // finish
    ...
  }
});
```

Notes:
* Subscribe **right after** `bridgeStartDownload` — events sent earlier are
  not replayed (poll `bridgeGetDownload` for a snapshot).
* The Rust function is deliberately **sync**: FRB runs async bridge fns on
  its own tokio executor, where `block_on` panics ("runtime within
  runtime"); the background `std::thread` + `state::run_blocking` pattern
  avoids that entirely. Verified live: 60 progress + 1 completed event over
  a throttled 24 MiB download.

## Encryption safety note

* Downloads are **never** encrypted automatically — encryption only happens
  through the explicit `bridge_encrypt_file` / `odm encrypt` calls, so normal
  multi-connection downloads cannot be corrupted by this layer.
* The password is verified against a stored verifier **before** any file is
  touched; a wrong password fails fast instead of producing garbage.
* Multi-part downloads split into segments of one `.part` file that the engine
  reassembles and renames to the final name (never overwriting an existing
  file — it picks `name (1).ext`, `name (2).ext`, …).
