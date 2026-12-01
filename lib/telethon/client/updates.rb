# frozen_string_literal: true

module Telethon
  class Client
    # The Updates constructors, the only answers the socket or a request gives that carry updates.
    UPDATES_TYPES = %w[updatesTooLong updateShortMessage updateShortChatMessage updateShort updatesCombined updates
                       updateShortSentMessage].freeze
    # Requests answer these with a pts but no update: Telethon passes them on as an updateDeleteMessages
    # with no ids, the least intrusive update with a pts, so a deletion does not look like a gap.
    AFFECTED_TYPES = %w[messages.affectedHistory messages.affectedMessages messages.affectedFoundMessages].freeze
    KEEPALIVE = 60
    POLL_SLICE = 0.5

    # Registers a handler for an event builder (Events::Raw when none), with the block as the handler:
    #
    #   client.on(Telethon::Events::NewMessage.new(incoming: true)) { |event| event.reply("got it") }
    #
    # Answers the handler, to remove it later.
    def on(builder = nil, &handler)
      add_event_handler(handler, builder)
    end

    def add_event_handler(handler, builder = nil)
      @event_builders << [builder || Events::Raw.new, handler]
      handler
    end

    # Removes a handler: from every builder, or only from the builders of kind (e.g. "NewMessage", or
    # a builder whose kind it takes). Answers how many were removed.
    def remove_event_handler(handler, kind = nil)
      kind = kind.kind if kind.is_a?(Events::Builder)
      before = @event_builders.size
      @event_builders = @event_builders.reject { |pair| pair[1] == handler && (kind.nil? || pair[0].kind == kind) }
      before - @event_builders.size
    end

    # [handler, builder] pairs, in the order they run.
    def list_event_handlers
      @event_builders.map { |pair| [pair[1], pair[0]] }
    end

    # Fetches what was missed: while offline (with catch_up: true, the state saved last time) or now.
    def catch_up
      start_updates
      @update_queue << [TL.make("updatesTooLong"), false]
    end

    # Stops or restarts updates. While stopped, the update state is not kept.
    def set_receive_updates(receive)
      @no_updates = !receive
      call(TL.make("updates.getState")) if receive
    end

    # Runs the update loop until disconnect is called (from a handler, say) or Ctrl-C.
    def run_until_disconnected
      start_updates
      call(TL.make("updates.getState")) # tells Telegram this connection wants updates
      step_updates while connected?
    rescue Interrupt
      nil
    ensure
      disconnect
    end

    # One turn of Telethon's _update_loop: hand one update to the handlers, or fetch a pending
    # difference, or wait up to the nearest deadline for updates and apply them. run_until_disconnected
    # calls it over and over; a program with a loop of its own can call it instead, waiting at most
    # max_wait seconds for the socket.
    def step_updates(max_wait = nil)
      start_updates
      unless @dispatch_queue.empty?
        item = @dispatch_queue.shift
        dispatch_update(item[0], item[1])
        return
      end
      return if fetch_difference
      return if fetch_channel_difference

      deadline = @message_box.check_deadlines
      album = deliver_albums
      deadline = album if album && album < deadline
      delay = deadline - @clock.now
      delay = max_wait if max_wait && max_wait < delay
      return if delay <= 0

      item = next_updates(delay)
      return unless item

      processed = []
      begin
        users, chats = @message_box.process_updates(item[0], item[1], processed)
      rescue Updates::GapError
        return # get_difference or get_channel_difference now has a request to make
      end
      queue_dispatch(processed, users, chats)
    end

    # The message box: the update state, for inspecting it.
    attr_reader :message_box

    private

    def setup_updates(catch_up)
      @catch_up = catch_up
      @clock = Updates::Clock.new
      @message_box = Updates::MessageBox.new(@clock)
      @event_builders = []
      @update_queue = []
      @dispatch_queue = []
      @albums = {}
      @conversation_builders = nil
      @updates_started = false
      @no_updates = false
      @last_keepalive = nil
    end

    # Telethon's connect and _on_login for updates: the saved state with catch_up, else the account's
    # state now (updates.getState, then the difference to it, since getState may give an old qts).
    def start_updates
      return if @updates_started

      @updates_started = true
      connect
      get_me if @session.user_id.nil? # events tell incoming from outgoing by it
      @last_keepalive = @clock.now
      saved = @session.update_state
      if @catch_up && saved
        channels = {}
        @session.channel_pts.each do |id, pts|
          channels[id] = pts if @session.entity(-(CHANNEL_BASE + id))
        end
        @message_box.load(saved["pts"], saved["qts"], saved["date"], saved["seq"], channels)
      end
      if @message_box.empty?
        state = call(TL.make("updates.getState"))
        difference = call(TL.make("updates.getDifference", "pts" => state["pts"], "date" => state["date"],
                                                           "qts" => state["qts"]))
        case difference.name
        when "updates.difference" then state = difference["state"]
        when "updates.differenceSlice" then state = difference["intermediate_state"]
        when "updates.differenceTooLong" then state["pts"] = difference["pts"]
        end
        @message_box.load(state["pts"], state["qts"], state["date"], state["seq"], {})
      end
      @update_queue << [TL.make("updatesTooLong"), false] if @catch_up
    end

    # After every answer: what the socket brought meanwhile, then the answer's own updates, which
    # update the state but are not dispatched (Telethon v1 never dispatched a client's own updates).
    def take_updates(request, result)
      return unless @updates_started && !@no_updates

      @sender.take_updates.each { |u| @update_queue << [u, false] if u.is_a?(TL::Object) && UPDATES_TYPES.include?(u.name) }
      store_own_updates(request, result)
    end

    def store_own_updates(request, result)
      return unless result.is_a?(TL::Object)

      if UPDATES_TYPES.include?(result.name) && !result.is?("updatesTooLong")
        @update_queue << [result, true]
      elsif AFFECTED_TYPES.include?(result.name)
        # Telethon makes this an account-wide update even for channels.deleteMessages, whose pts is the
        # channel's; this gives a channel's to the channel.
        channel = request["channel"]
        update = if channel.is_a?(TL::Object) && channel.is?("inputChannel")
                   TL.make("updateDeleteChannelMessages", "channel_id" => channel["channel_id"], "messages" => [],
                                                          "pts" => result["pts"], "pts_count" => result["pts_count"])
                 else
                   TL.make("updateDeleteMessages", "messages" => [], "pts" => result["pts"],
                                                   "pts_count" => result["pts_count"])
                 end
        @update_queue << [TL.make("updateShort", "update" => update, "date" => 0), true]
      elsif result.is?("messages.invitedUsers")
        @update_queue << [result["updates"], true]
      end
    end

    # The next Updates value: queued, or read from the socket for up to delay seconds. Pings and saves
    # the state once a minute, as Telethon's keepalive loop does.
    def next_updates(delay)
      return @update_queue.shift unless @update_queue.empty?

      if @clock.now - @last_keepalive >= KEEPALIVE
        keepalive
        return @update_queue.shift unless @update_queue.empty?
      end
      wait = [delay, KEEPALIVE - (@clock.now - @last_keepalive)].min
      wait = 0.0 if wait.negative?
      begin
        # In slices, letting go of the connection between them for a call from another thread.
        loop do
          slice = wait < POLL_SLICE ? wait : POLL_SLICE
          got = locked { @sender.poll(slice) }
          got.each { |u| @update_queue << [u, false] if u.is_a?(TL::Object) && UPDATES_TYPES.include?(u.name) }
          wait -= slice
          break if !@update_queue.empty? || wait <= 0
        end
      rescue TransportError, IOError, SystemCallError => e
        if @auto_reconnect
          reconnect_for_updates(e)
          return nil
        end
        cb = @on_updates_error
        cb.call(e) if cb
        disconnect
        raise
      end
      @update_queue.shift
    end

    def reconnect_for_updates(error)
      last_error = error
      attempt = 0
      loop do
        attempt += 1
        if attempt > @connection_retries
          err = TransportError.new("gave up reconnecting updates after #{@connection_retries} attempts: #{last_error.message}")
          cb = @on_updates_error
          cb.call(err) if cb
          disconnect
          raise err
        end
        backoff = @retry_delay * (2**(attempt - 1))
        sleep_fn = @retry_sleep
        sleep_fn.call(backoff) if backoff.positive?
        begin
          locked do
            close_sender_unlocked
            connect
          end
          catch_up
          return
        rescue TransportError, IOError, SystemCallError => e
          last_error = e
        end
      end
    end

    def keepalive
      @last_keepalive = @clock.now
      call(TL.make("ping", "ping_id" => random_long))
      save_update_state
      @session.save
    end

    def save_update_state
      return unless @updates_started

      account, channels = @message_box.session_state
      @session.update_state = account
      @session.channel_pts = channels
    end

    # The account's difference, if the message box wants it. Answers whether it was fetched (or tried).
    def fetch_difference
      request = @message_box.get_difference
      return false unless request

      begin
        diff = call(request)
      rescue RPCError => e
        @message_box.end_difference
        if e.code == 401
          disconnect
          raise
        end
        return true # Telegram is having issues: try again on the next gap or deadline
      rescue TransportError, IOError, SystemCallError
        sleep(5)
        return true
      end
      queue_dispatch(*@message_box.apply_difference(diff))
      true
    end

    def fetch_channel_difference
      channel_id = @message_box.channel_needing_difference
      return false unless channel_id

      cached = @session.entity(-(CHANNEL_BASE + channel_id))
      unless cached
        @message_box.forget_channel(channel_id)
        return true
      end
      request = @message_box.get_channel_difference(channel_id, cached[0], false)
      begin
        diff = call(request)
      rescue RPCError => e
        if e.code == 401
          @message_box.end_channel_difference(channel_id, :temporary)
          disconnect
          raise
        end
        # Banned since: stop following the channel. Anything else (server trouble, an outdated pts):
        # end for now, without moving the pts, and retry on the next gap or deadline.
        banned = %w[CHANNEL_PRIVATE CHANNEL_INVALID].include?(e.name)
        @message_box.end_channel_difference(channel_id, banned ? :banned : :temporary)
        return true
      rescue TransportError, IOError, SystemCallError
        sleep(5)
        return true
      end
      queue_dispatch(*@message_box.apply_channel_difference(channel_id, diff))
      true
    end

    # Telethon's _preprocess_updates: remembers the users and chats, and gives every update them.
    def queue_dispatch(updates, users, chats)
      entities = {}
      users.each do |user|
        remember(user)
        entities[Client.peer_id(user)] = user
      end
      chats.each do |chat|
        remember(chat)
        entities[Client.peer_id(chat)] = chat
      end
      updates.each { |u| @dispatch_queue << [u, entities] }
    end

    # Runs the handlers whose builders take the update. Each kind of event is built once per update and
    # shared by its handlers. A handler's error is reported and the next handler still runs;
    # Events::StopPropagation stops the rest.
    def dispatch_update(update, entities)
      built = {}
      feed_conversations(built, update, entities) unless @conversations.empty?
      @event_builders.each do |pair|
        builder = pair[0]
        kind = builder.kind
        built[kind] = build_event(builder, update, entities) unless built.key?(kind)
        event = built[kind]
        next unless event

        builder.resolve(self) unless builder.resolved?
        next unless builder.filter(event)
        break unless run_handler(pair[1], event)
      end
    end

    # Telethon's _dispatch_update for conversations: each open one sees the new messages, edits and
    # reads, and the events its wait_event builders take.
    def feed_conversations(built, update, entities)
      @conversation_builders ||= [Events::NewMessage.new, Events::MessageEdited.new, Events::MessageRead.new]
      @conversation_builders.each do |builder|
        built[builder.kind] = build_event(builder, update, entities) unless built.key?(builder.kind)
      end
      @conversations.values.flatten.each do |conv|
        new_message = built["NewMessage"]
        conv.on_new_message(new_message) if new_message
        edited = built["MessageEdited"]
        conv.on_edit(edited) if edited
        read = built["MessageRead"]
        conv.on_read(read) if read
        conv.custom_builders.each do |builder|
          built[builder.kind] = build_event(builder, update, entities) unless built.key?(builder.kind)
        end
        conv.check_custom(built)
      end
    end

    def build_event(builder, update, entities)
      event = builder.build(update, @session.user_id)
      return event unless event.is_a?(Events::Common)

      event.attach(self, update, entities)
      collect_album(event) if event.is_a?(Events::Album::Event) && event.size == 1
      event
    end

    # Answers false when the handler stopped propagation.
    def run_handler(handler, event)
      handler.call(event)
      true
    rescue Events::StopPropagation
      false
    rescue StandardError => e
      report_handler_error(handler, e)
      true
    end

    def report_handler_error(_handler, error)
      if @on_handler_error
        @on_handler_error.call(error)
      else
        warn "Unhandled exception in an event handler: #{error.class}: #{error.message}"
      end
    end

    public

    # Called with a handler's exception instead of printing it.
    attr_accessor :on_handler_error, :on_updates_error
    attr_reader :clock

    # The clock the update deadlines run on (tests replace it).
    def clock=(clock)
      @clock = clock
      @message_box.clock = clock
    end

    private

    # Telethon's AlbumHack: one album's parts come as separate updates, so they are held until
    # Album::DELAY passes with no new part.
    def collect_album(event)
      held = @albums[event.grouped_id]
      if held
        held[1].extend_with(event)
        held[0] = @clock.now + Events::Album::DELAY
      else
        @albums[event.grouped_id] = [@clock.now + Events::Album::DELAY, event]
      end
    end

    # Hands the albums whose time came to the Album handlers. Answers the next album deadline, or nil.
    def deliver_albums
      return nil if @albums.empty?

      now = @clock.now
      due = []
      @albums.each { |id, held| due << id if held[0] <= now }
      due.each { |id| dispatch_album(@albums.delete(id)[1]) }
      nearest = nil
      @albums.each_value { |held| nearest = held[0] if nearest.nil? || held[0] < nearest }
      nearest
    end

    def dispatch_album(event)
      @event_builders.each do |pair|
        builder = pair[0]
        next unless builder.kind == "Album"

        builder.resolve(self) unless builder.resolved?
        next unless builder.filter(event)
        break unless run_handler(pair[1], event)
      end
    end
  end
end
