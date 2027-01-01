# `tg` CLI Reference

> Generated from `lib/telethon/cli/table.rb` by `rake docs:cli`. Do not edit by hand.

`tg` drives a Telegram user or bot account from the shell or scripts. `CHAT` accepts a numeric peer ID
(`-1001234567890`), a `@username`, or `me` (Saved Messages). Every command except `login` and `2fa` is
non-interactive so it works over `ssh` and in cron jobs.

Every command takes `--account NAME` to act as another logged-in account (`tg --account work login`,
`tg --account work send me hi`). `NAME` may also be the account's `@username` or numeric id, and
`default` is the account in `TG_HOME` itself. `tg accounts` lists them and `tg accounts rename OLD NEW`
renames one. A new account reuses the default account's API id and hash.

## Environment variables

| Variable | Purpose |
|---|---|
| `TG_HOME` | Directory holding `config.json` and the session (default `~/.config/tg`; falls back to `DOJO_TG_HOME`) |
| `TG_ACCOUNT` | Account to use, as `--account NAME` does (a name, `@username` or id): its files live in `TG_HOME/accounts/NAME` (unset: the default account in `TG_HOME`) |
| `TG_CONNECTION` | Transport: `tcp_full`, `tcp_abridged`, `tcp_intermediate`, `tcp_obfuscated`, `tcp_obfuscated_intermediate` (default) or `http` |
| `TG_PROXY` | Proxy URL: `socks5://[user:pass@]host:port`, `http://[user:pass@]host:port`, or `mtproxy://secret@host:port` |
| `TG_BOT_TOKEN` | Bot token for `tg login --bot-token` (never pass on argv) |
| `TG_SESSION_STRING` | Telethon `StringSession` for `tg import-session --string` (never pass on argv) |
| `TG_API_ID`, `TG_API_HASH` | Optional API credentials for non-interactive `tg login --bot-token` |

## Exit codes

| Code | Meaning |
|---|---|
| `0` | ok |
| `1` | failure |
| `2` | usage error |
| `3` | not logged in |
| `4` | Telegram refused (RPC error) |
| `5` | connection failed |

## Command index

### Account

