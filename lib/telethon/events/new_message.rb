# frozen_string_literal: true

module Telethon
  module Events
    # Telethon's events.NewMessage: a message arriving, sent from this account elsewhere (outgoing) or
    # to it (incoming). Messages this client sends itself are not events, as in Telethon v1.
    #
    #   client.on(Telethon::Events::NewMessage.new(pattern: /\A\/start/)) { |event| event.reply("hi") }
    class NewMessage < Builder
      attr_reader :incoming, :outgoing, :from_users, :forwards

      # pattern: a Regexp (or a String to make one) matched at the start of the text, or a Proc given
      # the text; what it answers is in event.pattern_match. from_users limits the senders, forwards
      # keeps only forwards (true) or only the others (false).
      def initialize(chats: nil, blacklist_chats: false, func: nil, incoming: nil, outgoing: nil, from_users: nil,
                     forwards: nil, pattern: nil)
        if incoming && outgoing
          incoming = nil
          outgoing = nil
        elsif !incoming.nil? && outgoing.nil?
          outgoing = !incoming
        elsif !outgoing.nil? && incoming.nil?
          incoming = !outgoing
        elsif incoming == false && outgoing == false
          raise ArgumentError, "Don't create an event handler if you don't want neither incoming nor outgoing!"
        end
        super(chats: chats, blacklist_chats: blacklist_chats, func: func)
        @incoming = incoming
        @outgoing = outgoing
        @from_users = from_users
        @forwards = forwards
        # Kept apart by kind: a Spinel build cannot call through a variable that may hold either.
        @pattern_regexp = pattern.is_a?(String) ? Regexp.new(pattern) : (pattern.is_a?(Regexp) ? pattern : nil)
        @pattern_proc = pattern.is_a?(Proc) ? pattern : nil
        @from_ids = nil
        @no_check = chats.nil? && incoming.nil? && outgoing.nil? && pattern.nil? && from_users.nil? &&
                    forwards.nil? && func.nil?
      end

      def pattern
        @pattern_regexp || @pattern_proc
      end

      def kind
        "NewMessage"
      end

      def build(update, self_id)
        case update.name
        when "updateNewMessage", "updateNewChannelMessage"
          message = update["message"]
          return nil unless message.is?("message")

          NewMessage::Event.new(message)
        when "updateShortMessage"
          NewMessage::Event.new(NewMessage.short_message(update, self_id, "peerUser", update["user_id"],
                                                         update["out"] ? self_id : update["user_id"]))
        when "updateShortChatMessage"
          NewMessage::Event.new(NewMessage.short_message(update, self_id, "peerChat", update["chat_id"],
                                                         update["out"] ? self_id : update["from_id"]))
        end
      end

      # The message an updateShortMessage or updateShortChatMessage stands for.
      def self.short_message(update, _self_id, peer, peer_id, from_id)
        field = peer == "peerUser" ? "user_id" : "chat_id"
        TL.make("message", "out" => update["out"], "mentioned" => update["mentioned"],
                           "media_unread" => update["media_unread"], "silent" => update["silent"], "id" => update["id"],
                           "peer_id" => TL.make(peer, field => peer_id),
                           "from_id" => TL.make("peerUser", "user_id" => from_id), "message" => update["message"],
                           "date" => update["date"], "fwd_from" => update["fwd_from"], "via_bot_id" => update["via_bot_id"],
                           "reply_to" => update["reply_to"], "entities" => update["entities"],
                           "ttl_period" => update["ttl_period"])
      end

      def filter(event)
        return true if @no_check

        message = event.message
        return false if @incoming && message.out?
        return false if @outgoing && !message.out?
        return false if !@forwards.nil? && (@forwards ? true : false) != !message.fwd_from.nil?
        return false if @from_ids && !@from_ids.key?(message.sender_id)

        if @pattern_regexp || @pattern_proc
          match = pattern_match(message.raw_text || "")
          return false unless match

          event.pattern_match = match
        end
        super
      end

      private

      def resolve_ids(client)
        super
        @from_ids = Events.id_set(client, @from_users)
      end

      # Python's re.match: only a match that starts the text.
      def pattern_match(text)
        return @pattern_proc.call(text) if @pattern_proc

        match = @pattern_regexp.match(text)
        match && match.begin(0).zero? ? match : nil
      end

      public

      # The event: the message, and what the pattern matched. The message's own methods are here too.
      class Event < Common
        attr_accessor :pattern_match

        # A def, not attr_reader: Spinel miscompiles an attr_reader named message read through a value
        # of unknown class (DEVELOPING.md).
        def message
          @message
        end

        def initialize(raw)
          super(raw["peer_id"], raw["id"], raw["post"] ? true : false)
          @message = Message.new(raw)
          @pattern_match = nil
        end

        def kind
          "NewMessage"
        end

        def attach(client, update, entities)
          super
          @message.attach(client, entities)
          self
        end

        def id = @message.id
        def text = @message.text
        def raw_text = @message.raw_text
        def date = @message.date
        def out? = @message.out?
        def sender_id = @message.sender_id
        def sender = @message.sender
        def get_sender = @message.get_sender
        def media = @message.media
        def fwd_from = @message.fwd_from
        def reply_to_msg_id = @message.reply_to_msg_id
        def reply? = @message.reply?
        def get_reply_message = @message.get_reply_message
        def reply(text) = @message.reply(text)
        def edit(text) = @message.edit(text)
        def delete(revoke: true) = @message.delete(revoke: revoke)
        def forward_to(target, drop_author: false) = @message.forward_to(target, drop_author: drop_author)
      end
    end

    # Telethon's events.MessageEdited: a message's new text or media.
    class MessageEdited < NewMessage
      def kind
        "MessageEdited"
      end

      def build(update, _self_id)
        return nil unless %w[updateEditMessage updateEditChannelMessage].include?(update.name)

        MessageEdited::Event.new(update["message"])
      end

      class Event < NewMessage::Event
        def kind
          "MessageEdited"
        end
      end
    end
  end
end
