# frozen_string_literal: true

module Telethon
  module CLI
    # One run of a command. Holds the streams and the config directory.
    # Individual command groups live in lib/telethon/cli/commands/*.rb as modules mixed in here.
    class Commands
      # The transports TG_CONNECTION names, as Telethon's connection classes.
      CONNECTIONS = %w[tcp_full tcp_abridged tcp_intermediate tcp_obfuscated tcp_obfuscated_intermediate http].freeze

      include AccountCommands
      include ReadingCommands
      include WritingCommands
      include ChatsCommands
      include BotsCommands
      include EmojisCommands

      CODE_PROMPT = "Code (or empty to resend): "

      def initialize(home, client_factory, input, out, err, base_home: nil, account: nil)
        @home = home
        @base_home = base_home || home
        @account = account
        @client_factory = client_factory
        @input = input
        @out = out
        @err = err
      end

      def dispatch(command, args)
        case command
        when "login" then login(args)
        when "logout" then logout(args)
        when "2fa" then two_fa(args)
        when "import-session" then import_session(args)
        when "export-session" then export_session(args)
        when "whoami" then whoami(args)
        when "accounts" then accounts_command(args)
        when "sessions" then sessions_command(args)
        when "profile" then profile_command(args)
        when "chats" then chats_command(args)
        when "info" then info_command(args)
        when "listen" then listen_command(args)
        when "topics" then topics(args)
        when "read" then read_command(args)
        when "search" then search_command(args)
        when "export" then export(args)
        when "download" then download(args)
        when "delete" then delete(args)
        when "send" then send_command(args)
        when "send-batch" then send_batch(args)
        when "reply" then reply_command(args)
        when "pin" then pin_command(args)
        when "unpin" then unpin_command(args)
        when "mark-read" then mark_read_command(args)
        when "react" then react_command(args)
        when "draft" then draft_command(args)
        when "typing" then typing_command(args)
        when "edit" then edit(args)
        when "forward" then forward(args)
        when "members" then members_command(args)
        when "admin" then admin_command(args)
        when "ban" then ban_command(args)
        when "kick" then kick_command(args)
        when "unban" then unban_command(args)
        when "permissions" then permissions_command(args)
        when "admin-log" then admin_log_command(args)
        when "stats" then stats_command(args)
        when "join" then join_command(args)
        when "leave" then leave_command(args)
        when "archive" then archive_command(args)
        when "unarchive" then unarchive_command(args)
        when "delete-chat" then delete_chat_command(args)
        when "profile-photos" then profile_photos_command(args)
        when "inline" then inline_command(args)
        when "click" then click_command(args)
        when "emoji" then emoji_command(args)
        when "call" then call_command(args)
        when "completion" then completion_command(args)
        else raise Failure, "tg: unknown command #{command} (see tg --help)"
        end
      end

      private

      def fail!(message) = raise Failure, message

      def config_path = File.join(@home, "config.json")

      def load_config
        if @account && !File.directory?(@home)
          raise NotLoggedIn, "No saved account is #{@account}: see `tg accounts`, or `tg --account #{@account} login`."
        end

        config = File.exist?(config_path) ? JSON.parse(File.read(config_path, encoding: "UTF-8")) : {}
        config = with_shared_api(config)
        raise NotLoggedIn, "Not set up: run `tg login` first (#{config_path} is missing)." unless config["api_id"]

        config
      end

      # A named account without its own API id/hash borrows the default account's: they belong to the
      # developer app, not to the Telegram account.
      def with_shared_api(config)
        return config if config["api_id"] || @home == @base_home

        base = File.join(@base_home, "config.json")
        return config unless File.exist?(base)

        shared = JSON.parse(File.read(base, encoding: "UTF-8"))
        if shared["api_id"]
          config["api_id"] = shared["api_id"]
          config["api_hash"] = shared["api_hash"]
        end
        config
      end

      def save_config(config)
        PrivateFiles.directory(@home)
        PrivateFiles.write(config_path, JSON.pretty_generate(config))
      end

      def new_client(config)
        return @client_factory.call(config) if @client_factory

        Client.new(Session.new(@home), api_id: config["api_id"].to_i, api_hash: config["api_hash"].to_s,
          connection: env_connection, proxy: env_proxy)
      end

      # TG_CONNECTION picks the transport (Telethon's connection=): tcp_full, tcp_abridged,
      # tcp_intermediate, tcp_obfuscated, tcp_obfuscated_intermediate (the default) or http.
      def env_connection
        name = ENV.fetch("TG_CONNECTION", "").strip
        return nil if name.empty?

        Network::Transport.normalize_connection(name)
      rescue ArgumentError
        fail!("TG_CONNECTION: unknown transport #{name.inspect} (use #{CONNECTIONS.join(", ")})")
      end

      def env_proxy
        proxy = ENV.fetch("TG_PROXY", "")
        return nil if proxy.empty?

        Network::Proxy.parse(proxy)
      rescue ArgumentError => e
        fail!("TG_PROXY: #{e.message}")
      end

      # A connected, logged-in client, or a failure: nothing here may prompt.
      def connected
        client = new_client(load_config)
        raise NotLoggedIn, "The session is not logged in: run `tg login` in an interactive terminal." unless client.session.exists?

        client.connect
        unless client.authorized?
          client.disconnect
          raise NotLoggedIn, "The session is not logged in: run `tg login` in an interactive terminal."
        end
        client
      end

      def with_client
        client = connected
        yield client
      ensure
        client&.disconnect
      end

      def parse(args, usage, positional, spec = {}) = Args.parse(args, usage, positional, spec)

      def parse_for(name, args)
        entry = Table.find(name)
        raise Failure, "unknown table entry #{name}" unless entry

        Args.parse(args, entry[:usage], entry[:positionals], entry[:spec])
      end

      def usage_error(name, message)
        entry = Table.find(name)
        raise UsageError, "#{message}\nusage: tg #{entry[:usage]}"
      end

      def tty? = @input.respond_to?(:tty?) && @input.tty?

      def ask(prompt)
        @out.print prompt
        @out.flush
        line = @input.gets
        fail!("No answer given.") if line.nil?
        line.strip
      end

      def ask_hidden(prompt)
        @out.print prompt
        @out.flush
        line = @input.respond_to?(:noecho) && tty? ? @input.noecho(&:gets) : @input.gets
        @out.puts
        fail!("No answer given.") if line.nil?
        line.strip
      end

      def name_of(entity) = Client.display_name(entity)

      def message_ids(values) = values.map { |v| Args.positive_int(v, "message id") }

      def private_target(directory)
        FileUtils.mkdir_p(directory, mode: 0o700) unless Dir.exist?(directory)
        directory
      end

      def entity_kind(entity)
        return "unknown" unless entity.is_a?(TL::Object)

        case entity.name
        when "user", "userEmpty" then "user"
        when "channel", "channelForbidden" then entity["megagroup"] ? "supergroup" : "channel"
        when "chat", "chatForbidden" then "group"
        else entity.name
        end
      end

      def entity_summary(entity)
        return nil unless entity.is_a?(TL::Object)

        {
          "id" => Client.peer_id(entity),
          "kind" => entity_kind(entity),
          "username" => entity["username"],
          "name" => name_of(entity),
          "first_name" => entity["first_name"],
          "last_name" => entity["last_name"],
          "title" => entity["title"],
          "bot" => entity["bot"] ? true : false,
          "forum" => entity["forum"] ? true : false
        }
      end

      def dialog_summary(d)
        {
          "id" => d.id,
          "kind" => entity_kind(d.entity),
          "name" => d.name,
          "username" => d.entity && d.entity["username"],
          "unread_count" => d.unread_count,
          "pinned" => d.pinned,
          "archived" => d.archived,
          "folder_id" => d.folder_id,
          "date" => d.date && CLI.iso_date(d.date),
          "last_message" => d.message && d.message.raw_text
        }
      end

      def message_summary(m)
        sender = m.sender
        raw = m.raw_text || ""
        { "id" => m.id, "chat_id" => m.chat_id, "date" => CLI.iso_date(m.date), "from_id" => m.sender_id,
          "from_username" => sender && sender["username"], "from_name" => name_of(sender),
          "text" => raw, "html" => RichText.format(raw, m.entities, "html"),
          "entities" => RichText.serialize_entities(m.entities),
          "media" => !m.media.nil?, "file_name" => m.file_name }
      end

      def format_message_line(m, format: "plain")
        sender = name_of(m.sender) || m.sender_id.to_s
        text = RichText.format(m.raw_text.to_s, m.entities, format)
        body = if text.empty?
                 m.file_name ? "<#{m.file_name}>" : "<media>"
               else
                 text.tr("\n", " ")
               end
        "#{m.id}\t#{CLI.iso_date(m.date)}\t#{sender}\t#{body}"
      end

      def tl_to_json(value) = Call.to_json_value(value)

      def call_command(args)
        rest, = parse_for("call", args)
        method_name = rest[0]
        json_text = rest[1] || "{}"
        # Validate method and JSON syntax before connecting so usage errors fail fast with exit 2.
        ctor = TL.schema.named(method_name)
        raise UsageError, "unknown TL method #{method_name.inspect} in layer #{TL::LAYER}" unless ctor && ctor.function

        Call.parse_json_object(json_text)
        with_client do |client|
          request = Call.build_request(method_name, json_text, client)
          result = client.call(request)
          @out.puts JSON.pretty_generate(Call.to_json_value(result))
        end
      end

      def completion_command(args)
        rest, = parse_for("completion", args)
        @out.print Completion.generate(rest[0])
      end
    end
  end
end
