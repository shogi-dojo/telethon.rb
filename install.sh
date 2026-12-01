#!/bin/sh
# Installs tg, the telethon.rb command line, from the GitHub releases:
#
#   curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh
#
# Options, as arguments (`sh -s -- --dir /usr/local/bin`) or in the environment:
#   --version V  TG_VERSION=V      a release, such as 0.3.0 (default: the latest)
#   --dir DIR    TG_INSTALL_DIR=DIR where tg goes (default: ~/.local/bin)
#                TG_BASE_URL=URL    where the archives are, instead of GitHub (mirrors, tests)
#
# It picks the archive for this system (macOS arm64, Linux amd64 or arm64), checks it against the
# release's SHA256SUMS, and puts tg in DIR. Nothing else is touched: no sudo, no shell profile.
set -eu

REPO="shogi-dojo/telethon.rb"

usage() {
  cat <<'USAGE'
Installs tg, the telethon.rb command line, from the GitHub releases.

  curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh -s -- [options]

  --version V  (TG_VERSION=V)       a release, such as 0.3.0 (default: the latest)
  --dir DIR    (TG_INSTALL_DIR=DIR) where tg goes (default: ~/.local/bin)
               (TG_BASE_URL=URL)    where the archives are, instead of GitHub
USAGE
}

say() { printf '%s\n' "$*"; }
die() { printf 'tg install: %s\n' "$*" >&2; exit 1; }

# Downloads $1 into the file $2, with curl or else wget.
fetch() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 2 "$1" -o "$2"
  elif command -v wget >/dev/null 2>&1; then
    wget -q -O "$2" "$1"
  else
    die "needs curl or wget"
  fi
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 -r "$1" | awk '{print $1}'
  else
    die "needs sha256sum, shasum or openssl to check the download"
  fi
}

target() {
  case "$(uname -s)" in
    Darwin) os=macos ;;
    Linux) os=linux ;;
    *) die "no tg binary for $(uname -s); try \`gem install telethon\` (Ruby 3.2+)" ;;
  esac
  case "$(uname -m)" in
    x86_64 | amd64) arch=amd64 ;;
    arm64 | aarch64) arch=arm64 ;;
    *) die "no tg binary for $(uname -m); try \`gem install telethon\` (Ruby 3.2+)" ;;
  esac
  if [ "$os-$arch" = "macos-amd64" ]; then
    die "no tg binary for Intel Macs yet; try \`gem install telethon\` (Ruby 3.2+)"
  fi
  printf '%s-%s' "$os" "$arch"
}

main() {
  version=${TG_VERSION:-}
  dir=${TG_INSTALL_DIR:-"$HOME/.local/bin"}
  while [ $# -gt 0 ]; do
    case "$1" in
      --version) [ $# -ge 2 ] || die "--version needs a value"; version=$2; shift 2 ;;
      --dir) [ $# -ge 2 ] || die "--dir needs a value"; dir=$2; shift 2 ;;
      -h | --help) usage; exit 0 ;;
      *) die "unknown option $1 (see --help)" ;;
    esac
  done

  platform=$(target)
  archive="tg-$platform.tar.gz"
  if [ -n "${TG_BASE_URL:-}" ]; then
    base=$TG_BASE_URL
  elif [ -n "$version" ]; then
    base="https://github.com/$REPO/releases/download/v${version#v}"
  else
    base="https://github.com/$REPO/releases/latest/download"
  fi

  tmp=$(mktemp -d 2>/dev/null || mktemp -d -t tg-install)
  trap 'rm -rf "$tmp"' EXIT INT TERM

  say "Downloading $archive from $base"
  fetch "$base/$archive" "$tmp/$archive" ||
    die "could not download $archive (is there a $platform build in that release?)"
  fetch "$base/SHA256SUMS" "$tmp/SHA256SUMS" || die "could not download SHA256SUMS"

  expected=$(awk -v f="$archive" '$2 == f { print $1 }' "$tmp/SHA256SUMS")
  [ -n "$expected" ] || die "SHA256SUMS does not list $archive"
  actual=$(sha256_of "$tmp/$archive")
  [ "$expected" = "$actual" ] || die "checksum mismatch for $archive: expected $expected, got $actual"

  tar -xzf "$tmp/$archive" -C "$tmp" tg || die "$archive holds no tg"
  mkdir -p "$dir" || die "cannot create $dir (try --dir)"
  # Copy beside the old binary, then rename over it: a running tg keeps working, and an
  # interrupted install leaves the old one whole.
  cp "$tmp/tg" "$dir/.tg.new" || die "cannot write to $dir (try --dir)"
  chmod 755 "$dir/.tg.new"
  if [ "$(uname -s)" = Darwin ]; then
    xattr -d com.apple.quarantine "$dir/.tg.new" 2>/dev/null || true
  fi
  mv -f "$dir/.tg.new" "$dir/tg"

  say "Installed $("$dir/tg" --version) to $dir/tg"
  case ":$PATH:" in
    *":$dir:"*) say "Run \`tg login\` to start." ;;
    *)
      say ""
      say "$dir is not on your PATH. Add it, for example:"
      say "  echo 'export PATH=\"$dir:\$PATH\"' >> ~/.profile && . ~/.profile"
      say "then run \`tg login\`."
      ;;
  esac
}

main "$@"
