# frozen_string_literal: true

require "socket"
require "io/wait"

module Telethon
  module Network
    # Byte stream over a socket (or any IO with write/readpartial/wait_readable/close).
    # Uses readpartial instead of read(n) so Spinel never dispatches to IO::Buffer#read.
    class SocketStream
      def initialize(socket, host)
        @socket = socket
        @host = host
      end

      def write(data)
        @socket.write(data)
      end

      def read_exactly(count)
        buf = +"".b
        while buf.bytesize < count
          begin
            chunk = @socket.readpartial(count - buf.bytesize)
            buf << chunk
          rescue EOFError
            raise TransportError, "#{@host} closed the connection"
          rescue IO::TimeoutError
            raise TransportError, "timed out reading from #{@host}"
          end
        end
        buf
      end

      def read_line
        buf = +"".b
        loop do
          byte = read_exactly(1)
          buf << byte
          return buf if byte == "\n".b
        end
      end

      def ready?(timeout)
        !@socket.wait_readable(timeout).nil?
      end

      def close
        @socket.close
      rescue IOError
        nil
      end
    end

    # AES-256-CTR obfuscation wrapper over a SocketStream (Telethon's ObfuscatedIO).
    class ObfuscatedStream
      FORBIDDEN = ["PVrG".b, "GET ".b, "POST".b, "\xee\xee\xee\xee".b].freeze

      attr_reader :header

      def self.build_header(obfuscate_tag, random_header = nil)
        header = random_header || generate_random_header
        reversed = header.byteslice(8, 48).unpack("C*").reverse.pack("C*") # not String#reverse: DEVELOPING.md
        encrypt = Crypto::Ctr.new(header.byteslice(8, 32), header.byteslice(40, 16))
        decrypt = Crypto::Ctr.new(reversed.byteslice(0, 32), reversed.byteslice(32, 16))
        tagged = header.byteslice(0, 56) + obfuscate_tag + header.byteslice(60, 4)
        sealed = encrypt.update(tagged)
        [tagged.byteslice(0, 56) + sealed.byteslice(56, 8), encrypt, decrypt]
      end

      def self.generate_random_header
        loop do
          header = Crypto.random_bytes(64)
          next if header.getbyte(0) == 0xef
          next if FORBIDDEN.include?(header.byteslice(0, 4))
          next if header.byteslice(4, 4) == "\0\0\0\0".b

          return header
        end
      end

      def initialize(stream, obfuscate_tag, random_header: nil)
        @stream = stream
        @header, @encrypt, @decrypt = ObfuscatedStream.build_header(obfuscate_tag, random_header)
        @stream.write(@header)
      end

      def write(data)
        @stream.write(@encrypt.update(data))
      end

      def read_exactly(count)
        @decrypt.update(@stream.read_exactly(count))
      end

      def ready?(timeout)
        @stream.ready?(timeout)
      end

      def close
        @stream.close
      end
    end

    # Intermediate packet framing: 4-byte little-endian length prefix followed by payload.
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

    # Composes a socket stream (optionally obfuscated) with a packet framing codec.
    # Defaults to obfuscated intermediate mode, preserving the original Transport behaviour.
    class Transport
      TAG = IntermediateCodec::TAG
      FORBIDDEN = ObfuscatedStream::FORBIDDEN

      attr_reader :host, :port, :connection

      def initialize(host, port, timeout: 15, connection: :tcp_obfuscated_intermediate, dc_id: 2)
        @host = host
        @port = port
        @timeout = timeout
        @connection = connection || :tcp_obfuscated_intermediate
        @dc_id = dc_id
        @io = nil
        @codec = nil
      end

      def connect
        socket = TCPSocket.new(@host, @port, connect_timeout: @timeout)
        socket.timeout = @timeout * 4
        attach_socket(socket)
      end

      # Wraps an already-connected socket (used by connect and by tests/proxies).
      def attach_socket(socket)
        stream = SocketStream.new(socket, @host)
        @codec = IntermediateCodec.new
        @io = ObfuscatedStream.new(stream, @codec.obfuscate_tag)
        self
      end

      def connected?
        !@io.nil?
      end

      def close
        @io&.close
      ensure
        @io = nil
      end

      def send_packet(data)
        @io.write(@codec.encode_packet(data))
      end

      def ready?(timeout)
        @io.ready?(timeout)
      end

      def recv_packet
        @codec.read_packet(@io)
      end
    end
  end
end
