# frozen_string_literal: true

module Telethon
  # A Telegram user client, after Telethon's TelegramClient. Connects to the session's data center
  # (creating an auth key the first time), follows *_MIGRATE errors to the account's home DC, sleeps
  # through short FLOOD_WAITs, and opens extra connections to other DCs for files kept there.
  class Client
    FLOOD_SLEEP_THRESHOLD = 60
    MIGRATING = %w[PHONE_MIGRATE NETWORK_MIGRATE USER_MIGRATE].freeze

    attr_reader :session, :api_id, :api_hash, :connection, :proxy
    attr_accessor :flood_sleep_threshold, :on_flood_wait, :connection_retries, :retry_delay, :auto_reconnect,
                  :takeout_success
    # A Proc that answers count random bytes, for tests that need the same ids every run.
    attr_writer :random_source, :retry_sleep, :transport_factory, :iter_sleep

    # parse_mode: how send_message and edit_message read text, and how Message#text writes it:
    # "markdown" (Telethon's default), "html", or nil for plain text.
    # catch_up: on the first update loop, fetch what was missed since the state saved last time
    # (Telethon's catch_up), instead of starting from now.
    def initialize(session, api_id:, api_hash:, device_model: nil, system_version: nil, app_version: VERSION,
                   lang_code: "en", catch_up: false, parse_mode: "markdown",
                   connection: nil, proxy: nil, connection_retries: 5, retry_delay: 1, auto_reconnect: true)
      @session = case session
                 when nil then MemorySession.new
                 when String then Session.new(session)
                 else session
                 end
      @api_id = api_id
      @api_hash = api_hash
      @device_model = device_model || default_device_model
      @system_version = system_version || "1.0"
      @app_version = app_version
      @lang_code = lang_code
      @connection = connection || :tcp_obfuscated_intermediate
      @proxy = Network::Proxy.parse(proxy)
      @sender = nil
      @dc_options = nil
      @exported = {}
      @cdn_senders = {}
      @call_lock = Mutex.new
      @megagroup_cache = {}
      @conversations = {}
      @kick_sleep = ->(seconds) { sleep(seconds) }
      @retry_sleep = ->(seconds) { sleep(seconds) }
      @iter_sleep = ->(seconds) { sleep(seconds) }
      @transport_factory = nil
      @connection_retries = connection_retries
      @retry_delay = retry_delay
      @auto_reconnect = auto_reconnect ? true : false
      @random_source = nil
      @flood_sleep_threshold = FLOOD_SLEEP_THRESHOLD
      @on_flood_wait = nil
      @on_handler_error = nil
      @on_updates_error = nil
      @in_takeout = false
      @takeout_success = nil
      @parse_mode = Client.parse_mode_name(parse_mode)
      setup_updates(catch_up)
    end

    def connect
      return self if @sender

      begin
        @sender = open_sender(@session.address, @session.port, @session.auth_key, dc_id: @session.dc_id) do |key|
          @session.auth_key = key.key
          @session.save
        end
      rescue SystemCallError, IOError => e
        # A refused or reset socket is a connection failure, whoever called connect (tg exits 5 on it).
        raise TransportError, "can't connect to data center #{@session.dc_id}: #{e.message}"
      end
      self
    end

    # Changes the proxy used on subsequent connections (Telethon's set_proxy).
    def set_proxy(proxy)
      @proxy = Network::Proxy.parse(proxy)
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

    # Runs calls inside a takeout session (account.initTakeoutSession + invokeWithTakeout) for lower
    # flood limits when exporting data. With a block, finishes the takeout on exit when finalize is true
    # (or takeout_success is set). Without a block, enters takeout mode until end_takeout is called.
    def takeout(finalize = true, contacts: nil, users: nil, chats: nil, megagroups: nil, channels: nil,
                files: nil, max_file_size: nil)
      any_arg = [contacts, users, chats, megagroups, channels, files, max_file_size].any? { |v| !v.nil? }
      if @session.takeout_id && any_arg
        raise ArgumentError, "Can't send a takeout request while another takeout for the current session has not been finished yet."
      end

      if @session.takeout_id.nil?
        files = true if max_file_size && files.nil?
        file_max_size = files ? (max_file_size || 0) : nil
        req = TL.make("account.initTakeoutSession",
                      "contacts" => contacts, "message_users" => users, "message_chats" => chats,
                      "message_megagroups" => megagroups, "message_channels" => channels,
                      "files" => files, "file_max_size" => file_max_size)
        @session.takeout_id = call(req)["id"]
        @session.save
      end

      unless block_given?
        @in_takeout = true
        return self
      end

      prev = @in_takeout
      @in_takeout = true
      @takeout_success = nil
      failed = false
      begin
        yield self
      rescue StandardError
        failed = true
        raise
      ensure
        @in_takeout = prev
        ok = @takeout_success.nil? ? (finalize ? !failed : nil) : @takeout_success
        @takeout_success = nil
        end_takeout(ok) unless ok.nil?
      end
    end

    # Finishes the current takeout session (account.finishTakeoutSession wrapped in invokeWithTakeout).
    def end_takeout(success = true)
      return false if @session.takeout_id.nil?

      id = @session.takeout_id
      begin
        @in_takeout = false
        result = call(TL.make("invokeWithTakeout", "takeout_id" => id,
                              "query" => TL.make("account.finishTakeoutSession", "success" => success ? true : false)))
        raise Error, "Failed to finish the takeout." unless result

        @session.takeout_id = nil
        @session.save
        true
      ensure
        @in_takeout = false
      end
    end

    private

    def call_unlocked(request)
      if @in_takeout && @session.takeout_id && !request.is?("account.initTakeoutSession") && !request.is?("invokeWithTakeout")
        request = TL.make("invokeWithTakeout", "takeout_id" => @session.takeout_id, "query" => request)
      end
      attempts = 0
      reconnects = 0
      loop do
        begin
          connect unless @sender
          result = @sender.call(request)
          take_updates(request, result)
          if result.is_a?(Array)
            result.each { |item| remember(item) }
          else
            remember_entities(result)
          end
          return result
        rescue RPCError => e
          attempts += 1
          raise if attempts > 5

          if e.migrate? && MIGRATING.include?(e.name)
            switch_dc(e.value)
            next
          end
          if e.flood_wait? && e.value <= @flood_sleep_threshold
            cb = @on_flood_wait
            cb.call(e.value) if cb
            sleep(e.value + 1)
            next
          end
          raise
        rescue TransportError, IOError, SystemCallError => e
          raise unless @auto_reconnect

          reconnects += 1
          if reconnects > @connection_retries
            close_sender_unlocked
            raise TransportError, "gave up on #{request.name} after #{@connection_retries} reconnects: #{e.message}"
          end

          close_sender_unlocked
          backoff = @retry_delay * (2**(reconnects - 1))
          sleep_fn = @retry_sleep
          sleep_fn.call(backoff) if backoff.positive?
        end
      end
    end

    def close_sender_unlocked
      @sender&.transport&.close
      @sender = nil
    end

    def open_transport(address, port, dc_id: @session.dc_id)
      factory = @transport_factory
      return factory.call(address, port) if factory

      Network::Transport.new(address, port, connection: @connection, dc_id: dc_id, proxy: @proxy).connect
    end

    def fetch_dc_options
      @dc_options = @sender ? call(TL.make("help.getConfig"))["dc_options"] : []
    rescue RPCError
      @dc_options = []
    end

    def open_sender(address, port, auth_key, dc_id: @session.dc_id)
      transport = open_transport(address, port, dc_id: dc_id)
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

      transport = open_transport(found["ip_address"], found["port"], dc_id: dc_id)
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
      sender = open_sender(address, port, nil, dc_id: dc_id)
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
