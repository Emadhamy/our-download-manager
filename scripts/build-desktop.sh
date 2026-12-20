#!/bin/sh
# Build Our Download Manager for desktop (Linux / Windows / macOS) with the
# Rust engine (odm-bridge) bundled inside the Flutter output.
#
# Usage:
#   sh scripts/build-desktop.sh                 # detect the host OS
#   sh scripts/build-desktop.sh linux           # linux | windows | macos
#   sh scripts/build-desktop.sh linux --split-debug-info=build/symbols
#
# Requirements:
#   * Rust stable (rustup) + cargo
#   * Flutter 3.50+ (stable) with desktop support enabled:
#       flutter config --enable-linux-desktop --enable-windows-desktop \
#         --enable-macos-desktop
#   * Linux: clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libx11-dev
#   * macOS: Xcode + CocoaPods
#   * Windows: Visual Studio 2022 "Desktop development with C++"
#   * Optional for video downloads at runtime: yt-dlp and ffmpeg on PATH
#
# Output:
#   Linux   build/linux/<arch>/release/bundle  + dist/odm-linux-<arch>.tar.gz
#   Windows build/windows/x64/runner/Release   + dist/odm-windows-x64.zip
#   macOS   build/macos/Build/Products/Release/odm_app.app + dist/odm-macos-<arch>.zip
set -e

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
APP="$ROOT/mobile/flutter_app"

TARGET=${1:-}
if [ -z "$TARGET" ]; then
  case "$(uname -s)" in
    Linux*) TARGET=linux ;;
    Darwin*) TARGET=macos ;;
    MINGW*|MSYS*|CYGWIN*) TARGET=windows ;;
    *)
      echo "Unsupported host OS: $(uname -s). Pass linux, windows or macos." >&2
      exit 1
      ;;
  esac
else
  shift
fi

case "$TARGET" in
  linux|windows|macos) ;;
  *)
    echo "Unknown target '$TARGET' (expected linux, windows or macos)." >&2
    exit 1
    ;;
esac

echo "== 1/4 Rust engine (odm-bridge, release) =="
(cd "$ROOT" && cargo build -p odm-bridge --release)

echo "== 2/4 Flutter dependencies =="
(cd "$APP" && flutter pub get)

echo "== 3/4 Flutter build ($TARGET, release) =="
(cd "$APP" && flutter build "$TARGET" --release "$@")

echo "== 4/4 Bundle libodm_bridge + archive =="
mkdir -p "$ROOT/dist"
case "$TARGET" in
  linux)
    BUNDLE=$(ls -d "$APP"/build/linux/*/release/bundle 2>/dev/null | head -n 1)
    if [ -z "$BUNDLE" ]; then
      echo "Linux bundle not found under $APP/build/linux/*/release/bundle" >&2
      exit 1
    fi
    cp "$ROOT/target/release/libodm_bridge.so" "$BUNDLE/lib/libodm_bridge.so"
    ARCH="$BUNDLE/../.." # build/linux/<arch>/release
    PLATFORM=$(basename "$ARCH")
    ARCHIVE="$ROOT/dist/odm-linux-$PLATFORM.tar.gz"
    tar -C "$BUNDLE/.." -czf "$ARCHIVE" bundle
    echo "bundle:  $BUNDLE"
    echo "archive: $ARCHIVE"
    ;;
  windows)
    OUT="$APP/build/windows/x64/runner/Release"
    if [ ! -d "$OUT" ]; then
      echo "Windows bundle not found at $OUT" >&2
      exit 1
    fi
    cp "$ROOT/target/release/odm_bridge.dll" "$OUT/odm_bridge.dll"
    ARCHIVE="$ROOT/dist/odm-windows-x64.zip"
    if command -v powershell.exe >/dev/null 2>&1; then
      WIN_OUT=$(cygpath -w "$OUT" 2>/dev/null || printf '%s' "$OUT")
      WIN_ARCHIVE=$(cygpath -w "$ARCHIVE" 2>/dev/null || printf '%s' "$ARCHIVE")
      powershell.exe -NoProfile -Command \
        "Compress-Archive -Force -Path '$WIN_OUT\\*' -DestinationPath '$WIN_ARCHIVE'"
    elif command -v zip >/dev/null 2>&1; then
      (cd "$OUT" && zip -qr "$ARCHIVE" .)
    else
      echo "No zip tool found; bundle is ready at $OUT (archive skipped)." >&2
      ARCHIVE="(skipped)"
    fi
    echo "bundle:  $OUT"
    echo "archive: $ARCHIVE"
    ;;
  macos)
    OUT=$(ls -d "$APP"/build/macos/Build/Products/Release/*.app 2>/dev/null | head -n 1)
    if [ -z "$OUT" ]; then
      echo "macOS .app not found under $APP/build/macos/Build/Products/Release/" >&2
      exit 1
    fi
    cp "$ROOT/target/release/libodm_bridge.dylib" "$OUT/Contents/Frameworks/libodm_bridge.dylib"
    # Ad-hoc sign the bundle so Gatekeeper lets a local build run on Apple
    # Silicon (replace `-` with a Developer ID for distribution).
    codesign --force --deep --sign - "$OUT" >/dev/null 2>&1 || true
    ARCHIVE="$ROOT/dist/odm-macos-$(uname -m).zip"
    if command -v ditto >/dev/null 2>&1; then
      ditto -c -k --keepParent "$OUT" "$ARCHIVE"
    else
      (cd "$(dirname "$OUT")" && zip -qry "$ARCHIVE" "$(basename "$OUT")")
    fi
    echo "bundle:  $OUT"
    echo "archive: $ARCHIVE"
    ;;
esac
