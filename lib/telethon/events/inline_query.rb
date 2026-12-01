# frozen_string_literal: true

module Telethon
  module Events
    # Telethon's events.InlineQuery: fires when a user queries a bot inline (updateBotInlineQuery).
    class InlineQuery < Builder
      def initialize(users: nil, blacklist_users: false, func: nil, pattern: nil)
        super(chats: users, blacklist_chats: blacklist_users, func: func)
        if !pattern.nil? && !pattern.is_a?(String) && !pattern.is_a?(Regexp) && !pattern.is_a?(Proc)
          raise ArgumentError, "Invalid pattern type given"
        end
        @pattern_regexp = pattern.is_a?(String) ? Regexp.new(pattern) : (pattern.is_a?(Regexp) ? pattern : nil)
        @pattern_proc = pattern.is_a?(Proc) ? pattern : nil
      end

      def kind
        "InlineQuery"
      end

      def build(update, _self_id)
        return nil unless update.is?("updateBotInlineQuery")

        InlineQuery::Event.new(update)
      end

      def filter(event)
        if @pattern_regexp || @pattern_proc
          match = match_pattern(event.text)
          return false unless match

          event.pattern_match = match
        end
        super
      end

      private

      def match_pattern(text)
        return @pattern_proc.call(text) if @pattern_proc

        m = @pattern_regexp.match(text)
        m && m.begin(0).zero? ? m : nil
      end

      public

      class Event < Common
        attr_reader :query
        attr_accessor :pattern_match

        def initialize(query)
          super(TL.make("peerUser", "user_id" => query["user_id"]))
          @query = query
          @pattern_match = nil
          @sender = nil
          @answered = false
        end

        def kind
          "InlineQuery"
        end

        def id
          @query["query_id"]
        end

        def text
          @query["query"]
        end

        def offset
          @query["offset"]
        end

        def geo
          @query["geo"]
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

        def builder
          InlineBuilder.new(@client)
        end

        def answer(results = nil, cache_time: 0, gallery: false, next_offset: nil,
                   private: false, switch_pm: nil, switch_pm_param: "")
          return nil if @answered

          @answered = true
          pm = switch_pm ? TL.make("inlineBotSwitchPM", "text" => switch_pm, "start_param" => switch_pm_param) : nil
          @client.call(TL.make("messages.setInlineBotResults",
                               "query_id" => id, "results" => results || [],
                               "cache_time" => cache_time, "gallery" => gallery ? true : false,
                               "next_offset" => next_offset, "private" => private ? true : false,
                               "switch_pm" => pm))
        end
      end
    end
  end
end
