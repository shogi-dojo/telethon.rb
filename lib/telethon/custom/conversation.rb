# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/conversation.py: a conversation in one chat, opened by Client#conversation.
  # What it sends is remembered, and get_response, get_reply, get_edit, wait_read and wait_event
  # answer what the chat says back. Telethon awaits futures that its update loop fills; here the
  # waiting runs the client's update loop (step_updates) until the answer comes or the time is up, so
  # call them from the thread that runs the updates.
  class Conversation
    include ChatGetter

    EDIT_COLLISION_DELTA = 0.001

    # A future: done with a value, failed with an error, or cancelled.
    class Slot
      attr_reader :value, :error

      def initialize
        @done = false
        @value = nil
        @error = nil
      end

      def done?
        @done
      end

      def set(value)
        @value = value
        @done = true
      end

      def fail(error)
        @error = error
        @done = true
      end

      def cancel
        fail(CancelledError.new("The conversation was cancelled"))
      end
    end

    attr_reader :client, :incoming, :outgoing

    def initialize(client, input_chat, timeout:, total_timeout:, max_messages:, exclusive:, replies_are_responses:)
      @client = client
      @entity = input_chat
      @chat_peer = nil
      @chat = nil
      @input_chat = nil
      @broadcast = nil
      @timeout = timeout
      @total_timeout = total_timeout
      @total_due = nil
      @outgoing = {}
      @last_outgoing = 0
      @incoming = []
      @max_incoming = max_messages
      @last_read = nil
      @custom = {}
      @custom_counter = 0
      @pending_responses = {}
      @pending_replies = {}
      @pending_edits = {}
      @pending_reads = {}
      @exclusive = exclusive
      @cancelled = false
      @response_indices = {}
      @replies_are_responses = replies_are_responses
      @reply_indices = replies_are_responses ? @response_indices : {}
      @edit_dates = {}
    end

    # Telethon's __aenter__: joins the client's conversations in the chat.
    def open
      @input_chat = @client.get_input_entity(@entity)
      @chat_peer = @client.get_peer(@input_chat)
      set = (@client.conversations[chat_id] ||= [])
      raise AlreadyInConversationError, "Cannot open exclusive conversation in a chat that already has one open conversation" if @exclusive && !set.empty?

      set << self
      @cancelled = false
      @last_outgoing = 0
      @outgoing.clear
      @incoming.clear
      @pending_responses.clear
      @pending_replies.clear
      @pending_edits.clear
      @response_indices.clear
      @reply_indices.clear
      @edit_dates.clear
      @custom.clear
      @total_due = @total_timeout ? @client.clock.now + @total_timeout.to_f : nil
      self
    end

    # Telethon's __aexit__: leaves the client's conversations, and cancels what still waits.
    def close
      set = @client.conversations[chat_id]
      if set
        set.delete(self)
        @client.conversations.delete(chat_id) if set.empty?
      end
      cancel_all_pending
    end

    def send_message(text, reply_to: nil, parse_mode: :default, formatting_entities: nil, link_preview: true,
                     silent: false)
      check_cancelled
      sent = @client.send_message(@input_chat, text, reply_to: reply_to, parse_mode: parse_mode,
                                                     formatting_entities: formatting_entities, link_preview: link_preview,
                                                     silent: silent)
      remember_outgoing([sent])
      sent
    end

    def send_file(files, caption: "", reply_to: nil, force_document: false, parse_mode: :default)
      check_cancelled
      sent = @client.send_file(@input_chat, files, caption: caption, reply_to: reply_to, force_document: force_document,
                                                   parse_mode: parse_mode)
      remember_outgoing(sent.is_a?(Array) ? sent : [sent])
      sent
    end

    # Marks the chat read up to message (an id or a Message), or up to the last message received.
    def mark_read(message = nil)
      check_cancelled
      max_id = if message.nil?
                 @incoming.empty? ? 0 : @incoming[-1].id
               else
                 message.is_a?(Integer) ? message : message.id
               end
      @client.send_read_acknowledge(@input_chat, max_id: max_id)
    end

    # The next message received after message (an id or a Message; the last one sent by default).
    def get_response(message = nil, timeout: nil)
      get_message(message, @response_indices, @pending_responses, timeout, false)
    end

    # The next message received that replies to message.
    def get_reply(message = nil, timeout: nil)
      get_message(message, @reply_indices, @pending_replies, timeout, true)
    end

    # The next edit of a message received after message.
    def get_edit(message = nil, timeout: nil)
      start = @client.clock.now
      target_id = message_id_of(message)
      target_date = @edit_dates[target_id] || 0.0
      earliest = nil
      @incoming.each do |x|
        next unless x.edit_date && x.id > target_id && x.edit_date.to_f > target_date
        next if earliest && earliest.edit_date <= x.edit_date

        earliest = x
      end
      if earliest && earliest.edit_date.to_f > target_date
        @edit_dates[target_id] = earliest.edit_date.to_f
        return earliest
      end
      slot = Slot.new
      @pending_edits[target_id] = slot
      result_of(slot, start, timeout, @pending_edits, target_id)
    end

    # Waits until the other side reads message (the last one sent by default). Answers true, or nil
    # when it was read already.
    def wait_read(message = nil, timeout: nil)
      start = @client.clock.now
      target_id = message_id_of(message)
      @last_read = target_id - 1 if @last_read.nil?
      return nil if @last_read >= target_id

      slot = Slot.new
      @pending_reads[target_id] = slot
      result_of(slot, start, timeout, @pending_reads, target_id)
    end

    # The next event the builder (e.g. Events::NewMessage.new(chats: ...)) takes and lets through its
    # filter.
    def wait_event(builder, timeout: nil)
      start = @client.clock.now
      builder.resolve(@client) unless builder.resolved?
      counter = @custom_counter
      @custom_counter += 1
      slot = Slot.new
      @custom[counter] = [builder, slot]
      begin
        result_of(slot, start, timeout, @custom, counter)
      ensure
        @custom.delete(counter)
      end
    end

    # Cancels what this conversation waits for; it cannot be used after.
    def cancel
      cancel_all_pending
    end

    # Cancels every conversation in this chat.
    def cancel_all
      (@client.conversations[chat_id] || []).dup.each { |conv| conv.cancel }
    end

    def cancelled?
      @cancelled
    end

    # ---- what the client's update loop hands it ----

    def on_new_message(event)
      response = event.message
      return if response.chat_id != chat_id || response.out?

      if @incoming.size == @max_incoming
        cancel_all_pending(Error.new("Too many incoming messages"))
        return
      end
      @incoming << response
      @pending_responses.keys.each do |msg_id|
        @response_indices[msg_id] = @incoming.size
        @pending_responses.delete(msg_id).set(response)
      end
      @pending_replies.keys.each do |msg_id|
        next unless response.reply_to_msg_id == msg_id

        @reply_indices[msg_id] = @incoming.size
        @pending_replies.delete(msg_id).set(response)
      end
    end

    def on_edit(event)
      message = event.message
      return if message.chat_id != chat_id || message.out?

      @incoming.each_index do |i|
        if @incoming[i].id == message.id
          @incoming[i] = message
          break
        end
      end
      @pending_edits.keys.each do |msg_id|
        next unless msg_id < message.id

        edit_ts = message.edit_date.to_f
        known = @edit_dates[msg_id] || 0.0
        @edit_dates[msg_id] = edit_ts <= known ? known + EDIT_COLLISION_DELTA : edit_ts
        @pending_edits.delete(msg_id).set(message)
      end
    end

    # Telethon resolves a wait_read when the message waited for is at or above the read mark, which
    # is backwards; here it is when the mark reaches it (DEVELOPING.md).
    def on_read(event)
      return if event.chat_id != chat_id || event.inbox?

      @last_read = event.max_id
      @pending_reads.keys.each do |msg_id|
        @pending_reads.delete(msg_id).set(true) if msg_id <= @last_read
      end
    end

    # Telethon's _check_custom: built is the events this update makes, by kind.
    def check_custom(built)
      @custom.keys.each do |key|
        builder, slot = @custom[key]
        event = built[builder.kind]
        next unless event && builder.filter(event)

        slot.set(event)
        @custom.delete(key)
      end
    end

    def custom_builders
      @custom.values.map { |pair| pair[0] }
    end

    def to_s
      "#<Telethon::Conversation #{chat_id}>"
    end

    def inspect
      to_s
    end

    private

    def remember_outgoing(messages)
      messages.each { |m| @outgoing[m.id] = true if m }
      last = messages.compact[-1]
      @last_outgoing = last.id if last
    end

    def get_message(target_message, indices, pending, timeout, reply)
      start = @client.clock.now
      target_id = message_id_of(target_message)
      unless indices.key?(target_id)
        index = @incoming.index { |incoming| incoming.id > target_id }
        indices[target_id] = index || @incoming.size
      end
      last_idx = indices[target_id]
      if last_idx < @incoming.size
        incoming = @incoming[last_idx]
        if !reply || incoming.reply_to_msg_id == target_id
          indices[target_id] += 1
          return incoming
        end
      end
      slot = Slot.new
      pending[target_id] = slot
      result_of(slot, start, timeout, pending, target_id)
    end

    def message_id_of(message)
      return message.is_a?(Integer) ? message : message.id unless message.nil?
      return @last_outgoing if @last_outgoing != 0

      raise ArgumentError, "No message was sent previously"
    end

    # Runs the update loop until the slot is filled, or raises TimeoutError at the deadline: timeout
    # (the conversation's by default) from start, and never past total_timeout.
    def result_of(slot, start, timeout, pending, key)
      check_cancelled
      timeout = @timeout if timeout.nil?
      due = @total_due
      if timeout
        own = start + timeout.to_f
        due = own if due.nil? || own < due
      end
      until slot.done?
        remaining = due.nil? ? nil : due - @client.clock.now
        if remaining && remaining <= 0
          pending.delete(key)
          raise TimeoutError, "No answer in the conversation in time"
        end
        @client.step_updates(remaining)
      end
      raise slot.error if slot.error

      slot.value
    end

    def check_cancelled
      raise CancelledError, "The conversation was cancelled before" if @cancelled
    end

    def cancel_all_pending(error = nil)
      @cancelled = true
      [@pending_responses, @pending_replies, @pending_edits].each do |pending|
        pending.each_value { |slot| error ? slot.fail(error) : slot.cancel }
      end
      @custom.each_value { |pair| error ? pair[1].fail(error) : pair[1].cancel }
    end
  end
end
