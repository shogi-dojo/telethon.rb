# frozen_string_literal: true

module Telethon
  # A Telegram user client, after Telethon's TelegramClient. Connects to the session's data center
  # (creating an auth key the first time), follows *_MIGRATE errors to the account's home DC, sleeps
  # through short FLOOD_WAITs, and opens extra connections to other DCs for files kept there.
  class Client
    FLOOD_SLEEP_THRESHOLD = 60
    MIGRATING = %w[PHONE_MIGRATE NETWORK_MIGRATE USER_MIGRATE].freeze

    attr_reader :session, :api_id, :api_hash
    attr_accessor :flood_sleep_threshold, :on_flood_wait
    # A Proc that answers count random bytes, for tests that need the same ids every run.
    attr_writer :random_source

    # parse_mode: how send_message and edit_message read text, and how Message#text writes it:
    # "markdown" (Telethon's default), "html", or nil for plain text.
    # catch_up: on the first update loop, fetch what was missed since the state saved last time
    # (Telethon's catch_up), instead of starting from now.
    def initialize(session, api_id:, api_hash:, device_model: nil, system_version: nil, app_version: VERSION,
                   lang_code: "en", catch_up: false, parse_mode: "markdown")
      @session = session
      @api_id = api_id
      @api_hash = api_hash
      @device_model = device_model || default_device_model
      @system_version = system_version || "1.0"
      @app_version = app_version
      @lang_code = lang_code
      @sender = nil
      @dc_options = nil
      @exported = {}
      @cdn_senders = {}
      @call_lock = Mutex.new
      @megagroup_cache = {}
      @conversations = {}
      @kick_sleep = ->(seconds) { sleep(seconds) }
      @random_source = nil
      @flood_sleep_threshold = FLOOD_SLEEP_THRESHOLD
      @on_flood_wait = nil
      @on_handler_error = nil
      @on_updates_error = nil
      @parse_mode = Client.parse_mode_name(parse_mode)
      setup_updates(catch_up)
    end

    def connect
      return self if @sender

      @sender = open_sender(@session.address, @session.port, @session.auth_key) do |key|
        @session.auth_key = key.key
        @session.save
      end
      self
    end

    # Replaces the connection, for tests that script Telegram's answers: the home data center's, or
    # with dc_id the one call_on uses for that data center.
    def use_sender(sender, dc_id = nil)
      if dc_id
        @exported[dc_id] = sender
      else
        @sender = sender
      end
    end

    def connected?
      !@sender.nil?
    end

    def disconnect
      if @updates_started && @sender
        save_update_state
        @session.save
      end
      @session.save_entities if @session.entities_changed?
      @sender&.transport&.close
      @sender = nil
      @exported.each_value { |sender| sender.transport.close }
      @exported = {}
      @cdn_senders.each_value { |sender| sender.transport.close }
      @cdn_senders = {}
    end

    # Calls a TL function on the home data center.
    def call(request)
      locked { call_unlocked(request) }
    end

    # One call or read on the connection at a time: a typing action's thread (Client#action) calls
    # while the program does. The lock is the caller's again inside (a call during a call).
    def locked
      return yield if @call_lock.owned?

      @call_lock.lock
      begin
        yield
      ensure
        @call_lock.unlock
      end
    end

    # Calls a TL function on another data center, with this account's authorization exported to it.
    def call_on(dc_id, request)
      return call(request) if dc_id == @session.dc_id

      locked do
        @exported[dc_id] ||= exported_sender(dc_id)
        @exported[dc_id].call(request)
      end
    end

    # Calls a TL function on a CDN data center, over a connection with its own auth key: CDNs know no
    # accounts, and take only upload.getCdnFile.
    def call_cdn(dc_id, request)
      locked do
        @cdn_senders[dc_id] ||= cdn_sender(dc_id)
        @cdn_senders[dc_id].call(request)
      end
    end

    # Replaces a CDN data center's connection, for tests that script Telegram's answers.
    def use_cdn_sender(sender, dc_id)
      @cdn_senders[dc_id] = sender
    end

    # Reads what the server pushes (updates) for up to timeout seconds.
    def poll_updates(timeout)
      locked do
        connect unless @sender
        @sender.poll(timeout)
      end
    end

    def authorized?
      call(TL.make("updates.getState"))
      true
    rescue RPCError => e
      raise unless e.code == 401

      false
    end

    # Permanently moves the session to another data center: its auth key does not carry over.
    def switch_dc(dc_id)
      address, port = dc_address(dc_id)
      disconnect
      @session.set_dc(dc_id, address, port)
      @session.save
      connect
    end

    def dc_address(dc_id)
      options = @dc_options || fetch_dc_options
      found = options.find { |o| o["id"] == dc_id && !o["ipv6"] && !o["cdn"] && !o["media_only"] } ||
              options.find { |o| o["id"] == dc_id && !o["ipv6"] && !o["cdn"] }
      return [found["ip_address"], found["port"]] if found

      address = @session.default_address(dc_id)
      raise Error, "no address for data center #{dc_id}" unless address

      [address, 443]
    end

    private

    def call_unlocked(request)
      connect unless @sender
      attempts = 0
      begin
        result = @sender.call(request)
        take_updates(request, result)
        if result.is_a?(Array)
          result.each { |item| remember(item) }
        else
          remember_entities(result)
        end
        result
      rescue RPCError => e
        attempts += 1
        raise if attempts > 5

        if e.migrate? && MIGRATING.include?(e.name)
          switch_dc(e.value)
          retry
        end
        if e.flood_wait? && e.value <= @flood_sleep_threshold
          @on_flood_wait&.call(e.value)
          sleep(e.value + 1)
          retry
        end
        raise
      end
    end

    def fetch_dc_options
      @dc_options = @sender ? call(TL.make("help.getConfig"))["dc_options"] : []
    rescue RPCError
      @dc_options = []
    end

    def open_sender(address, port, auth_key)
      transport = Network::Transport.new(address, port).connect
      if auth_key
        key = Network::AuthKey.new(auth_key)
        offset = 0
      else
        key, offset = Network::Authenticator.run(transport)
        yield key if block_given?
      end
      sender = Network::Sender.new(transport, Network::State.new(key, offset))
      sender.wrap_first { |query| init_connection(query) }
      sender
    end

    # A CDN connection: an auth key made with the CDN's RSA keys (help.getCdnConfig), then
    # initConnection as on any other, and no authorization imported.
    def cdn_sender(dc_id)
      keys = []
      call_unlocked(TL.make("help.getCdnConfig"))["public_keys"].each do |key|
        keys << Crypto::RSA.parse_pem(key["public_key"]) if key["dc_id"] == dc_id
      end
      raise Error, "Telegram gave no RSA key for CDN data center #{dc_id}" if keys.empty?

      @dc_options = nil
      options = fetch_dc_options_unlocked
      found = options.find { |o| o["id"] == dc_id && o["cdn"] && !o["ipv6"] }
      raise Error, "no address for CDN data center #{dc_id}" unless found

      transport = Network::Transport.new(found["ip_address"], found["port"]).connect
      key, offset = Network::Authenticator.run(transport, keys)
      sender = Network::Sender.new(transport, Network::State.new(key, offset))
      sender.wrap_first { |query| init_connection(query) }
      sender
    end

    def fetch_dc_options_unlocked
      @dc_options = call_unlocked(TL.make("help.getConfig"))["dc_options"]
    end

    def exported_sender(dc_id)
      exported = call(TL.make("auth.exportAuthorization", "dc_id" => dc_id))
      address, port = dc_address(dc_id)
      sender = open_sender(address, port, nil)
      sender.call(TL.make("auth.importAuthorization", "id" => exported["id"], "bytes" => exported["bytes"]))
      sender
    end

    # invokeWithLayer(initConnection(query)), as the first request of every connection.
    def init_connection(query)
      TL.encode(TL.make("invokeWithLayer", "layer" => TL::LAYER, "query" => TL.make(
        "initConnection", "api_id" => @api_id, "device_model" => @device_model,
                          "system_version" => @system_version, "app_version" => @app_version,
                          "system_lang_code" => @lang_code, "lang_pack" => "", "lang_code" => @lang_code,
                          "query" => query
      )))
    end

    def default_device_model
      "telethon.rb"
    end
  end
end
