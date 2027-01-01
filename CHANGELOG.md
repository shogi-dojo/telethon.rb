# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.4.0] — 2027-01-01

Syncs `telethon.rb` with upstream Telethon v1 (`1cad91b`, layer 239), adds custom/premium emoji
helpers to both the library and `tg`, and adds `--topic` and `--keep-author` to `tg forward`.

### Added

- Telegram API **layer 239** (synced to Telethon v1 commit `1cad91b`), including `Message#transcribed?`
  and `Message#transcription_timestamps`.
- `quick_reply_shortcut:` on `Client#send_file` (and forwarded from `send_message(..., file:)` and
  album sends), matching Telethon commit `8af8a28`.
- Custom/premium emoji library helpers: `Client#get_emoji_sets`, `Client#get_emoji_set`,
  `Client#get_custom_emoji_documents` (auto-batched at 100), `Client#search_custom_emoji`, plus
  `Utils.custom_emoji_attribute`, `Utils.custom_emoji_alt`, `Utils.custom_emoji_tag`, and
  `Utils.normalize_emoji`.
- `tg emoji` CLI command (`tg emoji sets`, `tg emoji list PACK [--filter EMOJI] [--limit N] [--download DIR]`,
  `tg emoji search EMOJI [--limit N] [--download DIR]`) to discover installed custom emoji packs,
  generate `<tg-emoji>` HTML tags, and download `.webp`/`.tgs`/`.webm` previews in a single session.
