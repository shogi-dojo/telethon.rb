# frozen_string_literal: true

module Telethon
  # Telethon's extensions/html.py: <b>/<strong>, <i>/<em>, <u>, <s>/<del>, <blockquote [expandable]>,
  # <code>, <pre> (with <code class="language-x"> inside for the language), <a href>, and
  # <tg-emoji emoji-id>. Telethon reads the markup with Python's HTMLParser; HTML::Tokenizer here does
  # the part of it these tags need.
  module HTML
    # Python's html.escape: &, <, >, " and '.
    def self.escape(text)
      text.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;").gsub("'", "&#x27;")
    end

    def self.escape_units(units)
      Text.units(escape(Text.string(units)))
    end

    # Answers [text, entities] for the HTML message.
    def self.parse(html)
      return [html, []] if html.nil? || html.empty?

      parser = Parser.new
      Tokenizer.new(Text.units(html), parser).run
      text = Text.strip(parser.text, parser.entities)
      entities = parser.entities.reverse
      sorted = []
      entities.each do |e|
        k = sorted.size
        k -= 1 while k.positive? && sorted[k - 1].offset > e.offset
        sorted.insert(k, e)
      end
      [Text.string(text), sorted.map(&:to_tl)]
    end

    # Telethon's HTMLToTelegramParser: builds the text and the entities from the tags.
    class Parser
      attr_reader :text, :entities

      def initialize
        @text = []
        @entities = []
        @building = {}
        @building_order = []
        @open_tags = []
        @open_meta = []
      end

      def start_tag(tag, attrs, raw)
        @open_tags.unshift(tag)
        @open_meta.unshift(nil)
        name = nil
        field = nil
        value = nil
        case tag
        when "strong", "b" then name = "messageEntityBold"
        when "em", "i" then name = "messageEntityItalic"
        when "u" then name = "messageEntityUnderline"
        when "del", "s" then name = "messageEntityStrike"
        when "blockquote"
          name = "messageEntityBlockquote"
          if attrs.key?("expandable")
            field = "collapsed"
            value = true
          end
        when "code"
          pre = @building["pre"]
          if pre
            klass = attrs["class"]
            pre.value = klass[9..] || "" if klass
          else
            name = "messageEntityCode"
          end
        when "pre"
          name = "messageEntityPre"
          field = "language"
          value = ""
        when "a"
          return unless attrs.key?("href")

          url = attrs["href"] || ""
          if url.start_with?("mailto:")
            url = url[7..]
            name = "messageEntityEmail"
          elsif raw == url
            name = "messageEntityUrl"
          else
            name = "messageEntityTextUrl"
            field = "url"
            value = url
            url = nil
          end
          @open_meta[0] = url
        when "tg-emoji"
          id = attrs["emoji-id"]
          return unless id && id.match?(/\A\s*[-+]?\d+(_\d+)*\s*\z/)

          name = "messageEntityCustomEmoji"
          field = "document_id"
          value = id.delete("_").to_i
        end
        return unless name && !@building.key?(tag)

        @building[tag] = Text::Entity.new(name, @text.size, 0, field, value)
        @building_order << tag
      end

      def data(units)
        if @open_tags[0] == "a"
          url = @open_meta[0]
          units = Text.units(url) if url
        end
        @building_order.each { |tag| @building[tag].length += units.size }
        @text.concat(units)
      end

      def end_tag(tag)
        @open_tags.shift
        @open_meta.shift
        entity = @building.delete(tag)
        return unless entity

        @building_order.delete(tag)
        @entities << entity
      end
    end

    # The part of Python's HTMLParser (convert_charrefs=True) Telethon's parser relies on: start, end
    # and self-closing tags with their attributes, text with character references resolved, comments
    # and declarations skipped, and <script>/<style> content read as raw text.
    class Tokenizer
      LT = 0x3C
      GT = 0x3E
      SLASH = 0x2F
      BANG = 0x21
      QUESTION = 0x3F
      AMP = 0x26
      EQUALS = 0x3D
      QUOTE = 0x22
      APOSTROPHE = 0x27
      WHITESPACE = [0x20, 0x09, 0x0A, 0x0D, 0x0C].freeze
      NAME_END = [0x20, 0x09, 0x0A, 0x0D, 0x0C, 0x2F, 0x3E, 0x00].freeze

      def initialize(units, parser)
        @s = units
        @parser = parser
        @cdata = nil
      end

      def run
        i = 0
        text_start = 0
        while i < @s.size
          if @cdata
            close = cdata_end(i)
            flush_raw(i, close)
            i = close
            text_start = i
            @cdata = nil
            next
          end
          unless @s[i] == LT
            i += 1
            next
          end
          flush(text_start, i)
          text_start = i
          finish = markup_end(i)
          if finish
            i = finish
            text_start = i
          else
            i += 1
          end
        end
        flush(text_start, @s.size)
      end

      private

      def letter?(unit)
        unit && ((unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A))
      end

      def space?(unit)
        WHITESPACE.include?(unit)
      end

      def lower(units)
        Text.string(units).downcase
      end

      def flush(from, to)
        return if to <= from

        @parser.data(unescape(@s[from...to]))
      end

      def flush_raw(from, to)
        @parser.data(@s[from...to]) if to > from
      end

      # Where the markup that starts with the "<" at i ends, having handed it to the parser; nil when
      # it is no markup, which leaves the "<" as text.
      def markup_end(i)
        nxt = @s[i + 1]
        if letter?(nxt)
          start_tag(i)
        elsif nxt == SLASH
          end_tag(i)
        elsif nxt == BANG || nxt == QUESTION
          skip_to_gt(i)
        end
      end

      def skip_to_gt(i)
        if Text.starts_at?(@s, i, Text.units("<!--"))
          close = Text.find(@s, Text.units("-->"), i + 4)
          return close ? close + 3 : nil
        end
        close = gt_from(i + 2)
        close ? close + 1 : nil
      end

      def gt_from(k)
        k += 1 while k < @s.size && @s[k] != GT
        k < @s.size ? k : nil
      end

      def start_tag(i)
        j = i + 1
        j += 1 while j < @s.size && !NAME_END.include?(@s[j])
        tag = lower(@s[i + 1...j])
        attrs = {}
        loop do
          j += 1 while j < @s.size && (space?(@s[j]) || (@s[j] == SLASH && @s[j + 1] != GT))
          return nil if j >= @s.size
          break if @s[j] == GT || (@s[j] == SLASH && @s[j + 1] == GT)

          k = j + 1
          k += 1 while k < @s.size && !space?(@s[k]) && ![SLASH, EQUALS, GT].include?(@s[k])
          name = lower(@s[j...k])
          value = nil
          m = k
          m += 1 while m < @s.size && space?(@s[m])
          if @s[m] == EQUALS
            m += 1 while m < @s.size && @s[m] == EQUALS
            m += 1 while m < @s.size && space?(@s[m])
            if @s[m] == QUOTE || @s[m] == APOSTROPHE
              quote = @s[m]
              close = m + 1
              close += 1 while close < @s.size && @s[close] != quote
              return nil if close >= @s.size

              value = Text.string(unescape(@s[m + 1...close]))
              k = close + 1
            else
              close = m
              close += 1 while close < @s.size && @s[close] != GT && !space?(@s[close])
              value = Text.string(unescape(@s[m...close]))
              k = close
            end
          end
          attrs[name] = value unless attrs.key?(name)
          j = k
        end
        self_closing = @s[j] == SLASH
        finish = self_closing ? j + 2 : j + 1
        @parser.start_tag(tag, attrs, Text.string(@s[i...finish]))
        if self_closing
          @parser.end_tag(tag)
        elsif %w[script style].include?(tag)
          @cdata = tag
        end
        finish
      end

      def end_tag(i)
        close = gt_from(i + 2)
        return nil unless close
        return close + 1 unless letter?(@s[i + 2])

        j = i + 2
        j += 1 while j < close && !NAME_END.include?(@s[j])
        @parser.end_tag(lower(@s[i + 2...j]))
        close + 1
      end

      # Where the raw text of a <script> or <style> ends: at its closing tag, or the end of input.
      def cdata_end(i)
        found = Text.find(@lower ||= @s.map { |u| u >= 0x41 && u <= 0x5A ? u + 32 : u }, Text.units("</#{@cdata}"), i)
        found || @s.size
      end

      # Python's html.unescape for the references messages use: numeric ones and the common names.
      NAMED = { "amp" => 0x26, "lt" => 0x3C, "gt" => 0x3E, "quot" => 0x22, "apos" => 0x27, "nbsp" => 0xA0 }.freeze
      CP1252 = { 0x80 => 0x20AC, 0x82 => 0x201A, 0x83 => 0x0192, 0x84 => 0x201E, 0x85 => 0x2026, 0x86 => 0x2020,
                 0x87 => 0x2021, 0x88 => 0x02C6, 0x89 => 0x2030, 0x8A => 0x0160, 0x8B => 0x2039, 0x8C => 0x0152,
                 0x8E => 0x017D, 0x91 => 0x2018, 0x92 => 0x2019, 0x93 => 0x201C, 0x94 => 0x201D, 0x95 => 0x2022,
                 0x96 => 0x2013, 0x97 => 0x2014, 0x98 => 0x02DC, 0x99 => 0x2122, 0x9A => 0x0161, 0x9B => 0x203A,
                 0x9C => 0x0153, 0x9E => 0x017E, 0x9F => 0x0178 }.freeze

      def unescape(units)
        return units unless units.include?(AMP)

        text = Text.string(units)
        out = text.gsub(/&(#[0-9]+;?|#[xX][0-9a-fA-F]+;?|[a-zA-Z]+;?)/) do |ref|
          body = ref[1..].delete_suffix(";")
          if body.start_with?("#")
            code = body[1] == "x" || body[1] == "X" ? body[2..].to_i(16) : body[1..].to_i
            code = CP1252[code] || code
            code = 0xFFFD if code.zero? || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)
            [code].pack("U")
          elsif NAMED.key?(body) && (ref.end_with?(";") || body != "apos")
            [NAMED[body]].pack("U")
          else
            ref
          end
        end
        Text.units(out)
      end
    end

    FORMATTERS = { "messageEntityBold" => %w[<strong> </strong>], "messageEntityItalic" => %w[<em> </em>],
                   "messageEntityCode" => %w[<code> </code>], "messageEntityUnderline" => %w[<u> </u>],
                   "messageEntityStrike" => %w[<del> </del>] }.freeze

    # The HTML for text with these TL entities, the reverse of parse.
    def self.unparse(text, entities)
      return text if text.nil? || text.empty?
      return escape(text) if entities.nil? || entities.empty?

      units = Text.units(text)
      insert_at = []
      entities.each_with_index do |entity, i|
        s = entity["offset"]
        e = s + entity["length"]
        pair = formatter(entity, Text.string(units[s...e] || []))
        next unless pair

        insert_at << [s, i, pair[0]]
        insert_at << [e, -i, pair[1]]
      end
      insert_at = Text.sorted_insertions(insert_at)
      bound = units.size
      until insert_at.empty?
        at, _, what = insert_at.pop
        at += 1 while Text.within_surrogate?(units, at)
        units = units[0, at] + Text.units(what) + escape_units(units[at...bound] || []) + Text.from(units, bound)
        bound = at
      end
      Text.string(escape_units(units[0, bound]) + Text.from(units, bound))
    end

    def self.formatter(entity, inner)
      pair = FORMATTERS[entity.name]
      return pair if pair

      case entity.name
      when "messageEntityBlockquote"
        [entity["collapsed"] ? "<blockquote expandable>" : "<blockquote>", "</blockquote>"]
      when "messageEntityPre"
        # Telethon's closing half is "{}\n    </code>\n</pre>", a format string never formatted; the
        # port leaves the "{}" out (DEVELOPING.md).
        ["<pre>\n    <code class='language-#{entity['language']}'>\n        ", "\n    </code>\n</pre>"]
      when "messageEntityEmail" then ["<a href=\"mailto:#{inner}\">", "</a>"]
      when "messageEntityUrl" then ["<a href=\"#{inner}\">", "</a>"]
      when "messageEntityTextUrl" then ["<a href=\"#{escape(entity['url'])}\">", "</a>"]
      when "messageEntityMentionName" then ["<a href=\"tg://user?id=#{entity['user_id']}\">", "</a>"]
      when "messageEntityCustomEmoji" then ["<tg-emoji emoji-id=\"#{entity['document_id']}\">", "</tg-emoji>"]
      end
    end
  end
end
