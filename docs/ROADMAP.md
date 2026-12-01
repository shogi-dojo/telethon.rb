# telethon.rb roadmap to 1.0

Measured against Telethon commit `6eee46295bc3de278277fdbfdd6ed73bfccfb0ce` (v1.46, layer 234), the
commit `rake oracle` runs.

## What 1.0 means

1. **All of Telethon.** Every public `TelegramClient` method with its keyword arguments, every event,
   and every custom object with its public properties has a port, checked against Telethon itself.
2. **A complete `tg`.** Anything the library can do for a user account, `tg` can do from a shell or a
   script, with `--json` output for scripts.
3. **Big files in constant memory.** A 2 GB upload or download keeps the process at a few dozen MB,
   in the gem and in the native binary.
4. **Installed in one line** on macOS arm64, Linux amd64 and Linux arm64 (any distro with glibc 2.31
   or newer: Debian 11+, Ubuntu 20.04+), with documentation people can read.

### The parity gate

"All of Telethon" is measured, not estimated. `tools/oracle/telethon_api.py` lists every public
`TelegramClient` method with its keyword arguments, every event builder, and every custom object
with its public properties. `rake parity` compares that list with the port and prints the coverage
table below. A few Python-only items are listed as not applicable, each with the reason (`loop`,
`disconnected` and the `sync` wrappers are asyncio objects). 1.0 ships when `rake parity` reports 100%.

## Where it stands: measured by `rake parity`

- **API surface (`rake parity`):** 64 of 64 client methods (100.0%), 10 of 10 events (100.0%), 13 of 13 custom
  classes (100.0%) — 87 of 87 overall (100.0%). (`is_connected`, `is_user_authorized`,
  `send_code_request`, `get_peer_id` and `File` are `connected?`, `authorized?`, `send_code`,
  `Client.peer_id` and `FileInfo`; `loop`, `disconnected` and `InputSizedFile` are marked N/A.)
- **Oracle-checked against Telethon:** crypto, the auth-key exchange, the MTProto sender, TL, 2FA and QR
  login, typed RPC errors, updates and events (including `CallbackQuery` and `InlineQuery`), custom objects
  and parse modes, dialogs and chats, files and CDN downloads, full `iter_messages`/`get_messages` options,
  bots/buttons/inline queries/Bot API file ids, all transport codecs, MTProxy headers, and `StringSession`.

## Milestones

| | Milestone | Content |
|---|---|---|
| M1 | Big files in constant memory (**done**) | `rake bench:memory` measures peak RSS on a 2 GB upload and download under CRuby and as a native binary, and fails over the ceiling; IO uploads read a part at a time; part buffers are released as soon as they are sent |
| M2 | Distribution (**done**, waiting on a release) | `install.sh` (`curl … \| sh`), checked against `SHA256SUMS`; Linux amd64 and arm64 binaries built against glibc 2.31; `rake dist` builds every archive |
| M3 | Robustness (**done**) | Auto-reconnect and resend with backoff; typed errors from Telethon's `errors.csv` (`FloodWaitError` and the rest); `start`, `log_out`, `edit_2fa`, `takeout`/`end_takeout`; `tg` exit codes documented (0 ok, 1 failure, 2 usage, 3 not logged in, 4 Telegram refused, 5 connection failed) |
| M4 | Messages parity (**done**) | `iter_messages`/`get_messages` with all of Telethon's options (`search`, `filter`, `from_user`, `min_id`/`max_id`, `offset_date`, `add_offset`, `reverse`, `ids`, `wait_time`, `reply_to`, `scheduled`); global search; `telethon_api.py` and `rake parity` |
| M5 | Bots (**done**) | Bot-token `sign_in`; `Button` and `build_reply_markup`; `CallbackQuery` and `InlineQuery` events; `inline_query`, `InlineBuilder`, `InlineResult(s)`; `Message#buttons` and `click`; Bot API file ids |
| M6 | Network and sessions (**done**) | Full, abridged, intermediate, obfuscated and HTTP transports; SOCKS5, HTTP CONNECT and MTProxy (`set_proxy`, `TG_PROXY`); `MemorySession` and `StringSession`; `tg export-session`, `tg import-session --string`, and SQLite export via `sqlite3` |
| M7 | Complete CLI | One command table drives parsing, `tg help` and the CLI reference; a command for every client method (below); `--json` on every command; `tg call METHOD JSON` for any layer function; shell completion |
| M8 | Docs and 1.0 | `docs/` in Markdown: install, getting started, CLI reference (generated), library guide, differences from Telethon, troubleshooting; the API names frozen; release 1.0.0 |

M1 and M2 come first (one branch). M3 to M6 are independent of each other and can run in parallel
sessions. M7 needs them, and M8 is last.

### `tg` at 1.0 (M7)

Today: `login`, `import-session`, `whoami`, `topics`, `export`, `download`, `delete`, `send`, `edit`,
`forward`. Added, grouped as the help will show them:

- **Account:** `logout`, `2fa set|remove`, `sessions` (authorizations), `profile` (name, bio, photo),
  `export-session` (string session).
- **Reading:** `chats [--archived] [--folder N]`, `read CHAT` (human-readable history), `search [CHAT]
  QUERY [--from USER] [--filter KIND]`, `listen [CHAT...]` (new, edited and deleted messages, as JSON
  lines with `--json`), `info CHAT`.
- **Writing:** `reply`, `pin`/`unpin`, `mark-read`, `react`, `schedule` (`send --at`), `draft`,
  `typing`, `send --file` with `--voice`, `--video-note`, `--album`, `--force-document` and progress.
- **Chats:** `members CHAT [--admins] [--search Q]`, `admin`, `ban`/`kick`/`unban`, `permissions`,
  `admin-log`, `stats`, `join`/`leave`, `archive`/`unarchive`, `delete-chat`, `profile-photos`.
- **Bots:** `inline BOT QUERY`, `click CHAT ID BUTTON`, `login --bot-token`.
- **Anything else:** `tg call messages.getHistory '{"peer": "me", "limit": 5}'`.

## Rules for every milestone

- Telethon-generated fixtures as the oracle: extend `tools/oracle/`.
- `rake test` and `spin test` green after every commit, with no Spinel-only workaround left
  undocumented in DEVELOPING.md.
- Each new CLI command gets tests against a scripted client and `--json` output.
- Live checks only on Saved Messages or the test DCs.
