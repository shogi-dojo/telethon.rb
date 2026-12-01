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

    # Composes a socket stream (optionally obfuscated) with a packet framing codec.
    # Defaults to obfuscated intermediate mode; supports :tcp_full, :tcp_abridged,
    # :tcp_intermediate, :tcp_obfuscated, :tcp_obfuscated_intermediate, and :http.
    class Transport
      TAG = IntermediateCodec::TAG
      FORBIDDEN = ObfuscatedStream::FORBIDDEN

      attr_reader :host, :port, :connection

      def self.normalize_connection(conn)
        return :tcp_obfuscated_intermediate if conn.nil?

        case conn.to_s.downcase.delete("_")
        when "tcpfull", "connectiontcpfull", "full" then :tcp_full
        when "tcpabridged", "connectiontcpabridged", "abridged" then :tcp_abridged
        when "tcpintermediate", "connectiontcpintermediate", "intermediate" then :tcp_intermediate
        when "tcpobfuscated", "connectiontcpobfuscated", "obfuscated", "obfuscatedabridged" then :tcp_obfuscated
        when "tcpobfuscatedintermediate", "obfuscatedintermediate" then :tcp_obfuscated_intermediate
        when "tcpmtproxyabridged", "connectiontcpmtproxyabridged" then :tcp_mtproxy_abridged
        when "tcpmtproxyintermediate", "connectiontcpmtproxyintermediate" then :tcp_mtproxy_intermediate
        when "tcpmtproxyrandomizedintermediate", "connectiontcpmtproxyrandomizedintermediate", "mtproxy"
          :tcp_mtproxy_randomized_intermediate
        when "http", "connectionhttp" then :http
        else raise ArgumentError, "Unknown connection type #{conn.inspect}"
        end
      end

      def initialize(host, port, timeout: 15, connection: :tcp_obfuscated_intermediate, dc_id: 2, proxy: nil)
        @host = host
        @port = port
        @timeout = timeout
        @connection = Transport.normalize_connection(connection)
        @dc_id = dc_id
        @proxy = Proxy.parse(proxy)
        @io = nil
        @codec = nil
      end

      def connect
        socket = if @proxy
                   s = TCPSocket.new(@proxy.host, @proxy.port, connect_timeout: @timeout)
                   s.timeout = @timeout * 4
                   case @proxy.type
                   when :socks5
                     Proxy.connect_socks5(s, @host, @port, username: @proxy.username, password: @proxy.password)
                   when :http
                     Proxy.connect_http(s, @host, @port, username: @proxy.username, password: @proxy.password)
                   when :mtproxy
                     s
                   end
                 else
                   s = TCPSocket.new(@host, @port, connect_timeout: @timeout)
                   s.timeout = @timeout * 4
                   s
                 end
        attach_socket(socket)
      end

      # Wraps an already-connected socket (used by connect and by tests/proxies).
      def attach_socket(socket)
        stream = SocketStream.new(socket, @host)
        if @proxy && @proxy.type == :mtproxy
          secret_bytes, is_dd = Proxy.normalize_mtproxy_secret(@proxy.secret)
          @codec = build_mtproxy_codec(is_dd)
          raw_secret = is_dd ? "\xdd".b + secret_bytes : secret_bytes
          @io = MTProxyStream.new(stream, raw_secret, @dc_id, @codec.obfuscate_tag)
          return self
        end

        @codec, obfuscated = build_codec
        if obfuscated
          @io = ObfuscatedStream.new(stream, @codec.obfuscate_tag)
        else
          tag = @codec.tag
          stream.write(tag) if tag
          @io = stream
        end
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
        @outstanding = outstanding + 1
      end

      # Over HTTP, Telegram answers each POST once: the number of POSTs whose answer is unread. A
      # read with none outstanding would wait forever, so the sender first sends http_wait.
      def outstanding
        @outstanding || 0
      end

      def http?
        @connection == :http
      end

      def ready?(timeout)
        @io.ready?(timeout)
      end

      def recv_packet
        packet = @codec.read_packet(@io)
        @outstanding = outstanding - 1 if outstanding.positive?
        packet
      end

      private

      def build_mtproxy_codec(is_dd)
        return RandomizedIntermediateCodec.new if is_dd

        case @connection
        when :tcp_mtproxy_abridged then AbridgedCodec.new
        when :tcp_mtproxy_intermediate then IntermediateCodec.new
        else RandomizedIntermediateCodec.new
        end
      end

      def build_codec
        case @connection
        when :tcp_full then [FullCodec.new, false]
        when :tcp_abridged then [AbridgedCodec.new, false]
        when :tcp_intermediate then [IntermediateCodec.new, false]
        when :tcp_obfuscated then [AbridgedCodec.new, true]
        when :tcp_obfuscated_intermediate then [IntermediateCodec.new, true]
        when :http then [HttpCodec.new(@host, @port), false]
        else [IntermediateCodec.new, true]
        end
      end
    end
  end
end
