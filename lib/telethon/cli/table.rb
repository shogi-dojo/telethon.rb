# frozen_string_literal: true

module Telethon
  module CLI
    # Single source of truth for tg's commands: drives option parsing, grouped `tg --help`,
    # `tg help COMMAND`, shell completion, and the generated `docs/cli.md` reference.
    # Plain frozen Hashes keep Spinel's class count flat.
    module Table
      GROUPS = %w[Account Reading Writing Chats Bots Other].freeze

      EXIT_CODES = [
        [0, "ok"],
        [1, "failure"],
        [2, "usage error"],
        [3, "not logged in"],
        [4, "Telegram refused (RPC error)"],
        [5, "connection failed"]
      ].freeze

      COMMANDS = [
        {
          name: "login",
          group: "Account",
          usage: "login [--qr | --bot-token] [--json]",
          summary: "log in interactively (or as a bot via TG_BOT_TOKEN/stdin)",
          positionals: [],
          spec: { "--qr" => :flag, "--bot-token" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--qr" => "log in by scanning a QR code from another device",
            "--bot-token" => "log in as a bot (reads TG_BOT_TOKEN or stdin, never argv)",
            "--json" => "print result as JSON"
          },
          example: "tg login --qr",
          json_shape: '{"ok": true, "user": {"id": 1, "kind": "user", "username": "example_user", "name": "..."}, "session_path": "..."}'
        },
        {
          name: "logout",
          group: "Account",
          usage: "logout [--json]",
          summary: "log out and remove the saved session",
          positionals: [],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print result as JSON"
          },
          example: "tg logout",
          json_shape: '{"ok": true}'
        },
        {
          name: "2fa",
          group: "Account",
          usage: "2fa set|remove [--hint HINT] [--email EMAIL] [--json]",
          summary: "set, change, or remove the account's 2FA password",
          positionals: ["ACTION"],
          spec: { "--hint" => :value, "--email" => :value, "--json" => :flag },
          json: true,
          options: {
            "--hint" => "password hint (for set)",
            "--email" => "recovery email address (for set)",
            "--json" => "print result as JSON"
          },
          example: "tg 2fa set --hint \"favorite book\"",
          json_shape: '{"ok": true, "action": "set|remove"}'
        },
        {
          name: "import-session",
          group: "Account",
          usage: "import-session [FILE | --string] [--json]",
          summary: "take over a Telethon .session or StringSession (via TG_SESSION_STRING/stdin)",
          positionals: [],
          spec: { "--string" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--string" => "import a Telethon StringSession from TG_SESSION_STRING or stdin",
            "--json" => "print result as JSON"
          },
          example: "tg import-session ./account.session",
          json_shape: '{"ok": true, "dc_id": 2, "entities": 0, "home": "..."}'
        },
        {
          name: "export-session",
          group: "Account",
          usage: "export-session [--json]",
          summary: "print the current session as a Telethon StringSession (stdout only)",
          positionals: [],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print result as JSON"
          },
          example: "tg export-session",
          json_shape: '{"session": "1..."}'
        },
        {
          name: "whoami",
          group: "Account",
          usage: "whoami [--json]",
          summary: "show the logged-in account",
          positionals: [],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print account info as JSON"
          },
          example: "tg whoami",
          json_shape: '{"id": 1, "kind": "user", "username": "example_user", "name": "...", "first_name": "...", "last_name": null, "title": null, "bot": false, "forum": false}'
        },
        {
          name: "accounts",
          group: "Account",
          usage: "accounts [rename OLD NEW] [--json]",
          summary: "list the saved accounts, or rename one (pick one with --account NAME|@username|id)",
          positionals: [],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print accounts as JSON"
          },
          example: "tg accounts rename second work",
          json_shape: '[{"name": "default", "username": "example_user", "id": 1, "logged_in": true, "current": true}]'
        },
        {
          name: "sessions",
          group: "Account",
          usage: "sessions [--terminate HASH [--yes]] [--json]",
          summary: "list active Telegram sessions or terminate one by hash",
          positionals: [],
          spec: { "--terminate" => :value, "--yes" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--terminate" => "terminate the authorization with the given numeric hash (asks first)",
            "--yes" => "terminate without asking",
            "--json" => "print sessions or result as JSON"
          },
          example: "tg sessions",
          json_shape: '[{"hash": 0, "current": true, "device_model": "...", "platform": "...", "app_name": "...", "app_version": "...", "country": "...", "date_created": "...", "date_active": "..."}]'
        },
        {
          name: "profile",
          group: "Account",
          usage: "profile [--first-name S] [--last-name S] [--bio S] [--username S] [--photo FILE] [--json]",
          summary: "show or update your name, bio, username, or profile photo",
          positionals: [],
          spec: { "--first-name" => :value, "--last-name" => :value, "--bio" => :value,
                  "--username" => :value, "--photo" => :value, "--json" => :flag },
          json: true,
          options: {
            "--first-name" => "set first name",
            "--last-name" => "set last name",
            "--bio" => "set bio (about)",
            "--username" => "set username (without @)",
            "--photo" => "upload a new profile photo from FILE",
            "--json" => "print profile or update result as JSON"
          },
          example: "tg profile --bio \"Available via Telegram\"",
          json_shape: '{"ok": true, "updated": ["bio"]}'
        },
        {
          name: "chats",
          group: "Reading",
          usage: "chats [--archived] [--folder N] [--limit N] [--json]",
          summary: "list chats (dialogs)",
          positionals: [],
          spec: { "--archived" => :flag, "--folder" => :value, "--limit" => :value, "--json" => :flag },
          json: true,
          options: {
            "--archived" => "list archived chats (folder 1)",
            "--folder" => "list chats in folder N (0 main, 1 archive)",
            "--limit" => "maximum number of chats to list",
            "--json" => "print chats as JSON"
          },
          example: "tg chats --limit 20",
          json_shape: '[{"id": 1, "kind": "user", "name": "...", "username": "...", "unread_count": 0, "pinned": false, "archived": false, "folder_id": null, "date": "...", "last_message": "..."}]'
        },
        {
          name: "info",
          group: "Reading",
          usage: "info CHAT [--json]",
          summary: "show details about a user, group, or channel",
          positionals: ["CHAT"],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print entity info as JSON"
          },
          example: "tg info me",
          json_shape: '{"id": 1, "kind": "user", "username": "example_user", "name": "...", "first_name": "...", "last_name": null, "title": null, "bot": false, "forum": false}'
        },
        {
          name: "listen",
          group: "Reading",
          usage: "listen [CHAT...] [--format MODE] [--json]",
          summary: "stream new, edited, and deleted messages until Ctrl-C",
          positionals: [],
          spec: { "--format" => :value, "--json" => :flag },
          json: true,
          options: {
            "--format" => "how message text is printed: plain (default), html, or markdown",
            "--json" => "print one JSON object per line (NDJSON)"
          },
          example: "tg listen @example_group --json",
          json_shape: '{"event": "new|edit|delete", "id": 1, "chat_id": 1, ...}'
        },
        {
          name: "topics",
          group: "Reading",
          usage: "topics CHAT [--json]",
          summary: "list a forum's topics",
          positionals: ["CHAT"],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print topics as JSON"
          },
          example: "tg topics @example_forum",
          json_shape: '[{"id": 1, "title": "General"}]'
        },
        {
          name: "read",
          group: "Reading",
          usage: "read CHAT [--limit N] [--topic ID] [--id ID]... [--format MODE] [--json]",
          summary: "human-readable message history",
          positionals: ["CHAT"],
          spec: { "--limit" => :value, "--topic" => :value, "--id" => :list, "--format" => :value, "--json" => :flag },
          json: true,
          options: {
            "--limit" => "maximum number of messages to fetch (default 20)",
            "--topic" => "forum topic ID to read",
            "--id" => "fetch specific message ID(s) (repeatable; cannot be combined with --limit or --topic)",
            "--format" => "how message text is printed: plain (default), html, or markdown",
            "--json" => "print messages as JSON (includes text, html, and entities)"
          },
          example: "tg read me --limit 10 --format html",
          json_shape: '[{"id": 1, "chat_id": 1, "date": "...", "from_id": 1, "from_username": "...", "from_name": "...", "text": "...", "html": "...", "entities": [], "media": false, "file_name": null}]'
        },
        {
          name: "search",
          group: "Reading",
          usage: "search [CHAT] QUERY [--from USER] [--filter KIND] [--limit N] [--format MODE] [--json]",
          summary: "search messages in a chat or globally",
          positionals: [],
          spec: { "--from" => :value, "--filter" => :value, "--limit" => :value, "--format" => :value, "--json" => :flag },
          json: true,
          options: {
            "--from" => "filter messages by sender",
            "--filter" => "filter by media kind (photos, videos, documents, urls, voice, music, gifs, pinned)",
            "--limit" => "maximum number of results (default 20)",
            "--format" => "how message text is printed: plain (default), html, or markdown",
            "--json" => "print messages as JSON (includes text, html, and entities)"
          },
          example: "tg search @example_group release --limit 10",
          json_shape: '[{"id": 1, "chat_id": 1, "date": "...", "from_id": 1, "from_username": "...", "from_name": "...", "text": "...", "html": "...", "entities": [], "media": false, "file_name": null}]'
        },
        {
          name: "export",
          group: "Reading",
          usage: "export CHAT [--topic ID] [--limit N | --all] [--before ID] [--out FILE]",
          summary: "newest messages as JSON",
          positionals: ["CHAT"],
          spec: { "--topic" => :value, "--limit" => :value, "--all" => :flag, "--before" => :value, "--out" => :value },
          json: true,
          options: {
            "--topic" => "forum topic ID to export",
            "--limit" => "maximum number of messages to fetch (default 100)",
            "--all" => "fetch the entire history",
            "--before" => "only messages older than this message ID",
            "--out" => "write JSON to FILE (owner-only 0600)"
          },
          example: "tg export @example_group --limit 100 --out history.json",
          json_shape: '{"chat_id": -1001, "chat_title": "...", "topic_id": null, "messages": [...], "next_before": 1, "fetched": 1, "complete": true}'
        },
        {
          name: "download",
          group: "Reading",
          usage: "download CHAT ID... [--out DIR] [--json]",
          summary: "save messages' attachments (owner-only files)",
          positionals: %w[CHAT ID],
          spec: { "--out" => :value, "--json" => :flag },
          json: true,
          options: {
            "--out" => "destination directory (default .)",
            "--json" => "print downloaded file paths as JSON"
          },
          example: "tg download me 42 --out ./downloads",
          json_shape: '[{"id": 42, "path": "./downloads/a.txt"}]'
        },
        {
          name: "delete",
          group: "Writing",
          usage: "delete CHAT ID... [--yes] [--json]",
          summary: "delete messages for everyone",
          positionals: %w[CHAT ID],
          spec: { "--yes" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--yes" => "skip interactive confirmation prompt",
            "--json" => "print result as JSON"
          },
          example: "tg delete me 42 --yes",
          json_shape: '{"ok": true, "deleted": [42], "count": 1}'
        },
        {
          name: "send",
          group: "Writing",
          usage: "send CHAT TEXT [--topic ID] [--at TIME] [--file PATH]... [--voice] [--video-note] [--album] [--media] " \
                 "[--parse-mode MODE] [--json]",
          summary: "send a message or media (supports scheduling via --at)",
          positionals: %w[CHAT TEXT],
          spec: { "--topic" => :value, "--at" => :value, "--file" => :list, "--voice" => :flag,
                  "--video-note" => :flag, "--album" => :flag, "--media" => :flag, "--parse-mode" => :value,
                  "--json" => :flag },
          json: true,
          options: {
            "--topic" => "forum topic ID to post in",
            "--at" => "schedule delivery (ISO-8601, UTC unless it names a zone; Unix timestamp; or +10m/+2h/+1d)",
            "--file" => "attach a file (repeatable; use - to read from stdin)",
            "--voice" => "send audio file as a voice note",
            "--video-note" => "send video file as a round video note",
            "--album" => "group attached files as an album",
            "--media" => "send photos and videos as media (default: as documents, uncompressed)",
            "--parse-mode" => "how TEXT is formatted: markdown (default), html, or plain (sent exactly as written)",
            "--json" => "print sent messages as JSON"
          },
          example: "tg send me \"<b>hello</b> world\" --parse-mode html --at +10m",
          json_shape: '{"ok": true, "ids": [42], "messages": [...]}'
        },
        {
          name: "send-batch",
          group: "Writing",
          usage: "send-batch [FILE] [--parse-mode MODE] [--pause SECONDS] [--json]",
          summary: "send many messages over one connection, from JSON lines in FILE (or stdin)",
          positionals: [],
          spec: { "--parse-mode" => :value, "--pause" => :value, "--json" => :flag },
          json: true,
          options: {
            "--parse-mode" => "default format of each text: markdown (default), html, or plain; a line's \"parse_mode\" wins",
            "--pause" => "seconds to wait between messages (default 1)",
            "--json" => "print one JSON result per input line"
          },
          example: "tg send-batch posts.jsonl --parse-mode html --json   # a line: " \
                   "{\"chat\": \"@channel\", \"text\": \"<b>hi</b>\", \"files\": [\"a.jpg\"], \"media\": true}",
          json_shape: '{"line": 1, "ok": true, "ids": [42]} or {"line": 2, "ok": false, "error": "..."}, one per line'
        },
        {
          name: "reply",
          group: "Writing",
          usage: "reply CHAT ID TEXT [--parse-mode MODE] [--json]",
          summary: "reply to a specific message",
          positionals: %w[CHAT ID TEXT],
          spec: { "--parse-mode" => :value, "--json" => :flag },
          json: true,
          options: {
            "--parse-mode" => "how TEXT is formatted: markdown (default), html, or plain (sent exactly as written)",
            "--json" => "print sent message as JSON"
          },
          example: "tg reply me 42 \"got it\"",
          json_shape: '{"ok": true, "id": 43, "message": {...}}'
        },
        {
          name: "pin",
          group: "Writing",
          usage: "pin CHAT ID [--notify] [--pm-oneside] [--json]",
          summary: "pin a message in a chat",
          positionals: %w[CHAT ID],
          spec: { "--notify" => :flag, "--pm-oneside" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--notify" => "notify chat members of the pin",
            "--pm-oneside" => "pin only on your side in a private chat",
            "--json" => "print result as JSON"
          },
          example: "tg pin @example_group 42",
          json_shape: '{"ok": true, "id": 42}'
        },
        {
          name: "unpin",
          group: "Writing",
          usage: "unpin CHAT [ID] [--notify] [--json]",
          summary: "unpin one message, or all messages when ID is omitted",
          positionals: ["CHAT"],
          spec: { "--notify" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--notify" => "notify chat members",
            "--json" => "print result as JSON"
          },
          example: "tg unpin @example_group 42",
          json_shape: '{"ok": true, "id": 42}'
        },
        {
          name: "mark-read",
          group: "Writing",
          usage: "mark-read CHAT [MAX_ID] [--clear-mentions] [--clear-reactions] [--json]",
          summary: "mark messages read up to MAX_ID (default all)",
          positionals: ["CHAT"],
          spec: { "--clear-mentions" => :flag, "--clear-reactions" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--clear-mentions" => "also mark unread mentions as read",
            "--clear-reactions" => "also mark unread reactions as read",
            "--json" => "print result as JSON"
          },
          example: "tg mark-read @example_group",
          json_shape: '{"ok": true, "max_id": 0}'
        },
        {
          name: "react",
          group: "Writing",
          usage: "react CHAT ID [EMOJI] [--big] [--json]",
          summary: "add or clear a reaction on a message",
          positionals: %w[CHAT ID],
          spec: { "--big" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--big" => "play a larger reaction animation",
            "--json" => "print result as JSON"
          },
          example: "tg react me 42 👍",
          json_shape: '{"ok": true, "id": 42, "reaction": "👍"}'
        },
        {
          name: "draft",
          group: "Writing",
          usage: "draft [CHAT] [TEXT] [--clear] [--send] [--reply-to ID] [--json]",
          summary: "list, inspect, set, send, or clear message drafts",
          positionals: [],
          spec: { "--clear" => :flag, "--send" => :flag, "--reply-to" => :value, "--json" => :flag },
          json: true,
          options: {
            "--clear" => "clear the draft for CHAT",
            "--send" => "send the saved draft for CHAT",
            "--reply-to" => "message ID the draft replies to",
            "--json" => "print draft(s) as JSON"
          },
          example: "tg draft me \"remember to call\"",
          json_shape: '{"chat_id": 1, "text": "...", "reply_to_msg_id": null, "date": "..."}'
        },
        {
          name: "typing",
          group: "Writing",
          usage: "typing CHAT [--action KIND] [--seconds N] [--json]",
          summary: "send a chat action (typing, photo, record-voice, cancel, ...)",
          positionals: ["CHAT"],
          spec: { "--action" => :value, "--seconds" => :value, "--json" => :flag },
          json: true,
          options: {
            "--action" => "action name (default typing; see ChatAction::NAMES)",
            "--seconds" => "hold action for N seconds before cancelling (default 0: single signal)",
            "--json" => "print result as JSON"
          },
          example: "tg typing @example_user --action typing",
          json_shape: '{"ok": true, "action": "typing"}'
        },
        {
          name: "edit",
          group: "Writing",
          usage: "edit CHAT ID [TEXT] [--parse-mode MODE] [--entities JSON] [--keep-formatting] " \
                 "[--replace OLD --with NEW [--all]] [--no-preview] [--json]",
          summary: "replace the text (or caption) of a message you sent",
          positionals: %w[CHAT ID],
          spec: { "--parse-mode" => :value, "--entities" => :value, "--keep-formatting" => :flag,
                  "--replace" => :value, "--with" => :value, "--all" => :flag, "--no-preview" => :flag,
                  "--json" => :flag },
          json: true,
          options: {
            "--parse-mode" => "how TEXT (or --with) is formatted: markdown (default), html, or plain",
            "--entities" => "explicit TL MessageEntity JSON array (cannot be combined with --parse-mode, --keep-formatting, or --replace)",
            "--keep-formatting" => "fetch the message and preserve existing formatting entities on unchanged text",
            "--replace" => "replace substring OLD in the existing message while preserving surrounding formatting (requires --with)",
            "--with" => "replacement text for --replace (parsed with --parse-mode)",
            "--all" => "replace every occurrence of --replace instead of only the first",
            "--no-preview" => "disable web page link preview on the edited message",
            "--json" => "print edited message as JSON"
          },
          example: "tg edit me 42 --replace \"old\" --with \"<b>new</b>\" --parse-mode html",
          json_shape: '{"ok": true, "id": 42, "message": {...}}'
        },
        {
          name: "forward",
          group: "Writing",
          usage: "forward CHAT ID... [--from CHAT] [--topic ID] [--keep-author] [--delete-source] [--json]",
          summary: "forward messages (without the \"Forwarded from\" header by default; from: me)",
          positionals: %w[CHAT ID],
          spec: { "--from" => :value, "--topic" => :value, "--keep-author" => :flag,
                  "--delete-source" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--from" => "source chat (default me)",
            "--topic" => "forum topic ID to forward into",
            "--keep-author" => "keep the original \"Forwarded from\" header",
            "--delete-source" => "delete source messages after forwarding",
            "--json" => "print forwarded message IDs as JSON"
          },
          example: "tg forward @example_group 42 --from @example_channel --topic 2599 --keep-author",
          json_shape: '{"ok": true, "ids": [900], "deleted_source": []}'
        },
        {
          name: "members",
          group: "Chats",
          usage: "members CHAT [--admins] [--search Q] [--limit N] [--json]",
          summary: "list participants of a group or channel",
          positionals: ["CHAT"],
          spec: { "--admins" => :flag, "--search" => :value, "--limit" => :value, "--json" => :flag },
          json: true,
          options: {
            "--admins" => "list administrators only",
            "--search" => "filter members by name or username",
            "--limit" => "maximum number of members to list",
            "--json" => "print members as JSON"
          },
          example: "tg members @example_group --admins",
          json_shape: '[{"id": 7, "kind": "user", "username": "example_user", "name": "...", "role": "channelParticipantAdmin"}]'
        },
        {
          name: "admin",
          group: "Chats",
          usage: "admin CHAT USER [--title T] [--revoke] [--change-info] [--post-messages] [--edit-messages] [--delete-messages] [--ban-users] [--invite-users] [--pin-messages] [--add-admins] [--manage-call] [--anonymous] [--json]",
          summary: "promote, update, or demote an administrator",
          positionals: %w[CHAT USER],
          spec: { "--title" => :value, "--revoke" => :flag, "--change-info" => :flag, "--post-messages" => :flag,
                  "--edit-messages" => :flag, "--delete-messages" => :flag, "--ban-users" => :flag,
                  "--invite-users" => :flag, "--pin-messages" => :flag, "--add-admins" => :flag,
                  "--manage-call" => :flag, "--anonymous" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--title" => "custom admin title (rank)",
            "--revoke" => "demote user and remove admin rights",
            "--change-info" => "allow editing chat info",
            "--post-messages" => "allow posting channel messages",
            "--edit-messages" => "allow editing channel messages",
            "--delete-messages" => "allow deleting messages",
            "--ban-users" => "allow banning users",
            "--invite-users" => "allow inviting users",
            "--pin-messages" => "allow pinning messages",
            "--add-admins" => "allow promoting other admins",
            "--manage-call" => "allow managing voice/video chats",
            "--anonymous" => "remain anonymous in the group",
            "--json" => "print result as JSON"
          },
          example: "tg admin @example_group @example_user --delete-messages --pin-messages",
          json_shape: '{"ok": true, "admin": true}'
        },
        {
          name: "ban",
          group: "Chats",
          usage: "ban CHAT USER [--until TIME] [--json]",
          summary: "ban a user from a group or channel",
          positionals: %w[CHAT USER],
          spec: { "--until" => :value, "--json" => :flag },
          json: true,
          options: {
            "--until" => "ban expiry (ISO-8601, UTC unless it names a zone; Unix timestamp; or +10m/+2h/+1d; default forever)",
            "--json" => "print result as JSON"
          },
          example: "tg ban @example_group @example_user --until +24h",
          json_shape: '{"ok": true, "until_date": null}'
        },
        {
          name: "kick",
          group: "Chats",
          usage: "kick CHAT USER [--json]",
          summary: "remove a user from a group or channel without banning them",
          positionals: %w[CHAT USER],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print result as JSON"
          },
          example: "tg kick @example_group @example_user",
          json_shape: '{"ok": true}'
        },
        {
          name: "unban",
          group: "Chats",
          usage: "unban CHAT USER [--json]",
          summary: "unban a user in a group or channel",
          positionals: %w[CHAT USER],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print result as JSON"
          },
          example: "tg unban @example_group @example_user",
          json_shape: '{"ok": true}'
        },
        {
          name: "permissions",
          group: "Chats",
          usage: "permissions CHAT [USER] [--json]",
          summary: "show a user's permissions or the chat's default restrictions",
          positionals: ["CHAT"],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print permissions as JSON"
          },
          example: "tg permissions @example_group @example_user",
          json_shape: '{"admin": true, "creator": false, "banned": false, "left": false, ...}'
        },
        {
          name: "admin-log",
          group: "Chats",
          usage: "admin-log CHAT [--limit N] [--search Q] [--json]",
          summary: "list recent admin log events for a channel or supergroup",
          positionals: ["CHAT"],
          spec: { "--limit" => :value, "--search" => :value, "--json" => :flag },
          json: true,
          options: {
            "--limit" => "maximum number of events (default 20)",
            "--search" => "filter events by query",
            "--json" => "print events as JSON"
          },
          example: "tg admin-log @example_group --limit 10",
          json_shape: '[{"id": 1, "date": "...", "user_id": 7, "action": "channelAdminLogEventActionChangeTitle"}]'
        },
        {
          name: "stats",
          group: "Chats",
          usage: "stats CHAT [MSG_ID] [--json]",
          summary: "show broadcast, supergroup, or message statistics",
          positionals: ["CHAT"],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print raw TL stats object as JSON"
          },
          example: "tg stats @example_channel --json",
          json_shape: '{"_": "stats.broadcastStats", ...}'
        },
        {
          name: "join",
          group: "Chats",
          usage: "join CHAT_OR_INVITE [--json]",
          summary: "join a public channel/group or accept an invite link",
          positionals: ["CHAT_OR_INVITE"],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print result as JSON"
          },
          example: "tg join @example_channel",
          json_shape: '{"ok": true, "target": "@example_channel"}'
        },
        {
          name: "leave",
          group: "Chats",
          usage: "leave CHAT [--json]",
          summary: "leave a channel or group",
          positionals: ["CHAT"],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print result as JSON"
          },
          example: "tg leave @example_channel",
          json_shape: '{"ok": true, "chat": "@example_channel"}'
        },
        {
          name: "archive",
          group: "Chats",
          usage: "archive CHAT... [--json]",
          summary: "move one or more chats to the archive folder",
          positionals: ["CHAT"],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print result as JSON"
          },
          example: "tg archive @example_group",
          json_shape: '{"ok": true, "folder": 1, "count": 1}'
        },
        {
          name: "unarchive",
          group: "Chats",
          usage: "unarchive CHAT... [--json]",
          summary: "move one or more chats back to the main list",
          positionals: ["CHAT"],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print result as JSON"
          },
          example: "tg unarchive @example_group",
          json_shape: '{"ok": true, "folder": 0, "count": 1}'
        },
        {
          name: "delete-chat",
          group: "Chats",
          usage: "delete-chat CHAT [--revoke] [--yes] [--json]",
          summary: "leave a group/channel and delete its dialog/history",
          positionals: ["CHAT"],
          spec: { "--revoke" => :flag, "--yes" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--revoke" => "also delete history for the other side where supported",
            "--yes" => "skip interactive confirmation prompt",
            "--json" => "print result as JSON"
          },
          example: "tg delete-chat @example_group --yes",
          json_shape: '{"ok": true, "chat": "@example_group", "revoke": false}'
        },
        {
          name: "profile-photos",
          group: "Chats",
          usage: "profile-photos CHAT [--limit N] [--out DIR] [--json]",
          summary: "list (and optionally download) profile photos of a user or chat",
          positionals: ["CHAT"],
          spec: { "--limit" => :value, "--out" => :value, "--json" => :flag },
          json: true,
          options: {
            "--limit" => "maximum number of photos to list",
            "--out" => "download photos into DIR (owner-only)",
            "--json" => "print photo info as JSON"
          },
          example: "tg profile-photos me --limit 5",
          json_shape: '[{"id": 1, "date": "...", "path": null}]'
        },
        {
          name: "inline",
          group: "Bots",
          usage: "inline BOT QUERY [--pick N] [--to CHAT] [--json]",
          summary: "query an inline bot, optionally sending result N",
          positionals: %w[BOT QUERY],
          spec: { "--pick" => :value, "--to" => :value, "--json" => :flag },
          json: true,
          options: {
            "--pick" => "send result at 0-based index N",
            "--to" => "destination chat for --pick (default me)",
            "--json" => "print results as JSON"
          },
          example: "tg inline @gif cats --json",
          json_shape: '[{"index": 0, "id": "...", "type": "article", "title": "...", "description": "...", "url": null}]'
        },
        {
          name: "click",
          group: "Bots",
          usage: "click CHAT ID BUTTON [--json]",
          summary: "click a message's button by index or text",
          positionals: %w[CHAT ID BUTTON],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print callback response as JSON"
          },
          example: "tg click @example_bot 42 0",
          json_shape: '{"ok": true, "message": "...", "url": null, "alert": false}'
        },
        {
          name: "emoji",
          group: "Other",
          usage: "emoji sets | emoji list PACK [--filter EMOJI] [--limit N] [--download DIR] | " \
                 "emoji search EMOJI [--limit N] [--download DIR] [--json]",
          summary: "list installed custom emoji sets, inspect a pack, or search custom emojis and download previews",
          positionals: ["ACTION"],
          spec: { "--filter" => :value, "--limit" => :value, "--download" => :value, "--json" => :flag },
          json: true,
          options: {
            "--filter" => "filter pack emojis by fallback emoji (for list, e.g. 🀄)",
            "--limit" => "maximum number of emojis to show (default 20 for search)",
            "--download" => "download matching emoji files into DIR in one session",
            "--json" => "print result as JSON"
          },
          example: "tg emoji list MyEmojiPack --filter 🀄 --download ./previews",
          json_shape: '{"set": {"id": 1, "short_name": "...", "title": "...", "count": 10}, "emojis": [{"id": 1, "alt": "🀄", "mime_type": "image/webp", "size": 880, "tag": "<tg-emoji emoji-id=\"1\">🀄</tg-emoji>"}]}'
        },
        {
          name: "call",
          group: "Other",
          usage: "call METHOD [JSON]",
          summary: "call any raw TL layer function with JSON arguments and print JSON",
          positionals: ["METHOD"],
          spec: {},
          json: true,
          options: {},
          example: "tg call messages.getHistory '{\"peer\": \"me\", \"limit\": 5}'",
          json_shape: '{"_": "messages.messages", ...}'
        },
        {
          name: "completion",
          group: "Other",
          usage: "completion bash|zsh|fish",
          summary: "print shell completion script for bash, zsh, or fish",
          positionals: ["SHELL"],
          spec: {},
          json: false,
          options: {},
          example: "tg completion zsh > ~/.zfunc/_tg",
          json_shape: nil
        }
      ].freeze

      module_function

      def find(name)
        COMMANDS.each { |entry| return entry if entry[:name] == name }
        nil
      end

      def names = COMMANDS.map { |entry| entry[:name] }

      def grouped
        out = []
        GROUPS.each do |group|
          entries = COMMANDS.select { |entry| entry[:group] == group }
          out << [group, entries] unless entries.empty?
        end
        out
      end

      def format_help
        lines = ["usage: tg COMMAND [ARGS]", ""]
        grouped.each do |group, entries|
          lines << "#{group}:"
          entries.each do |entry|
            usage = entry[:usage]
            if usage.size <= 32
              lines << format("  %-32s %s", usage, entry[:summary])
            else
              lines << "  #{usage}"
              lines << format("  %-32s %s", "", entry[:summary])
            end
          end
          lines << ""
        end
        lines << "Other flags:"
        lines << "  help [COMMAND]                   show general help or help for COMMAND"
        lines << "  --version                        show version and Telegram API layer"
        lines << ""
        lines << "exit codes:"
        EXIT_CODES.each { |code, desc| lines << "  #{code}  #{desc}" }
        "#{lines.join("\n")}\n"
      end

      def format_command_help(entry)
        lines = [
          "usage: tg #{entry[:usage]}",
          "",
          entry[:summary]
        ]
        opts = entry[:options]
        if opts && !opts.empty?
          lines << ""
          lines << "options:"
          opts.each do |flag, desc|
            lines << format("  %-20s %s", flag, desc)
          end
        end
        if entry[:example]
          lines << ""
          lines << "example:"
          lines << "  #{entry[:example]}"
        end
        "#{lines.join("\n")}\n"
      end
    end
  end
end
