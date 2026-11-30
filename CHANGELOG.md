# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Updates and events. `Telethon::Updates::MessageBox` is Telethon's: pts, qts and seq per account and
  channel, possible gaps, `updates.getDifference` and `updates.getChannelDifference`, with the state
  saved in `session.json`. `Client#on`, `add_event_handler`, `remove_event_handler`,
  `list_event_handlers`, `catch_up`, `run_until_disconnected` and `step_updates` run handlers in one
  thread, one update at a time, with a ping and a save once a minute. The events are `Raw`,
  `NewMessage`, `MessageEdited`, `MessageDeleted`, `MessageRead`, `ChatAction`, `UserUpdate` and
  `Album`, with Telethon's filters (`chats`, `blacklist_chats`, `incoming`, `outgoing`, `from_users`,
  `forwards`, `pattern`, `func`) and `StopPropagation`.
- `Telethon::Message`: a message with its client, and `respond`, `reply`, `edit`, `delete`, `forward_to`
  and `get_reply_message`.
- Client methods take a marked chat id as well as an entity.
- `rake oracle` also writes `test/fixtures/telethon_updates.rb`, the trace of Telethon's own message
  box and event builders on fixed inputs, which `test/updates_parity_test.rb` replays.

### Fixed (compared with Telethon)

- A difference's `other_updates` reach the handlers. Telethon drops every one with a pts, so an edit or
  deletion that only `catch_up` brings never reached a handler.
- The no-updates deadlines reset when updates arrive, and a channel's deletions move the channel's pts.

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
