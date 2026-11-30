# frozen_string_literal: true

module Telethon
  # Telethon's events: builders that turn an update into an event and decide whether a handler gets it,
  # registered with Client#on or #add_event_handler.
  module Events
    # Raised in a handler to stop the handlers after it from seeing the same update.
    class StopPropagation < StandardError
    end

    # utils.get_peer_id of what an event holds: a marked id stays as it is, a peer or entity is marked.
    def self.peer_id_of(value)
      value.is_a?(Integer) ? value : Client.peer_id(value)
    end

    # Telethon's _into_id_set: the marked ids a chats or from_users filter names, as a set. A positive
    # number may be a user, a basic group or a channel, so it stands for all three.
    def self.id_set(client, chats)
      return nil if chats.nil?

      list = chats.is_a?(Array) ? chats : [chats]
      set = {}
      list.each do |chat|
        if chat.is_a?(Integer)
          if chat.negative?
            set[chat] = true
          else
            set[chat] = true
            set[-chat] = true
            set[-(Client::CHANNEL_BASE + chat)] = true
          end
        elsif chat.is_a?(TL::Object)
          set[Client.peer_id(chat)] = true
        else
          set[Client.peer_id(client.get_entity(chat))] = true
        end
      end
      set
    end

    # Telethon's EventBuilder. chats limits it to those chats (or, with blacklist_chats, to all others),
    # func is a last check that gets the event.
    class Builder
      attr_reader :chats, :blacklist_chats, :func

      def initialize(chats: nil, blacklist_chats: false, func: nil)
        @chats = chats
        @blacklist_chats = blacklist_chats ? true : false
        @func = func
        @chat_ids = nil
        @resolved = false
      end

      # The event's name, which also keys the events one update builds (Telethon's EventBuilderDict).
      def kind
        "Builder"
      end

      def resolved?
        @resolved
      end

      def resolve(client)
        return if @resolved

        resolve_ids(client)
        @resolved = true
      end

      # The event for an update, or nil. self_id is the logged-in user's.
      def build(_update, _self_id)
        nil
      end

      def filter(event)
        return false unless @resolved

        if @chat_ids
          inside = @chat_ids.key?(event.chat_id)
          return false if inside == @blacklist_chats
        end
        return true unless @func

        @func.call(event) ? true : false
      end

      private

      def resolve_ids(client)
        @chat_ids = Events.id_set(client, @chats)
      end
    end

    # Telethon's EventCommon with its ChatGetter: the chat an event happened in, and the update and
    # entities it came with.
    class Common
      attr_reader :client, :original_update, :entities, :chat_peer

      def initialize(chat_peer = nil, message_id = nil, broadcast = nil)
        @chat_peer = chat_peer
        @message_id = message_id
        @broadcast = broadcast
        @client = nil
        @original_update = nil
        @entities = {}
        @chat = nil
      end

      def attach(client, update, entities)
        @client = client
        @original_update = update
        @entities = entities
        self
      end

      def kind
        "Event"
      end

      def chat_id
        @chat_peer.nil? ? nil : Events.peer_id_of(@chat_peer)
      end

      def private?
        id = chat_id
        !id.nil? && id.positive?
      end

      # A basic group or a megagroup: true, false, or nil for a channel whose kind is not known yet.
      def group?
        id = chat_id
        return false if id.nil? || id.positive?
        return true if id > -Client::CHANNEL_BASE

        broadcast = @broadcast
        broadcast = chat["broadcast"] ? true : false if broadcast.nil? && chat
        broadcast.nil? ? nil : !broadcast
      end

      def channel?
        id = chat_id
        !id.nil? && id <= -Client::CHANNEL_BASE
      end

      # The chat as the update gave it, or nil; get_chat fetches it when it did not.
      def chat
        id = chat_id
        id && @entities[id]
      end

      def get_chat
        @chat ||= chat || (chat_id && @client.get_entity(chat_id))
      end

      def input_chat
        id = chat_id
        id && @client.input_peer(id)
      end

      def respond(text)
        @client.send_message(chat_id, text)
      end

      def to_s
        "#<Telethon::Events::#{kind} chat=#{chat_id.inspect}>"
      end

      def inspect
        to_s
      end
    end
  end
end
