# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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
