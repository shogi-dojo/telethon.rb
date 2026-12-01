# frozen_string_literal: true

module Telethon
  module CLI
    # One run of a command. Holds the streams and the config directory.
    class Commands
      CODE_PROMPT = "Code (or empty to resend): "

      def initialize(home, client_factory, input, out, err)
        @home = home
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
        when "topics" then topics(args)
        when "read" then read_command(args)
        when "search" then search_command(args)
        when "export" then export(args)
        when "download" then download(args)
        when "delete" then delete(args)
        when "send" then send_command(args)
        when "edit" then edit(args)
        when "forward" then forward(args)
        when "inline" then inline_command(args)
        when "click" then click_command(args)
        else raise Failure, "tg: unknown command #{command} (see tg --help)"
        end
      end

      private

      def fail!(message)
        raise Failure, message
      end

      def config_path
        File.join(@home, "config.json")
      end

      def load_config
        raise NotLoggedIn, "Not set up: run `tg login` first (#{config_path} is missing)." unless File.exist?(config_path)

        JSON.parse(File.read(config_path, encoding: "UTF-8"))
      end

      def save_config(config)
        PrivateFiles.directory(@home)
        PrivateFiles.write(config_path, JSON.pretty_generate(config))
      end

      def new_client(config)
        return @client_factory.call(config) if @client_factory

        proxy = ENV.fetch("TG_PROXY", "")
        proxy = nil if proxy.empty?
        begin
          Client.new(Session.new(@home), api_id: config["api_id"].to_i, api_hash: config["api_hash"].to_s, proxy: proxy)
        rescue ArgumentError => e
          fail!("TG_PROXY: #{e.message}")
        end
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

      def parse(args, usage, positional, spec = {})
        Args.parse(args, usage, positional, spec)
      end
      def tty?
        @input.respond_to?(:tty?) && @input.tty?
      end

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

      def name_of(entity)
        Client.display_name(entity)
      end

      # ---- login ----

      def login(args)
        _rest, options = parse(args, "login [--qr | --bot-token]", [], "--qr" => :flag, "--bot-token" => :flag)
        raise UsageError, "--qr and --bot-token cannot go together" if options["--qr"] && options["--bot-token"]

        config = File.exist?(config_path) ? JSON.parse(File.read(config_path, encoding: "UTF-8")) : {}
        if options["--bot-token"]
          token = ENV.fetch("TG_BOT_TOKEN", "").strip
          if token.empty?
            token = tty? ? ask_hidden("Bot token (hidden): ") : @input.gets.to_s.strip
          end
          fail!("No bot token provided (set TG_BOT_TOKEN or pass it on stdin).") if token.empty?
          unless config["api_id"]
            if !ENV.fetch("TG_API_ID", "").empty? && !ENV.fetch("TG_API_HASH", "").empty?
              config["api_id"] = Integer(ENV.fetch("TG_API_ID"), 10)
              config["api_hash"] = ENV.fetch("TG_API_HASH")
              save_config(config)
            else
              fail!("login needs an interactive terminal to enter API id/hash (or set TG_API_ID and TG_API_HASH).") unless tty?
              @out.puts "API id and hash come from https://my.telegram.org, logged in as the account."
              config["api_id"] = Integer(ask("API id: "), 10)
              config["api_hash"] = ask_hidden("API hash (hidden): ")
              save_config(config)
            end
          end
          PrivateFiles.directory(@home)
          client = new_client(config)
          client.connect
          client.sign_in(bot_token: token) unless client.session.exists? && client.authorized?
        else
          fail!("login needs an interactive terminal: ssh -t ...") unless tty?
          unless config["api_id"]
            @out.puts "API id and hash come from https://my.telegram.org, logged in as the account."
            config["api_id"] = Integer(ask("API id: "), 10)
            config["api_hash"] = ask_hidden("API hash (hidden): ")
            save_config(config)
          end
          PrivateFiles.directory(@home)
          client = new_client(config)
          client.connect
          unless client.session.exists? && client.authorized?
            options["--qr"] ? login_with_qr(client) : login_with_code(client)
          end
        end
        me = client.get_me
        config["account"] = me["username"]
        save_config(config)
        @out.puts "Logged in as @#{me['username']} (#{me['id']}). Session: #{client.session.session_path}"
      ensure
        client&.disconnect
      end

      def login_with_code(client)
        phone = ask("Phone, international format (+380...): ")
        sent = client.send_code(phone)
        @out.puts "Code sent via #{Client.code_delivery(sent)}."
        code = ask(CODE_PROMPT)
        if code.empty?
          sent = client.resend_code(phone, sent["phone_code_hash"])
          @out.puts "Resent via #{Client.code_delivery(sent)}."
          code = ask("Code: ")
        end
        begin
          client.sign_in(phone, code, sent["phone_code_hash"])
        rescue RPCError => e
          raise unless e.name == "SESSION_PASSWORD_NEEDED"

          client.check_password(ask_hidden("2FA password (hidden): "))
        end
      end

      def login_with_qr(client)
        qr = client.qr_login
        loop do
          @out.print QR.new(qr.url).to_terminal
          @out.puts "Scan with the account's phone: Settings > Devices > Link Desktop Device. Waiting 60s..."
          begin
            return if qr.wait(60)
          rescue RPCError => e
            raise unless e.name == "SESSION_PASSWORD_NEEDED"

            client.check_password(ask_hidden("2FA password (hidden): "))
            return
          end
          qr.recreate
        end
      end

      def logout(args)
        _rest, opts = parse(args, "logout [--json]", [], "--json" => :flag)
        with_client do |client|
          fail!("Log out failed.") unless client.log_out
          if opts["--json"]
            @out.puts JSON.generate("ok" => true)
          else
            @out.puts "Logged out."
          end
        end
      end

      def two_fa(args)
        rest, opts = parse(args, "2fa set|remove [--hint HINT] [--email EMAIL] [--json]", ["ACTION"],
                           "--hint" => :value, "--email" => :value, "--json" => :flag)
        action = rest[0]
        unless %w[set remove].include?(action)
          raise UsageError, "2fa action must be set or remove\nusage: tg 2fa set|remove [--hint HINT] [--email EMAIL] [--json]"
        end
        fail!("2fa needs an interactive terminal: ssh -t ...") unless tty?

        with_client do |client|
          if action == "set"
            pwd = client.call(TL.make("account.getPassword"))
            current = pwd["has_password"] ? ask_hidden("Current 2FA password (hidden): ") : nil
            new_pw = ask_hidden("New 2FA password (hidden): ")
            fail!("New password cannot be empty.") if new_pw.empty?
            confirm = ask_hidden("Confirm new 2FA password (hidden): ")
            fail!("Passwords do not match.") unless new_pw == confirm
            email = opts["--email"]
            cb = email ? ->(len) { ask("Email verification code (#{len} digits): ") } : nil
            client.edit_2fa(current_password: current, new_password: new_pw, hint: opts["--hint"] || "",
                            email: email, email_code_callback: cb)
            if opts["--json"]
              @out.puts JSON.generate("ok" => true, "action" => "set")
            else
              @out.puts "2FA password updated."
            end
          else
            current = ask_hidden("Current 2FA password (hidden): ")
            fail!("Current password cannot be empty.") if current.empty?
            client.edit_2fa(current_password: current)
            if opts["--json"]
              @out.puts JSON.generate("ok" => true, "action" => "remove")
            else
              @out.puts "2FA password removed."
            end
          end
        end
      end

      def import_session(args)
        rest, opts = parse(args, "import-session [FILE | --string]", [], "--string" => :flag)
        session = Session.new(@home)
        fail!("#{session.session_path} exists already; remove it to import again.") if session.exists?

        if opts["--string"]
          unless rest.empty?
            raise UsageError, "do not pass the session string as an argument; pass it via TG_SESSION_STRING or stdin"
          end

          str = ENV.fetch("TG_SESSION_STRING", "").strip
          if str.empty?
            str = tty? ? ask_hidden("Session string (hidden): ") : @input.gets.to_s.strip
          end
          fail!("No session string provided (set TG_SESSION_STRING or pass it on stdin).") if str.empty?

          imported = begin
                       StringSession.new(str)
                     rescue ArgumentError => e
                       fail!(e.message)
                     end
          fail!("Session string has no auth key.") unless imported.auth_key

          session.set_dc(imported.dc_id, imported.address, imported.port)
          session.auth_key = imported.auth_key
          session.save
          @out.puts "Imported data center #{session.dc_id} from session string into #{@home}."
        else
          file = rest[0] || File.join(@home, "manager.session")
          count = SessionImport.run(file, session)
          @out.puts "Imported data center #{session.dc_id} and #{count} entities from #{file} into #{@home}."
        end
      rescue SessionImport::Error => e
        fail!(e.message)
      end

      def export_session(args)
        parse(args, "export-session", [])
        session = Session.new(@home)
        unless session.exists? && session.auth_key
          raise NotLoggedIn, "The session is not logged in: run `tg login` in an interactive terminal."
        end

        @err.puts "WARNING: this session string grants full access to the Telegram account. Keep it secret."
        @out.puts StringSession.save(session)
      end

      def whoami(args)
        parse(args, "whoami", [])
        with_client do |client|
          me = client.get_me
          @out.puts "@#{me['username']} (#{me['id']}) #{name_of(me)}".rstrip
        end
      end

      def topics(args)
        rest, = parse(args, "topics CHAT", ["CHAT"])
        with_client do |client|
          chat = client.get_entity(rest[0])
          client.forum_topics(chat).each { |topic| @out.puts "#{topic['id']}\t#{topic['title']}" }
        end
      end

      def read_command(args)
        rest, opts = parse(args, "read CHAT [--limit N] [--topic ID] [--json]", ["CHAT"],
                           "--limit" => :value, "--topic" => :value, "--json" => :flag)
        limit = Args.positive_int(opts["--limit"] || "20", "--limit")
        topic = opts["--topic"] && Args.integer(opts["--topic"], "--topic")
        with_client do |client|
          chat = client.get_entity(rest[0])
          messages = []
          client.iter_messages(chat, limit: limit, reply_to: topic) { |m| messages << m unless m.service? }
          messages.reverse!
          if opts["--json"]
            @out.puts JSON.pretty_generate(messages.map { |m| message_summary(m) })
          else
            messages.each { |m| @out.puts format_message_line(m) }
          end
        end
      end

      def search_command(args)
        rest, opts = parse(args, "search [CHAT] QUERY [--from USER] [--filter KIND] [--limit N] [--json]", [],
                           "--from" => :value, "--filter" => :value, "--limit" => :value, "--json" => :flag)
        if rest.empty? && opts["--filter"].nil? && opts["--from"].nil?
          raise UsageError, "missing QUERY\nusage: tg search [CHAT] QUERY [--from USER] [--filter KIND] [--limit N] [--json]"
        end
        limit = Args.positive_int(opts["--limit"] || "20", "--limit")
        chat_ref, query = if rest.size >= 2
                            [rest[0], rest[1..].join(" ")]
                          else
                            [nil, rest[0]]
                          end
        with_client do |client|
          chat = chat_ref ? client.get_entity(chat_ref) : nil
          from_user = opts["--from"] ? client.get_entity(opts["--from"]) : nil
          messages = []
          client.iter_messages(chat, limit: limit, search: query, filter: opts["--filter"],
                                     from_user: from_user) { |m| messages << m unless m.service? }
          if opts["--json"]
            @out.puts JSON.pretty_generate(messages.map { |m| message_summary(m) })
          else
            messages.each { |m| @out.puts format_message_line(m) }
          end
        end
      end

      def message_summary(m)
        sender = m.sender
        { "id" => m.id, "chat_id" => m.chat_id, "date" => CLI.iso_date(m.date), "from_id" => m.sender_id,
          "from_username" => sender && sender["username"], "from_name" => name_of(sender),
          "text" => m.raw_text || "", "media" => !m.media.nil?, "file_name" => m.file_name }
      end

      def format_message_line(m)
        sender = name_of(m.sender) || m.sender_id.to_s
        text = m.raw_text.to_s
        body = text.empty? ? (m.file_name ? "<#{m.file_name}>" : "<media>") : text.tr("\n", " ")
        "#{m.id}\t#{CLI.iso_date(m.date)}\t#{sender}\t#{body}"
      end

      def export(args)
        rest, opts = parse(args, "export CHAT [--topic ID] [--limit N | --all] [--before ID] [--out FILE]", ["CHAT"],
                           "--topic" => :value, "--limit" => :value, "--all" => :flag, "--before" => :value,
                           "--out" => :value)
        raise UsageError, "--limit and --all cannot go together" if opts["--limit"] && opts["--all"]

        options = { topic: opts["--topic"] && Args.integer(opts["--topic"], "--topic"),
                    limit: opts["--all"] ? nil : Args.positive_int(opts["--limit"] || "100", "--limit"),
                    before: opts["--before"] ? Args.positive_int(opts["--before"], "--before") : 0,
                    out: opts["--out"] }
        with_client do |client|
          chat = client.get_entity(rest[0])
          messages = []
          last_id = nil
          fetched = 0
          client.iter_messages(chat, limit: options[:limit], reply_to: options[:topic], offset_id: options[:before]) do |m|
            sender = m.sender
            last_id = m.id
            fetched += 1
            @err.puts "Read #{fetched} messages, oldest id so far: #{last_id}" if (fetched % 1000).zero?
            next if m.service? # joins, pins, topic edits

            topic = CLI.message_topic(chat, m.raw, options[:topic])
            messages << {
              "id" => m.id, "date" => CLI.iso_date(m.date), "from_id" => m.sender_id,
              "from_username" => sender && sender["username"], "from_name" => name_of(sender),
              "text" => m.raw_text || "", "media" => !m.media.nil?, "file_name" => m.file_name,
              "topic_id" => topic, "link" => CLI.link_for(chat, topic, m.id)
            }
          end
          export = { "chat_id" => Client.peer_id(chat), "chat_title" => chat["title"], "topic_id" => options[:topic],
                     "messages" => messages, "next_before" => last_id, "fetched" => fetched,
                     "complete" => options[:limit].nil? || fetched < options[:limit] }
          payload = JSON.pretty_generate(export)
          if options[:out]
            PrivateFiles.write(options[:out], payload)
            @err.puts "#{messages.size} messages -> #{options[:out]}"
          else
            @out.puts payload
          end
        end
      end

      def message_ids(values)
        values.map { |v| Args.positive_int(v, "message id") }
      end

      def download(args)
        rest, opts = parse(args, "download CHAT ID... [--out DIR]", %w[CHAT ID], "--out" => :value)
        options = { out: opts["--out"] || "." }
        ids = message_ids(rest[1..])
        saved = 0
        with_client do |client|
          chat = client.get_entity(rest[0])
          target = private_target(options[:out])
          found = client.get_messages(chat, ids)
          ids.each_with_index do |id, i|
            message = found[i]
            unless message && message.media
              @err.puts "#{id}\t#{message ? 'no media' : 'no such message'}"
              next
            end
            path = client.download_media(message.raw, target)
            unless path
              @err.puts "#{id}\tno media"
              next
            end
            saved += 1
            @out.puts "#{id}\t#{path}"
          end
        end
        fail!("Nothing downloaded.") if saved.zero?
      end

      def private_target(directory)
        FileUtils.mkdir_p(directory, mode: 0o700) unless Dir.exist?(directory)
        directory
      end

      def delete(args)
        rest, opts = parse(args, "delete CHAT ID... [--yes]", %w[CHAT ID], "--yes" => :flag)
        options = { yes: opts["--yes"] }
        ids = rest[1..].map { |v| Args.integer(v, "message id") }
        with_client do |client|
          chat = client.get_entity(rest[0])
          found = client.get_messages(chat, ids).compact
          fail!("None of those messages exist.") if found.empty?
          found.each do |message|
            text = message.raw_text.to_s
            preview = (text.empty? ? "<media>" : text).tr("\n", " ")[0, 80]
            @out.puts "#{message.id}\t#{name_of(message.sender)}\t#{preview}"
          end
          unless options[:yes]
            fail!("Refusing to delete without a terminal to confirm in; pass --yes to skip the prompt.") unless tty?
            answer = ask("Delete these #{found.size} messages for everyone? Type yes: ")
            fail!("Nothing deleted.") unless answer == "yes"
          end
          client.delete_messages(chat, found.map(&:id), revoke: true)
          @out.puts "Deleted #{found.size} messages."
        end
      end

      def send_command(args)
        rest, opts = parse(args, "send CHAT TEXT [--topic ID] [--file PATH]...", %w[CHAT TEXT],
                           "--topic" => :value, "--file" => :list)
        options = { topic: opts["--topic"] && Args.integer(opts["--topic"], "--topic") }
        files = opts["--file"] || []
        files.each { |path| fail!("no such file: #{path}") unless File.file?(path) }
        with_client do |client|
          chat = client.get_entity(rest[0])
          if files.empty?
            @out.puts "Sent message #{client.send_message(chat, rest[1], reply_to: options[:topic])&.id}."
          else
            # One file goes as one message, several as albums, as Telethon sends a file and a list.
            sent = client.send_file(chat, files.size == 1 ? files[0] : files, caption: rest[1],
                                          reply_to: options[:topic], force_document: true)
            sent = [sent] unless sent.is_a?(Array)
            @out.puts "Sent message #{sent.map { |m| m&.id }.join(', ')}."
          end
        end
      end

      def edit(args)
        rest, = parse(args, "edit CHAT ID TEXT", %w[CHAT ID TEXT])
        id = Args.positive_int(rest[1], "message id")
        with_client do |client|
          edited = client.edit_message(client.get_entity(rest[0]), id, rest[2])
          @out.puts "Edited message #{edited ? edited.id : id}."
        end
      end

      def forward(args)
        rest, opts = parse(args, "forward CHAT ID... [--from CHAT] [--delete-source]", %w[CHAT ID],
                           "--from" => :value, "--delete-source" => :flag)
        options = { from: opts["--from"] || "me", delete_source: opts["--delete-source"] }
        ids = message_ids(rest[1..])
        with_client do |client|
          source = client.get_entity(options[:from])
          target = client.get_entity(rest[0])
          sent = client.forward_messages(target, ids, source, drop_author: true)
          @out.puts "Forwarded as message #{sent.map { |m| m&.id }.join(', ')}."
          if options[:delete_source]
            client.delete_messages(source, ids)
            @out.puts "Deleted #{ids.size} source messages."
          end
        end
      end

      def inline_command(args)
        rest, opts = parse(args, "inline BOT QUERY [--pick N] [--to CHAT] [--json]", %w[BOT QUERY],
                           "--pick" => :value, "--to" => :value, "--json" => :flag)
        bot_ref = rest[0]
        query = rest[1..].join(" ")
        pick = opts["--pick"] && Args.integer(opts["--pick"], "--pick")
        raise UsageError, "--pick must be >= 0" if pick && pick.negative?

        with_client do |client|
          target = opts["--to"] ? client.get_entity(opts["--to"]) : nil
          results = client.inline_query(bot_ref, query, entity: target)
          if pick
            chosen = results[pick]
            fail!("No inline result at index #{pick} (#{results.size} available).") unless chosen
            dest = target || client.get_entity("me")
            sent = chosen.click(dest)
            if opts["--json"]
              @out.puts JSON.generate("id" => sent&.id, "query_id" => results.query_id, "result_id" => chosen.result["id"])
            else
              @out.puts "Sent message #{sent&.id}."
            end
          elsif opts["--json"]
            items = []
            results.each_with_index do |r, i|
              items << { "index" => i, "id" => r.result["id"], "type" => r.type,
                         "title" => r.title, "description" => r.description, "url" => r.url }
            end
            @out.puts JSON.pretty_generate(items)
          else
            results.each_with_index do |r, i|
              @out.puts "#{i}\t#{r.type}\t#{r.title}\t#{r.description}".rstrip
            end
          end
        end
      end

      def click_command(args)
        rest, opts = parse(args, "click CHAT ID BUTTON [--json]", %w[CHAT ID BUTTON], "--json" => :flag)
        msg_id = Args.positive_int(rest[1], "message id")
        button_spec = rest[2..].join(" ")
        with_client do |client|
          chat = client.get_entity(rest[0])
          msg = client.get_messages(chat, ids: msg_id)
          fail!("Message #{msg_id} not found.") unless msg
          fail!("Message #{msg_id} has no buttons.") if msg.button_count.zero?

          begin
            result = if button_spec.match?(/\A\d+\z/)
                       msg.click(button_spec.to_i)
                     else
                       buttons = msg.get_buttons || []
                       found = buttons.flatten.any? { |b| b.text == button_spec }
                       fail!("No button with text #{button_spec.inspect}.") unless found
                       msg.click(text: button_spec)
                     end
          rescue IndexError => e
            fail!(e.message)
          end

          if opts["--json"]
            payload = if result.is_a?(TL::Object)
                        { "ok" => true, "message" => result["message"], "url" => result["url"],
                          "alert" => result["alert"] ? true : false }
                      elsif result.is_a?(Message)
                        { "ok" => true, "sent_id" => result.id }
                      elsif result.is_a?(String)
                        { "ok" => true, "url" => result }
                      else
                        { "ok" => true }
                      end
            @out.puts JSON.generate(payload)
          elsif result.is_a?(TL::Object)
            @out.puts result["message"] || result["url"] || "Clicked."
          elsif result.is_a?(Message)
            @out.puts "Sent message #{result.id}."
          elsif result.is_a?(String)
            @out.puts result
          else
            @out.puts "Clicked."
          end
        end
      end
    end
  end
end
