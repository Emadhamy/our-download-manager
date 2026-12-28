# Our Download Manager

[![Desktop builds](https://github.com/Emadhamy/our-download-manager/actions/workflows/desktop.yml/badge.svg)](https://github.com/Emadhamy/our-download-manager/actions/workflows/desktop.yml)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue.svg)](LICENSE)

A modern, open-source download manager built with **Rust** (engine) and **Flutter** (UI),
supporting Android, Windows, macOS, and Linux.

## 📦 تحميل الإصدار التجريبي (0.0.1 بيتا)

| النظام | الملف | الرابط |
|--------|-------|-------|
| **لينكس** (ديبين / أوبنتو) | `.deb` | [أحدث إصدار](https://github.com/Emadhamy/our-download-manager/releases/latest) |
| **ويندوز** | `.exe` | [أحدث إصدار](https://github.com/Emadhamy/our-download-manager/releases/latest) |
| **ماك أو إس** | `.dmg` | [أحدث إصدار](https://github.com/Emadhamy/our-download-manager/releases/latest) |

### تثبيت على لينكس (ديبين)
```bash
sudo dpkg -i odm-app_0.0.1_amd64.deb
sudo apt-get install -f
odm-app
```

> إصدار تجريبي (ب_version 0.0.1+12). قد تظهر بعض المشاكل، وسنكون ممتنين لإبلاغنا عبر
> [إشعارات GitHub](https://github.com/Emadhamy/our-download-manager/issues).

صفحة التجربة باللغة العربية: [ODM Trial Page](https://Emadhamy.github.io/our-download-manager/)

## 🎯 Design Goals

- **Fast**: Multi-connection downloads with HTTP/1.1, HTTP/2, and HTTP/3 (QUIC)
- **Resumable**: Pause and resume downloads at any time
- **Cross-platform**: One codebase for mobile and desktop
- **Private**: No telemetry, no tracking, local-first with SQLite
- **Smart**: Recommendations based on download history
- **Open source**: GPL-3.0-or-later license

## 🏗 Architecture

```
our-download-manager/
├── crates/
│   ├── odm-core/      # Core data models & configuration
│   ├── odm-engine/    # Download engine (reqwest, multi-connection)
│   ├── odm-db/        # SQLite database layer (rusqlite)
│   ├── odm-torrent/   # BitTorrent support (librqbit)
│   ├── odm-debrid/    # Debrid services (5 providers)
│   ├── odm-bridge/    # Flutter Rust Bridge API
│   └── odm-cli/       # Command-line interface
├── mobile/flutter_app/  # Flutter UI (Android + desktop shells)
├── scripts/             # Build scripts + media/icon generators
└── design/              # Design proposal & feature matrix
```

## 📦 Crates

| Crate | Purpose | Status | Tests |
|-------|---------|--------|-------|
| `odm-core` | Data models, categories, settings, recommendations | ✅ Implemented | 16 |
| `odm-engine` | Download engine (HTTP/1.1, HTTP/2, HTTP/3, FTP/FTPS, multi-connection, resume, checksum, speed limiter, retry) | ✅ Implemented | 34 |
| `odm-db` | SQLite persistence (rusqlite) | ✅ Implemented | — |
| `odm-torrent` | BitTorrent via librqbit (magnet, `.torrent` URL/file) | ✅ Implemented | 4 |
| `odm-debrid` | Real-Debrid, AllDebrid, Premiumize, TorBox, Mega-Debrid | ✅ Implemented | 8 |
| `odm-cli` | Command-line interface (download, probe, debrid, torrent) | ✅ Implemented | 5 |

## 🚀 Features

- Multi-connection downloads: presets **4, 8, 16, 32** parallel connections
- Dynamic segmentation with per-segment atomic cursors and `.part.state` sidecar resume files
- Resume support with `.part` files and SQLite state — large files survive interruption
- Checksum verification (MD5, SHA-1, SHA-256, CRC32) with streaming verification
- HTTP/1.1, HTTP/2, HTTP/3 (QUIC) — HTTP/3 is probed first with automatic fallback
- FTP/FTPS support (explicit AUTH TLS, resume via `REST`)
- Categories, custom categories, queues with schedules and finish actions
- Debrid services (Real-Debrid, AllDebrid, Premiumize, TorBox, Mega-Debrid)
- Proxy support with validation/connectivity test (HTTP/3 disabled while a proxy is set)
- Clipboard link capture, share-sheet link receiving (Android), quick video sheet
  (320/480/720/1080 + 4K when available, MP3/M4A audio extraction)
- Video downloads with pause/resume/cancel/retry, subtitle embedding, persistence
- Automatic file organization by type, duplicate-safe naming (`file (1).ext` + «نسخة N»)
- Optional AES-256 file encryption (opt-in per file)
- **87 languages** with full Arabic support and RTL layouts
- Desktop layout: custom glass title bar, sidebar, keyboard shortcuts
- Floating desktop badge («العلامة العائمة»): an always-on-top glass pill that
  follows every video download, expands to a full control card, snaps to screen
  edges and collapses to a glowing dot
- Local SQLite database for downloads, settings, history; smart recommendations
- Rich CLI (`odm download`, `probe`, `debrid`, `torrent`)

## 🛠 Development

### Prerequisites
- Rust 1.85+
- Flutter 3.50+

### Building the Rust engine
```bash
cargo build --release
```

### Building the Android app

```sh
sh scripts/build-apk.sh release     # default; or `debug`
```

The script builds `odm-bridge` (natively on an Android host, or cross-compiled
with `--target aarch64-linux-android` using `ANDROID_NDK_HOME`), strips it into
`mobile/flutter_app/android/app/src/main/jniLibs/arm64-v8a/libodm_bridge.so`
and runs `flutter build apk --release --target-platform android-arm64`.
On the original build phone, set `ROOTFS=/path/to/proot-rootfs` to run
Flutter/Gradle inside the proot Ubuntu container.

- **Package name**: `com.odm.odm_app` (never change it — updates must install
  over existing installs). **App version**: `0.0.1+12` (version name stays
  `0.0.1` beta; only `versionCode` increases).
- **Signing**: copy `android/key.properties.example` to
  `android/key.properties` (ignored by git) and fill in your keystore path and
  passwords. Without it, release builds fall back to the debug key. Switching
  debug → release signing requires one uninstall/reinstall.
- **App size**: the APK overrides youtubedl-android's 35.6 MB FFmpeg zip and
  14.3 MB Python zip with a minimal FFmpeg 7.1.1 build (2.7 MB) and a trimmed
  Python runtime (12.2 MB) — see
  [`scripts/android-media/README.md`](scripts/android-media/README.md).
- **Icons**: `python3 scripts/gen-app-icon.py` regenerates the Android legacy /
  adaptive / monochrome icons plus the Windows `.ico`, macOS `AppIcon` set and
  Linux `app_icon.png` (pure Python, no Pillow required).

### Building the desktop app (Linux / Windows / macOS)

The Flutter app ships desktop shells (`linux/`, `windows/`, `macos/`) with a
desktop layout: custom glass title bar with native window controls, a sidebar
(mirrors in RTL) for Downloads / Queues / History / Recommendations / Settings,
and keyboard shortcuts (`Ctrl+N`, `Ctrl+F`, `Ctrl+R`, `Ctrl+,`, `Ctrl+1..5`,
arrows + `Space`/`Delete` in the list).

Desktop windows are hosted by `multiview_desktop` (one Flutter engine and
Dart isolate shared by every OS window), which also powers the floating
download badge: a small frameless, always-on-top, transparent glass pill that
appears automatically whenever a video download is running, merging, paused or
failed. It shows the title, a glowing download icon and the liquid progress
bar; clicking expands it into a full card (status, quality/format, save
folder, pause/resume, open folder, cancel), the gear opens quick settings
(snap to screen edges, auto-collapse to a dot, hide until the next download),
dragging snaps it to the nearest screen edge, and when idle it collapses to a
glowing glass dot. Closing the main window closes the badge too; the badge is
hidden from the taskbar and does not steal focus.

```sh
# On the target OS (or from GitHub → Actions → "Desktop builds"):
sh scripts/build-desktop.sh          # detects the host OS
sh scripts/build-desktop.sh linux    # or windows / macos
```

Requirements: Rust stable, Flutter 3.50+
(`flutter config --enable-linux-desktop --enable-windows-desktop --enable-macos-desktop`),
plus the platform toolchain (Linux: `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libx11-dev`;
Windows: Visual Studio 2022 C++ workload; macOS: Xcode + CocoaPods).
Video downloads on desktop use `yt-dlp` and `ffmpeg` from `PATH`.
The script builds `odm-bridge` in release mode, runs `flutter build <os> --release`,
copies the engine library into the bundle and writes an archive to `dist/`.
The GitHub Actions workflow `.github/workflows/desktop.yml` builds all three
platforms and uploads the archives as artifacts.

### Running tests
```bash
cargo test --workspace
cd mobile/flutter_app && flutter analyze lib test && flutter test
python3 scripts/gen-translations.py --check
```

### Running the CLI
```bash
cargo run -p odm-cli -- download https://example.com/file.zip -c 16 -l 2M
cargo run -p odm-cli -- probe https://example.com/file.zip
cargo run -p odm-cli -- debrid realdebrid https://hoster.example/file --key $MDM_DEBRID_KEY
cargo run -p odm-cli -- torrent "magnet:?xt=urn:btih:..." -o ~/Downloads
```

## 📄 License

GPL-3.0-or-later. See [LICENSE](LICENSE) for details.

## 🤝 Contributing

Contributions are welcome! Please open an issue first to discuss major changes.
