# Differences from Python Telethon

`telethon.rb` ports [Telethon](https://codeberg.org/Lonami/Telethon) v1.46 (layer 234) and checks its wire bytes, update state machine, parsers, custom objects, files, bots, and transports against Telethon itself (`rake oracle`, `rake parity`). Where Ruby idioms or Spinel's static compiler call for a cleaner choice, the differences are listed here.

## Naming differences

### Client methods

| Python Telethon | `telethon.rb` | Reason |
|---|---|---|
| `client.is_connected()` | `client.connected?` | Ruby predicate convention |
| `client.is_user_authorized()` | `client.authorized?` | Ruby predicate convention |
| `client.send_code_request(...)` | `client.send_code(...)` | Shorter Ruby name |
| `client.get_peer_id(peer)` | `Telethon::Client.peer_id(peer)` | Pure class method (no network needed) |
| `client.is_bot()` | `client.is_bot` / `client.bot?` | Both names work |

### Custom classes and members

| Python Telethon | `telethon.rb` | Reason |
|---|---|---|
| `File` | `Telethon::FileInfo` | Avoids shadowing Ruby's built-in `::File` |
| `QRLogin` | `Telethon::Client::QRLogin` | Namespaced under `Client` |
| `Draft#send` | `Draft#send_draft` | Avoids shadowing Ruby's `Object#send` |
| `Draft#is_empty` | `Draft#empty?` | Ruby predicate |
| `Dialog#is_user`, `is_group`, `is_channel` | `Dialog#user?`, `group?`, `channel?`, `community?` | Ruby predicates |
| `Message#is_private`, `is_group`, `is_channel`, `is_reply`, `out`, `mentioned`, `media_unread`, `silent`, `post`, `pinned` | `private?`, `group?`, `channel?`, `reply?`, `out?`, `mentioned?`, `media_unread?`, `silent?`, `post?`, `pinned?` | Ruby predicates |
| `ParticipantPermissions#is_admin`, `is_creator`, `has_default_permissions`, `has_left`, `is_banned`, ... | `admin?`, `creator?`, `has_default_permissions?`, `has_left?`, `banned?`, `ban_users?`, ... | Ruby predicates |
| `AdminLogEvent#changed_*`, `user_unmutted` | `changed_*?`, `user_unmuted?` | Ruby predicates (and spelling fix) |
| `InlineResults#results_valid` | `InlineResults#results_valid?` | Ruby predicate |

## Blocks instead of `async` / `await`

`telethon.rb` is synchronous and uses Ruby blocks where Python Telethon uses `async for` or `async with`:

```ruby
# Python: async for m in client.iter_messages(chat, limit=10): ...
client.iter_messages(chat, limit: 10) { |m| puts m.text }

# Python: async with client.action(chat, "typing"): ...
client.action(chat, "typing") { do_work }

# Python: async with client.conversation("@bot") as conv: ...
client.conversation("@example_bot") do |conv|
  conv.send_message("/start")
  puts conv.get_response.raw_text
end

# Python: async with client.takeout(files=True) as c: ...
client.takeout(files: true) { |c| c.iter_messages(chat) { |m| puts m.id } }
```

All `iter_*` methods return the total count reported by Telegram (when available); `get_*` methods return a `Telethon::TotalList` (an `Array` subclass with `#total`).

## Keyword arguments

Where Python accepts options either positionally or by keyword, `telethon.rb` uses Ruby keyword arguments (`limit:`, `reply_to:`, `parse_mode:`, `schedule:`, `send_as:`, `filter:`, `buttons:`, `progress_callback:`, etc.).

## Not applicable (Python-only items)

Three items from Telethon's public surface are intentionally absent (`rake parity` reports them as N/A):

- `client.loop` — Python `asyncio` event loop.
- `client.disconnected` — Python `asyncio.Future`.
- `InputSizedFile` — Telethon's generated TL subclass wrapper; in `telethon.rb`, TL values are plain data (`Telethon::TL::Object`).

## TL objects as plain data (`TL.make`)

Python Telethon generates roughly 2,000 Python classes for the TL schema. Under Spinel, compiling thousands of classes scales superlinearly, so `telethon.rb` embeds the schema as data and represents every TL constructor or function call with one class, `Telethon::TL::Object`:

```ruby
req = Telethon::TL.make("messages.getHistory", "peer" => client.get_input_entity("me"), "limit" => 5,
                        "offset_id" => 0, "offset_date" => 0, "add_offset" => 0, "max_id" => 0,
                        "min_id" => 0, "hash" => 0)
res = client.call(req)
puts res.name            # => "messages.messages"
puts res["messages"].size
```

Fields are accessed by their TL schema string names (`obj["id"]`, `obj["title"]`) and checked with `obj.is?("user")`.

## Deliberate behavioural improvements over Telethon

The port intentionally improves on Python Telethon in several places (originally documented in [DEVELOPING.md](../DEVELOPING.md)):

- **Updates & MessageBox:**
  - No-updates deadlines reset on every update (Telethon passes an empty set to `apply_pts_info`, so its deadlines never reset and refetch every 15 minutes).
  - Channel deletions (`channels.deleteMessages`) advance the channel's `pts`, not the account's.
  - Updates arriving in `other_updates` of a difference (edits, deletions, reads fetched during `catch_up`) reach event handlers (Telethon drops them while the entry is still flagged as getting its difference).
- **Formatting & entities:**
  - HTML `<pre>` unparses cleanly without Telethon's stray `"{}"`.
  - Mentions `[name](tg://user?id=N)` send an `inputUser` where the schema asks for `InputUser`.
  - This account resolves as `inputPeerSelf`.
  - HTML character references cover numeric entities plus `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, and `&nbsp;`; non-BMP characters count as 2 UTF-16 code units, matching Telegram.
  - `parse_mode` is a string (`"markdown"`, `"html"`, or `nil`), not a custom parser object.
  - `get_me` persists the account's user ID and `bot` flag in the session so imported sessions know `Message#out?` and `is_bot`.
- **Chats & conversations:**
  - `edit_admin` on a basic group without `is_admin:` infers admin status from the given rights (Python 3.13+ Telethon raises `KeyError`).
  - `iter_participants` on a basic group respects `limit:`.
  - `Conversation#wait_read` resolves once the read mark reaches the message (Telethon's comparison is inverted), and timed-out waits are cleaned up instead of left pending.
  - `edit_folder(unpack:)` is refused cleanly because `folders.deleteFolder` no longer exists in layer 234.
  - `kick_participant` returns `nil` when there is no service message (instead of `{}`).
  - Conversations drive `step_updates` on the calling thread rather than awaiting a background asyncio loop.
  - `client.action` with a block repeats the action on a dedicated thread synchronized by the client's connection lock.
- **Files & transfers:**
  - Downloads are written atomically to owner-only (`0600`) temporary files in `0700` directories so failed downloads leave no partial files behind, and `.` / `..` filenames are ignored.
  - Empty files download cleanly instead of raising `ZeroDivisionError`.
  - Full MTProto CDN downloads are implemented (separate CDN auth key via `help.getCdnConfig`, AES-256-CTR decryption, and SHA-256 hash verification).
  - IO uploads stream one part at a time via `readpartial` (piped streams of unknown length spool to an owner-only temporary file first) rather than buffering the entire file in RAM.
  - No automatic Pillow image resizing, hachoir media metadata extraction, or `webDocument` HTTP downloads.
  - Python `TypeError` / `ValueError` map to Ruby `ArgumentError`; refused parts raise `Telethon::Error`.

## Spinel compilation notes

If you compile your own Ruby program using `telethon.rb` with [Spinel](https://github.com/matz/spinel), keep in mind:

- Integers are 64-bit (bignum math uses `Telethon::Num`).
- `String#reverse` and `Integer#chr` operate on UTF-8, not raw bytes — use `unpack("C*")` / `pack("C*")` for binary buffers.
- IO objects passed to `upload_file` / `send_file` are read via `readpartial`.

Contributor-level Spinel internals and testing rules live in [DEVELOPING.md](../DEVELOPING.md).