| Command | Summary |
|---|---|
| [`tg login`](#login) | log in interactively (or as a bot via TG_BOT_TOKEN/stdin) |
| [`tg logout`](#logout) | log out and remove the saved session |
| [`tg 2fa`](#2fa) | set, change, or remove the account's 2FA password |
| [`tg import-session`](#import-session) | take over a Telethon .session or StringSession (via TG_SESSION_STRING/stdin) |
| [`tg export-session`](#export-session) | print the current session as a Telethon StringSession (stdout only) |
| [`tg whoami`](#whoami) | show the logged-in account |
| [`tg accounts`](#accounts) | list the saved accounts, or rename one (pick one with --account NAME|@username|id) |
| [`tg sessions`](#sessions) | list active Telegram sessions or terminate one by hash |
| [`tg profile`](#profile) | show or update your name, bio, username, or profile photo |

### Reading

| Command | Summary |
|---|---|
| [`tg chats`](#chats) | list chats (dialogs) |
| [`tg info`](#info) | show details about a user, group, or channel |
| [`tg listen`](#listen) | stream new, edited, and deleted messages until Ctrl-C |
| [`tg topics`](#topics) | list a forum's topics |
| [`tg read`](#read) | human-readable message history |
| [`tg search`](#search) | search messages in a chat or globally |
| [`tg export`](#export) | newest messages as JSON |
| [`tg download`](#download) | save messages' attachments (owner-only files) |

### Writing

| Command | Summary |
|---|---|
| [`tg delete`](#delete) | delete messages for everyone |
| [`tg send`](#send) | send a message or media (supports scheduling via --at) |
| [`tg send-batch`](#send-batch) | send many messages over one connection, from JSON lines in FILE (or stdin) |
| [`tg reply`](#reply) | reply to a specific message |
| [`tg pin`](#pin) | pin a message in a chat |
| [`tg unpin`](#unpin) | unpin one message, or all messages when ID is omitted |
| [`tg mark-read`](#mark-read) | mark messages read up to MAX_ID (default all) |
| [`tg react`](#react) | add or clear a reaction on a message |
| [`tg draft`](#draft) | list, inspect, set, send, or clear message drafts |
| [`tg typing`](#typing) | send a chat action (typing, photo, record-voice, cancel, ...) |
| [`tg edit`](#edit) | replace the text (or caption) of a message you sent |
| [`tg forward`](#forward) | forward messages (without the "Forwarded from" header by default; from: me) |

### Chats

| Command | Summary |
|---|---|
| [`tg members`](#members) | list participants of a group or channel |
| [`tg admin`](#admin) | promote, update, or demote an administrator |
| [`tg ban`](#ban) | ban a user from a group or channel |
| [`tg kick`](#kick) | remove a user from a group or channel without banning them |
| [`tg unban`](#unban) | unban a user in a group or channel |
| [`tg permissions`](#permissions) | show a user's permissions or the chat's default restrictions |
| [`tg admin-log`](#admin-log) | list recent admin log events for a channel or supergroup |
| [`tg stats`](#stats) | show broadcast, supergroup, or message statistics |
| [`tg join`](#join) | join a public channel/group or accept an invite link |
| [`tg leave`](#leave) | leave a channel or group |
| [`tg archive`](#archive) | move one or more chats to the archive folder |
| [`tg unarchive`](#unarchive) | move one or more chats back to the main list |
| [`tg delete-chat`](#delete-chat) | leave a group/channel and delete its dialog/history |
| [`tg profile-photos`](#profile-photos) | list (and optionally download) profile photos of a user or chat |

### Bots

| Command | Summary |
|---|---|
| [`tg inline`](#inline) | query an inline bot, optionally sending result N |
| [`tg click`](#click) | click a message's button by index or text |

### Other

| Command | Summary |
|---|---|
| [`tg emoji`](#emoji) | list installed custom emoji sets, inspect a pack, or search custom emojis and download previews |
| [`tg call`](#call) | call any raw TL layer function with JSON arguments and print JSON |
| [`tg completion`](#completion) | print shell completion script for bash, zsh, or fish |

## Commands

### Account

#### `login`

log in interactively (or as a bot via TG_BOT_TOKEN/stdin).

```sh
tg login [--qr | --bot-token] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--qr` | log in by scanning a QR code from another device |
| `--bot-token` | log in as a bot (reads TG_BOT_TOKEN or stdin, never argv) |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "user": {"id": 1, "kind": "user", "username": "example_user", "name": "..."}, "session_path": "..."}
```

**Example**

```sh
tg login --qr
```

#### `logout`

log out and remove the saved session.

```sh
tg logout [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true}
```

**Example**

```sh
tg logout
```

#### `2fa`

set, change, or remove the account's 2FA password.

```sh
tg 2fa set|remove [--hint HINT] [--email EMAIL] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--hint` | password hint (for set) |
| `--email` | recovery email address (for set) |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "action": "set|remove"}
```

**Example**

```sh
tg 2fa set --hint "favorite book"
```

#### `import-session`

take over a Telethon .session or StringSession (via TG_SESSION_STRING/stdin).

```sh
tg import-session [FILE | --string] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--string` | import a Telethon StringSession from TG_SESSION_STRING or stdin |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "dc_id": 2, "entities": 0, "home": "..."}
```

**Example**

```sh
tg import-session ./account.session
```

#### `export-session`

print the current session as a Telethon StringSession (stdout only).

```sh
tg export-session [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print result as JSON |

**JSON output**

```json
{"session": "1..."}
```

**Example**

```sh
tg export-session
```

#### `whoami`

show the logged-in account.

```sh
tg whoami [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print account info as JSON |

**JSON output**

```json
{"id": 1, "kind": "user", "username": "example_user", "name": "...", "first_name": "...", "last_name": null, "title": null, "bot": false, "forum": false}
```

**Example**

```sh
tg whoami
```

#### `accounts`

list the saved accounts, or rename one (pick one with --account NAME|@username|id).

```sh
tg accounts [rename OLD NEW] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print accounts as JSON |

**JSON output**

```json
[{"name": "default", "username": "example_user", "id": 1, "logged_in": true, "current": true}]
```

**Example**

```sh
tg accounts rename second work
```

#### `sessions`

list active Telegram sessions or terminate one by hash.

```sh
tg sessions [--terminate HASH [--yes]] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--terminate` | terminate the authorization with the given numeric hash (asks first) |
| `--yes` | terminate without asking |
| `--json` | print sessions or result as JSON |

**JSON output**

```json
[{"hash": 0, "current": true, "device_model": "...", "platform": "...", "app_name": "...", "app_version": "...", "country": "...", "date_created": "...", "date_active": "..."}]
```

**Example**

```sh
tg sessions
```

#### `profile`

show or update your name, bio, username, or profile photo.

```sh
tg profile [--first-name S] [--last-name S] [--bio S] [--username S] [--photo FILE] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--first-name` | set first name |
| `--last-name` | set last name |
| `--bio` | set bio (about) |
| `--username` | set username (without @) |
| `--photo` | upload a new profile photo from FILE |
| `--json` | print profile or update result as JSON |

**JSON output**

```json
{"ok": true, "updated": ["bio"]}
```

**Example**

```sh
tg profile --bio "Available via Telegram"
```

### Reading

#### `chats`

list chats (dialogs).

```sh
tg chats [--archived] [--folder N] [--limit N] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--archived` | list archived chats (folder 1) |
| `--folder` | list chats in folder N (0 main, 1 archive) |
| `--limit` | maximum number of chats to list |
| `--json` | print chats as JSON |

**JSON output**

```json
[{"id": 1, "kind": "user", "name": "...", "username": "...", "unread_count": 0, "pinned": false, "archived": false, "folder_id": null, "date": "...", "last_message": "..."}]
```

**Example**

```sh
tg chats --limit 20
```

#### `info`

show details about a user, group, or channel.

```sh
tg info CHAT [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print entity info as JSON |

**JSON output**

```json
{"id": 1, "kind": "user", "username": "example_user", "name": "...", "first_name": "...", "last_name": null, "title": null, "bot": false, "forum": false}
```

**Example**

```sh
tg info me
```

#### `listen`

stream new, edited, and deleted messages until Ctrl-C.

```sh
tg listen [CHAT...] [--format MODE] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--format` | how message text is printed: plain (default), html, or markdown |
| `--json` | print one JSON object per line (NDJSON) |

**JSON output**

```json
{"event": "new|edit|delete", "id": 1, "chat_id": 1, ...}
```

**Example**

```sh
tg listen @example_group --json
```

#### `topics`

list a forum's topics.

```sh
tg topics CHAT [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print topics as JSON |

**JSON output**

```json
[{"id": 1, "title": "General"}]
```

**Example**

```sh
tg topics @example_forum
```

#### `read`

human-readable message history.

```sh
tg read CHAT [--limit N] [--topic ID] [--id ID]... [--format MODE] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--limit` | maximum number of messages to fetch (default 20) |
| `--topic` | forum topic ID to read |
| `--id` | fetch specific message ID(s) (repeatable; cannot be combined with --limit or --topic) |
| `--format` | how message text is printed: plain (default), html, or markdown |
| `--json` | print messages as JSON (includes text, html, and entities) |

**JSON output**

```json
[{"id": 1, "chat_id": 1, "date": "...", "from_id": 1, "from_username": "...", "from_name": "...", "text": "...", "html": "...", "entities": [], "media": false, "file_name": null}]
```

**Example**

```sh
tg read me --limit 10 --format html
```

#### `search`

search messages in a chat or globally.

```sh
tg search [CHAT] QUERY [--from USER] [--filter KIND] [--limit N] [--format MODE] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--from` | filter messages by sender |
| `--filter` | filter by media kind (photos, videos, documents, urls, voice, music, gifs, pinned) |
| `--limit` | maximum number of results (default 20) |
| `--format` | how message text is printed: plain (default), html, or markdown |
| `--json` | print messages as JSON (includes text, html, and entities) |

**JSON output**

```json
[{"id": 1, "chat_id": 1, "date": "...", "from_id": 1, "from_username": "...", "from_name": "...", "text": "...", "html": "...", "entities": [], "media": false, "file_name": null}]
```

**Example**

```sh
tg search @example_group release --limit 10
```

#### `export`

newest messages as JSON.

```sh
tg export CHAT [--topic ID] [--limit N | --all] [--before ID] [--out FILE]
```

**Options**

| Flag | Description |
|---|---|
| `--topic` | forum topic ID to export |
| `--limit` | maximum number of messages to fetch (default 100) |
| `--all` | fetch the entire history |
| `--before` | only messages older than this message ID |
| `--out` | write JSON to FILE (owner-only 0600) |

**JSON output**

```json
{"chat_id": -1001, "chat_title": "...", "topic_id": null, "messages": [...], "next_before": 1, "fetched": 1, "complete": true}
```

**Example**

```sh
tg export @example_group --limit 100 --out history.json
```

#### `download`

save messages' attachments (owner-only files).

```sh
tg download CHAT ID... [--out DIR] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--out` | destination directory (default .) |
| `--json` | print downloaded file paths as JSON |

**JSON output**

```json
[{"id": 42, "path": "./downloads/a.txt"}]
```

**Example**

```sh
tg download me 42 --out ./downloads
```

### Writing

#### `delete`

delete messages for everyone.

```sh
tg delete CHAT ID... [--yes] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--yes` | skip interactive confirmation prompt |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "deleted": [42], "count": 1}
```

**Example**

```sh
tg delete me 42 --yes
```

#### `send`

send a message or media (supports scheduling via --at).

```sh
tg send CHAT TEXT [--topic ID] [--at TIME] [--file PATH]... [--voice] [--video-note] [--album] [--media] [--parse-mode MODE] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--topic` | forum topic ID to post in |
| `--at` | schedule delivery (ISO-8601, UTC unless it names a zone; Unix timestamp; or +10m/+2h/+1d) |
| `--file` | attach a file (repeatable; use - to read from stdin) |
| `--voice` | send audio file as a voice note |
| `--video-note` | send video file as a round video note |
| `--album` | group attached files as an album |
| `--media` | send photos and videos as media (default: as documents, uncompressed) |
| `--parse-mode` | how TEXT is formatted: markdown (default), html, or plain (sent exactly as written) |
| `--json` | print sent messages as JSON |

**JSON output**

```json
{"ok": true, "ids": [42], "messages": [...]}
```

**Example**

```sh
tg send me "<b>hello</b> world" --parse-mode html --at +10m
```

#### `send-batch`

send many messages over one connection, from JSON lines in FILE (or stdin).

```sh
tg send-batch [FILE] [--parse-mode MODE] [--pause SECONDS] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--parse-mode` | default format of each text: markdown (default), html, or plain; a line's "parse_mode" wins |
| `--pause` | seconds to wait between messages (default 1) |
| `--json` | print one JSON result per input line |

**JSON output**

```json
{"line": 1, "ok": true, "ids": [42]} or {"line": 2, "ok": false, "error": "..."}, one per line
```

**Example**

```sh
tg send-batch posts.jsonl --parse-mode html --json   # a line: {"chat": "@channel", "text": "<b>hi</b>", "files": ["a.jpg"], "media": true}
```

#### `reply`

reply to a specific message.

```sh
tg reply CHAT ID TEXT [--parse-mode MODE] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--parse-mode` | how TEXT is formatted: markdown (default), html, or plain (sent exactly as written) |
| `--json` | print sent message as JSON |

**JSON output**

```json
{"ok": true, "id": 43, "message": {...}}
```

**Example**

```sh
tg reply me 42 "got it"
```

#### `pin`

pin a message in a chat.

```sh
tg pin CHAT ID [--notify] [--pm-oneside] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--notify` | notify chat members of the pin |
| `--pm-oneside` | pin only on your side in a private chat |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "id": 42}
```

**Example**

```sh
tg pin @example_group 42
```

#### `unpin`

unpin one message, or all messages when ID is omitted.

```sh
tg unpin CHAT [ID] [--notify] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--notify` | notify chat members |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "id": 42}
```

**Example**

```sh
tg unpin @example_group 42
```

#### `mark-read`

mark messages read up to MAX_ID (default all).

```sh
tg mark-read CHAT [MAX_ID] [--clear-mentions] [--clear-reactions] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--clear-mentions` | also mark unread mentions as read |
| `--clear-reactions` | also mark unread reactions as read |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "max_id": 0}
```

**Example**

```sh
tg mark-read @example_group
```

#### `react`

add or clear a reaction on a message.

```sh
tg react CHAT ID [EMOJI] [--big] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--big` | play a larger reaction animation |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "id": 42, "reaction": "👍"}
```

**Example**

```sh
tg react me 42 👍
```

#### `draft`

list, inspect, set, send, or clear message drafts.

```sh
tg draft [CHAT] [TEXT] [--clear] [--send] [--reply-to ID] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--clear` | clear the draft for CHAT |
| `--send` | send the saved draft for CHAT |
| `--reply-to` | message ID the draft replies to |
| `--json` | print draft(s) as JSON |

**JSON output**

```json
{"chat_id": 1, "text": "...", "reply_to_msg_id": null, "date": "..."}
```

**Example**

```sh
tg draft me "remember to call"
```

#### `typing`

send a chat action (typing, photo, record-voice, cancel, ...).

```sh
tg typing CHAT [--action KIND] [--seconds N] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--action` | action name (default typing; see ChatAction::NAMES) |
| `--seconds` | hold action for N seconds before cancelling (default 0: single signal) |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "action": "typing"}
```

**Example**

```sh
tg typing @example_user --action typing
```

#### `edit`

replace the text (or caption) of a message you sent.

```sh
tg edit CHAT ID [TEXT] [--parse-mode MODE] [--entities JSON] [--keep-formatting] [--replace OLD --with NEW [--all]] [--no-preview] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--parse-mode` | how TEXT (or --with) is formatted: markdown (default), html, or plain |
| `--entities` | explicit TL MessageEntity JSON array (cannot be combined with --parse-mode, --keep-formatting, or --replace) |
| `--keep-formatting` | fetch the message and preserve existing formatting entities on unchanged text |
| `--replace` | replace substring OLD in the existing message while preserving surrounding formatting (requires --with) |
| `--with` | replacement text for --replace (parsed with --parse-mode) |
| `--all` | replace every occurrence of --replace instead of only the first |
| `--no-preview` | disable web page link preview on the edited message |
| `--json` | print edited message as JSON |

**JSON output**

```json
{"ok": true, "id": 42, "message": {...}}
```

**Example**

```sh
tg edit me 42 --replace "old" --with "<b>new</b>" --parse-mode html
```

#### `forward`

forward messages (without the "Forwarded from" header by default; from: me).

```sh
tg forward CHAT ID... [--from CHAT] [--topic ID] [--keep-author] [--delete-source] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--from` | source chat (default me) |
| `--topic` | forum topic ID to forward into |
| `--keep-author` | keep the original "Forwarded from" header |
| `--delete-source` | delete source messages after forwarding |
| `--json` | print forwarded message IDs as JSON |

**JSON output**

```json
{"ok": true, "ids": [900], "deleted_source": []}
```

**Example**

```sh
tg forward @example_group 42 --from @example_channel --topic 2599 --keep-author
```

### Chats

#### `members`

list participants of a group or channel.

```sh
tg members CHAT [--admins] [--search Q] [--limit N] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--admins` | list administrators only |
| `--search` | filter members by name or username |
| `--limit` | maximum number of members to list |
| `--json` | print members as JSON |

**JSON output**

```json
[{"id": 7, "kind": "user", "username": "example_user", "name": "...", "role": "channelParticipantAdmin"}]
```

**Example**

```sh
tg members @example_group --admins
```

#### `admin`

promote, update, or demote an administrator.

```sh
tg admin CHAT USER [--title T] [--revoke] [--change-info] [--post-messages] [--edit-messages] [--delete-messages] [--ban-users] [--invite-users] [--pin-messages] [--add-admins] [--manage-call] [--anonymous] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--title` | custom admin title (rank) |
| `--revoke` | demote user and remove admin rights |
| `--change-info` | allow editing chat info |
| `--post-messages` | allow posting channel messages |
| `--edit-messages` | allow editing channel messages |
| `--delete-messages` | allow deleting messages |
| `--ban-users` | allow banning users |
| `--invite-users` | allow inviting users |
| `--pin-messages` | allow pinning messages |
| `--add-admins` | allow promoting other admins |
| `--manage-call` | allow managing voice/video chats |
| `--anonymous` | remain anonymous in the group |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "admin": true}
```

**Example**

```sh
tg admin @example_group @example_user --delete-messages --pin-messages
```

#### `ban`

ban a user from a group or channel.

```sh
tg ban CHAT USER [--until TIME] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--until` | ban expiry (ISO-8601, UTC unless it names a zone; Unix timestamp; or +10m/+2h/+1d; default forever) |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "until_date": null}
```

**Example**

```sh
tg ban @example_group @example_user --until +24h
```

#### `kick`

remove a user from a group or channel without banning them.

```sh
tg kick CHAT USER [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true}
```

**Example**

```sh
tg kick @example_group @example_user
```

#### `unban`

unban a user in a group or channel.

```sh
tg unban CHAT USER [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true}
```

**Example**

```sh
tg unban @example_group @example_user
```

#### `permissions`

show a user's permissions or the chat's default restrictions.

```sh
tg permissions CHAT [USER] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print permissions as JSON |

**JSON output**

```json
{"admin": true, "creator": false, "banned": false, "left": false, ...}
```

**Example**

```sh
tg permissions @example_group @example_user
```

#### `admin-log`

list recent admin log events for a channel or supergroup.

```sh
tg admin-log CHAT [--limit N] [--search Q] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--limit` | maximum number of events (default 20) |
| `--search` | filter events by query |
| `--json` | print events as JSON |

**JSON output**

```json
[{"id": 1, "date": "...", "user_id": 7, "action": "channelAdminLogEventActionChangeTitle"}]
```

**Example**

```sh
tg admin-log @example_group --limit 10
```

#### `stats`

show broadcast, supergroup, or message statistics.

```sh
tg stats CHAT [MSG_ID] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print raw TL stats object as JSON |

**JSON output**

```json
{"_": "stats.broadcastStats", ...}
```

**Example**

```sh
tg stats @example_channel --json
```

#### `join`

join a public channel/group or accept an invite link.

```sh
tg join CHAT_OR_INVITE [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "target": "@example_channel"}
```

**Example**

```sh
tg join @example_channel
```

#### `leave`

leave a channel or group.

```sh
tg leave CHAT [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "chat": "@example_channel"}
```

**Example**

```sh
tg leave @example_channel
```

#### `archive`

move one or more chats to the archive folder.

```sh
tg archive CHAT... [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "folder": 1, "count": 1}
```

**Example**

```sh
tg archive @example_group
```

#### `unarchive`

move one or more chats back to the main list.

```sh
tg unarchive CHAT... [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "folder": 0, "count": 1}
```

**Example**

```sh
tg unarchive @example_group
```

#### `delete-chat`

leave a group/channel and delete its dialog/history.

```sh
tg delete-chat CHAT [--revoke] [--yes] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--revoke` | also delete history for the other side where supported |
| `--yes` | skip interactive confirmation prompt |
| `--json` | print result as JSON |

**JSON output**

```json
{"ok": true, "chat": "@example_group", "revoke": false}
```

**Example**

```sh
tg delete-chat @example_group --yes
```

#### `profile-photos`

list (and optionally download) profile photos of a user or chat.

```sh
tg profile-photos CHAT [--limit N] [--out DIR] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--limit` | maximum number of photos to list |
| `--out` | download photos into DIR (owner-only) |
| `--json` | print photo info as JSON |

**JSON output**

```json
[{"id": 1, "date": "...", "path": null}]
```

**Example**

```sh
tg profile-photos me --limit 5
```

### Bots

#### `inline`

query an inline bot, optionally sending result N.

```sh
tg inline BOT QUERY [--pick N] [--to CHAT] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--pick` | send result at 0-based index N |
| `--to` | destination chat for --pick (default me) |
| `--json` | print results as JSON |

**JSON output**

```json
[{"index": 0, "id": "...", "type": "article", "title": "...", "description": "...", "url": null}]
```

**Example**

```sh
tg inline @gif cats --json
```

#### `click`

click a message's button by index or text.

```sh
tg click CHAT ID BUTTON [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--json` | print callback response as JSON |

**JSON output**

```json
{"ok": true, "message": "...", "url": null, "alert": false}
```

**Example**

```sh
tg click @example_bot 42 0
```

### Other

#### `emoji`

list installed custom emoji sets, inspect a pack, or search custom emojis and download previews.

```sh
tg emoji sets | emoji list PACK [--filter EMOJI] [--limit N] [--download DIR] | emoji search EMOJI [--limit N] [--download DIR] [--json]
```

**Options**

| Flag | Description |
|---|---|
| `--filter` | filter pack emojis by fallback emoji (for list, e.g. 🀄) |
| `--limit` | maximum number of emojis to show (default 20 for search) |
| `--download` | download matching emoji files into DIR in one session |
| `--json` | print result as JSON |

**JSON output**

```json
{"set": {"id": 1, "short_name": "...", "title": "...", "count": 10}, "emojis": [{"id": 1, "alt": "🀄", "mime_type": "image/webp", "size": 880, "tag": "<tg-emoji emoji-id=\"1\">🀄</tg-emoji>"}]}
```

**Example**

```sh
tg emoji list MyEmojiPack --filter 🀄 --download ./previews
```

#### `call`

call any raw TL layer function with JSON arguments and print JSON.

```sh
tg call METHOD [JSON]
```

**JSON output**

```json
{"_": "messages.messages", ...}
```

**Example**

```sh
tg call messages.getHistory '{"peer": "me", "limit": 5}'
```

#### `completion`

print shell completion script for bash, zsh, or fish.

```sh
tg completion bash|zsh|fish
```

**Example**

```sh
tg completion zsh > ~/.zfunc/_tg
```
