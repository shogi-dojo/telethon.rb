# frozen_string_literal: true

module Telethon
  # Telethon's extensions/markdown.py: its own small markdown, without nesting. **bold**, __italic__,
  # ~~strike~~, `code`, ```pre``` and [text](url); a tg://user?id=N url mentions that user.
  module Markdown
    # Longest first, as Telethon tries them: ``` is not read as three code delimiters.
    DEFAULT_DELIMITERS = [["```", "messageEntityPre"], ["**", "messageEntityBold"], ["__", "messageEntityItalic"],
                          ["~~", "messageEntityStrike"], ["`", "messageEntityCode"]].freeze

    OPEN_BRACKET = 0x5B
    CLOSE_BRACKET = 0x5D
    OPEN_PAREN = 0x28
    CLOSE_PAREN = 0x29

    # Answers [text, entities]: the text without the markup, and the TL entities it stood for.
    # delimiters is a list of [delimiter, entity name] pairs, tried in order; an empty one parses nothing.
    def self.parse(message, delimiters = nil)
      return [message, []] if message.nil? || message.empty?
      return [message, []] if delimiters && delimiters.empty?

      delims = []
      (delimiters || DEFAULT_DELIMITERS).each do |d|
        at = delims.size
        at -= 1 while at.positive? && delims[at - 1][0].size < d[0].size
        delims.insert(at, [Text.units(d[0]), d[1]])
      end
      text = Text.units(message)
      result = []
      i = 0
      while i < text.size
        delim = delims.find { |d| Text.starts_at?(text, i, d[0]) }
        if delim
          size = delim[0].size
          finish = Text.find(text, delim[0], i + size + 1)
          if finish
            text = text[0, i] + text[i + size...finish] + Text.from(text, finish + size)
            result.each do |ent|
              next unless ent.offset + ent.length > i

              ent.length -= ent.offset <= i && ent.offset + ent.length >= finish + size ? size * 2 : size
            end
            name = delim[1]
            result << if name == "messageEntityPre"
                        Text::Entity.new(name, i, finish - i - size, "language", "")
                      else
                        Text::Entity.new(name, i, finish - i - size)
                      end
            i = finish - size if %w[messageEntityCode messageEntityPre].include?(name)
            next
          end
        else
          link = url_at(text, i)
          if link
            inner = text[i + 1...link[0]]
            url = text[link[0] + 2...link[1]]
            text = text[0, i] + inner + Text.from(text, link[1] + 1)
            removed = link[1] + 1 - i - inner.size
            result.each { |ent| ent.length -= removed if ent.offset + ent.length > i }
            result << Text::Entity.new("messageEntityTextUrl", i, inner.size, "url", Text.string(url))
            i += inner.size
            next
          end
        end
        i += 1
      end
      text = Text.strip(text, result)
      [Text.string(text), result.map(&:to_tl)]
    end

    # Telethon's [text](url) regexp, \[([^]]*?)\]\(([\s\S]*?)\), matched at i: answers the indexes of
    # the "]" and of the closing ")", or nil.
    def self.url_at(text, i)
      return nil unless text[i] == OPEN_BRACKET

      close = i + 1
      close += 1 while close < text.size && text[close] != CLOSE_BRACKET
      return nil unless close + 1 < text.size && text[close + 1] == OPEN_PAREN

      paren = close + 2
      paren += 1 while paren < text.size && text[paren] != CLOSE_PAREN
      paren < text.size ? [close, paren] : nil
    end

    # The markdown for text with these TL entities, the reverse of parse.
    def self.unparse(text, entities, delimiters = nil)
      return text if text.nil? || text.empty? || entities.nil? || entities.empty?
      return text if delimiters && delimiters.empty?

      by_name = {}
      (delimiters || DEFAULT_DELIMITERS).each { |d| by_name[d[1]] = d[0] }
      units = Text.units(text)
      insert_at = []
      entities.each_with_index do |entity, i|
        s = entity["offset"]
        e = s + entity["length"]
        delimiter = by_name[entity.name]
        if delimiter
          insert_at << [s, i, delimiter]
          insert_at << [e, -i, delimiter]
        else
          url = if entity.is?("messageEntityTextUrl")
                  entity["url"]
                elsif entity.is?("messageEntityMentionName")
                  "tg://user?id=#{entity['user_id']}"
                end
          if url
            insert_at << [s, i, "["]
            insert_at << [e, -i, "](#{url})"]
          end
        end
      end
      Text.insert_all(units, Text.sorted_insertions(insert_at))
    end
  end
end
