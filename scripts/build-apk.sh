#!/bin/sh
# Build the ODM Flutter Android APK (arm64) with the Rust engine bundled.
#
# Pipeline:
#   1. cargo  → libodm_bridge.so (Bionic/arm64)
#        * on an Android host (Termux): native `cargo build -p odm-bridge --release`
#        * elsewhere: cross-compile with `--target aarch64-linux-android`
#          using the NDK clang linker (ANDROID_NDK_HOME / ANDROID_NDK_ROOT)
#   2. strip + copy → android/app/src/main/jniLibs/arm64-v8a/libodm_bridge.so
#   3. flutter build apk (arm64-only; release by default)
#
# The custom media binaries next to libodm_bridge.so (libffmpeg.so,
# libffprobe.so, libffmpeg.zip.so, libpython.zip.so) are tracked in the repo;
# see scripts/android-media/README.md for how they are built.
#
# Usage:
#   sh scripts/build-apk.sh [release|debug]
#
# Optional environment:
#   ROOTFS=/path/to/proot-rootfs   run Flutter/Gradle inside a proot container
#                                  (used on the Android build phone; requires
#                                  proot and an Ubuntu rootfs with Flutter + SDK)
#   SKIP_RUST=1                    reuse the existing libodm_bridge.so
set -e

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
APP="$ROOT/mobile/flutter_app"
JNI_DIR="$APP/android/app/src/main/jniLibs/arm64-v8a"
JNI="$JNI_DIR/libodm_bridge.so"

MODE="${1:-release}"
if [ "$MODE" = "debug" ]; then
  FLUTTER_FLAGS="--debug"
else
  FLUTTER_FLAGS="--release"
fi

# --- locate the NDK (for the linker / strip tool) ---------------------------
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
if [ -z "$NDK" ]; then
  for d in "$HOME"/android-sdk/ndk/* /root/android-sdk/ndk/* \
           "${ANDROID_HOME:-/nonexistent}"/ndk/* "${ANDROID_SDK_ROOT:-/nonexistent}"/ndk/*; do
    [ -d "$d/toolchains/llvm/prebuilt" ] && NDK="$d"
  done
fi
NDK_TC=""
if [ -n "$NDK" ]; then
  NDK_TC=$(echo "$NDK"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | awk '{print $1}')
fi
find_strip() {
  for s in "$NDK_TC/llvm-strip" "$(command -v llvm-strip 2>/dev/null || true)" \
           "$(command -v aarch64-linux-gnu-strip 2>/dev/null || true)"; do
    [ -n "$s" ] && [ -x "$s" ] && { echo "$s"; return; }
  done
}

# --- optional proot container (Android build phone) -------------------------
in_container() {
  binds="-b $ROOT -b /dev -b /proc -b /sys"
  for p in /data/data/ai.antigem/files/usr /data/user/0/ai.antigem/files/usr \
           /system /vendor /apex; do
    [ -e "$p" ] && binds="$binds -b $p"
  done
  proot -0 --rootfs="$ROOTFS" $binds --cwd="$APP" \
    /usr/bin/env \
      PATH=/root/tools/flutter/bin:/usr/lib/jvm/java-21-openjdk-arm64/bin:/usr/bin:/bin \
      HOME=/root \
      JAVA_HOME=/usr/lib/jvm/java-21-openjdk-arm64 \
      ANDROID_SDK_ROOT=/root/android-sdk \
      TMPDIR=/tmp \
      LD_LIBRARY_PATH=/system/lib64:/vendor/lib64 \
      "$@"
}

run_flutter_build() {
  if [ -n "$ROOTFS" ]; then
    in_container sh -c "flutter build apk $FLUTTER_FLAGS --target-platform android-arm64"
  else
    (cd "$APP" && flutter build apk $FLUTTER_FLAGS --target-platform android-arm64)
  fi
}

# --- 1. build the Rust engine ------------------------------------------------
if [ -n "$ROOTFS" ] && [ -z "$NDK_TC" ]; then
  NDK_TC=/root/android-sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin
fi
UNAME_O=$(uname -o 2>/dev/null || true)
case "$UNAME_O" in
  Android)
    SO_SRC="$ROOT/target/release/libodm_bridge.so"
    ;;
  *)
    SO_SRC="$ROOT/target/aarch64-linux-android/release/libodm_bridge.so"
    ;;
esac

need_rust=0
if [ "${SKIP_RUST:-0}" != "1" ]; then
  if [ ! -f "$SO_SRC" ]; then
    need_rust=1
  elif [ -n "$(find "$ROOT/crates" "$ROOT/Cargo.toml" "$ROOT/Cargo.lock" \
                -newer "$SO_SRC" \( -name '*.rs' -o -name 'Cargo.toml' -o -name 'Cargo.lock' \) \
                -print 2>/dev/null | head -n 1)" ]; then
    need_rust=1
  fi
fi

if [ "$need_rust" = "1" ]; then
  echo "== Rust engine (odm-bridge, release) =="
  if [ "$UNAME_O" = "Android" ]; then
    (cd "$ROOT" && cargo build -p odm-bridge --release)
  else
    if [ -z "$NDK_TC" ]; then
      echo "NDK not found. Set ANDROID_NDK_HOME (or ANDROID_NDK_ROOT) to build" >&2
      echo "libodm_bridge.so for Android." >&2
      exit 1
    fi
    rustup target add aarch64-linux-android >/dev/null 2>&1 || true
    (cd "$ROOT" && \
      CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$NDK_TC/aarch64-linux-android24-clang" \
      cargo build -p odm-bridge --release --target aarch64-linux-android)
  fi
fi
if [ ! -f "$SO_SRC" ]; then
  echo "Missing $SO_SRC (set SKIP_RUST=1 only if you provide it yourself)." >&2
  exit 1
fi

# --- 2. strip + install into jniLibs -----------------------------------------
echo "== strip + jniLibs =="
mkdir -p "$JNI_DIR"
STRIP=$(find_strip || true)
if [ -n "$STRIP" ]; then
  "$STRIP" -o "$JNI" "$SO_SRC"
else
  cp "$SO_SRC" "$JNI"
  echo "warning: no strip tool found; copied unstripped engine" >&2
fi
chmod 755 "$JNI"

# Custom media binaries must be present; they are tracked in the repo.
missing=""
for f in libffmpeg.so libffprobe.so libffmpeg.zip.so libpython.zip.so; do
  [ -f "$JNI_DIR/$f" ] || missing="$missing $f"
done
if [ -n "$missing" ]; then
  echo "Missing media binaries in $JNI_DIR:$missing" >&2
  echo "See scripts/android-media/README.md for how to build/restore them." >&2
  exit 1
fi
ls -la "$JNI_DIR"

# --- 3. APK build (arm64-only) -----------------------------------------------
# Default is release: debug-mode Flutter is much slower (JIT + assertions)
# and made the UI feel laggy on real phones.
echo "== flutter build apk ($MODE) =="
run_flutter_build

echo "== done =="
ls -la "$APP/build/app/outputs/flutter-apk/" 2>/dev/null
