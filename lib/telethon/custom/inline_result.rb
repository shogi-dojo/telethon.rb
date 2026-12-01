# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/inlineresult.py: one result from client.inline_query.
  class InlineResult
    ARTICLE = "article"
    PHOTO = "photo"
    GIF = "gif"
    VIDEO = "video"
    VIDEO_GIF = "mpeg4_gif"
    AUDIO = "audio"
    DOCUMENT = "document"
    LOCATION = "location"
    VENUE = "venue"
    CONTACT = "contact"
    GAME = "game"

    attr_reader :result

    def initialize(client, original, query_id = nil, entity: nil)
      @client = client
      @result = original
      @query_id = query_id
      @entity = entity
    end

    def type
      @result["type"]
    end

    # def, not attr_reader (Spinel rule: DEVELOPING.md).
    def message
      @result["send_message"]
    end

    def title
      @result["title"]
    end

    def description
      @result["description"]
    end

    def url
      @result.is?("botInlineResult") ? @result["url"] : nil
    end

    def photo
      if @result.is?("botInlineResult")
        @result["thumb"]
      elsif @result.is?("botInlineMediaResult")
        @result["photo"]
      end
    end

    def document
      if @result.is?("botInlineResult")
        @result["content"]
      elsif @result.is?("botInlineMediaResult")
        @result["document"]
      end
    end

    def click(entity = nil, reply_to: nil, silent: false, clear_draft: false, hide_via: false, background: nil)
      peer = if entity
               @client.get_input_entity(entity)
             elsif @entity
               @entity
             else
               raise ArgumentError, "You must provide the entity where the result should be sent to"
             end
      reply_id = reply_to.is_a?(Message) ? reply_to.id : reply_to
      @client.send_inline_bot_result(peer, @query_id, @result["id"],
                                     reply_to: reply_id, silent: silent, clear_draft: clear_draft,
                                     hide_via: hide_via, background: background)
    end

    def download_media(file = nil, thumb: nil, progress_callback: nil)
      target = document || photo
      return nil unless target

      @client.download_media(target, file, thumb: thumb, progress_callback: progress_callback)
    end
  end

  # Telethon's tl/custom/inlineresults.py: list of InlineResult from messages.getInlineBotResults.
  class InlineResults < Array
    attr_reader :result, :query_id, :cache_time, :users, :gallery, :next_offset, :switch_pm

    def initialize(client, original, entity: nil)
      super(original["results"].map { |r| InlineResult.new(client, r, original["query_id"], entity: entity) })
      @result = original
      @query_id = original["query_id"]
      @cache_time = original["cache_time"]
      @valid_until = Time.now.to_f + @cache_time
      @users = original["users"]
      @gallery = original["gallery"] ? true : false
      @next_offset = original["next_offset"]
      @switch_pm = original["switch_pm"]
    end

    def results_valid?
      Time.now.to_f < @valid_until
    end
  end
end
