# Ruby Library Guide

`telethon.rb` mirrors Python Telethon's API in idiomatic Ruby: blocks instead of `async for`, keyword arguments, and `?` predicates for booleans. All examples below use placeholders (`12345`, `0123456789abcdef0123456789abcdef`, `@example_user`).

For a side-by-side list of names that differ from Python Telethon, see [Differences from Telethon](telethon-differences.md).

## 1. Client and sessions

A `Telethon::Client` needs a session, your `api_id`, and your `api_hash`.

```ruby
require "telethon"

# Disk session (stored owner-only in ~/.config/tg)
session = Telethon::Session.new(File.expand_path("~/.config/tg"))
client = Telethon::Client.new(session, api_id: 12345, api_hash: "0123456789abcdef0123456789abcdef")

client.connect
unless client.authorized?
  client.start("+15551234567") # prompts for code and optional 2FA password
end

me = client.get_me
puts "Logged in as @#{me['username']} (#{me['id']})"
client.disconnect
```

`Client.new` also accepts a directory path string (wrapping it in `Session.new(path)`) or `nil` (using an in-memory `MemorySession`):

```ruby
# Ephemeral in-memory session (nothing written to disk)
mem_client = Telethon::Client.new(nil, api_id: 12345, api_hash: "0123456789abcdef0123456789abcdef")

# Portable Telethon StringSession (compatible with Python Telethon)
str_session = Telethon::StringSession.new(ENV.fetch("TG_SESSION_STRING", ""))
str_client = Telethon::Client.new(str_session, api_id: 12345, api_hash: "0123456789abcdef0123456789abcdef")

# Export any session as a StringSession (keep it secret!)
exported = Telethon::StringSession.save(session)
```

To import from or export to Python Telethon's SQLite `.session` format (uses the `sqlite3` CLI):

```ruby
Telethon::SessionImport.run("/path/to/account.session", session)
Telethon::SessionExport.run(session, "/path/to/exported.session")
```

For bulk exports with lower rate limits, wrap calls in `takeout`:

```ruby
client.takeout(files: true, channels: true) do |c|
  c.iter_messages("@example_channel", limit: 100) { |m| puts m.id }
end
```

## 2. Sending and reading messages

`send_message` parses Markdown by default (`client.parse_mode = "html"` or `nil` for plain text):

```ruby
# Send with Markdown formatting, scheduling, or reply
sent = client.send_message("me", "**bold** and __italic__")
reply = client.send_message("me", "Replying to you", reply_to: sent.id)
scheduled = client.send_message("me", "Reminder", schedule: Time.now + 3600)

# Edit, pin, mark read, forward, delete
client.edit_message("me", sent.id, "**updated** text")
client.pin_message("me", sent.id, notify: false)
client.unpin_message("me", sent.id)
client.send_read_acknowledge("@example_group", max_id: reply.id, clear_mentions: true)
client.forward_messages("@example_group", [sent.id], "me", drop_author: true)
client.delete_messages("me", [sent.id, reply.id], revoke: true)
```

Reading history supports every Telethon `iter_messages` / `get_messages` option:

```ruby
# Stream newest-first with a block (returns total count)
client.iter_messages("@example_group", limit: 20) do |m|
  puts "#{m.id} [#{m.sender_id}]: #{m.text}"
end

# Search within a chat with a media filter and sender filter
client.iter_messages("@example_group", search: "release", filter: "documents", from_user: "@example_user", limit: 10) do |m|
  puts "#{m.id}: #{m.file_name}"
end

# Global search (pass nil as entity)
hits = client.get_messages(nil, search: "telethon", limit: 5)

# Fetch specific message IDs (returns one Message for a single id, or a TotalList for an Array)
one = client.get_messages("me", ids: 42)
many = client.get_messages("me", ids: [42, 43])
```

## 3. Files (streaming big files)

Uploads and downloads stream one part (up to 512 KB) at a time and release buffers immediately, so a 2 GB transfer stays well under 192 MB RSS in both CRuby and the native binary.

```ruby
# Send a file (path, IO, URL, or already-uploaded InputFile) with progress
client.send_file(
  "me",
  "/path/to/archive.tar.gz",
  caption: "Nightly backup",
  force_document: true,
  progress_callback: ->(sent, total) { warn "#{sent}/#{total} bytes" }
)

# Send an album (up to 10 items per album)
client.send_file("me", ["a.jpg", "b.jpg"], caption: ["First", "Second"])

# Download a message's attachment into an owner-only file
msg = client.get_messages("me", ids: 42)
path = client.download_media(msg, "./downloads", progress_callback: ->(got, total) { warn "#{got}/#{total}" })

# Stream chunks without writing to disk
client.iter_download(msg.media) do |chunk|
  # process chunk bytes
end
```

Bot API file IDs are supported for both inspection and re-sending:

```ruby
file_id = msg.file.id # Bot API file ID string (or nil)
client.send_file("me", file_id, caption: "Re-sent by Bot API file ID")
```

