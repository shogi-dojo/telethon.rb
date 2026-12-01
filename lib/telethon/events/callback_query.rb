# frozen_string_literal: true

module Telethon
  module Events
    # Telethon's events.CallbackQuery: fires when a user clicks an inline callback button on a
    # message sent by a bot (updateBotCallbackQuery) or via inline mode (updateInlineBotCallbackQuery).
    class CallbackQuery < Builder
      def initialize(chats: nil, blacklist_chats: false, func: nil, data: nil, pattern: nil)
        super(chats: chats, blacklist_chats: blacklist_chats, func: func)
        raise ArgumentError, "Only pass either data or pattern, not both." if !data.nil? && !pattern.nil?

        @match_bytes = nil
        @match_regexp = nil
        @match_proc = nil
        if !data.nil?
          if data.is_a?(String)
            @match_bytes = data.b
          elsif data.is_a?(Regexp)
            @match_regexp = data
          elsif data.is_a?(Proc)
            @match_proc = data
          else
            raise ArgumentError, "Invalid data type given"
          end
        elsif !pattern.nil?
          if pattern.is_a?(String)
            @match_regexp = Regexp.new(pattern)
          elsif pattern.is_a?(Regexp)
            @match_regexp = pattern
          elsif pattern.is_a?(Proc)
            @match_proc = pattern
          else
            raise ArgumentError, "Invalid pattern type given"
          end
        end
        @no_check = chats.nil? && func.nil? && @match_bytes.nil? && @match_regexp.nil? && @match_proc.nil?
      end

      def kind
        "CallbackQuery"
      end

      def build(update, _self_id)
        case update.name
        when "updateBotCallbackQuery"
          CallbackQuery::Event.new(update, update["peer"], update["msg_id"])
        when "updateInlineBotCallbackQuery"
          mid, pid = [update["msg_id"]["id"]].pack("q<").unpack("l<l<")
          peer = pid.negative? ? TL.make("peerChannel", "channel_id" => -pid) : TL.make("peerUser", "user_id" => pid)
          CallbackQuery::Event.new(update, peer, mid)
        end
      end

      def filter(event)
        return true if @no_check
        return false unless @resolved

        if @chat_ids
          inside = @chat_ids.key?(event.chat_instance)
          inside ||= !event.chat_id.nil? && @chat_ids.key?(event.chat_id)
          return false if inside == @blacklist_chats
        end

        payload = event.data
        if @match_bytes
          return false unless payload == @match_bytes
        elsif @match_regexp
          return false if payload.nil?

          m = match_bytes_regexp(@match_regexp, payload)
          return false unless m

          event.data_match = m
          event.pattern_match = m
        elsif @match_proc
          fn = @match_proc
          m = fn.call(payload)
          return false unless m

          event.data_match = m
          event.pattern_match = m
        end

        return true unless @func

        fn = @func
        fn.call(event) ? true : false
      end

      private

      def match_bytes_regexp(regexp, bytes)
        text = bytes.dup.force_encoding(Encoding::UTF_8)
        text = bytes unless text.valid_encoding?
        m = regexp.match(text)
        m && m.begin(0).zero? ? m : nil
      end

      public

      class Event < Common
        attr_reader :query
        attr_accessor :data_match, :pattern_match

        def initialize(query, peer, msg_id)
          super(peer, msg_id)
          @query = query
          @data_match = nil
          @pattern_match = nil
          @msg = nil
          @sender = nil
          @answered = false
        end

        def kind
          "CallbackQuery"
        end

        def id
          @query["query_id"]
        end

        def message_id
          @message_id
        end

        def data
          @query["data"]
        end

        def chat_instance
          @query["chat_instance"]
        end

        def sender_id
          @query["user_id"]
        end

        def sender
          @entities[sender_id]
        end

        def get_sender
          @sender ||= sender || @client.get_entity(sender_id)
        end

        def via_inline?
          @query.is?("updateInlineBotCallbackQuery")
        end

        def via_inline
          via_inline?
        end

        def get_message
          return @msg unless @msg.nil?

          chat = channel? ? input_chat : nil
          @msg = @client.get_messages(chat, ids: @message_id)
        rescue Error
          nil
        end

        def answer(message = nil, cache_time: 0, url: nil, alert: false)
          return nil if @answered

          @answered = true
          @client.call(TL.make("messages.setBotCallbackAnswer",
                               "query_id" => id, "cache_time" => cache_time,
                               "alert" => alert ? true : false, "message" => message, "url" => url))
        end

        def respond(text, parse_mode: :default, link_preview: true, silent: false, buttons: nil)
          answer
          @client.send_message(chat_id, text, parse_mode: parse_mode, link_preview: link_preview,
                                              silent: silent, buttons: buttons)
        end

        def reply(text, parse_mode: :default, link_preview: true, silent: false, buttons: nil)
          answer
          @client.send_message(chat_id, text, reply_to: @message_id, parse_mode: parse_mode,
                                              link_preview: link_preview, silent: silent, buttons: buttons)
        end

        def edit(text, parse_mode: :default, link_preview: true, buttons: nil)
          answer
          if via_inline?
            msg_text, ents = @client.parse_message_text(text, parse_mode)
            @client.call(TL.make("messages.editInlineBotMessage",
                                 "id" => @query["msg_id"], "message" => msg_text, "entities" => ents,
                                 "no_webpage" => !link_preview,
                                 "reply_markup" => @client.build_reply_markup(buttons)))
          else
            @client.edit_message(chat_id, @message_id, text, parse_mode: parse_mode,
                                                             link_preview: link_preview, buttons: buttons)
          end
        end

        def delete(revoke: true)
          answer
          raise ArgumentError, "Inline messages cannot be deleted" if via_inline?

          @client.delete_messages(chat_id, [@message_id], revoke: revoke)
        end
      end
    end
  end
end
