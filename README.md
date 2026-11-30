# telethon.rb

A Ruby port of [Telethon](https://codeberg.org/Lonami/Telethon), the Python MTProto client by
Lonami, with a `tg` command line. It logs in as a Telegram **user account** (not a bot), so it can
read chat history and delete messages of any age, which the Bot API can't.

It ports most of Telethon v1 (about 82% of its code, 49 of its 58 client methods): everything but bots
(buttons, inline queries, callback queries), the other transports and proxies, SQLite and string
sessions, takeout, `log_out` and `edit_2fa`. The original, and its full documentation, is at
<https://codeberg.org/Lonami/Telethon> (docs: <https://docs.telethon.dev>).

- Pure Ruby, zero runtime dependencies (the standard library's `openssl`, `socket`, `zlib`, `json`).
- Also compiles to a standalone native binary with [Spinel](https://github.com/matz/spinel), matz's
  Ruby AOT compiler. The binary links nothing but the system C library.
- API layer 234, the schema of Telethon v1.46.

Status: 0.2.0 is on [RubyGems](https://rubygems.org/gems/telethon), and `tg` binaries for macOS and
Linux are on the [releases page](https://github.com/shogi-dojo/telethon.rb/releases). Checked against
Telethon itself (see "Tested against Telethon").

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
client.iter_messages(chat, limit: 10) { |message| puts "#{message.sender_id}: #{message.text}" }
client.send_message("me", "**bold** and __italic__, [a link](https://example.com)")
client.disconnect
```

Messages are Telethon's custom `Message`: `text` (in the parse mode), `raw_text`, `sender`, `chat`,
`file` (name, size, mime type, dimensions), `photo`, `document`, `voice`, `forward`, `reply_to_msg_id`
and the rest, and `reply`, `respond`, `edit`, `delete`, `forward_to`, `download_media`, `mark_read`,
`pin` and `unpin`. Text is markdown by default, as in Telethon: `client.parse_mode = "html"` (or
`nil`) changes that, and so does `parse_mode:` on a call. `Telethon::Markdown` and `Telethon::HTML`
parse and unparse text and TL entities themselves.

The rest are `Telethon::TL::Object`s: a schema name and its fields by their schema names
(`message["reply_to"]["reply_to_top_id"]` works on a `Message` too). Any function of the layer can be
called with `client.call(Telethon::TL.make("messages.getHistory", ...))`.

### Dialogs and chats

```ruby
client.get_dialogs(limit: 20).each { |d| puts "#{d.name}: #{d.unread_count} unread" }
admins = client.get_participants(group, filter: "channelParticipantsAdmins")
admins.each { |user| puts "#{user['first_name']} (#{user.participant.name})" }
client.get_admin_log(group, limit: 50, ban: true).each { |e| puts "#{e.user_id} #{e.kind}" }
client.action(chat, "typing") { sleep 2 } # shows "typing" while the block runs

client.conversation("@SomeBot") do |conv|
  conv.send_message("/start")
  puts conv.get_response.raw_text
end
```

`get_*` answer a `Telethon::TotalList`, with `total`, how many there are in all; `iter_*` yield one at a
time and answer the total. Also `get_drafts`, `edit_folder`, `delete_dialog`, `get_profile_photos`,
`edit_admin`, `edit_permissions`, `kick_participant`, `get_permissions` (a
`Telethon::ParticipantPermissions`), `get_stats` and `is_bot`. A conversation waits by running the
update loop, so use it from the thread that runs updates (or with none running).

### Files

```ruby
client.send_file("me", "report.pdf", caption: "**Q3**")
client.send_file("me", ["a.jpg", "b.jpg"], caption: ["first", "second"]) # an album
client.send_file(chat, "voice.ogg", voice_note: true, progress_callback: ->(done, total) { puts done })

Dir.mkdir("downloads") unless Dir.exist?("downloads")
client.iter_messages(chat, limit: 20) do |message|
  path = message.download_media("downloads") # the file's own name, or kind_date.ext
  thumb = message.download_media(:bytes, thumb: 0) if message.photo
end
client.download_profile_photo("@telegram", :bytes)
client.iter_download(document, request_size: 128 * 1024) { |chunk| io.write(chunk) }
```

A file target is an existing directory, a path, an IO or `:bytes` (nil is the current directory). Downloads are written owner-only. Files on
Telegram's CDNs download as Telegram specifies: decrypted, and checked against the file's hashes.

### Events

Handlers get updates as Telethon's events. They run one at a time, in the thread that runs the loop:

```ruby
E = Telethon::Events

client.on(E::NewMessage.new(incoming: true, pattern: /\A\/start/)) do |event|
  event.reply("hello, #{event.sender&.[]("first_name")}")
end
client.on(E::MessageDeleted.new) { |event| puts "deleted #{event.deleted_ids}" }
client.on { |update| p update.name } # Events::Raw: every update as a TL object

client.run_until_disconnected # until a handler calls client.disconnect, or Ctrl-C
```

`NewMessage`, `MessageEdited`, `MessageDeleted`, `MessageRead`, `ChatAction`, `UserUpdate`, `Album` and
`Raw` take Telethon's filters (`chats:`, `blacklist_chats:`, `incoming:`, `outgoing:`, `from_users:`,
`forwards:`, `pattern:`, `func:`). Raise `Telethon::Events::StopPropagation` in a handler to keep the
later ones from the update. `Client.new(..., catch_up: true)` starts from the state saved last time
and fetches what was missed; `client.step_updates(max_wait)` is one turn of the loop, for a program
with a loop of its own. As in Telethon v1, the messages this client sends are not events.

## Tested against Telethon

`rake oracle` runs Telethon itself (the commit the schema comes from) and Python's `qrcode` on fixed
inputs, and `test/telethon_parity_test.rb` checks the port against what they produced: the bytes of
every request the client sends, a decoded message, the auth-key exchange, RSA, MTProto 2.0 encryption,
the SRP 2FA check and the login QR code. `test/updates_parity_test.rb` replays fixed scenarios
through Telethon's own message box (gaps, differences, channels) and event builders and must print
the same trace, `test/objects_parity_test.rb` checks the parse modes, `Message`, `Dialog` and
`send_message` against Telethon's, and `test/chats_parity_test.rb` gives the dialog and chat methods the
answers Telethon got and must send the requests it sent, and `test/files_parity_test.rb` does the same
for downloads and uploads (with the files they write and the progress they report). Where the port departs from Telethon, DEVELOPING.md says so. `spin test` runs every test natively as well and compares it
with CRuby.

## Install

```sh
gem install telethon
```

Or download the `tg` binary for your system from the
[releases page](https://github.com/shogi-dojo/telethon.rb/releases): it needs no Ruby.

```sh
# macOS on Apple silicon
curl -LO https://github.com/shogi-dojo/telethon.rb/releases/latest/download/tg-macos-arm64.tar.gz
# Linux x86_64 (glibc 2.41 or later: Debian 13, Ubuntu 25.04 and newer)
curl -LO https://github.com/shogi-dojo/telethon.rb/releases/latest/download/tg-linux-amd64.tar.gz

tar xzf tg-*.tar.gz && ./tg --version
shasum -a 256 -c SHA256SUMS --ignore-missing   # with SHA256SUMS from the same release
```

The macOS binary is not signed: if macOS refuses to open it, run `xattr -d com.apple.quarantine tg`.

Or build the native binary from a checkout (needs Spinel, see [DEVELOPING.md](DEVELOPING.md)):

```sh
rake build_native     # -> build/bin/tg
rake build_linux      # -> build/linux-amd64/tg, for a Debian trixie x86_64 server (needs podman)
```

## License

MIT, like Telethon. See [LICENSE](LICENSE), which carries Telethon's copyright notice as well as this
project's, because this is a derived work. `data/api.tl` and `data/mtproto.tl` are Telethon's.
