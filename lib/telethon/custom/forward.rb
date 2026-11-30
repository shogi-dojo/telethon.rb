# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/forward.py: where a forwarded message came from. A user it came from is the
  # sender; a chat or channel is the chat. The messageFwdHeader is in original_fwd, and its fields
  # through [].
  class Forward
    include ChatGetter
    include SenderGetter

    attr_reader :original_fwd, :client

    def initialize(client, original, entities)
      @original_fwd = original
      @client = client
      @sender_id = nil
      @sender = nil
      @input_sender = nil
      @chat_peer = nil
      @chat = nil
      @input_chat = nil
      @broadcast = nil
      from = original["from_id"]
      return unless from

      if from.is?("peerUser")
        @sender_id = Client.peer_id(from)
        @sender = entities[@sender_id]
      else
        @chat_peer = from
        @chat = entities[Client.peer_id(from)]
      end
    end

    def [](key)
      @original_fwd[key]
    end

    def date
      @original_fwd["date"]
    end

    def from_name
      @original_fwd["from_name"]
    end

    def channel_post
      @original_fwd["channel_post"]
    end

    def post_author
      @original_fwd["post_author"]
    end

    def to_s
      "#<Telethon::Forward sender=#{@sender_id.inspect} chat=#{chat_id.inspect}>"
    end

    def inspect
      to_s
    end
  end
end
