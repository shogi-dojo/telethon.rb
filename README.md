# telethon.rb

A Ruby port of [Telethon](https://codeberg.org/Lonami/Telethon), the Python MTProto client by
Lonami, with a `tg` command line. It logs in as a Telegram **user account** (not a bot), so it can
read chat history and delete messages of any age, which the Bot API can't.

It is a port of the parts of Telethon a user-account CLI needs, not all of it. The original, and its
full documentation, is at <https://codeberg.org/Lonami/Telethon> (docs: <https://docs.telethon.dev>).

- Pure Ruby, zero runtime dependencies (the standard library's `openssl`, `socket`, `zlib`, `json`).
- Also compiles to a standalone native binary with [Spinel](https://github.com/matz/spinel), matz's
  Ruby AOT compiler. The binary links nothing but the system C library.
- API layer 234, the schema of Telethon v1.46.

Status: 0.1.0, unreleased. Checked byte for byte against Telethon (see "Tested against Telethon").

## The `tg` command

| Command | What it does |
|---|---|
| `tg login [--qr]` | Once, in an interactive terminal: API id/hash, then phone + code or a QR scan, then 2FA |
| `tg import-session [FILE]` | Once, instead of logging in: take over a Telethon `.session` (default `$TG_HOME/manager.session`) |
| `tg whoami` | The logged-in account |
| `tg topics CHAT` | A forum's topics, `id<TAB>title` |
| `tg export CHAT [--topic ID] [--limit 100 \| --all] [--before ID] [--out FILE]` | History as JSON (owner-only file), with topic links and pagination metadata |
| `tg download CHAT ID... [--out DIR]` | Saves those messages' attachments into DIR (created owner-only; files are owner-only too) |
| `tg delete CHAT ID... [--yes]` | Deletes for everyone, after a typed `yes` (or `--yes`) |
| `tg send CHAT TEXT [--topic ID] [--file PATH ...]` | Posts as the account; with `--file`, sends documents and the text becomes the caption |
| `tg edit CHAT ID TEXT` | Replaces the text (or caption) of a message the account sent |
| `tg forward CHAT ID... [--from CHAT] [--delete-source]` | Forwards without the "Forwarded from" header (default source: Saved Messages) |

`CHAT` is a numeric id (`-1001874396477`), a `@username`, or `me`. Every command except `login`
refuses to prompt, so they all work over a non-interactive `ssh`.

The session is the whole account: whoever can read it can read every chat and post as the account.
It lives in `$TG_HOME` (else `$DOJO_TG_HOME`, else `~/.config/tg`), in a directory only its owner can
read: `config.json` (API id and hash), `session.json` (data center and auth key) and `entities.json`
(the access hashes of the chats and users seen). Get the API id and hash at <https://my.telegram.org>.

These commands, their output and their refusals are those of `tg.py`, the Telethon script this
replaces; `tg export` writes the same JSON, byte for byte.

## As a library

```ruby
require "telethon"

session = Telethon::Session.new(File.expand_path("~/.config/tg"))
client = Telethon::Client.new(session, api_id: 12345, api_hash: "...")
client.connect
chat = client.get_entity("@telegram")
client.iter_messages(chat, limit: 10) { |message, sender| puts message["message"] }
client.disconnect
```

TL objects are `Telethon::TL::Object`s: a schema name and its fields by their schema names
(`message["reply_to"]["reply_to_top_id"]`). Any function of the layer can be called with
`client.call(Telethon::TL.make("messages.getHistory", ...))`.

## Tested against Telethon

`rake oracle` runs Telethon itself (the commit the schema comes from) and Python's `qrcode` on fixed
inputs, and `test/telethon_parity_test.rb` checks the port against what they produced: the bytes of
every request the client sends, a decoded message, the auth-key exchange, RSA, MTProto 2.0 encryption,
the SRP 2FA check and the login QR code. `spin test` runs every test natively as well and compares it
with CRuby.

## Install

```sh
gem install telethon
```

Or build the native binary from a checkout (needs Spinel, see [DEVELOPING.md](DEVELOPING.md)):

```sh
rake build_native     # -> build/bin/tg
rake build_linux      # -> build/linux-amd64/tg, for a Debian trixie x86_64 server (needs podman)
```

## License

MIT, like Telethon. See [LICENSE](LICENSE), which carries Telethon's copyright notice as well as this
project's, because this is a derived work. `data/api.tl` and `data/mtproto.tl` are Telethon's.
