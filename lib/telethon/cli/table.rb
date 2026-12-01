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
          usage: "listen [CHAT...] [--json]",
          summary: "stream new, edited, and deleted messages until Ctrl-C",
          positionals: [],
          spec: { "--json" => :flag },
          json: true,
          options: {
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
          usage: "read CHAT [--limit N] [--topic ID] [--json]",
          summary: "human-readable message history",
          positionals: ["CHAT"],
          spec: { "--limit" => :value, "--topic" => :value, "--json" => :flag },
          json: true,
          options: {
            "--limit" => "maximum number of messages to fetch (default 20)",
            "--topic" => "forum topic ID to read",
            "--json" => "print messages as JSON"
          },
          example: "tg read me --limit 10",
          json_shape: '[{"id": 1, "chat_id": 1, "date": "...", "from_id": 1, "from_username": "...", "from_name": "...", "text": "...", "media": false, "file_name": null}]'
        },
        {
          name: "search",
          group: "Reading",
          usage: "search [CHAT] QUERY [--from USER] [--filter KIND] [--limit N] [--json]",
          summary: "search messages in a chat or globally",
          positionals: [],
          spec: { "--from" => :value, "--filter" => :value, "--limit" => :value, "--json" => :flag },
          json: true,
          options: {
            "--from" => "filter messages by sender",
            "--filter" => "filter by media kind (photos, videos, documents, urls, voice, music, gifs, pinned)",
            "--limit" => "maximum number of results (default 20)",
            "--json" => "print messages as JSON"
          },
          example: "tg search @example_group release --limit 10",
          json_shape: '[{"id": 1, "chat_id": 1, "date": "...", "from_id": 1, "from_username": "...", "from_name": "...", "text": "...", "media": false, "file_name": null}]'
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
          usage: "send CHAT TEXT [--topic ID] [--file PATH]... [--json]",
          summary: "send a message; with --file, documents with TEXT as caption",
          positionals: %w[CHAT TEXT],
          spec: { "--topic" => :value, "--file" => :list, "--json" => :flag },
          json: true,
          options: {
            "--topic" => "forum topic ID to post in",
            "--file" => "attach a file (repeatable)",
            "--json" => "print sent messages as JSON"
          },
          example: "tg send me \"hello world\"",
          json_shape: '{"ok": true, "ids": [42], "messages": [...]}'
        },
        {
          name: "edit",
          group: "Writing",
          usage: "edit CHAT ID TEXT [--json]",
          summary: "replace the text (or caption) of a message you sent",
          positionals: %w[CHAT ID TEXT],
          spec: { "--json" => :flag },
          json: true,
          options: {
            "--json" => "print edited message as JSON"
          },
          example: "tg edit me 42 \"updated text\"",
          json_shape: '{"ok": true, "id": 42, "message": {...}}'
        },
        {
          name: "forward",
          group: "Writing",
          usage: "forward CHAT ID... [--from CHAT] [--delete-source] [--json]",
          summary: "forward without the \"Forwarded from\" header (default from: me)",
          positionals: %w[CHAT ID],
          spec: { "--from" => :value, "--delete-source" => :flag, "--json" => :flag },
          json: true,
          options: {
            "--from" => "source chat (default me)",
            "--delete-source" => "delete source messages after forwarding",
            "--json" => "print forwarded message IDs as JSON"
          },
          example: "tg forward @example_group 42 --from me",
          json_shape: '{"ok": true, "ids": [900], "deleted_source": []}'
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
        }
      ].freeze

      module_function

      def find(name)
        COMMANDS.each { |entry| return entry if entry[:name] == name }
        nil
      end

      def names
        COMMANDS.map { |entry| entry[:name] }
      end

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
