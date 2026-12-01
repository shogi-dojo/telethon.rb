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
  # it is kept readable by its owner only, in $TG_HOME (else $DOJO_TG_HOME, else ~/.config/tg). Every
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

    USAGE = <<~TEXT
      usage: tg COMMAND [ARGS]

      commands:
        login [--qr | --bot-token]       log in interactively (or as a bot via TG_BOT_TOKEN/stdin)
        logout [--json]                  log out and remove the saved session
        2fa set|remove [--hint H] [--json]
                                         set, change, or remove the account's 2FA password
        import-session [FILE | --string]
                                         take over a Telethon .session or StringSession (via TG_SESSION_STRING/stdin)
        export-session                   print the current session as a Telethon StringSession (stdout only)
        whoami                           show the logged-in account
        topics CHAT                      list a forum's topics
        read CHAT [--limit N] [--topic ID] [--json]
                                         human-readable message history
        search [CHAT] QUERY [--from USER] [--filter KIND] [--limit N] [--json]
                                         search messages in a chat or globally
        export CHAT [--topic ID] [--limit N | --all] [--before ID] [--out FILE]
                                         newest messages as JSON
        download CHAT ID... [--out DIR]  save messages' attachments (owner-only files)
        delete CHAT ID... [--yes]        delete messages for everyone
        send CHAT TEXT [--topic ID] [--file PATH]...
                                         send a message; with --file, documents with TEXT as caption
        edit CHAT ID TEXT                replace the text (or caption) of a message you sent
        forward CHAT ID... [--from CHAT] [--delete-source]
                                         forward without the "Forwarded from" header (default from: me)
        inline BOT QUERY [--pick N] [--to CHAT] [--json]
                                         query an inline bot, optionally sending result N
        click CHAT ID BUTTON [--json]    click a message's button by index or text
        --version

      exit codes:
        0  ok
        1  failure
        2  usage error
        3  not logged in
        4  Telegram refused (RPC error)
        5  connection failed
    TEXT

    module_function

    def home
      dir = ENV.fetch("TG_HOME", "")
      dir = ENV.fetch("DOJO_TG_HOME", "") if dir.empty?
      dir = File.join(Dir.home, ".config", "tg") if dir.empty?
      dir
    end

    # Answers the exit status. client_factory makes the connected client from the config; tests replace it.
    def run(argv, client_factory: nil, input: $stdin, out: $stdout, err: $stderr)
      args = argv.dup
      command = args.shift
      if command.nil? || %w[-h --help help].include?(command)
        out.print USAGE
        return command.nil? ? 2 : 0
      end
      if %w[--version -v].include?(command)
        out.puts "tg #{VERSION} (telethon.rb, a port of #{UPSTREAM}, layer #{TL::LAYER})"
        return 0
      end
      begin
        Commands.new(home, client_factory, input, out, err).dispatch(command, args)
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
