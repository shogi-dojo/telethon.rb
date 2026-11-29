#!/bin/sh
# Builds the native tg for Linux x86_64 (Debian trixie, glibc 2.41) into build/linux-amd64/tg.
# `spin pack` turns the program into C here; a debian:trixie container compiles that C, so the target
# needs neither Ruby nor Spinel. Needs spin on PATH and podman (docker works with PODMAN=docker).
set -eu
cd "$(dirname "$0")/.."
PODMAN=${PODMAN:-podman}
IMAGE=docker.io/library/debian:trixie
OUT=build/linux-amd64
rm -rf build/pack "$OUT"
mkdir -p "$OUT"
spin pack tg --out build/pack
"$PODMAN" run --rm --platform linux/amd64 -v "$PWD/build/pack:/src:ro" -v "$PWD/$OUT:/out" "$IMAGE" sh -euc '
  apt-get update -qq >/dev/null
  apt-get install -y -qq gcc make libcrypt-dev >/dev/null
  cp -r /src /build && cd /build
  make -j"$(nproc)" >/dev/null 2>make.log || { tail -40 make.log; exit 1; }
  ./tg --version
  cp tg /out/tg'
rm -rf build/pack
ls -l "$OUT/tg"
