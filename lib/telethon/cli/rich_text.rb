# frozen_string_literal: true

module Telethon
  module CLI
    # Pure UTF-16 rich-text helpers for tg: unparsing messages into html/markdown, serializing and
    # coercing TL MessageEntity JSON, splicing entities across substring edits, and preserving
    # existing formatting across full-message text edits.
    module RichText
      STYLE_ENTITIES = %w[
        messageEntityBold messageEntityItalic messageEntityUnderline messageEntityStrike
        messageEntityCode messageEntityPre messageEntitySpoiler messageEntityBlockquote
      ].freeze

      LINK_ENTITIES = %w[
        messageEntityUrl messageEntityTextUrl messageEntityEmail
        messageEntityMentionName inputMessageEntityMentionName
      ].freeze

      MAX_LCS_CELLS = 250_000

      module_function

      # Formats text with entities as "plain", "html", or "markdown".
      def format(text, entities, mode = "plain")
        raw = text || ""
        return raw if raw.empty? || mode.nil? || mode == "plain"

        case mode
        when "html" then HTML.unparse(raw, entities)
        when "markdown" then Markdown.unparse(raw, entities)
        else raise ArgumentError, "Unknown format mode #{mode.inspect}"
        end
      end

      # Converts TL MessageEntity objects into plain JSON-compatible Hashes.
      def serialize_entities(entities)
        return [] if entities.nil? || entities.empty?

        out = []
        entities.each { |e| out << Call.to_json_value(e) }
        out
      end

      # Validates --entities JSON syntax and top-level array shape before connecting.
      def parse_entities_json(json_text)
        parsed = begin
                   JSON.parse(json_text.to_s)
                 rescue JSON::ParserError => e
                   raise UsageError, "invalid --entities JSON: #{e.message}"
                 end
        raise UsageError, "--entities must be a JSON array" unless parsed.is_a?(Array)

        parsed
      end

      # Coerces a JSON array of TL MessageEntity objects for send/edit requests, upgrading
      # messageEntityMentionName (from read/export) to inputMessageEntityMentionName when possible.
      def coerce_entities(json_text, client)
        parsed = parse_entities_json(json_text)
        entities = Call.coerce("Vector<MessageEntity>", parsed, "--entities", client)
        resolve_mention_entities(entities, client)
      end

      def resolve_mention_entities(entities, client)
        out = []
        (entities || []).each { |e| out << resolve_mention_entity(e, client) }
        out
      end

      # Adjusts old_entities when replacing UTF-16 range [start_unit, end_unit) with a replacement
      # of UTF-16 length replacement_len (carrying new_entities whose offsets are relative to 0).
      def splice_entities(old_entities, start_unit, end_unit, replacement_len, new_entities = [])
        delta = replacement_len - (end_unit - start_unit)
        has_new_link = any_link_entity?(new_entities)
        kept = []

        (old_entities || []).each do |entity|
          s = entity["offset"]
          len = entity["length"]
          next if len.nil? || len <= 0

          e = s + len
          if e <= start_unit
            kept << clone_entity(entity, s, len)
          elsif s >= end_unit
            kept << clone_entity(entity, s + delta, len)
          elsif s < start_unit && e > end_unit
            new_len = len + delta
            if new_len.positive? && !(has_new_link && LINK_ENTITIES.include?(entity.name))
              kept << clone_entity(entity, s, new_len)
            end
          elsif s <= start_unit && e >= end_unit
            exact = (s == start_unit && e == end_unit)
            if STYLE_ENTITIES.include?(entity.name)
              new_len = len + delta
              kept << clone_entity(entity, s, new_len) if new_len.positive?
            elsif !exact && entity.is?("messageEntityTextUrl") && !has_new_link
              new_len = len + delta
              kept << clone_entity(entity, s, new_len) if new_len.positive?
            end
          elsif s < start_unit && e > start_unit && e < end_unit
            trimmed = start_unit - s
            kept << clone_entity(entity, s, trimmed) if trimmed.positive?
          elsif s > start_unit && s < end_unit && e > end_unit
            trimmed = e - end_unit
            kept << clone_entity(entity, start_unit + replacement_len, trimmed) if trimmed.positive?
          end
        end

        shifted_new = []
        (new_entities || []).each do |entity|
          len = entity["length"]
          next if len.nil? || len <= 0

          shifted_new << clone_entity(entity, entity["offset"] + start_unit, len)
        end

        merge_entities(kept, shifted_new)
      end

      # Replaces needle (first match, or every match when all: true) in old_text with replacement_text
      # while preserving and adjusting all surrounding formatting entities.
      def replace(old_text, old_entities, needle, replacement_text, replacement_entities = [], all: false)
        raise ArgumentError, "replacement target cannot be empty" if needle.nil? || needle.empty?

        units = Text.units(old_text || "")
        needle_units = Text.units(needle)
        rep_units = Text.units(replacement_text || "")
        entities = (old_entities || []).dup

        pos = Text.find(units, needle_units, 0)
        raise ArgumentError, "text not found in message: #{needle.inspect}" if pos.nil?

        while pos
          units = units[0, pos] + rep_units + Text.from(units, pos + needle_units.size)
          entities = splice_entities(entities, pos, pos + needle_units.size, rep_units.size, replacement_entities)
          break unless all

          pos = Text.find(units, needle_units, pos + rep_units.size)
        end

        [Text.string(units), entities]
      end

      # Preserves existing entities on unchanged spans when replacing old_text with new_text, then
      # merges new_entities (parsed from new_text) on top.
      def preserve_entities(old_text, old_entities, new_text, new_entities = [])
        fresh = clone_non_empty(new_entities)
        return merge_entities([], fresh) if old_entities.nil? || old_entities.empty?

        old_raw = old_text || ""
        new_raw = new_text || ""
        hunks = diff_hunks(old_raw, new_raw)
        preserved = clone_non_empty(old_entities)

        # Apply from end to start so earlier hunks' UTF-16 offsets stay valid.
        i = hunks.size - 1
        while i >= 0
          h = hunks[i]
          preserved = splice_entities(preserved, h[0], h[1], h[3] - h[2], [])
          i -= 1
        end

        merge_entities(preserved, fresh)
      end

      def clone_entity(entity, offset, length)
        fields = entity.fields.dup
        fields["offset"] = offset
        fields["length"] = length
        TL.make(entity.name, fields)
      end

      def clone_non_empty(entities)
        out = []
        (entities || []).each do |e|
          len = e["length"]
          out << clone_entity(e, e["offset"], len) if len && len.positive?
        end
        out
      end

      def any_link_entity?(entities)
        return false if entities.nil? || entities.empty?

        entities.each do |e|
          return true if LINK_ENTITIES.include?(e.name)
        end
        false
      end

      def spans_overlap?(a, b)
        a_start = a["offset"]
        a_end = a_start + a["length"]
        b_start = b["offset"]
        b_end = b_start + b["length"]
        a_start < b_end && b_start < a_end
      end

      # Merges preserved entities with explicit new entities: new entities win on exact duplicates
      # and on overlapping link/mention entities. Sorted by (offset asc, length desc).
      def merge_entities(preserved, fresh)
        result = []
        preserved.each do |old_e|
          old_is_link = LINK_ENTITIES.include?(old_e.name)
          superseded = false
          fresh.each do |new_e|
            if old_e.name == new_e.name && old_e["offset"] == new_e["offset"] && old_e["length"] == new_e["length"]
              superseded = true
              break
            end
            if old_is_link && LINK_ENTITIES.include?(new_e.name) && spans_overlap?(old_e, new_e)
              superseded = true
              break
            end
          end
          result << old_e unless superseded
        end
        fresh.each { |e| result << e }
        sort_entities(result)
      end

      def sort_entities(list)
        out = []
        list.each do |e|
          k = out.size
          while k.positive? && entity_before?(e, out[k - 1])
            k -= 1
          end
          out.insert(k, e)
        end
        out
      end

      def entity_before?(a, b)
        return true if a["offset"] < b["offset"]
        return false if a["offset"] > b["offset"]

        a["length"] > b["length"]
      end

      def resolve_mention_entity(entity, client)
        return entity unless entity.is?("messageEntityMentionName") && client

        peer = client.get_input_entity(entity["user_id"])
        input_user = case peer.name
                     when "inputPeerSelf" then TL.make("inputUserSelf")
                     when "inputPeerUser"
                       TL.make("inputUser", "user_id" => peer["user_id"], "access_hash" => peer["access_hash"])
                     end
        return entity unless input_user

        TL.make("inputMessageEntityMentionName", "offset" => entity["offset"], "length" => entity["length"],
                                                 "user_id" => input_user)
      rescue Error
        entity
      end

      # Splits text into lines keeping each trailing "\n" so lines.join == text.
      def split_lines(text)
        return [] if text.empty?

        lines = []
        start = 0
        while start < text.size
          nl = text.index("\n", start)
          if nl
            lines << text[start..nl]
            start = nl + 1
          else
            lines << text[start..]
            break
          end
        end
        lines
      end

      # Returns an Array of [old_start, old_end, new_start, new_end] UTF-16 unit hunks describing
      # the differences between old_text and new_text.
      def diff_hunks(old_text, new_text)
        old_units = Text.units(old_text)
        new_units = Text.units(new_text)
        return [] if old_units == new_units

        old_lines = split_lines(old_text)
        new_lines = split_lines(new_text)
        if old_lines.size * new_lines.size > MAX_LCS_CELLS
          return trimmed_hunk(old_units, 0, old_units.size, new_units, 0, new_units.size)
        end

        old_offsets = line_unit_offsets(old_lines)
        new_offsets = line_unit_offsets(new_lines)
        matches = lcs_line_matches(old_lines, new_lines)

        hunks = []
        oi = 0
        ni = 0
        matches.each do |m|
          mo = m[0]
          mn = m[1]
          if oi < mo || ni < mn
            hunks.concat(trimmed_hunk(old_units, old_offsets[oi], old_offsets[mo],
                                      new_units, new_offsets[ni], new_offsets[mn]))
          end
          oi = mo + 1
          ni = mn + 1
        end
        if oi < old_lines.size || ni < new_lines.size
          hunks.concat(trimmed_hunk(old_units, old_offsets[oi], old_offsets[old_lines.size],
                                    new_units, new_offsets[ni], new_offsets[new_lines.size]))
        end
        hunks
      end

      def line_unit_offsets(lines)
        offsets = [0]
        total = 0
        lines.each do |line|
          total += Text.length(line)
          offsets << total
        end
        offsets
      end

      def lcs_line_matches(old_lines, new_lines)
        m = old_lines.size
        n = new_lines.size
        dp = Array.new(m + 1) { Array.new(n + 1, 0) }
        i = m - 1
        while i >= 0
          j = n - 1
          while j >= 0
            dp[i][j] = if old_lines[i] == new_lines[j]
                         dp[i + 1][j + 1] + 1
                       else
                         a = dp[i + 1][j]
                         b = dp[i][j + 1]
                         a >= b ? a : b
                       end
            j -= 1
          end
          i -= 1
        end

        matches = []
        i = 0
        j = 0
        while i < m && j < n
          if old_lines[i] == new_lines[j]
            matches << [i, j]
            i += 1
            j += 1
          elsif dp[i + 1][j] >= dp[i][j + 1]
            i += 1
          else
            j += 1
          end
        end
        matches
      end

      # Trims common UTF-16 prefix and suffix from a changed block so single-line/local edits
      # produce a minimal hunk and keep surrounding inline formatting intact without splitting
      # UTF-16 surrogate pairs.
      def trimmed_hunk(old_units, os, oe, new_units, ns, ne)
        orig_os = os
        orig_oe = oe
        while os < oe && ns < ne && old_units[os] == new_units[ns]
          os += 1
          ns += 1
        end
        if os > orig_os && high_surrogate?(old_units[os - 1])
          os -= 1
          ns -= 1
        end
        while oe > os && ne > ns && old_units[oe - 1] == new_units[ne - 1]
          oe -= 1
          ne -= 1
        end
        if oe < orig_oe && low_surrogate?(old_units[oe])
          oe += 1
          ne += 1
        end
        return [] if os == oe && ns == ne

        [[os, oe, ns, ne]]
      end

      def high_surrogate?(unit)
        unit && unit >= 0xD800 && unit <= 0xDBFF
      end

      def low_surrogate?(unit)
        unit && unit >= 0xDC00 && unit <= 0xDFFF
      end
    end
  end
end