`upload_file(..., streamed: true)` uploads something whose size is not known up front, such as a pipe, without
spooling it to a temporary file. It answers an `inputFileBig` you then pass to `send_file`. This only works for
documents: Telegram takes photos only as small files of known size. A String is read as raw bytes only when its
encoding is binary, so call `.b` on bytes you built or read as text. Any other String is opened as a file path.

```ruby
file = client.upload_file($stdin, streamed: true, file_name: "dump.sql")
client.send_file("me", file, force_document: true)

client.upload_file(File.binread("dump.sql"), streamed: true)  # bytes: binread answers a binary String
client.upload_file(csv_text.b, streamed: true)                # bytes: .b marks text built in UTF-8 as bytes
client.upload_file("dump.sql", streamed: true)                # a path: a UTF-8 String names a file
```

## 4. Events and the update loop

Register handlers with `client.on(builder)` and run the update loop with `client.run_until_disconnected` (Ctrl-C disconnects cleanly):

```ruby
client.on(Telethon::Events::NewMessage.new(incoming: true, pattern: /\A\/ping\b/)) do |event|
  event.reply("pong")
end

client.on(Telethon::Events::MessageEdited.new(chats: ["@example_group"])) do |event|
  puts "Edited #{event.id}: #{event.raw_text}"
end

client.on(Telethon::Events::MessageDeleted.new) do |event|
  puts "Deleted #{event.deleted_ids.join(', ')}"
end

client.on(Telethon::Events::Album.new) do |event|
  puts "Album of #{event.messages.size} items"
end

client.run_until_disconnected
```

Available event builders in `Telethon::Events`:

- `NewMessage`, `MessageEdited`, `MessageDeleted`, `MessageRead`
- `ChatAction`, `UserUpdate`, `Album`, `Raw`
- `CallbackQuery`, `InlineQuery`

For linear request/response flows (such as talking to a bot), use `client.conversation`:

```ruby
client.conversation("@example_bot", timeout: 30) do |conv|
  conv.send_message("/start")
  reply = conv.get_response
  puts reply.raw_text
end
```

## 5. Bots, buttons, and inline queries

Sign in as a bot using `bot_token:` (read from an environment variable, never hardcoded):

```ruby
client.sign_in(bot_token: ENV.fetch("TG_BOT_TOKEN"))
```

Build inline or reply keyboards with `Telethon::Button`:

```ruby
buttons = [
  [Telethon::Button.inline("Approve", "ok"), Telethon::Button.url("Docs", "https://example.com")],
  [Telethon::Button.inline("Reject", "no")]
]
msg = client.send_message("@example_user", "Choose an option:", buttons: buttons)

# Inspect or click buttons on a received message
puts msg.button_count
answer = msg.click(0)               # by flat index
answer = msg.click(text: "Approve") # by label
```

Handle button presses and inline queries in a bot:

```ruby
client.on(Telethon::Events::CallbackQuery.new(data: "ok")) do |event|
  event.answer("Approved!", alert: false)
  event.edit("Done.")
end

client.on(Telethon::Events::InlineQuery.new) do |event|
  builder = event.builder
  event.answer([builder.article("Result", text: "You searched for: #{event.text}")])
end
```

Query an inline bot from a user account:

```ruby
results = client.inline_query("@example_bot", "cats")
results[0].click("me") unless results.empty?
```

## 6. Chats and admin

```ruby
# List dialogs (chats)
client.iter_dialogs(limit: 20) do |d|
  puts "#{d.id}: #{d.name} (#{d.unread_count} unread)"
end

# List members or admins
admins = client.get_participants("@example_group", filter: "channelParticipantsAdmins")

# Admin rights, restrictions, kicks, and permissions
client.edit_admin("@example_group", "@example_user", delete_messages: true, pin_messages: true, title: "Mod")
client.edit_permissions("@example_group", "@example_user", Time.now + 3600, send_messages: false)
client.kick_participant("@example_group", "@example_user")
perms = client.get_permissions("@example_group", "@example_user")
puts "admin=#{perms.admin?} ban_users=#{perms.ban_users?}"

# Admin log, channel stats, folders, and chat actions
client.iter_admin_log("@example_group", limit: 10) { |ev| puts "#{ev.id}: #{ev.action.name}" }
stats = client.get_stats("@example_channel")
client.edit_folder("@example_group", 1) # 1 = archive, 0 = main list
client.action("@example_group", "typing") { sleep 1 }
```

## 7. Errors

