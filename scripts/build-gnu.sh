#!/bin/sh
# Build odm-bridge as a GLIBC shared library inside the proot Ubuntu container.
#
# WHY: the host Rust toolchain targets Android/Bionic only (and was built from
# a source tarball, so it rejects the official dist rust-std — E0514), while
# the Dart SDK on this device is glibc. A Bionic .so cannot be dlopen'ed by
# glibc Dart. Solution: run the *official* Rust 1.100.1 toolchain
# (rustc + cargo + rust-std for aarch64-unknown-linux-gnu, installed under
# /opt/rust inside the container) so everything — compiler, std, linker, C
# dependencies — is consistently glibc. The result loads in the glibc Dart VM.
#
# Prerequisites (one-time, downloaded + decompressed in ~/tools):
#   rustc-gnu.tar     rustc-1.100.1-aarch64-unknown-linux-gnu.tar.xz
#   cargo-gnu.tar     cargo-1.100.1-aarch64-unknown-linux-gnu.tar.xz
#   rust-std-gnu.tar.gz rust-std-1.100.1-aarch64-unknown-linux-gnu.tar.gz
#
# Usage:
#   scripts/build-gnu.sh          # install toolchain (if missing) + build
#   scripts/build-gnu.sh build    # build only (toolchain already installed)
#
# Output: target-gnu/debug/libodm_bridge.so
# Smoke test afterwards:
#   ODM_SMOKE_LIB_DIR=$PWD/target-gnu/debug/ \
#     ~/tools/dart -- ... (cd mobile/frb_smoke && dart run bin/smoke.dart)
set -e

ROOTFS=/data/user/0/ai.antigem/files/usr/var/lib/proot-distro/containers/ubuntu/rootfs
PROJECT=/data/user/0/ai.antigem/files/home/projects/our-download-manager
TOOLS=/data/user/0/ai.antigem/files/home/tools

MODE="${1:-all}"

in_container() {
  proot -0 --rootfs="$ROOTFS" \
    --bind=/dev --bind=/proc --bind=/sys --cwd=/ \
    -b "$PROJECT" -b "$TOOLS" \
    /usr/bin/env PATH=/usr/bin:/bin "$@"
}

if [ "$MODE" != "build" ] && [ ! -x "$ROOTFS/opt/rust/bin/rustc" ]; then
  echo "== installing official Rust 1.100.1 (linux-gnu) into the container =="
  in_container bash -c '
    set -e
    mkdir -p /opt/rust-src /opt/rust
    cd /opt/rust-src
    tar xf "'"$TOOLS"'/rustc-gnu.tar"
    tar xf "'"$TOOLS"'/cargo-gnu.tar"
    tar xf "'"$TOOLS"'/rust-std-gnu.tar.gz"
    for d in rustc-* cargo-* rust-std-*; do
      [ -d "$d" ] || continue
      (cd "$d" && bash ./install.sh --prefix=/opt/rust --without=rust-docs \
        || bash ./install.sh --prefix=/opt/rust)
    done
    /opt/rust/bin/rustc --version
    /opt/rust/bin/cargo --version
  '
fi

echo "== building odm-bridge (glibc) in the container =="
in_container bash -c '
  set -e
  # The gcc package postinst may have been interrupted (dpkg hiccup under
  # proot); make sure the conventional `cc` driver name exists.
  [ -e /usr/bin/cc ] || ln -sf /usr/bin/gcc /usr/bin/cc
  export PATH=/opt/rust/bin:$PATH
  export CARGO_HOME=/opt/cargo-home
  export CARGO_TARGET_DIR="'"$PROJECT"'/target-gnu"
  export CC=gcc
  export AR=aarch64-linux-gnu-ar
  export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=gcc
  cd "'"$PROJECT"'"
  cargo build -p odm-bridge
'

echo "== done =="
file "$PROJECT/target-gnu/debug/libodm_bridge.so" 2>/dev/null || \
  ls -la "$PROJECT/target-gnu/debug/libodm_bridge.so"
