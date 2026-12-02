# frozen_string_literal: true

require_relative "../lib/telethon"

# Generates docs/cli.md directly from Telethon::CLI::Table.
module CliDocsGenerator
  module_function

  def render
    lines = [
      "# `tg` CLI Reference",
      "",
      "> Generated from `lib/telethon/cli/table.rb` by `rake docs:cli`. Do not edit by hand.",
      "",
      "`tg` drives a Telegram user or bot account from the shell or scripts. `CHAT` accepts a numeric peer ID",
      "(`-1001234567890`), a `@username`, or `me` (Saved Messages). Every command except `login` and `2fa` is",
      "non-interactive so it works over `ssh` and in cron jobs.",
      "",
      "Every command takes `--account NAME` to act as another logged-in account (`tg --account work login`,",
      "`tg --account work send me hi`). `NAME` may also be the account's `@username` or numeric id, and",
      "`default` is the account in `TG_HOME` itself. `tg accounts` lists them and `tg accounts rename OLD NEW`",
      "renames one. A new account reuses the default account's API id and hash.",
      "",
      "## Environment variables",
      "",
      "| Variable | Purpose |",
      "|---|---|",
      "| `TG_HOME` | Directory holding `config.json` and the session (default `~/.config/tg`; falls back to `DOJO_TG_HOME`) |",
      "| `TG_ACCOUNT` | Account to use, as `--account NAME` does (a name, `@username` or id): its files live in `TG_HOME/accounts/NAME` (unset: the default account in `TG_HOME`) |",
      "| `TG_CONNECTION` | Transport: `tcp_full`, `tcp_abridged`, `tcp_intermediate`, `tcp_obfuscated`, `tcp_obfuscated_intermediate` (default) or `http` |",
      "| `TG_PROXY` | Proxy URL: `socks5://[user:pass@]host:port`, `http://[user:pass@]host:port`, or `mtproxy://secret@host:port` |",
      "| `TG_BOT_TOKEN` | Bot token for `tg login --bot-token` (never pass on argv) |",
      "| `TG_SESSION_STRING` | Telethon `StringSession` for `tg import-session --string` (never pass on argv) |",
      "| `TG_API_ID`, `TG_API_HASH` | Optional API credentials for non-interactive `tg login --bot-token` |",
      "",
      "## Exit codes",
      "",
      "| Code | Meaning |",
      "|---|---|"
    ]
    Telethon::CLI::Table::EXIT_CODES.each do |code, desc|
      lines << "| `#{code}` | #{desc} |"
    end
    lines << ""
    lines << "## Command index"
    lines << ""
    Telethon::CLI::Table.grouped.each do |group, entries|
      lines << "### #{group}"
      lines << ""
      lines << "| Command | Summary |"
      lines << "|---|---|"
      entries.each do |entry|
        anchor = entry[:name].downcase.gsub(/[^a-z0-9-]/, "")
        lines << "| [`tg #{entry[:name]}`](##{anchor}) | #{entry[:summary]} |"
      end
      lines << ""
    end

    lines << "## Commands"
    lines << ""
    Telethon::CLI::Table.grouped.each do |group, entries|
      lines << "### #{group}"
      lines << ""
      entries.each do |entry|
        lines << "#### `#{entry[:name]}`"
        lines << ""
        lines << "#{entry[:summary]}."
        lines << ""
        lines << "```sh"
        lines << "tg #{entry[:usage]}"
        lines << "```"
        lines << ""
        opts = entry[:options]
        if opts && !opts.empty?
          lines << "**Options**"
          lines << ""
          lines << "| Flag | Description |"
          lines << "|---|---|"
          opts.each do |flag, desc|
            lines << "| `#{flag}` | #{desc} |"
          end
          lines << ""
        end
        if entry[:json] && entry[:json_shape]
          lines << "**JSON output**"
          lines << ""
          lines << "```json"
          lines << entry[:json_shape]
          lines << "```"
          lines << ""
        end
        if entry[:example]
          lines << "**Example**"
          lines << ""
          lines << "```sh"
          lines << entry[:example]
          lines << "```"
          lines << ""
        end
      end
    end

    "#{lines.join("\n").rstrip}\n"
  end
end

if __FILE__ == $PROGRAM_NAME
  path = File.expand_path("../docs/cli.md", __dir__)
  File.write(path, CliDocsGenerator.render, encoding: "UTF-8")
  puts "Wrote #{path} (#{Telethon::CLI::Table::COMMANDS.size} commands)"
end
