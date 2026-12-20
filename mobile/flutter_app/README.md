# ODM Flutter App — build guide

Flutter app skeleton for **Our Download Manager**. The Rust engine is wired
through Flutter Rust Bridge (`lib/bridge/`, generated — do not edit by hand).

> ⚠️ Per project rules there is **no UI yet**: `lib/main.dart` only
> initialises the bridge (loads `libodm_bridge.so`, starts the engine and the
> queue scheduler). The widget layer comes after the design is approved.

## Toolchain locations (this device)

Everything lives inside the **proot Ubuntu 24.04 container**:

| Component | Path (inside container) |
|-----------|------------------------|
| Flutter 3.50.3 (Dart 3.14.3) | `/root/tools/flutter` |
| JDK 21 (OpenJDK arm64) | `/usr/lib/jvm/java-21-openjdk-arm64` |
| Android SDK (build-tools 36/37, platforms 36/37, NDK 28.2) | `/root/android-sdk` |

Host side:

| Component | Path |
|-----------|------|
| Dart SDK 3.14.4 (glibc, for pure-Dart work) | `~/tools/dart` (wrapper) |
| Rust toolchain (Android/Bionic host target) | system cargo/rustc |
| Rust toolchain (glibc, for the FFI smoke test) | `/opt/rust` inside the container (see `../../scripts/build-gnu.sh`) |

## Environment quirks (learned the hard way)

1. **`TMPDIR` must be `/tmp` inside the container** — the host exports
   `TMPDIR=/data/user/0/ai.antigem/files/usr/tmp` which does not exist in
   the guest; flutter fails with "Creation of temporary directory failed".
2. **Android build-tools binaries are x86-64 and cannot run natively inside
   the arm64 container** — and Bionic (Android-native) binaries cannot run
   inside the glibc guest either (proot mangles the `/system/bin/linker64`
   interpreter). The container's global gradle config already had
   `android.aapt2FromMavenOverride` pointing at the host's Bionic aapt2 —
   which fails for the same reason. Full solution (installed):
   * `qemu-user-static` + amd64 `libc6`/`libgcc-s1` extracted from .debs
     manually (the container's dpkg status backup is broken under proot;
     `apt-get download` + `dpkg-deb -x` bypasses it). Keep
     `/lib64/ld-linux-x86-64.so.2 → /lib/x86_64-linux-gnu/ld-linux-x86-64.so.2`.
   * `build-tools/{36,37}.0.0/aapt2` and `zipalign` are shell wrappers:
     `qemu-x86_64-static -L / <tool>.real "$@"`.
   * `/root/.gradle/gradle.properties` now sets
     `android.aapt2FromMavenOverride=/root/android-sdk/build-tools/37.0.0/aapt2`
     so AGP's aapt2 daemon runs through the wrapper.
   Emulation makes resource steps slower, but they work.
3. **The Rust `.so` inside the APK must be the Bionic build** (host cargo
   `--release`, stripped) — the glibc build from `target-gnu/` is only for
   the pure-Dart smoke test on the host.
4. Gradle memory is capped (`-Xmx3G`, `org.gradle.daemon=false` in
   `android/gradle.properties`) — the device has ~11 GB total RAM.

## Build the APK

```sh
# from the repository root (builds the Bionic .so, strips it into
# jniLibs/arm64-v8a, then runs flutter build apk in the container):
./scripts/build-apk.sh
# → build/app/outputs/flutter-apk/app-debug.apk  (arm64)
```

Manual equivalent (inside the container):

```sh
flutter pub get
flutter build apk --debug --target-platform android-arm64
```

## Regenerating the bindings after engine changes

```sh
# 1. regenerate (host, needs RUSTFLAGS for reqwest http3):
RUSTFLAGS="--cfg reqwest_unstable" flutter_rust_bridge_codegen generate \
    --rust-root crates/odm-bridge --rust-input crate::api,crate::dto \
    --rust-output crates/odm-bridge/src/frb_generated.rs \
    --dart-output mobile/frb_smoke/lib --dart-entrypoint-class-name OdmBridge
# 2. freezed parts:
cd mobile/frb_smoke && dart run build_runner build --force-jit
# 3. copy into the app + rebuild:
cp lib/{api,dto,dto.freezed,frb_generated,frb_generated.io,frb_generated.web}.dart \
   ../flutter_app/lib/bridge/
cd ../.. && cargo build -p odm-bridge --release && ./scripts/build-apk.sh
```

## Dependencies note

The generated DTOs use **freezed sealed classes** (`BridgeEvent`,
`BridgeSchedule`, …), so `freezed_annotation` is a runtime dependency and
`freezed`/`build_runner` are dev dependencies — versions must match
`mobile/frb_smoke/pubspec.yaml`.
