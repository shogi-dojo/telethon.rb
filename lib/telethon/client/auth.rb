# frozen_string_literal: true

module Telethon
  class Client
    # Where Telegram sent a login code, in words, by auth.SentCodeType. It is rarely an SMS.
    CODE_DELIVERY = {
      "auth.sentCodeTypeApp" => 'the "Telegram" service chat on a device already logged into the account',
      "auth.sentCodeTypeSms" => "SMS",
      "auth.sentCodeTypeCall" => "a phone call",
      "auth.sentCodeTypeFlashCall" => "a missed call (the code is the last digits of the number)",
      "auth.sentCodeTypeEmailCode" => "the account's login email",
      "auth.sentCodeTypeFragmentSms" => "an SMS through Fragment",
      "auth.sentCodeTypeFirebaseSms" => "SMS"
    }.freeze

    # The tg://login URL of a QR login token: base64url without padding. Not with the base64 library,
    # which is no default gem since Ruby 3.4.
    def self.login_url(token)
      "tg://login?token=#{[token].pack("m0").tr("+/", "-_").delete("=")}"
    end

    def self.code_delivery(sent_code)
      type = sent_code["type"]
      CODE_DELIVERY.fetch(type.name, type.name)
    end

    # Starts the client: connects and logs in interactively (phone + code + optional 2FA, or bot_token)
    # if the session is not yet authorized. Answers self.
    def start(phone = :default, password = :default, bot_token: nil, force_sms: false,
              code_callback: nil, first_name: "New User", last_name: "", max_attempts: 3)
      _ = [force_sms, first_name, last_name]
      if phone == :default
        phone = bot_token ? nil : default_phone_prompt
      end
      password = default_password_prompt if password == :default
      code_proc = code_callback || default_code_prompt
      raise ArgumentError, "code_callback must respond to call" unless code_proc.is_a?(Proc)

      phone_proc = phone.is_a?(Proc) ? phone : nil
      phone_str = phone.is_a?(Proc) || phone.nil? ? nil : phone.to_s
      password_proc = password.is_a?(Proc) ? password : nil
      password_str = password.is_a?(Proc) || password.nil? || password == false ? nil : password.to_s

      raise ArgumentError, "No phone number or bot token provided." if phone_proc.nil? && phone_str.nil? && bot_token.nil?
      if (!phone_proc.nil? || !phone_str.nil?) && !bot_token.nil?
        raise ArgumentError, "Both a phone and a bot token provided, must only provide one of either"
      end

      connect unless connected?
      return self if authorized?

      if bot_token.nil? && phone_proc
        value = phone_proc.call.to_s.strip
        if value.include?(":")
          bot_token = value
        else
          phone_str = value
        end
      elsif bot_token.nil? && phone_str && phone_str.include?(":")
        bot_token = phone_str
        phone_str = nil
      end

      if bot_token
        sign_in(bot_token: bot_token)
        return self
      end

      sent = send_code(phone_str)
      two_step = false
      attempts = 0
      while attempts < max_attempts
        code = code_proc.call.to_s.strip
        if code.empty?
          attempts += 1
          next
        end
        begin
          sign_in(phone_str, code, sent["phone_code_hash"])
          break
        rescue SessionPasswordNeededError
          two_step = true
          break
        rescue PhoneCodeEmptyError, PhoneCodeExpiredError, PhoneCodeHashEmptyError, PhoneCodeInvalidError
          attempts += 1
        end
      end
      raise Error, "#{max_attempts} consecutive sign-in attempts failed" if !two_step && attempts >= max_attempts

      if two_step
        if password_proc
          pw_attempts = 0
          loop do
            begin
              check_password(password_proc.call.to_s)
              break
            rescue PasswordHashInvalidError => e
              pw_attempts += 1
              raise e if pw_attempts >= max_attempts
            end
          end
        elsif password_str && !password_str.empty?
          check_password(password_str)
        else
          raise ArgumentError, "Two-step verification is enabled for this account; provide password"
        end
      end

      self
    end

    # Answers auth.sentCode; phone_code_hash is in it.
    def send_code(phone, force_sms: false)
      _ = force_sms
      call(TL.make("auth.sendCode", "phone_number" => phone, "api_id" => @api_id, "api_hash" => @api_hash,
                                    "settings" => TL.make("codeSettings")))
    end

    def resend_code(phone, phone_code_hash)
      call(TL.make("auth.resendCode", "phone_number" => phone, "phone_code_hash" => phone_code_hash))
    end

    # Signs in as a user (phone, code, phone_code_hash; or password: for 2FA) or as a bot (bot_token:).
    # Keeps positional sign_in(phone, code, phone_code_hash) working.
    def sign_in(phone = nil, code = nil, phone_code_hash = nil, password: nil, bot_token: nil)
      if bot_token
        return logged_in(call(TL.make("auth.importBotAuthorization", "flags" => 0, "api_id" => @api_id,
                                                                     "api_hash" => @api_hash,
                                                                     "bot_auth_token" => bot_token)))
      end
      return check_password(password) if password

      raise ArgumentError, "provide phone, code and phone_code_hash, or bot_token:, or password:" if phone.nil? || code.nil? || phone_code_hash.nil?

      logged_in(call(TL.make("auth.signIn", "phone_number" => phone, "phone_code_hash" => phone_code_hash,
                                            "phone_code" => code.to_s)))
    end

    def check_password(password)
      srp = compute_password_check(password)
      logged_in(call(TL.make("auth.checkPassword", "password" => srp)))
    end

    # Computes an inputCheckPasswordSRP for the account's current 2FA password (used by check_password
    # and password-protected bot callback buttons).
    def compute_password_check(password)
      info = call(TL.make("account.getPassword"))
      algo = info["current_algo"]
      raise Error, "the account has no 2FA password" unless algo

      rand_a = @random_source ? random_bytes(Crypto::SRP::SIZE) : nil
      a, m1 = Crypto::SRP.compute(salt1: algo["salt1"], salt2: algo["salt2"], g: algo["g"], p: algo["p"],
                                  srp_b: info["srp_B"], password: password, random_a: rand_a)
      TL.make("inputCheckPasswordSRP", "srp_id" => info["srp_id"], "A" => a, "M1" => m1)
    end

    # Starts a QR login: show qr.url as a QR code, then qr.wait.
    def qr_login(except_ids = nil, ignored_ids: nil)
      ids = except_ids || ignored_ids || []
      QRLogin.new(self, ids).recreate
    end

    # Logs out of Telegram (auth.logOut), disconnects, and removes the session files.
    def log_out
      call(TL.make("auth.logOut"))
      @updates_started = false
      disconnect
      @session.delete
      true
    rescue RPCError
      false
    end

    # Sets, changes, or removes the account's 2FA password (account.updatePasswordSettings).
    # Accepts positional or keyword current_password / new_password, as Telethon's edit_2fa does.
    def edit_2fa(current = nil, replacement = nil, current_password: nil, new_password: nil,
                 hint: "", email: nil, email_code_callback: nil)
      current_password = current if current_password.nil?
      new_password = replacement if new_password.nil?
      return false if new_password.nil? && current_password.nil?
      raise ArgumentError, "email present without email_code_callback" if email && email_code_callback.nil?

      pwd = call(TL.make("account.getPassword"))
      orig_algo = pwd["new_algo"]
      new_fields = orig_algo.fields.dup
      new_fields["salt1"] = orig_algo["salt1"] + random_bytes(32)
      new_algo = TL.make(orig_algo.name, new_fields)
      current_password = nil if !pwd["has_password"] && current_password

      password = if current_password
                   algo = pwd["current_algo"]
                   rand_a = @random_source ? random_bytes(Crypto::SRP::SIZE) : nil
                   a, m1 = Crypto::SRP.compute(salt1: algo["salt1"], salt2: algo["salt2"], g: algo["g"], p: algo["p"],
                                               srp_b: pwd["srp_B"], password: current_password, random_a: rand_a)
                   TL.make("inputCheckPasswordSRP", "srp_id" => pwd["srp_id"], "A" => a, "M1" => m1)
                 else
                   TL.make("inputCheckPasswordEmpty")
                 end

      new_hash = if new_password && !new_password.empty?
                   Crypto::SRP.compute_digest(salt1: new_algo["salt1"], salt2: new_algo["salt2"],
                                              g: new_algo["g"], p: new_algo["p"], password: new_password)
                 else
                   "".b
                 end

      settings = TL.make("account.passwordInputSettings",
                         "new_algo" => new_algo, "new_password_hash" => new_hash,
                         "hint" => hint, "email" => email)
      begin
        call(TL.make("account.updatePasswordSettings", "password" => password, "new_settings" => settings))
      rescue EmailUnconfirmedError => e
        cb = email_code_callback
        code = cb.call(e.code_length).to_s
        call(TL.make("account.confirmPasswordEmail", "code" => code))
      end
      true
    end

    # The logged-in user. Remembers its id in the session when it did not have it (an imported
    # Telethon session does not), as Telethon keeps its own: Message#out? and events need it.
    def get_me(input_peer: false)
      user = call(TL.make("users.getUsers", "id" => [TL.make("inputUserSelf")]))[0]
      if user && user.is?("user")
        bot = user["bot"] ? true : false
        if @session.user_id != user["id"] || @session.bot != bot
          @session.user_id = user["id"]
          @session.bot = bot
          @session.save
        end
      end
      return TL.make("inputPeerUser", "user_id" => user["id"], "access_hash" => user["access_hash"]) if input_peer && user

      user
    end

    # Whether the account is a bot, from the session, else asked once with get_me.
    def is_bot
      get_me if @session.bot.nil?
      @session.bot ? true : false
    end

    def bot?
      is_bot
    end

    # An auth.authorization, as signIn, checkPassword and a QR login answer: remembers the user.
    def logged_in(authorization)
      if authorization.is?("auth.authorizationSignUpRequired")
        raise Error, "this phone number has no Telegram account"
      end

      user = authorization["user"]
      @session.user_id = user["id"]
      @session.bot = user["bot"] ? true : false
      @session.save
      user
    end

    # Telethon's QRLogin: the token to show, and the wait for another device to accept it.
    class QRLogin
      attr_reader :response

      def initialize(client, except_ids)
        @client = client
        @except_ids = except_ids
        @response = nil
      end

      def recreate
        @response = @client.call(export_request)
        self
      end

      def token
        @response && @response["token"]
      end

      def url
        Client.login_url(@response["token"])
      end

      def expires
        @response["expires"]
      end

      # Waits up to timeout seconds for the token to be accepted. Answers the user, or nil on timeout.
      # Raises RPCError SESSION_PASSWORD_NEEDED for an account with 2FA.
      def wait(timeout)
        deadline = Time.now.to_f + timeout
        loop do
          left = deadline - Time.now.to_f
          return nil if left <= 0

          break if @client.poll_updates([left, 1.0].min).any? { |update| login_token?(update) }
        end
        finish(@client.call(export_request))
      end

      private

      def export_request
        TL.make("auth.exportLoginToken", "api_id" => @client.api_id, "api_hash" => @client.api_hash,
                                         "except_ids" => @except_ids)
      end

      def finish(answer)
        if answer.is?("auth.loginTokenMigrateTo")
          @client.switch_dc(answer["dc_id"])
          answer = @client.call(TL.make("auth.importLoginToken", "token" => answer["token"]))
        end
        raise Error, "unexpected answer to a QR login: #{answer.name}" unless answer.is?("auth.loginTokenSuccess")

        @client.logged_in(answer["authorization"])
      end

      def login_token?(update)
        return false unless update.is_a?(TL::Object)
        return true if update.is?("updateLoginToken")
        return login_token?(update["update"]) if update.is?("updateShort")

        update.is?("updates") && update["updates"].any? { |u| login_token?(u) }
      end
    end
  end
end

module Telethon
  class Client
    # Creates the account for a phone number that has none (auth.authorizationSignUpRequired), which
    # only the test data centers' numbers are expected to need here.
    def sign_up(phone, phone_code_hash, first_name, last_name = "")
      logged_in(call(TL.make("auth.signUp", "phone_number" => phone, "phone_code_hash" => phone_code_hash,
                                            "first_name" => first_name, "last_name" => last_name)))
    end

    private

    def default_phone_prompt
      lambda do
        $stdout.print "Please enter your phone (or bot token): "
        $stdout.flush
        $stdin.gets.to_s.strip
      end
    end

    def default_code_prompt
      lambda do
        $stdout.print "Please enter the code you received: "
        $stdout.flush
        $stdin.gets.to_s.strip
      end
    end

    def default_password_prompt
      lambda do
        $stdout.print "Please enter your password: "
        $stdout.flush
        line = $stdin.respond_to?(:noecho) && $stdin.tty? ? $stdin.noecho(&:gets) : $stdin.gets
        $stdout.puts
        line.to_s.strip
      end
    end
  end
end