- `tg forward --topic ID` (forward into a forum topic) and `--keep-author` (preserve the "Forwarded
  from" header; dropping the author remains the default).

## [1.3.2] — 2026-12-28

- The code is formatted with [spin-lint](https://github.com/rubyspins/spin-lint). The gem's behavior does not change.

## [1.3.1] — 2026-12-25

### Changed

- The `tg` binaries are built with rubyspins/spinel `7783a8c658`, our Spinel fork with upstream merged.
- `Client.input_user` also takes a `user` and an input user, as Telethon's `get_input_user` does, so
  `Button.auth(bot:)` and `Button.user_profile` take them through it.
- `upload_file` refuses a negative part size on the normal path too, as the streamed path does.

### Removed

- `Button.resolve_input_user`, an undocumented helper that 1.3.0 left public; use `Client.input_user`.

### Fixed

- `docs/library.md` explains `upload_file(streamed: true)` and that byte Strings need `.b`, and the
  files oracle now checks streamed uploads against Telethon.

## [1.3.0] — 2026-12-13

Syncs `telethon.rb` with upstream Telethon v1 (`fe20d3c`, layer 237): adds streamed unknown-size
uploads, restores `edit_folder(unpack:)`, adds the new `Button` helpers, and syncs ~300 RPC errors.

### Added

- Telegram API **layer 237** (synced to Telethon v1 commit `fe20d3c`), including ~300 newly synced
  RPC error entries in `Telethon::ErrorData`.
- `Client#upload_file(..., streamed: true)` to upload unknown-size streams (paths, binary strings, or
  IOs) via `upload.saveBigFilePart` with one-part lookahead (`file_total_parts: -1` until the final
  part) in constant memory, without spooling to a temp file. `tg send --file -` no longer spools
  piped stdin to a temp file. Input up to 10 MB is read into memory and uploaded as a small file.
  Longer input is streamed.
- `Client#edit_folder(unpack:)` now deletes a folder via `folders.deleteFolder` (restored in layer
  237) instead of raising.
- `Telethon::Button` helpers: `copy`, `user_profile`, `web_view`, `request_peer`, `simple_web_view`,
  and `peer_types:` on `switch_inline`.

### Changed

- `Telethon::ChatWriteForbiddenError` now inherits from `BadRequestError` (matching Telethon's synced
  `errors.csv`, HTTP 400).

## [1.2.1] — 2026-12-11

The `tg` binaries are built with a newer Spinel. The Ruby code is the same as in 1.2.0.

### Fixed

- `tg` builds with current Spinel again, which had stopped at an undeclared C function. The build needs
  two Spinel fixes that are in our fork (`shogi-dojo/spinel`): that one, and a `case` whose `when nil`
  matched `false`.

## [1.2.0] — 2026-12-10

Rich read and formatting-preserving edit in `tg`: message JSON carries `html` and raw `entities`,
`read`/`search`/`listen` format output on demand, and `tg edit` preserves existing formatting across
full or substring edits.

### Added

- Rich read across `tg`: message JSON (`read`, `search`, `listen`, `export`, `send`, `reply`, `edit`)
  now includes `html` (HTML-unparsed rich text) and `entities` (serialized TL `MessageEntity` objects)
  alongside plain `text`. `tg read`, `search`, and `listen` accept `--format plain|html|markdown`,
  and `tg read` accepts repeatable `--id ID` to fetch specific messages by ID.
- Rich edit on `tg edit`: `--keep-formatting` preserves existing formatting entities on unchanged
  spans across full-text edits, `--replace OLD --with NEW [--all]` replaces substrings while keeping
  surrounding formatting intact, `--entities JSON` sends explicit TL `MessageEntity` arrays (upgrading
  `messageEntityMentionName` to `inputMessageEntityMentionName`), and `--no-preview` disables web
  previews.

## [1.1.0] — 2026-12-09

`tg` for scripts that post text they did not write: a parse mode per command, and many messages
over one connection.

### Added

- `tg send`, `reply` and `edit` take `--parse-mode markdown|html|plain`. Markdown stays the default;
  `plain` sends the text exactly as written, so a script can post text it did not write without
  `**`, `__`, `` ` `` or `[x](y)` turning into formatting.
- `tg send-batch [FILE]` sends many messages over one connection: one JSON object per line
  (`chat`, `text`, optional `files`, `media`, `parse_mode`), with `--pause` between messages and
  `--parse-mode` as the default. Each line is reported (`--json`: one result per line); a line that
  fails does not stop the rest, and the exit status is 1 if any did.
- Spinel compatibility CI workflow (`.github/workflows/spinel.yml`) running `rake build_native spin_test` via `shogi-dojo/spinel-check`, with a README status badge and `spinel_verified` / `spinel_ci_uri` gem metadata.

## [1.0.0] — 2026-12-02

The 1.0 release: milestones M7 and M8 of [the roadmap](docs/ROADMAP.md). The library has every public
Telethon client method, event and custom class (`rake parity`: 87 of 87), and its public API is now frozen
under Semantic Versioning (see [the library guide](docs/library.md)). `tg` covers what Telethon can do.

### Added

- A complete `tg`: one command table (`lib/telethon/cli/table.rb`) drives option parsing, grouped
  `tg --help`, `tg help COMMAND`, shell completion and the generated [docs/cli.md](docs/cli.md).
  - Reading: `tg chats`, `info`, `listen`.
  - Writing: `reply`, `pin`, `unpin`, `mark-read`, `react`, `draft`, `typing`, and `send` with
    `--at`, `--album`, `--voice`, `--video-note` and `--media`.
  - Chats: `members`, `admin`, `ban`, `kick`, `unban`, `permissions`, `admin-log`, `stats`, `join`,
    `leave`, `archive`, `unarchive`, `delete-chat`, `profile-photos`.
  - Account: `sessions` (and `--terminate`), `profile`.
  - `tg call METHOD [JSON]` for any raw TL function, and `tg completion bash|zsh|fish`.
  - `--json` on every command.
- Several accounts side by side: `tg --account NAME` (or `TG_ACCOUNT`) keeps each account in
  `TG_HOME/accounts/NAME`; the account in `TG_HOME` itself stays the default. `--account` also takes an
  account's `@username` or numeric id. `tg accounts` lists them; `tg accounts rename OLD NEW` renames one.
  A new account reuses the default account's API id and hash.
- `TG_CONNECTION` picks `tg`'s transport (`tcp_full`, `tcp_abridged`, `tcp_intermediate`,
  `tcp_obfuscated`, `tcp_obfuscated_intermediate`, `http`).
- Documentation in `docs/`: install, getting started, the CLI reference, the library guide (with
  example tests), differences from Telethon, and troubleshooting.

### Fixed

- The HTTP transport no longer hangs waiting for a result that Telegram sends in the answer to a later
  request: it polls with `http_wait`.
- `tg send --file` sends files as documents again, as before 0.4.0's CLI work; `--media` sends photos
  and videos as media.
- `tg sessions --terminate` asks before logging a session out, unless `--yes`.
- `tg` writes an account's directory, and any missing parent, readable only by its owner.

## [0.4.0] — 2026-12-01

Milestones M3 to M6 of [the roadmap](docs/ROADMAP.md): `rake parity` now finds every public Telethon
client method, event and custom class in the port (87 of 87).

### Added

- Robustness: auto-reconnect and resend on a dropped connection (`connection_retries`, `retry_delay`,
  `auto_reconnect`), and the update loop catches up after a reconnect. Typed errors from Telethon's
  `errors.csv` (`FloodWaitError`, `SessionPasswordNeededError`, `BadRequestError`, …) that keep
  `RPCError#name`/`value`. `Client#start`, `log_out`, `edit_2fa`, `takeout`/`end_takeout`.
- `tg logout`, `tg 2fa set|remove`, and documented exit codes: 0 ok, 1 failure, 2 usage, 3 not logged in,
  4 Telegram refused (FLOOD_WAIT prints "wait N seconds"), 5 connection failed.
- Messages: every `iter_messages` option Telethon has (`search`, `filter`, `from_user`, `min_id`/`max_id`,
  `offset_date`, `add_offset`, `reverse`, `ids`, `wait_time`, `scheduled`, global search) and Telethon's
  `get_messages` semantics. `tg read` and `tg search`.
- Bots: `sign_in(bot_token:)` and `tg login --bot-token`; `Button`/`build_reply_markup` and `buttons:`;
  `Message#buttons`/`click`; `CallbackQuery` and `InlineQuery` events; `InlineBuilder`, `inline_query`;
  Bot API file ids. `tg inline` and `tg click`.
- Network: full, abridged, intermediate, obfuscated and HTTP transports (`connection:`); SOCKS5, HTTP
  CONNECT and MTProxy proxies (`proxy:`, `set_proxy`, `TG_PROXY`).
- Sessions: `MemorySession`, Telethon's `StringSession` (both ways), `tg export-session`,
  `tg import-session --string`, and export to a Telethon SQLite session through `sqlite3`.
- `rake parity`: the coverage table against Telethon itself.

### Changed

- `ChatAction#start` is now `start_action`, since `Client#start` is Telethon's login helper.
- A local file error in `tg` exits 1 with its message; only network errors exit 5.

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