Telegram RPC errors map to typed subclasses of `Telethon::RPCError` (generated from Telethon's `errors.csv`):

```ruby
begin
  client.send_message("@example_user", "hello")
rescue Telethon::FloodWaitError => e
  warn "Rate limited; wait #{e.seconds} seconds"
rescue Telethon::ChatWriteForbiddenError, Telethon::UserBannedInChannelError => e
  warn "Cannot post here: #{e.message}"
rescue Telethon::RPCError => e
  warn "Telegram RPC error #{e.code} #{e.name}: #{e.message}"
rescue Telethon::TransportError => e
  warn "Connection failed after retries: #{e.message}"
end
```

`Client` automatically reconnects with backoff and resends idempotent/in-flight requests on transient transport errors (disable with `auto_reconnect: false`).

## 8. Proxies and transports

Choose any MTProto transport codec via `connection:` (`ObfuscatedCodec` is the default):

```ruby
client = Telethon::Client.new(
  session,
  api_id: 12345,
  api_hash: "0123456789abcdef0123456789abcdef",
  connection: :abridged, # :full, :abridged, :intermediate, :obfuscated, :http
  proxy: "socks5://127.0.0.1:1080"
)

# Or change the proxy later (reconnect to apply)
client.set_proxy("http://proxy.example.com:8080")
client.set_proxy("mtproxy://0123456789abcdef0123456789abcdef@proxy.example.com:443")
client.set_proxy(nil) # direct connection
```

## 9. Frozen public API surface (1.0)

The following namespaces, classes, and methods are part of `telethon.rb`'s stable 1.0 public API:

- **Top-level:** `Telethon::VERSION`, `Telethon::UPSTREAM`, `Telethon::Client`, `Telethon::Error`, `Telethon::TransportError`, `Telethon::RPCError` (and its generated subclasses such as `FloodWaitError`, `SessionPasswordNeededError`, `BadRequestError`, `UnauthorizedError`, `ForbiddenError`, `NotFoundError`, `FloodError`, `ServerError`, `TimedOutError`).
- **Sessions:** `Telethon::MemorySession`, `Telethon::Session`, `Telethon::StringSession`, `Telethon::SessionImport`, `Telethon::SessionExport`.
- **Client methods:** all 64 Telethon `TelegramClient` methods (`connect`, `disconnect`, `connected?`, `authorized?`, `start`, `send_code`, `resend_code`, `sign_in`, `sign_up`, `check_password`, `qr_login`, `log_out`, `edit_2fa`, `get_me`, `is_bot`/`bot?`, `get_entity`, `get_input_entity`, `iter_messages`, `get_messages`, `send_message`, `edit_message`, `forward_messages`, `delete_messages`, `pin_message`, `unpin_message`, `send_read_acknowledge`, `upload_file`, `send_file`, `download_media`, `download_file`, `download_profile_photo`, `iter_download`, `iter_dialogs`, `get_dialogs`, `iter_drafts`, `get_drafts`, `edit_folder`, `delete_dialog`, `conversation`, `iter_participants`, `get_participants`, `iter_admin_log`, `get_admin_log`, `iter_profile_photos`, `get_profile_photos`, `action`, `edit_admin`, `edit_permissions`, `kick_participant`, `get_permissions`, `get_stats`, `inline_query`, `on`, `add_event_handler`, `remove_event_handler`, `list_event_handlers`, `catch_up`, `set_receive_updates`, `run_until_disconnected`, `takeout`, `end_takeout`, `set_proxy`, `parse_mode`, `parse_mode=`, `call`, `Client.peer_id`, `Client.build_reply_markup`), plus custom emoji helpers (`get_emoji_sets`, `get_emoji_set`, `get_custom_emoji_documents`, `search_custom_emoji`).
- **Custom objects:** `Telethon::Message`, `Telethon::FileInfo`, `Telethon::Forward`, `Telethon::Dialog`, `Telethon::Draft`, `Telethon::TotalList`, `Telethon::ParticipantPermissions`, `Telethon::AdminLogEvent`, `Telethon::Conversation`, `Telethon::ChatAction`, `Telethon::Button`, `Telethon::MessageButton`, `Telethon::InlineBuilder`, `Telethon::InlineResult`, `Telethon::InlineResults`, `Telethon::Client::QRLogin`.
- **Events:** `Telethon::Events::NewMessage`, `MessageEdited`, `MessageDeleted`, `MessageRead`, `ChatAction`, `UserUpdate`, `Album`, `Raw`, `CallbackQuery`, `InlineQuery`, `StopPropagation`.
- **TL layer & utilities:** `Telethon::TL.make`, `Telethon::TL.encode`, `Telethon::TL.decode`, `Telethon::TL.schema`, `Telethon::TL::Object`, `Telethon::TL::LAYER`, `Telethon::Utils.pack_bot_file_id`, `Telethon::Utils.resolve_bot_file_id`, `Telethon::Utils.custom_emoji_attribute`, `Telethon::Utils.custom_emoji_alt`, `Telethon::Utils.custom_emoji_tag`, `Telethon::Utils.normalize_emoji`, `Telethon::Markdown`, `Telethon::HTML`.

**Internal modules (not covered by semver guarantees):** `Telethon::Crypto::*`, `Telethon::Network::*`, `Telethon::Updates::*`, `Telethon::PrivateFiles`, `Telethon::ErrorData`, `Telethon::Mime`, `Telethon::QR`, `Telethon::CLI::*`, and `Telethon::Assertions`.
