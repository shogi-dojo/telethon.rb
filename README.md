# telethon.rb

A Ruby port of [Telethon](https://codeberg.org/Lonami/Telethon), the Python MTProto client by Lonami,
with a `tg` command line. It runs as a Telegram **user account**, so it can read history and delete
messages of any age, which the Bot API can't.

- Zero runtime dependencies; compiles to a standalone native binary with
  [Spinel](https://github.com/matz/spinel).
- 100% of Telethon v1's client methods, events, and custom classes (`rake parity`), oracle-checked
  against Telethon itself — including bots (buttons, callbacks, inline queries, Bot API file ids),
  transports and proxies (SOCKS5, HTTP CONNECT, MTProxy), `MemorySession`/`StringSession`, takeout,
  auto-reconnect, and typed RPC errors.
- API layer 234 (Telethon v1.46).

## Install

The `tg` binary needs no Ruby. On macOS (Apple Silicon) and Linux (amd64 or arm64, any distro):

```sh
curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh
```

It checks the download against the release's `SHA256SUMS` and puts `tg` in `~/.local/bin`
(`sh -s -- --dir DIR` for elsewhere, `--version V` for an older release). The Linux binaries are
static, so they run on Debian, Ubuntu, RHEL, Alpine and the like. The archives are also on the
[releases page](https://github.com/shogi-dojo/telethon.rb/releases).

The library is a gem:

```sh
gem install telethon
```

## The `tg` command

| Command | What it does |
|---|---|
| `tg login [--qr \| --bot-token]` | Log in: API id/hash, then phone + code, QR, or bot token |
| `tg logout [--json]` | Log out and remove the saved session |
| `tg 2fa set\|remove [--hint H] [--json]` | Set, change, or remove the 2FA password |
| `tg import-session [FILE \| --string]` | Take over a Telethon `.session` or `StringSession` (via `TG_SESSION_STRING`/stdin) |
| `tg export-session` | Print the current session as a Telethon `StringSession` (stdout only) |
| `tg whoami` | The logged-in account |
| `tg topics CHAT` | A forum's topics |
| `tg read CHAT [--limit N] [--topic ID] [--json]` | Human-readable history |
| `tg search [CHAT] QUERY [--from USER] [--filter KIND] [--limit N] [--json]` | Search messages in a chat or globally |
| `tg export CHAT [--topic ID] [--limit N \| --all] [--before ID] [--out FILE]` | History as JSON |
| `tg download CHAT ID... [--out DIR]` | Save those messages' attachments |
| `tg delete CHAT ID... [--yes]` | Delete for everyone |
| `tg send CHAT TEXT [--topic ID] [--file PATH ...]` | Post as the account |
| `tg edit CHAT ID TEXT` | Replace a message's text |
| `tg forward CHAT ID... [--from CHAT] [--delete-source]` | Forward without the "Forwarded from" header |
| `tg inline BOT QUERY [--pick N] [--to CHAT] [--json]` | Query an inline bot (and optionally send result N) |
| `tg click CHAT ID BUTTON [--json]` | Click a message's button by index or text |

`CHAT` is a numeric id, a `@username`, or `me`. Only `login` and `2fa` prompt, so everything else works over
`ssh`. The session lives in `$TG_HOME` (default `~/.config/tg`), owner-only: whoever can read it owns
the account. Set `TG_PROXY` (`socks5://[user:pass@]host:port`, `http://...`, or `mtproxy://secret@host:port`)
to connect through a proxy. Get an API id and hash at <https://my.telegram.org>.

Exit codes: `0` ok, `1` failure, `2` usage error, `3` not logged in, `4` Telegram refused (RPC error), `5` connection failed.

## As a library

```ruby
require "telethon"

session = Telethon::Session.new(File.expand_path("~/.config/tg"))
client = Telethon::Client.new(session, api_id: 12345, api_hash: "...")
client.connect

client.iter_messages("@telegram", limit: 10) { |m| puts "#{m.sender_id}: #{m.text}" }
client.send_message("me", "**bold** and __italic__")
client.send_file("me", ["a.jpg", "b.jpg"], caption: ["first", "second"])

client.on(Telethon::Events::NewMessage.new(pattern: /\A\/start/)) { |e| e.reply("hello") }
client.run_until_disconnected
```

The API follows Telethon's names and arguments, so its [docs](https://docs.telethon.dev) apply.
Where the port differs, [DEVELOPING.md](DEVELOPING.md) says so. Any layer function can be called
with `client.call(Telethon::TL.make("messages.getHistory", ...))`.

## Development

`rake test` runs the tests under CRuby, `spin test` natively; `rake oracle` regenerates the fixtures
from Telethon itself. See [DEVELOPING.md](DEVELOPING.md).

## License

MIT, like Telethon; [LICENSE](LICENSE) carries both copyright notices.
