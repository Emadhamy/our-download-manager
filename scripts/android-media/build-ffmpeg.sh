#!/bin/sh
# Configure the minimal FFmpeg 7.1.1 shared build used inside the ODM APK.
#
# Usage:
#   NDK=/path/to/android-ndk-r28c WORK=/tmp/ffbuild sh scripts/android-media/build-ffmpeg.sh
#   (cd $WORK/src/ffmpeg-7.1.1 && make -j8 && make install)
#
# What it keeps (and why):
#   * network stack disabled — yt-dlp does all HTTP(S)/HLS downloading itself
#     and only calls ffmpeg/ffprobe on local files, so OpenSSL/TLS is not
#     linked into FFmpeg at all (much smaller + fewer moving parts);
#   * codecs needed by yt-dlp post-processing: aac, libmp3lame, flac, alac,
#     pcm, png/mjpeg (+ webp/opus/vorbis decoders), mov_text + srt/ass/webvtt
#     subtitle encoders/decoders (embedding + --convert-subs srt);
#   * filters setpts/aresample/aformat/format/scale (+ trim/atrim) used by
#     yt-dlp fixups, thumbnail conversion and audio extraction;
#   * bitstream filters (setts, aac_adtstoasc, h264_mp4toannexb, …) and
#     mp4/mov/m4a/matroska/webm/mp3/ogg/flac muxers/demuxers.
#
# Expects lame 3.100 built by build-lame.sh in $WORK/lame-prefix and the
# FFmpeg 7.1.1 source tree in $WORK/src/ffmpeg-7.1.1.
set -e
: "${NDK:?set NDK to the NDK root (contains toolchains/llvm/prebuilt/*/bin)}"
: "${WORK:?set WORK to a scratch directory}"
TC=$(echo "$NDK"/toolchains/llvm/prebuilt/*/bin)
export PATH="$TC:$PATH"
PREFIX="$WORK/ffmpeg-out"
LAME="$WORK/lame-prefix"

cd "$WORK/src/ffmpeg-7.1.1"
./configure \
  --prefix="$PREFIX" \
  --target-os=android --arch=aarch64 --cpu=armv8-a \
  --enable-cross-compile \
  --cc="$TC/aarch64-linux-android24-clang" \
  --cxx="$TC/aarch64-linux-android24-clang++" \
  --ar="$TC/llvm-ar" --ranlib="$TC/llvm-ranlib" --nm="$TC/llvm-nm" --strip="$TC/llvm-strip" \
  --sysroot="$TC/../sysroot" \
  --enable-shared --disable-static \
  --disable-doc --disable-debug --disable-ffplay --disable-avdevice --disable-postproc \
  --disable-autodetect --disable-network --enable-small --enable-gpl --enable-version3 \
  --disable-filters \
  --enable-filter=setpts,aresample,aformat,format,scale,anull,null,abuffer,abuffersink,buffer,buffersink,trim,atrim \
  --enable-zlib --enable-libmp3lame \
  --disable-encoders --disable-decoders --disable-hwaccels \
  --enable-encoder=aac,libmp3lame,flac,alac,pcm_s16le,pcm_s24le,pcm_s32le,pcm_u8,png,mjpeg,movtext,srt,ass,ssa,webvtt,wrapped_avframe \
  --enable-decoder=aac,mp3,mp3float,opus,vorbis,flac,alac,pcm_s16le,pcm_s24le,pcm_s32le,pcm_u8,pcm_f32le,webp,png,mjpeg,srt,subrip,ass,ssa,webvtt,movtext \
  --extra-cflags="-O2 -I$LAME/include" \
  --extra-ldflags="-L$LAME/lib" \
  > "$WORK/ff-conf.log" 2>&1 || { tail -40 "$WORK/ff-conf.log"; exit 1; }
tail -25 "$WORK/ff-conf.log"
