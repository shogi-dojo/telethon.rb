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
- Telethon's parse modes: `Telethon::Markdown` and `Telethon::HTML`, both ways, with entity offsets in
  UTF-16 units. `send_message`, `edit_message` and `send_file` captions read markdown by default, as
  Telethon does (and so `tg send` and `tg edit` do again, as `tg.py` did); `Client.new(parse_mode:)`
  and `client.parse_mode=` take `"markdown"`, `"html"` or `nil`, and each call takes `parse_mode:` and
  `formatting_entities:`. Mentions written as `tg://user?id=N` links become mention entities.
- Telethon's custom objects: `Message` with all of Telethon's properties (`text` in the parse mode,
  `file`, `photo`, `document`, `audio`, `voice`, `video`, `gif`, `sticker`, `geo`, `poll`, `forward`,
  `reply_to_chat`, `action_entities`, `get_entities_text`, ...) and actions (`download_media`,
  `mark_read`, `pin`, `unpin`); `FileInfo` (Telethon's `File`), `Forward`, `Dialog` and `Draft`.
- `get_input_entity`, `pin_message`, `unpin_message` and `send_read_acknowledge`.
- Dialogs: `iter_dialogs` and `get_dialogs` (paged, with `offset_date`, `folder`, `archived`,
  `ignore_pinned`, `ignore_migrated`), `iter_drafts` and `get_drafts`, `edit_folder`, `delete_dialog`,
  and `conversation` (`Telethon::Conversation`: `send_message`, `send_file`, `get_response`,
  `get_reply`, `get_edit`, `wait_read`, `wait_event`, `mark_read`, `cancel`).
- Chats: `iter_participants` and `get_participants` (search, filters, each user's `participant`),
  `iter_admin_log` and `get_admin_log` (`Telethon::AdminLogEvent`), `iter_profile_photos` and
  `get_profile_photos`, `action` (typing and the other chat actions, `Telethon::ChatAction`),
  `edit_admin`, `edit_permissions`, `kick_participant`, `get_permissions`
  (`Telethon::ParticipantPermissions`), `get_stats` (on the data center that keeps them) and `is_bot`.
- `get_*` answer a `Telethon::TotalList`: the results, and `total`, how many there are in all.
- Layer 234's communities are addressed as channels, as Telethon does.
- `rake oracle` also writes `test/fixtures/telethon_chats.rb` (each dialog and chat method's requests
  and answers, by Telethon, for scripted Telegram answers), which `test/chats_parity_test.rb` replays.
- `rake oracle` also writes `test/fixtures/telethon_objects.rb` (the parse modes, custom objects and
  client calls, by Telethon), which `test/objects_parity_test.rb` replays.
- `rake oracle` also writes `test/fixtures/telethon_updates.rb`, the trace of Telethon's own message
  box and event builders on fixed inputs, which `test/updates_parity_test.rb` replays.

### Changed

- `iter_messages` yields `Message`s (the sender is `message.sender`), and `get_messages` answers them.
  `send_message`, `edit_message`, `forward_messages`, `send_file` and `pin_message` answer the sent
  `Message`s, not their ids. `Message#[]` still reads the TL fields.
- `get_me` stores the account's id in the session when it lacks one (an imported Telethon session),
  and whether the account is a bot.
- `get_entity` takes an entity or an input peer as well, and asks Telegram for it, as Telethon does.
- A `Message` that no client was given has no `text`, as in Telethon.
- One call or read on the connection at a time, so a chat action's thread can call while the program
  does.

### Fixed (compared with Telethon)

- A difference's `other_updates` reach the handlers. Telethon drops every one with a pts, so an edit or
  deletion that only `catch_up` brings never reached a handler.
- The no-updates deadlines reset when updates arrive, and a channel's deletions move the channel's pts.
- `edit_admin` in a basic group without `is_admin` works (Telethon's raises on Python 3.13+), a basic
  group's participants stop at `limit`, and `Conversation#wait_read` resolves when the message is read.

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
