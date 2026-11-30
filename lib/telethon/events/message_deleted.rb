# frozen_string_literal: true

module Telethon
  module Events
    # Telethon's events.MessageDeleted. Telegram does not say which chat a deletion outside channels
    # was in, so chat_id is nil for those and a chats filter never matches them.
    class MessageDeleted < Builder
      def kind
        "MessageDeleted"
      end

      def build(update, _self_id)
        case update.name
        when "updateDeleteMessages"
          MessageDeleted::Event.new(update["messages"], nil)
        when "updateDeleteChannelMessages"
          MessageDeleted::Event.new(update["messages"], TL.make("peerChannel", "channel_id" => update["channel_id"]))
        end
      end

      class Event < Common
        attr_reader :deleted_id, :deleted_ids

        def initialize(deleted_ids, peer)
          super(peer, deleted_ids.empty? ? 0 : deleted_ids[0])
          @deleted_id = deleted_ids.empty? ? nil : deleted_ids[0]
          @deleted_ids = deleted_ids
        end

        def kind
          "MessageDeleted"
        end
      end
    end

    # Telethon's events.MessageRead: messages read up to max_id, by the other side (outbox) or by
    # this account (inbox: pass inbox: true), or their contents (a voice note listened to).
    class MessageRead < Builder
      attr_reader :inbox

      def initialize(chats: nil, blacklist_chats: false, func: nil, inbox: false)
        super(chats: chats, blacklist_chats: blacklist_chats, func: func)
        @inbox = inbox
      end

      def kind
        "MessageRead"
      end

      def build(update, _self_id)
        case update.name
        when "updateReadHistoryInbox"
          MessageRead::Event.new(update["peer"], update["max_id"], false)
        when "updateReadHistoryOutbox"
          MessageRead::Event.new(update["peer"], update["max_id"], true)
        when "updateReadChannelInbox"
          MessageRead::Event.new(MessageRead.channel(update), update["max_id"], false)
        when "updateReadChannelOutbox"
          MessageRead::Event.new(MessageRead.channel(update), update["max_id"], true)
        when "updateReadMessagesContents"
          MessageRead::Event.new(nil, nil, false, true, update["messages"])
        when "updateChannelReadMessagesContents"
          MessageRead::Event.new(MessageRead.channel(update), nil, false, true, update["messages"])
        end
      end

      def self.channel(update)
        TL.make("peerChannel", "channel_id" => update["channel_id"])
      end

      def filter(event)
        return false if @inbox == event.outbox?

        super
      end

      class Event < Common
        attr_reader :max_id, :message_ids

        def initialize(peer, max_id, outbox, contents = false, message_ids = nil)
          @outbox = outbox
          @contents = contents
          @message_ids = message_ids || []
          @messages = nil
          @max_id = max_id || (@message_ids.empty? ? nil : @message_ids.max)
          super(peer, @max_id)
        end

        def kind
          "MessageRead"
        end

        def outbox?
          @outbox
        end

        def inbox?
          !@outbox
        end

        def contents?
          @contents
        end

        # Whether a message id (or each of several) is read by now.
        def read?(message)
          return message.map { |m| read?(m) } if message.is_a?(Array)

          (message.is_a?(Integer) ? message : message.id) <= @max_id
        end

        # The messages whose contents were read, fetched once.
        def get_messages
          @messages ||= chat_id ? @client.get_messages(chat_id, @message_ids).compact.map { |pair| Message.new(pair[0], @client, @entities) } : []
        end
      end
    end
  end
end
