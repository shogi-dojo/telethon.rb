# Installing `telethon.rb` and `tg`

You can use `telethon.rb` two ways: as the standalone `tg` binary (no Ruby needed) or as the `telethon` Ruby gem.

## Quick install (`tg` binary)

```sh
curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh
```

The installer detects your OS and CPU architecture, downloads the matching archive from the [GitHub releases page](https://github.com/shogi-dojo/telethon.rb/releases), verifies its SHA-256 checksum against `SHA256SUMS`, removes the macOS quarantine attribute if present, and installs `tg` into `~/.local/bin/tg`. It does not run `sudo` or edit your shell profile.

### Supported platforms

| Platform | Architecture | Binary details |
|---|---|---|
| macOS | Apple Silicon (`arm64`) | Native binary linked only against `/usr/lib/libSystem.B.dylib` |
| Linux | `amd64` (`x86_64`) | Static musl binary (runs on Debian, Ubuntu, RHEL, Fedora, Alpine, etc.) |
| Linux | `arm64` (`aarch64`) | Static musl binary |

Intel Macs (`macos-amd64`) and other Unix systems can install via RubyGems instead (`gem install telethon`).

### Installer options

Pass options either as script arguments (`sh -s -- ...`) or as environment variables:

| Flag | Environment variable | Default | Purpose |
|---|---|---|---|
| `--version V` | `TG_VERSION` | latest | Install a specific release (e.g. `0.4.0` or `1.0.0`) |
| `--dir DIR` | `TG_INSTALL_DIR` | `~/.local/bin` | Directory where `tg` is installed |
| — | `TG_BASE_URL` | GitHub Releases | Download archives and `SHA256SUMS` from a custom mirror |

Examples:

```sh
# Install into /usr/local/bin
curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh -s -- --dir /usr/local/bin

# Pin a specific version
curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh -s -- --version 0.4.0
```

### Adding `tg` to your `PATH`

If `~/.local/bin` is not already on your `PATH`, add it to your shell profile:

```sh
# bash / sh (~/.profile or ~/.bashrc)
export PATH="$HOME/.local/bin:$PATH"

# zsh (~/.zshrc)
export PATH="$HOME/.local/bin:$PATH"

# fish
fish_add_path ~/.local/bin
```

Then verify:

```sh
tg --version
```

### Shell completion

`tg` generates completion scripts for bash, zsh, and fish directly from its command table:

```sh
# bash
tg completion bash > ~/.local/share/bash-completion/completions/tg

# zsh (ensure ~/.zfunc is in your $fpath before compinit)
mkdir -p ~/.zfunc && tg completion zsh > ~/.zfunc/_tg

# fish
tg completion fish > ~/.config/fish/completions/tg.fish
```

### Upgrading and uninstalling

To upgrade, re-run the installer (it installs beside the running binary and atomically renames it into place):

```sh
curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh
```

To uninstall the binary, remove `tg` (and optionally remove your session directory after logging out with `tg logout`):

```sh
rm -f ~/.local/bin/tg
```

## Verifying `SHA256SUMS` manually

If you prefer to download and verify an archive yourself:

```sh
VERSION=0.4.0
PLATFORM=linux-amd64   # or macos-arm64, linux-arm64
BASE="https://github.com/shogi-dojo/telethon.rb/releases/download/v${VERSION}"

curl -fsSLO "${BASE}/tg-${PLATFORM}.tar.gz"
curl -fsSLO "${BASE}/SHA256SUMS"

# Linux:
grep "tg-${PLATFORM}.tar.gz" SHA256SUMS | sha256sum -c -

# macOS:
grep "tg-${PLATFORM}.tar.gz" SHA256SUMS | shasum -a 256 -c -

tar -xzf "tg-${PLATFORM}.tar.gz" tg
chmod 755 tg
mv tg ~/.local/bin/tg
```

## Installing the Ruby gem

To use `telethon.rb` from Ruby (CRuby 3.2+):

```sh
gem install telethon
```

Or add it to your `Gemfile`:

```ruby
gem "telethon"
```

The gem has zero runtime dependencies and also ships the `tg` executable.

## Next steps

Continue to [Getting Started](getting-started.md) to obtain API credentials and log in.
