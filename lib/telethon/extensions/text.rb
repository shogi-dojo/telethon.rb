# frozen_string_literal: true

module Telethon
  # Telethon's text helpers (helpers.py): Telegram counts entity offsets and lengths in UTF-16 code
  # units, so the parse modes work on a String's UTF-16 units, an Array of Integers, as Telethon works
  # on its "surrogated" str.
  module Text
    # What Python's str.isspace calls whitespace, which str.strip removes.
    SPACE = [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x1C, 0x1D, 0x1E, 0x1F, 0x20, 0x85, 0xA0, 0x1680,
             0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200A,
             0x2028, 0x2029, 0x202F, 0x205F, 0x3000].freeze

    # An entity while a parser builds it: a TL name, offset, length and the one extra field it has.
    class Entity
      attr_accessor :name, :offset, :length, :field, :value

      def initialize(name, offset, length, field = nil, value = nil)
        @name = name
        @offset = offset
        @length = length
        @field = field
        @value = value
      end

      def to_tl
        fields = { "offset" => @offset, "length" => @length }
        fields[@field] = @value if @field
        TL.make(@name, fields)
      end
    end

    # Telethon's add_surrogate: the UTF-16 code units of text.
    def self.units(text)
      out = []
      text.codepoints.each do |c|
        if c >= 0x10000
          c -= 0x10000
          out << (0xD800 + (c >> 10))
          out << (0xDC00 + (c & 0x3FF))
        else
          out << c
        end
      end
      out
    end

    # Telethon's del_surrogate: the String of UTF-16 code units (a lone surrogate becomes U+FFFD).
    def self.string(units)
      codepoints = []
      i = 0
      while i < units.size
        c = units[i]
        if c >= 0xD800 && c <= 0xDBFF && i + 1 < units.size && units[i + 1] >= 0xDC00 && units[i + 1] <= 0xDFFF
          codepoints << (((c - 0xD800) << 10) + (units[i + 1] - 0xDC00) + 0x10000)
          i += 2
        else
          codepoints << (c >= 0xD800 && c <= 0xDFFF ? 0xFFFD : c)
          i += 1
        end
      end
      codepoints.pack("U*")
    end

    # The UTF-16 length of text, as Telegram counts it.
    def self.length(text)
      n = 0
      text.codepoints.each { |c| n += c >= 0x10000 ? 2 : 1 }
      n
    end

    # Telethon's within_surrogate: index falls between the halves of a surrogate pair.
    def self.within_surrogate?(units, index)
      index > 1 && index < units.size && units[index - 1] >= 0xD800 && units[index - 1] <= 0xDBFF &&
        units[index] >= 0xD800 && units[index] <= 0xDFFF
    end

    def self.space?(unit)
      SPACE.include?(unit)
    end

    # The units of units from start (Python's units[start:], empty past the end).
    def self.from(units, start)
      start >= units.size ? [] : units[start..]
    end

    # The index of needle in units at or after start, or nil (Python's str.find).
    def self.find(units, needle, start)
      last = units.size - needle.size
      i = start
      while i <= last
        return i if starts_at?(units, i, needle)

        i += 1
      end
      nil
    end

    def self.starts_at?(units, i, needle)
      return false if i + needle.size > units.size

      needle.each_with_index { |u, k| return false unless units[i + k] == u }
      true
    end

    # Telethon's strip_text: strips whitespace from both ends, moving the entities with the text and
    # dropping those left empty. Answers the stripped units; entities are changed in place.
    def self.strip(units, entities)
      left = 0
      left += 1 while left < units.size && space?(units[left])
      right = units.size
      right -= 1 while right > left && space?(units[right - 1])
      stripped = units[left...right]
      return stripped if entities.empty?

      final = stripped.size
      i = entities.size - 1
      while i >= 0
        e = entities[i]
        if e.length.zero?
          entities.delete_at(i)
        elsif e.offset + e.length > left
          if e.offset >= left
            e.offset -= left
          else
            e.length = e.offset + e.length - left
            e.offset = 0
          end
          if e.offset + e.length > final
            if e.offset >= final
              entities.delete_at(i)
            else
              e.length = final - e.offset
            end
          end
        else
          entities.delete_at(i)
        end
        i -= 1
      end
      stripped
    end

    # The [at, i, markup] insertions of an unparse, sorted by (at, i) and stable as Python's sort.
    def self.sorted_insertions(list)
      out = []
      list.each do |t|
        k = out.size
        k -= 1 while k.positive? && (out[k - 1][0] > t[0] || (out[k - 1][0] == t[0] && out[k - 1][1] > t[1]))
        out.insert(k, t)
      end
      out
    end

    # Puts each markup into units, last first, as Telethon's unparse does; answers the String.
    def self.insert_all(units, insertions)
      until insertions.empty?
        t = insertions.pop
        at = t[0]
        at += 1 while within_surrogate?(units, at)
        units = units[0, at] + units(t[2]) + from(units, at)
      end
      string(units)
    end

    # Telethon's utils.get_inner_text: the text each entity covers.
    def self.inner_text(text, entities)
      units = units(text)
      entities.map { |e| string(units[e["offset"], e["length"]] || []) }
    end
  end
end
