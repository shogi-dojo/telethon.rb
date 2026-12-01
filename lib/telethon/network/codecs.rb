# frozen_string_literal: true

require "zlib"

module Telethon
  module Network
    # Packet framing codecs matching Telethon's telethon/network/connection/*.py:
    # FullCodec (length + seq + CRC32), AbridgedCodec (0xef), IntermediateCodec (0xeeeeeeee),
    # RandomizedIntermediateCodec (0xdddddddd), and HttpCodec (HTTP/1.1 POST /api).
    class FullCodec
      def initialize
        @send_counter = 0
      end

      def tag
        nil
      end

      def obfuscate_tag
        nil
      end

      def encode_packet(data)
        length = data.bytesize + 12
        body = [length, @send_counter].pack("l<l<") + data
        crc = [Zlib.crc32(body)].pack("L<")
        @send_counter += 1
        body + crc
      end

      def read_packet(io)
        header = io.read_exactly(8)
        packet_len, seq = header.unpack("l<l<")
        if packet_len.negative? && seq.negative?
          io.read_exactly(4)
          raise TransportError.new("transport error #{packet_len}", packet_len)
        end
        raise TransportError.new("invalid full packet length #{packet_len}", packet_len) if packet_len < 8

        rest = io.read_exactly(packet_len - 8)
        checksum = rest.byteslice(rest.bytesize - 4, 4).unpack1("L<")
        body = rest.byteslice(0, rest.bytesize - 4)
        valid = Zlib.crc32(header + body)
        raise SecurityError, "invalid packet checksum: got #{checksum}, expected #{valid}" unless checksum == valid

        body
      end
    end

    class AbridgedCodec
      TAG = "\xef".b
      OBFUSCATE_TAG = "\xef\xef\xef\xef".b

      def tag
        TAG
      end

      def obfuscate_tag
        OBFUSCATE_TAG
      end

      def encode_packet(data)
        words = data.bytesize >> 2
        header = if words < 127
                   [words].pack("C")
                 else
                   "\x7f".b + [words].pack("L<").byteslice(0, 3)
                 end
        header + data
      end

      def read_packet(io)
        words = io.read_exactly(1).unpack1("C")
        if words >= 127
          words = (io.read_exactly(3) + "\x00".b).unpack1("l<")
        end
        data = io.read_exactly(words << 2)
        if data.bytesize == 4
          code = data.unpack1("l<")
          raise TransportError.new("transport error #{code}", code) if code.negative?
        end
        data
      end
    end

    class IntermediateCodec
      TAG = "\xee\xee\xee\xee".b

      def tag
        TAG
      end

      def obfuscate_tag
        TAG
      end

      def encode_packet(data)
        [data.bytesize].pack("l<") + data
      end

      def read_packet(io)
        length = io.read_exactly(4).unpack1("l<")
        raise TransportError.new("transport error #{length}", length) if length.negative?

        data = io.read_exactly(length)
        if length == 4
          code = data.unpack1("l<")
          raise TransportError.new("transport error #{code}", code) if code.negative?
        end
        data
      end
    end

    class RandomizedIntermediateCodec < IntermediateCodec
      OBFUSCATE_TAG = "\xdd\xdd\xdd\xdd".b

      def tag
        nil
      end

      def obfuscate_tag
        OBFUSCATE_TAG
      end

      def encode_packet(data, pad: nil)
        padding = pad || Crypto.random_bytes(rand(4))
        super(data + padding)
      end

      def read_packet(io)
        data = super
        pad_size = data.bytesize % 4
        pad_size.positive? ? data.byteslice(0, data.bytesize - pad_size) : data
      end
    end

    class HttpCodec
      def initialize(host, port)
        @host = host
        @port = port
      end

      def tag
        nil
      end

      def obfuscate_tag
        nil
      end

      def encode_packet(data)
        "POST /api HTTP/1.1\r\n" \
          "Host: #{@host}:#{@port}\r\n" \
          "Content-Type: application/x-www-form-urlencoded\r\n" \
          "Connection: keep-alive\r\n" \
          "Keep-Alive: timeout=100000, max=10000000\r\n" \
          "Content-Length: #{data.bytesize}\r\n\r\n".b + data
      end

      def read_packet(io)
        loop do
          line = io.read_line
          if line.downcase.start_with?("content-length: ")
            io.read_exactly(2) # trailing \r\n
            length = line.byteslice(16, line.bytesize - 18).to_i
            return io.read_exactly(length)
          end
        end
      end
    end
  end
end
