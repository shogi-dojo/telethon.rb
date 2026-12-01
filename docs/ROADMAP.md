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
4. **Installed in one line** on macOS arm64, Linux amd64 and Linux arm64 (static musl binaries that run
   on any Linux distro), with documentation people can read.

### The parity gate

"All of Telethon" is measured, not estimated. `tools/oracle/telethon_api.py` lists every public
`TelegramClient` method with its keyword arguments, every event builder, and every custom object
with its public properties. `rake parity` compares that list with the port and prints the coverage
table below. A few Python-only items are listed as not applicable, each with the reason (`loop`,
`disconnected` and the `sync` wrappers are asyncio objects). 1.0 ships when `rake parity` reports 100%.

## Where it stands: measured by `rake parity`

- **API surface (`rake parity`):** 64 of 64 client methods (100.0%), 10 of 10 events (100.0%), 13 of 13 custom
  classes (100.0%) — 87 of 87 overall (100.0%), with **0 custom member gaps** and **0 missing keyword
  arguments**. (`is_connected`, `is_user_authorized`, `send_code_request`, `get_peer_id` and `File` are
  `connected?`, `authorized?`, `send_code`, `Client.peer_id` and `FileInfo`; `loop`, `disconnected` and
  `InputSizedFile` are marked N/A.)
- **Oracle-checked against Telethon:** crypto, the auth-key exchange, the MTProto sender, TL, 2FA and QR
  login, typed RPC errors, updates and events (including `CallbackQuery` and `InlineQuery`), custom objects
  and parse modes, dialogs and chats, files and CDN downloads, full `iter_messages`/`get_messages` options,
  bots/buttons/inline queries/Bot API file ids, all transport codecs, MTProxy headers, and `StringSession`.

## Milestones

| | Milestone | Content |
|---|---|---|
| M1 | Big files in constant memory (**done**) | `rake bench:memory` measures peak RSS on a 2 GB upload and download under CRuby and as a native binary, and fails over the ceiling; IO uploads read a part at a time; part buffers are released as soon as they are sent |
| M2 | Distribution (**done**) | `install.sh` (`curl … \| sh`), checked against `SHA256SUMS`; static musl Linux amd64/arm64 and macOS arm64 binaries shipped via GitHub Releases; `rake dist` builds every archive |
| M3 | Robustness (**done**) | Auto-reconnect and resend with backoff; typed errors from Telethon's `errors.csv` (`FloodWaitError` and the rest); `start`, `log_out`, `edit_2fa`, `takeout`/`end_takeout`; `tg` exit codes documented (0 ok, 1 failure, 2 usage, 3 not logged in, 4 Telegram refused, 5 connection failed) |
| M4 | Messages parity (**done**) | `iter_messages`/`get_messages` with all of Telethon's options (`search`, `filter`, `from_user`, `min_id`/`max_id`, `offset_date`, `add_offset`, `reverse`, `ids`, `wait_time`, `reply_to`, `scheduled`); global search; `telethon_api.py` and `rake parity` |
| M5 | Bots (**done**) | Bot-token `sign_in`; `Button` and `build_reply_markup`; `CallbackQuery` and `InlineQuery` events; `inline_query`, `InlineBuilder`, `InlineResult(s)`; `Message#buttons` and `click`; Bot API file ids |
| M6 | Network and sessions (**done**) | Full, abridged, intermediate, obfuscated and HTTP transports; SOCKS5, HTTP CONNECT and MTProxy (`set_proxy`, `TG_PROXY`); `MemorySession` and `StringSession`; `tg export-session`, `tg import-session --string`, and SQLite export via `sqlite3` |
| M7 | Complete CLI (**done**) | Single command table (`lib/telethon/cli/table.rb`) drives parsing, grouped `tg --help`, `tg help COMMAND`, completion, and `docs/cli.md`; 45 commands across Account, Reading, Writing, Chats, Bots, and Other; `--json` on every command; `tg call METHOD [JSON]`; `tg completion bash\|zsh\|fish` |
| M8 | Docs and 1.0 (**docs & API freeze done; 1.0.0 release ready**) | Plain-Markdown `docs/` (`install`, `getting-started`, generated `cli`, `library` with runnable example tests, `telethon-differences`, `troubleshooting`, `README`); 1.0 public API frozen; ready to tag 1.0.0 on approval |

### `tg` at 1.0 (M7)

All 45 commands, grouped as `tg --help` and [docs/cli.md](cli.md) show them:

- **Account:** `login`, `logout`, `2fa`, `import-session`, `export-session`, `whoami`, `sessions`, `profile`.
- **Reading:** `chats`, `info`, `listen`, `topics`, `read`, `search`, `export`, `download`.
- **Writing:** `delete`, `send` (with `--at`, `--file`, `--voice`, `--video-note`, `--album`, `--force-document`), `reply`, `pin`, `unpin`, `mark-read`, `react`, `draft`, `typing`, `edit`, `forward`.
- **Chats:** `members`, `admin`, `ban`, `kick`, `unban`, `permissions`, `admin-log`, `stats`, `join`, `leave`, `archive`, `unarchive`, `delete-chat`, `profile-photos`.
- **Bots:** `inline`, `click` (plus `login --bot-token`).
- **Other:** `call`, `completion`.

## Rules for every milestone

- Telethon-generated fixtures as the oracle: extend `tools/oracle/`.
- `rake test` and `spin test` green after every commit, with no Spinel-only workaround left
  undocumented in [DEVELOPING.md](../DEVELOPING.md).
- Each new CLI command gets tests against a scripted client and `--json` output.
- Live checks only on Saved Messages or the test DCs.
