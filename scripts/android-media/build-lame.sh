#!/bin/sh
# Build a static libmp3lame.a for Android arm64 (API 24) with the NDK.
#
# Usage:
#   NDK=/path/to/android-ndk-r28c WORK=/tmp/ffbuild sh scripts/android-media/build-lame.sh
#
# Expects the lame 3.100 source tree at $WORK/src/lame-3.100 and installs to
# $WORK/lame-prefix. Requires make + pkg-config on PATH.
set -e
: "${NDK:?set NDK to the NDK root (contains toolchains/llvm/prebuilt/*/bin)}"
: "${WORK:?set WORK to a scratch directory}"
TC=$(echo "$NDK"/toolchains/llvm/prebuilt/*/bin)
export PATH="$TC:$PATH"
SRC="$WORK/src/lame-3.100"
PREFIX="$WORK/lame-prefix"

cd "$SRC"
CC="$TC/aarch64-linux-android24-clang" \
AR="$TC/llvm-ar" RANLIB="$TC/llvm-ranlib" STRIP="$TC/llvm-strip" NM="$TC/llvm-nm" \
CFLAGS="-O2 -fPIC" \
./configure --host=aarch64-linux-android --prefix="$PREFIX" \
  --disable-shared --enable-static --disable-frontend --disable-gtktest \
  --disable-mp3x --disable-mp3rtp --with-pic --disable-dependency-tracking \
  > "$WORK/lame-conf.log" 2>&1 || { tail -30 "$WORK/lame-conf.log"; exit 1; }
make -j8 > "$WORK/lame-make.log" 2>&1 || { tail -30 "$WORK/lame-make.log"; exit 1; }
make install > "$WORK/lame-install.log" 2>&1 || { tail -30 "$WORK/lame-install.log"; exit 1; }
ls -la "$PREFIX/lib"
