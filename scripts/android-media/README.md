# Android media binaries (custom FFmpeg + trimmed Python)

`youtubedl-android:ffmpeg:0.18.1` bundles a **35.6 MB** FFmpeg zip (full static
FFmpeg/ffprobe plus x264/x265/vpx/… shared libraries) and
`youtubedl-android:library:0.18.1` bundles a 14.3 MB Termux Python zip. ODM
only needs ffmpeg for local post-processing (yt-dlp downloads the media
itself), so the app overrides four files in
`mobile/flutter_app/android/app/src/main/jniLibs/arm64-v8a/`:

| File | Size | SHA-256 | Source |
|------|------|---------|--------|
| `libffmpeg.so` | 283,176 B | `51bd9ceabced2e2f67907682778705859cdfdba279d54df75144c05451e7d7be` | `ffmpeg` binary, FFmpeg 7.1.1 minimal |
| `libffprobe.so` | 149,984 B | `6d98df2cbf936fbd0877ecee23ebd71761d843bc493c5ee503679d587338446b` | `ffprobe` binary, same build |
| `libffmpeg.zip.so` | 2,683,929 B | `a8001ac9ed94ad5dc6a8b4d92d479c9c8a2fbf00a3f270241c0bcd1b29c01a75` | 6 shared libs from same build |
| `libpython.zip.so` | 12,170,544 B | `caf2fa6269edd935faea1dae59451b3887a4e133d4394cc9dd01d740a40b7025` | Termux Python zip trimmed by `trim-python.py` |

Net effect: the APK shrinks by ~32 MB while keeping MP3/M4A/FLAC/ALAC audio
extraction, MP4 merging (`-c copy`), subtitle embedding (`mov_text`) and
`--convert-subs srt` working.

`youtubedl-android` runs these straight from `nativeLibraryDir` (the files are
extracted because of `useLegacyPackaging = true`). `FFmpeg.init` compares the
size of `libffmpeg.zip.so` and re-extracts `packages/ffmpeg` when it changes,
so existing installs pick up the new build automatically after an app update.
AGP logs a harmless "2 files found for path … chooses the file from the app"
warning during `mergeReleaseNativeLibs`; `packaging.jniLibs.pickFirsts` in
`android/app/build.gradle.kts` pins the app-level copies.

## Rebuilding FFmpeg 7.1.1

Requirements: Android NDK r28c, `make`, `pkg-config`, `zip`; sources
`ffmpeg-7.1.1.tar.xz` (`733984395e0dbbe5c046abda2dc49a5544e7e0e1e2366bba849222ae9e3a03b1`)
and `lame-3.100.tar.gz` (`ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e`).

```sh
export NDK=/path/to/android-ndk-r28c
export WORK=/tmp/ffbuild
mkdir -p "$WORK/src" && cd "$WORK/src"
tar xf ffmpeg-7.1.1.tar.xz && tar xf lame-3.100.tar.gz
sh scripts/android-media/build-lame.sh
sh scripts/android-media/build-ffmpeg.sh
cd "$WORK/src/ffmpeg-7.1.1" && make -j"$(nproc)" && make install
# package the shared libraries with unix modes + symlinks preserved
mkdir -p "$WORK/pkg/usr/lib"
cp "$WORK"/ffmpeg-out/lib/lib*.so "$WORK/pkg/usr/lib/"
chmod 755 "$WORK"/pkg/usr/lib/*.so
(cd "$WORK/pkg" && zip -q -y -9 -r ../ffmpeg-min.zip usr)
cp "$WORK/ffmpeg-out/bin/ffmpeg"  .../jniLibs/arm64-v8a/libffmpeg.so
cp "$WORK/ffmpeg-out/bin/ffprobe" .../jniLibs/arm64-v8a/libffprobe.so
cp "$WORK/ffmpeg-min.zip"         .../jniLibs/arm64-v8a/libffmpeg.zip.so
```

The build is `--disable-network` on purpose: no OpenSSL is linked, and
yt-dlp's `_determine_executables` still detects the pair via
`--ffmpeg-location <nativeLibraryDir>/libffmpeg.so` (it probes
`libffprobe.so` next to it) and sees `setts` in `-bsfs` output.

Verified natively on Android arm64 with the shipped yt-dlp 2025.11.12:
info/format listing, local HTTP download + `-x --audio-format mp3`, MP3/M4A/
FLAC/ALAC conversions, mp4 video+audio `-c copy` merge, SRT→M4A `mov_text`
embedding, VTT/ASS→SRT conversion, PNG→JPEG `mjpeg2jpeg`, `setts` timestamp
fixup.

## Rebuilding the trimmed Python zip

```sh
# extract libpython.zip.so from the library AAR
unzip -p library-0.18.1.aar jni/arm64-v8a/libpython.zip.so > python-orig.zip
python3 scripts/android-media/trim-python.py python-orig.zip python-trim.zip
cp python-trim.zip .../jniLibs/arm64-v8a/libpython.zip.so
```

`trim-python.py` drops CPython test modules, `curses`, `lib2to3`, `venv`,
`wsgiref`, `mutagen/_tools` and the static `libquickjs.a`, while preserving
file modes and symlinks. Verified imports: `ssl, sqlite3, zlib, lzma, bz2,
ctypes, Cryptodome, mutagen`; `yt-dlp --version` and `--help` work.
