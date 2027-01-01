# telethon.rb

[![Spinel-compatible](https://img.shields.io/github/actions/workflow/status/shogi-dojo/telethon.rb/spinel.yml?branch=main&label=Spinel-compatible)](https://github.com/shogi-dojo/telethon.rb/actions/workflows/spinel.yml)

A Ruby port of [Telethon](https://codeberg.org/Lonami/Telethon) (v1.46, layer 239) with a complete `tg` CLI. It runs as a Telegram **user account** (or bot), so it can read history, manage chats, and delete messages of any age — things the Bot API cannot do.

- **Zero runtime dependencies:** ships as the `telethon` Ruby gem and as a standalone native `tg` binary compiled with [Spinel](https://github.com/matz/spinel).
- **100% Telethon v1 API surface (`rake parity`):** 64/64 client methods, 10/10 events, 13/13 custom classes, oracle-checked against Telethon itself.
- **Constant-memory file transfers:** streams 2 GB uploads and downloads under 192 MB peak RSS in both CRuby and native builds.

## Install

Install the standalone `tg` binary (macOS arm64, Linux amd64/arm64 static musl — no Ruby required):

```sh
curl -fsSL https://raw.githubusercontent.com/shogi-dojo/telethon.rb/main/install.sh | sh
```

Or install the Ruby gem (Ruby 3.2+):

```sh
gem install telethon
```

See [docs/install.md](docs/install.md) for installer flags, manual SHA-256 verification, and shell completion.

## Quick start: `tg` CLI

```sh
tg login --qr                              # log in once (stored owner-only in ~/.config/tg)
tg chats --limit 10                        # list recent chats
tg read me --limit 5                       # read Saved Messages
tg send me "hello from tg" --at +10m       # send (or schedule) a message
tg emoji sets                             # list installed custom/premium emoji packs
tg emoji list MyPack --filter 🀄 --download ./previews  # inspect & preview custom emojis
tg call help.getNearestDc '{}'             # call any raw layer 239 TL method as JSON
```

Every command supports `--json` for scripts; `tg help COMMAND` prints full usage.

## Quick start: Ruby library

```ruby
require "telethon"

client = Telethon::Client.new(File.expand_path("~/.config/tg"), api_id: 12345, api_hash: "0123456789abcdef0123456789abcdef")
client.connect
client.iter_messages("@example_channel", limit: 10) { |m| puts "#{m.id}: #{m.text}" }
client.send_message("me", "**bold** and __italic__")
client.on(Telethon::Events::NewMessage.new(pattern: /\A\/ping\b/)) { |e| e.reply("pong") }
client.run_until_disconnected
```

## Documentation

- [Documentation Index](docs/README.md)
- [Installation](docs/install.md)
- [Getting Started](docs/getting-started.md)
- [`tg` CLI Reference](docs/cli.md) (45 commands, generated from the command table)
- [Ruby Library Guide](docs/library.md) (with frozen 1.0 API surface)
- [Differences from Python Telethon](docs/telethon-differences.md)
- [Troubleshooting](docs/troubleshooting.md)
- [Roadmap](docs/ROADMAP.md) and [Developing](DEVELOPING.md)

## License

MIT, like Telethon; [LICENSE](LICENSE) carries both copyright notices.
