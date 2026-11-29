# frozen_string_literal: true

require "socket"
require "io/wait"

module Telethon
  module Network
    # TCP to a data center in the obfuscated intermediate mode (Telethon's tcpobfuscated with the
    # intermediate codec): a 64-byte random header sets up an AES-CTR stream per direction, and every
    # packet is its little-endian length and then the data.
    class Transport
      TAG = "\xee\xee\xee\xee".b
      FORBIDDEN = ["PVrG".b, "GET ".b, "POST".b, TAG].freeze

      attr_reader :host, :port

      def initialize(host, port, timeout: 15)
        @host = host
        @port = port
        @timeout = timeout
        @socket = nil
      end

      def connect
        @socket = TCPSocket.new(@host, @port, connect_timeout: @timeout)
        @socket.timeout = @timeout * 4
        header = random_header
        reversed = header.byteslice(8, 48).unpack("C*").reverse.pack("C*") # not String#reverse: see DEVELOPING.md
        @encrypt = Crypto::Ctr.new(header.byteslice(8, 32), header.byteslice(40, 16))
        @decrypt = Crypto::Ctr.new(reversed.byteslice(0, 32), reversed.byteslice(32, 16))
        tagged = header.byteslice(0, 56) + TAG + header.byteslice(60, 4)
        sealed = @encrypt.update(tagged)
        @socket.write(tagged.byteslice(0, 56) + sealed.byteslice(56, 8))
        self
      end

      def connected?
        !@socket.nil?
      end

      def close
        @socket&.close
      rescue IOError
        nil
      ensure
        @socket = nil
      end

      def send_packet(data)
        @socket.write(@encrypt.update([data.bytesize].pack("l<") + data))
      end

      # Waits up to timeout seconds for data. wait_readable, unlike IO.select, sees bytes Ruby has
      # already buffered, which a previous read may have pulled in with the packet before.
      def ready?(timeout)
        !@socket.wait_readable(timeout).nil?
      end

      def recv_packet
        length = @decrypt.update(read_exactly(4)).unpack1("l<")
        raise TransportError.new("transport error #{length}", length) if length.negative?

        data = @decrypt.update(read_exactly(length))
        if length == 4
          code = data.unpack1("l<")
          raise TransportError.new("transport error #{code}", code) if code.negative?
        end
        data
      end

      private

      def read_exactly(count)
        data = @socket.read(count)
        raise TransportError, "#{@host} closed the connection" if data.nil? || data.bytesize < count

        data.b
      rescue IO::TimeoutError
        raise TransportError, "timed out reading from #{@host}"
      end

      def random_header
        loop do
          header = Crypto.random_bytes(64)
          next if header.getbyte(0) == 0xef
          next if FORBIDDEN.include?(header.byteslice(0, 4))
          next if header.byteslice(4, 4) == "\0\0\0\0".b

          return header
        end
      end
    end
  end
end
