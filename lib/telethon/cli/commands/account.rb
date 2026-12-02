# frozen_string_literal: true

module Telethon
  module CLI
    module AccountCommands
      private

      def login(args)
        _rest, options = parse_for("login", args)
        raise UsageError, "--qr and --bot-token cannot go together" if options["--qr"] && options["--bot-token"]

        config = with_shared_api(File.exist?(config_path) ? JSON.parse(File.read(config_path, encoding: "UTF-8")) : {})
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
        if options["--json"]
          @out.puts JSON.generate("ok" => true, "user" => entity_summary(me), "session_path" => client.session.session_path)
        else
          @out.puts "Logged in as @#{me['username']} (#{me['id']}). Session: #{client.session.session_path}"
        end
      ensure
        client&.disconnect
      end

      def login_with_code(client)
        phone = ask("Phone, international format (+380...): ")
        sent = client.send_code(phone)
        @out.puts "Code sent via #{Client.code_delivery(sent)}."
        code = ask(Commands::CODE_PROMPT)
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
        _rest, opts = parse_for("logout", args)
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
        rest, opts = parse_for("2fa", args)
        action = rest[0]
        usage_error("2fa", "2fa action must be set or remove") unless %w[set remove].include?(action)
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
        rest, opts = parse_for("import-session", args)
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
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "dc_id" => session.dc_id, "entities" => 0, "home" => @home)
          else
            @out.puts "Imported data center #{session.dc_id} from session string into #{@home}."
          end
        else
          file = rest[0] || File.join(@home, "manager.session")
          count = SessionImport.run(file, session)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "dc_id" => session.dc_id, "entities" => count, "home" => @home)
          else
            @out.puts "Imported data center #{session.dc_id} and #{count} entities from #{file} into #{@home}."
          end
        end
      rescue SessionImport::Error => e
        fail!(e.message)
      end

      def export_session(args)
        _rest, opts = parse_for("export-session", args)
        session = Session.new(@home)
        unless session.exists? && session.auth_key
          raise NotLoggedIn, "The session is not logged in: run `tg login` in an interactive terminal."
        end

        @err.puts "WARNING: this session string grants full access to the Telegram account. Keep it secret."
        encoded = StringSession.save(session)
        if opts["--json"]
          @out.puts JSON.generate("session" => encoded)
        else
          @out.puts encoded
        end
      end

      def whoami(args)
        _rest, opts = parse_for("whoami", args)
        with_client do |client|
          me = client.get_me
          if opts["--json"]
            @out.puts JSON.pretty_generate(entity_summary(me))
          else
            @out.puts "@#{me['username']} (#{me['id']}) #{name_of(me)}".rstrip
          end
        end
      end

      # The accounts saved under TG_HOME, read from disk only: the default one and each accounts/NAME.
      def accounts_command(args)
        _rest, opts = parse_for("accounts", args)
        items = []
        items << account_entry("default", @base_home) if File.exist?(File.join(@base_home, "config.json"))
        dir = File.join(@base_home, "accounts")
        if File.directory?(dir)
          Dir.children(dir).sort.each do |name|
            path = File.join(dir, name)
            items << account_entry(name, path) if File.directory?(path) && name.match?(CLI::ACCOUNT_NAME)
          end
        end
        if opts["--json"]
          @out.puts JSON.pretty_generate(items)
        elsif items.empty?
          @out.puts "No accounts yet: run `tg login` (or `tg login --account NAME`)."
        else
          items.each do |item|
            mark = item["current"] ? "*" : " "
            user = item["username"] ? "@#{item['username']}" : "-"
            state = item["logged_in"] ? "logged in" : "not logged in"
            @out.puts "#{mark} #{item['name']}\t#{user}\t#{state}"
          end
        end
      end

      def account_entry(name, dir)
        config_file = File.join(dir, "config.json")
        config = File.exist?(config_file) ? JSON.parse(File.read(config_file, encoding: "UTF-8")) : {}
        current = name == "default" ? @account.nil? : @account == name
        { "name" => name, "username" => config["account"], "logged_in" => signed_in?(dir, config), "current" => current }
      end

      # A session file alone is not a login: tg writes one as soon as it connects. Signing in records the
      # user id in it (and login the username in config.json).
      def signed_in?(dir, config)
        session_file = File.join(dir, "session.json")
        return false unless File.exist?(session_file)

        !JSON.parse(File.read(session_file, encoding: "UTF-8"))["user_id"].nil? || !config["account"].nil?
      end

      def sessions_command(args)
        _rest, opts = parse_for("sessions", args)
        with_client do |client|
          if opts["--terminate"]
            hash = Args.integer(opts["--terminate"], "--terminate")
            unless opts["--yes"]
              fail!("Refusing to terminate a session without a terminal to confirm in; pass --yes.") unless tty?
              fail!("Nothing terminated.") unless ask("Log out session #{hash}? Type yes: ") == "yes"
            end
            client.call(TL.make("account.resetAuthorization", "hash" => hash))
            if opts["--json"]
              @out.puts JSON.generate("ok" => true, "terminated" => hash)
            else
              @out.puts "Terminated session #{hash}."
            end
          else
            res = client.call(TL.make("account.getAuthorizations"))
            auths = res["authorizations"]
            if opts["--json"]
              items = auths.map do |a|
                {
                  "hash" => a["hash"], "current" => a["current"] ? true : false,
                  "device_model" => a["device_model"], "platform" => a["platform"],
                  "app_name" => a["app_name"], "app_version" => a["app_version"],
                  "country" => a["country"], "date_created" => CLI.iso_date(a["date_created"]),
                  "date_active" => CLI.iso_date(a["date_active"])
                }
              end
              @out.puts JSON.pretty_generate(items)
            else
              auths.each do |a|
                mark = a["current"] ? "*" : " "
                @out.puts "#{a['hash']}\t#{mark}\t#{a['app_name']} #{a['app_version']}\t#{a['device_model']}\t#{a['country']}\t#{CLI.iso_date(a['date_active'])}"
              end
            end
          end
        end
      end

      def profile_command(args)
        _rest, opts = parse_for("profile", args)
        photo = opts["--photo"]
        fail!("no such file: #{photo}") if photo && !File.file?(photo)

        changing_profile = opts.key?("--first-name") || opts.key?("--last-name") || opts.key?("--bio")
        changing = changing_profile || opts.key?("--username") || !photo.nil?

        with_client do |client|
          unless changing
            full = client.call(TL.make("users.getFullUser", "id" => TL.make("inputUserSelf")))
            me = full["users"][0] || client.get_me
            bio = full["full_user"]["about"]
            summary = entity_summary(me).merge("bio" => bio)
            if opts["--json"]
              @out.puts JSON.pretty_generate(summary)
            else
              @out.puts "name: #{summary['name']}"
              @out.puts "username: @#{summary['username']}" if summary["username"]
              @out.puts "bio: #{bio}" if bio && !bio.empty?
            end
            return
          end

          updated = []
          if changing_profile
            client.call(TL.make("account.updateProfile", "first_name" => opts["--first-name"],
                                                         "last_name" => opts["--last-name"],
                                                         "about" => opts["--bio"]))
            updated << "first_name" if opts.key?("--first-name")
            updated << "last_name" if opts.key?("--last-name")
            updated << "bio" if opts.key?("--bio")
          end
          if opts.key?("--username")
            client.call(TL.make("account.updateUsername", "username" => opts["--username"].delete_prefix("@")))
            updated << "username"
          end
          if photo
            uploaded = client.upload_file(photo)
            client.call(TL.make("photos.uploadProfilePhoto", "file" => uploaded))
            updated << "photo"
          end
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "updated" => updated)
          else
            @out.puts "Profile updated (#{updated.join(', ')})."
          end
        end
      end
    end
  end
end
