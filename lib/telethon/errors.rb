# frozen_string_literal: true

module Telethon
  class Error < StandardError
  end

  # The server's answer did not pass a check MTProto requires; the connection is not to be trusted.
  class SecurityError < Error
  end

  # The transport closed or answered with an error code (e.g. -404 for an unknown auth key).
  class TransportError < Error
    attr_reader :code

    def initialize(message, code = 0)
      super(message)
      @code = code
    end
  end

  # An rpc_error from Telegram, such as FLOOD_WAIT_30 or PHONE_CODE_INVALID.
  class RPCError < Error
    attr_reader :code, :name, :value, :request

    def initialize(code, message, request = "")
      @code = code
      @request = request
      # FLOOD_WAIT_30 -> name FLOOD_WAIT, value 30; PHONE_MIGRATE_4 -> PHONE_MIGRATE, 4.
      match = message.match(/\A(.*?)_(\d+)\z/)
      if match
        @name = match[1]
        @value = match[2].to_i
      else
        @name = message
        @value = 0
      end
      super("#{message} (#{code}) in #{request}")
    end

    def message_text
      @value.zero? ? @name : "#{@name}_#{@value}"
    end

    def migrate?
      @code == 303 && @name.end_with?("_MIGRATE")
    end

    def flood_wait?
      @name == "FLOOD_WAIT" || @name == "FLOOD_PREMIUM_WAIT"
    end
  end

  # A Conversation's wait ran past its timeout (Telethon raises asyncio.TimeoutError).
  class TimeoutError < Error
  end

  # A Conversation's wait was cancelled, or the conversation used after it was (asyncio.CancelledError).
  class CancelledError < Error
  end

  # An exclusive Conversation was opened in a chat that has one open already.
  class AlreadyInConversationError < Error
  end
end
