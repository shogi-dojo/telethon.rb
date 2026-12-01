# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] — 2026-12-01

### Added

- `install.sh`: `curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh`
  installs `tg` on macOS arm64 and Linux amd64 and arm64, checked against `SHA256SUMS`.
- `tg` for Linux arm64. Both Linux binaries are static (musl), so they run on any distro; the old one
  needed glibc 2.41 (Debian 13, Ubuntu 25.04).
- `rake dist`, `rake test_install` and `rake bench:memory` (peak RSS of a 2 GB transfer).
- [docs/ROADMAP.md](docs/ROADMAP.md): the road to 1.0.

### Fixed

- Uploading an IO no longer reads it whole first: a part at a time, as a path is. A 512 MB IO took
  2.65 GB of memory natively. An IO of unknown size (a pipe) is spooled to an owner-only temporary file.
- A 2 GB upload or download now peaks at about 140-160 MB (native) instead of 160-190 MB: the transfer
  loops collect garbage every 32 MB.

## [0.2.0] — 2026-11-30

### Added

- Updates and events: Telethon's message box (gaps, differences, state saved in the session),
  `client.on`, `run_until_disconnected`, and the `NewMessage`, `MessageEdited`, `MessageDeleted`,
  `MessageRead`, `ChatAction`, `UserUpdate`, `Album` and `Raw` events with Telethon's filters.
- Telethon's custom objects (`Message`, `FileInfo`, `Forward`, `Dialog`, `Draft`) and parse modes
  (markdown and HTML, both ways).
- Dialogs and chats: dialogs, drafts, folders, `conversation`, participants, admin log, profile
  photos, chat actions, admin rights, permissions, kicks, stats.
- Files: `download_file`, `iter_download`, `download_profile_photo`, thumbnails and progress;
  `send_file` with URLs, IO, albums and Telethon's attributes; CDN downloads, verified as Telegram
  specifies (Telethon's are broken).

### Changed

- Methods answer `Message`s instead of ids, and `get_*` a `TotalList`.
- `send_file` and `download_media` take Telethon's arguments; uploads use its part sizes.

### Fixed

- Stripped thumbnails download as JPEGs.
- Updates that only `catch_up` brings now reach the handlers (Telethon drops them).

## [0.1.0] — 2026-11-29

### Added

- MTProto crypto: AES-256-IGE and CTR, SHA-512 and PBKDF2-HMAC-SHA512, big-integer math on byte
  strings, Pollard-Brent pq factorization, Telegram's RSA keys and the SRP 2FA check. CRuby uses
  openssl and Integer; the Spinel build uses the C in `native/`, checked byte for byte against them.
- TL: the whole layer-234 schema embedded as data, `TL::Object` values, and a codec for flags, vectors,
  bare types, gzip_packed and typed function results.
- Network: the obfuscated intermediate transport, the auth-key exchange and a synchronous MTProto 2.0
  sender (salts, clock, acks, containers, gzip, rpc errors). Works against Telegram from CRuby and
  from the native binary.
- Sessions: `session.json` and `entities.json`, owner-only, and a one-time import from a Telethon
  `.session` (through the sqlite3 command).
- `Telethon::Client`: connects, creates the auth key, follows *_MIGRATE errors, sleeps through short
  FLOOD_WAITs, and exports the authorization to other data centers. Login by code, 2FA (SRP) and QR.
- Client methods tg needs: entities (cache, @usernames, the dialog list), message history and forum
  topics, messages by id, send, edit, forward, delete, file upload (albums included) and download.
- The `tg` command: login, import-session, whoami, topics, export, download, delete, send, edit,
  forward, as tg.py had them. Checked on a real account: `export` writes the same bytes as tg.py, and
  `download` the same files.
- `Telethon::QR`: a QR encoder for the login URL, module for module the same as Python's qrcode.
- `rake oracle` and `test/telethon_parity_test.rb`: the port checked byte for byte against Telethon.
