# frozen_string_literal: true

require "json"
require "io/console"
require "fileutils"

module Telethon
  # The tg command: a Telegram user account from the command line. A port of tg.py, the Telethon
  # script it replaces, with the same commands, output and refusals.
  #
  #   tg login [--qr]                       once, interactively: phone + code + 2FA, or a QR scan
  #   tg import-session [FILE]              once: take over a Telethon .session instead of logging in
  #   tg whoami
  #   tg topics  CHAT
  #   tg export  CHAT [--topic ID] [--limit 100 | --all] [--before ID] [--out FILE]
  #   tg download CHAT ID [ID ...] [--out DIR]
  #   tg delete  CHAT ID [ID ...] [--yes]
  #   tg send    CHAT TEXT [--topic ID] [--file PATH ...]
  #   tg edit    CHAT ID TEXT
  #   tg forward CHAT ID [ID ...] [--from CHAT] [--delete-source]
  #
  # CHAT is a numeric id (-1001874396477), a @username, or "me". The session is the whole account, so
  # it is kept readable by its owner only, in $TG_HOME (else $DOJO_TG_HOME, else ~/.config/tg), or for
  # `--account NAME` (or $TG_ACCOUNT) in its accounts/NAME directory. Every
  # command but login refuses to prompt, so it can run over a non-interactive ssh.
  module CLI
    class Failure < StandardError
    end

    class NotLoggedIn < Failure
    end

    EXIT_OK = 0
    EXIT_FAILURE = 1
    EXIT_USAGE = 2
    EXIT_NOT_LOGGED_IN = 3
    EXIT_RPC_ERROR = 4
    EXIT_CONNECTION = 5

    USAGE = Table.format_help

    module_function

    def home
      dir = ENV.fetch("TG_HOME", "")
      dir = ENV.fetch("DOJO_TG_HOME", "") if dir.empty?
      dir = File.join(Dir.home, ".config", "tg") if dir.empty?
      dir
    end

    ACCOUNT_NAME = /\A[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}\z/

    # A named account lives in HOME/accounts/NAME; the default one in HOME itself, as before.
    def account_home(base, account)
      name = resolve_account(base, account)
      name ? File.join(base, "accounts", name) : base
    end

    # The saved account that --account means, as its directory name, or nil for the default account.
    # It may be a name, "default", the @username, or the numeric user id of a saved account.
    def resolve_account(base, account)
      return nil if account.nil? || account.empty? || account == "default"
      return account if account.match?(ACCOUNT_NAME) && File.directory?(File.join(base, "accounts", account))

      by_identity = account.start_with?("@") || account.match?(/\A\d+\z/)
      raise UsageError, "bad account name #{account.inspect} (letters, digits, _ . -)" unless by_identity || account.match?(ACCOUNT_NAME)
      return account unless by_identity # a new name: `tg --account NAME login` makes it

      wanted = account.delete_prefix("@").downcase
      found = accounts(base).find do |item|
        item["id"].to_s == account || (item["username"] && item["username"].downcase == wanted)
      end
      raise NotLoggedIn, "No saved account is #{account}: see `tg accounts`." unless found

      found["name"] == "default" ? nil : found["name"]
    end

    # The accounts saved under base, read from disk only: the default one (if set up) and each
    # accounts/NAME, as {"name", "dir", "username", "id", "logged_in"}.
    def accounts(base)
      items = []
      items << account_entry("default", base) if File.exist?(File.join(base, "config.json"))
      dir = File.join(base, "accounts")
      if File.directory?(dir)
        Dir.children(dir).sort.each do |name|
          path = File.join(dir, name)
          items << account_entry(name, path) if File.directory?(path) && name.match?(ACCOUNT_NAME)
        end
      end
      items
    end

    def account_entry(name, dir)
      config = read_json(File.join(dir, "config.json"))
      session = read_json(File.join(dir, "session.json"))
      user_id = session["user_id"]
      # A session file alone is not a login: tg writes one as soon as it connects. Signing in records the
      # user id in it (and login the username in config.json).
      logged_in = File.exist?(File.join(dir, "session.json")) && (!user_id.nil? || !config["account"].nil?)
      { "name" => name, "dir" => dir, "username" => config["account"], "id" => user_id, "logged_in" => logged_in }
    end

    def read_json(path)
      File.exist?(path) ? JSON.parse(File.read(path, encoding: "UTF-8")) : {}
    end

    # Takes --account NAME (or --account=NAME) out of argv, before any `--`; else $TG_ACCOUNT.
    def extract_account(args)
      account = nil
      i = 0
      while i < args.size
        arg = args[i]
        break if arg == "--"

        if arg == "--account"
          raise UsageError, "--account needs a value" if i + 1 >= args.size

          account = args[i + 1]
          args.slice!(i, 2)
        elsif arg.start_with?("--account=")
          account = arg.split("=", 2)[1]
          args.slice!(i, 1)
        else
          i += 1
        end
      end
      account = ENV.fetch("TG_ACCOUNT", "").strip if account.nil?
      account.empty? ? nil : account
    end

    # Answers the exit status. client_factory makes the connected client from the config; tests replace it.
    def run(argv, client_factory: nil, input: $stdin, out: $stdout, err: $stderr)
      args = argv.dup
      account = extract_account(args)
      command = args.shift
      if command.nil? || %w[-h --help].include?(command)
        out.print Table.format_help
        return command.nil? ? EXIT_USAGE : EXIT_OK
      end
      if command == "help"
        if args.empty?
          out.print Table.format_help
          return EXIT_OK
        end
        entry = Table.find(args[0])
        unless entry
          err.puts "tg: unknown command #{args[0]} (see tg --help)"
          return EXIT_USAGE
        end
        out.print Table.format_command_help(entry)
        return EXIT_OK
      end
      if %w[--version -v].include?(command)
        out.puts "tg #{VERSION} (telethon.rb, a port of #{UPSTREAM}, layer #{TL::LAYER})"
        return EXIT_OK
      end
      if (args == ["--help"] || args == ["-h"]) && (entry = Table.find(command))
        out.print Table.format_command_help(entry)
        return EXIT_OK
      end
      begin
        account = resolve_account(home, account)
        Commands.new(account_home(home, account), client_factory, input, out, err,
                     base_home: home, account: account).dispatch(command, args)
      ensure
        out.flush # what a command printed comes before its failure on stderr, even when piped
      end
      EXIT_OK
    rescue NotLoggedIn => e
      err.puts e.message
      EXIT_NOT_LOGGED_IN
    rescue Failure => e
      err.puts e.message
      EXIT_FAILURE
    rescue UsageError => e
      err.puts "tg: #{e.message}"
      EXIT_USAGE
    rescue RPCError => e
      if e.flood_wait?
        err.puts "Telegram refused: wait #{e.value} seconds (#{e.message_text})"
      else
        err.puts "Telegram refused: #{e.message}"
      end
      EXIT_RPC_ERROR
    rescue TransportError => e
      # The client wraps every network error in TransportError once its reconnects run out, so a
      # SystemCallError or IOError here is local (a file that can't be written): a plain failure.
      err.puts "Connection failed: #{e.message}"
      EXIT_CONNECTION
    rescue SystemCallError, IOError => e
      err.puts "tg: #{e.message}"
      EXIT_FAILURE
    rescue Error => e
      err.puts e.message
      EXIT_FAILURE
    end

    # The pure parts of export, as in tg.py, so that tests can reach them.
    def message_topic(chat, message, requested_topic)
      return requested_topic if requested_topic
      return nil unless chat["forum"]

      reply = message["reply_to"]
      return reply["reply_to_top_id"] || reply["reply_to_msg_id"] if reply && reply["forum_topic"]

      1 # General
    end

    def link_for(chat, topic, message_id)
      internal = chat["id"]
      topic ? "https://t.me/c/#{internal}/#{topic}/#{message_id}" : "https://t.me/c/#{internal}/#{message_id}"
    end

    def iso_date(unix)
      Time.at(unix).utc.strftime("%Y-%m-%dT%H:%M:%S+00:00")
    end

  end
end
