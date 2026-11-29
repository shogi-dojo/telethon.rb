# frozen_string_literal: true

module Telethon
  module TL
    class ReadError < StandardError
    end

    # Reads TL primitives from a binary string, little-endian like the wire.
    class Reader
      attr_reader :pos

      def initialize(data)
        @data = data.b
        @pos = 0
      end

      def remaining
        @data.bytesize - @pos
      end

      def bytes(count)
        raise ReadError, "read #{count} bytes past the end at #{@pos}" if count > remaining

        value = @data.byteslice(@pos, count)
        @pos += count
        value
      end

      def int
        bytes(4).unpack1("l<")
      end

      def uint
        bytes(4).unpack1("L<")
      end

      def long
        bytes(8).unpack1("q<")
      end

      def double
        bytes(8).unpack1("E")
      end

      # TL bytes/string: a length prefix, the data, padding to a multiple of four.
      def tl_bytes
        first = bytes(1).getbyte(0)
        if first == 254
          b = bytes(3)
          length = b.getbyte(0) | (b.getbyte(1) << 8) | (b.getbyte(2) << 16)
          header = 4
        else
          length = first
          header = 1
        end
        value = bytes(length)
        pad = (4 - ((header + length) % 4)) % 4
        bytes(pad)
        value
      end

      def tl_string
        text = tl_bytes.dup
        text.force_encoding(Encoding::UTF_8)
        text.valid_encoding? ? text : text.b
      end

      def rest
        bytes(remaining)
      end
    end

    # Builds TL primitives into a binary string.
    class Writer
      def initialize
        @out = +"".b
      end

      def to_s
        @out
      end

      def raw(data)
        @out << data.b
        self
      end

      def int(value)
        @out << [value].pack("l<")
        self
      end

      def uint(value)
        @out << [value].pack("L<")
        self
      end

      def long(value)
        @out << [value].pack("q<")
        self
      end

      def double(value)
        @out << [value].pack("E")
        self
      end

      def tl_bytes(value)
        data = value.b
        length = data.bytesize
        if length < 254
          @out << [length].pack("C")
          header = 1
        else
          @out << [254, length & 0xff, (length >> 8) & 0xff, (length >> 16) & 0xff].pack("C4")
          header = 4
        end
        @out << data
        @out << ("\0" * ((4 - ((header + length) % 4)) % 4)).b
        self
      end
    end
  end
end
