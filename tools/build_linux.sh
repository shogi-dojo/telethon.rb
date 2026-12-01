#!/bin/sh
# Builds the native tg for Linux into build/linux-$ARCH/tg: `tools/build_linux.sh [amd64|arm64]`.
# `spin pack` turns the program into C here; an Alpine container compiles that C statically against
# musl, so the binary needs no Ruby, no Spinel and no particular libc: it runs on any Linux of its
# architecture (Debian, Ubuntu, RHEL, Alpine, a VPS image). musl's resolver needs no NSS modules, which
# is what keeps a static glibc build from looking up names.
# Needs spin on PATH and podman (docker works with PODMAN=docker).
set -eu
cd "$(dirname "$0")/.."
ARCH=${1:-amd64}
case "$ARCH" in
  amd64 | arm64) ;;
  *) echo "usage: $0 [amd64|arm64]" >&2; exit 2 ;;
esac
PODMAN=${PODMAN:-podman}
IMAGE=docker.io/library/alpine:3.21
OUT=build/linux-$ARCH
PACK=build/pack-$ARCH
rm -rf "$PACK" "$OUT"
mkdir -p "$OUT"
spin pack tg --out "$PACK"
"$PODMAN" run --rm --platform "linux/$ARCH" -v "$PWD/$PACK:/src:ro" -v "$PWD/$OUT:/out" "$IMAGE" sh -euc '
  apk add -q gcc make musl-dev >/dev/null
  cp -r /src /build && cd /build
  make -j"$(nproc)" CC="gcc -static" >/dev/null 2>make.log || { tail -40 make.log; exit 1; }
  strip tg && ./tg --version
  cp tg /out/tg'
rm -rf "$PACK"
ls -l "$OUT/tg"
