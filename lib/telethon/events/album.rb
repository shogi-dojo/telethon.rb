# frozen_string_literal: true

module Telethon
  module Events
    # Telethon's events.Album: the messages of one album (a grouped_id) as one event. They arrive as
    # separate updates, so the client holds each album until half a second passes with no new part
    # (Telethon's AlbumHack), then hands it to the Album handlers.
    class Album < Builder
      DELAY = 0.5

      def kind
        "Album"
      end

      def build(update, _self_id)
        return nil unless %w[updateNewMessage updateNewChannelMessage].include?(update.name)

        message = update["message"]
        return nil unless message.is?("message") && message["grouped_id"]

        Album::Event.new([message])
      end

      # Only a complete album: a single part waits for the rest.
      def filter(event)
        return false unless event.messages.size > 1

        super
      end

      class Event < Common
        attr_reader :messages, :sender_id

        def initialize(raws)
          first = raws[0]
          super(first["peer_id"], first["id"], first["post"] ? true : false)
          @sender_id = Client.sender_id(first)
          @messages = raws.map { |raw| Message.new(raw) }
        end

        def kind
          "Album"
        end

        def attach(client, update, entities)
          super
          @messages.each { |m| m.attach(client, entities) }
          self
        end

        # Adds the parts of another event of the same album.
        def extend_with(other)
          other.messages.each { |m| @messages << m }
        end

        def grouped_id
          @messages[0].grouped_id
        end

        def size
          @messages.size
        end

        def [](index)
          @messages[index]
        end

        def each
          @messages.each { |m| yield m }
        end

        def sender
          @entities[@sender_id]
        end

        # The caption: the first part's text that is not empty.
        def text
          found = @messages.find { |m| !m.text.empty? }
          found ? found.text : ""
        end

        def raw_text
          text
        end

        def reply? = @messages[0].reply?
        def fwd_from = @messages[0].fwd_from
        def get_reply_message = @messages[0].get_reply_message
        def respond(text) = @messages[0].respond(text)
        def reply(text) = @messages[0].reply(text)

        def forward_to(target, drop_author: false)
          @client.forward_messages(target, @messages.map { |m| m.id }, chat_id, drop_author: drop_author)
        end

        # Edits the part that has the caption, else the first.
        def edit(text)
          found = @messages.find { |m| !m.raw_text.empty? } || @messages[0]
          found.edit(text)
        end

        def delete(revoke: true)
          @client.delete_messages(chat_id, @messages.map { |m| m.id }, revoke: revoke)
        end
      end
    end
  end
end
