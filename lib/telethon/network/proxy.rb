# frozen_string_literal: true

module Telethon
  module Network
    # Proxy support: SOCKS5 (with optional RFC 1929 username/password), HTTP CONNECT, and MTProxy
    # (16-byte secret, optional dd prefix for RandomizedIntermediate; FakeTLS ee secrets are not
    # supported as Telethon has no FakeTLS).
    module Proxy
      class Config
        attr_reader :type, :host, :port, :username, :password, :secret

        def initialize(type:, host:, port:, username: nil, password: nil, secret: nil)
          @type = type
          @host = host
          @port = port.to_i
          @username = username
          @password = password
          @secret = secret
        end
      end

      module_function

      # Parses a proxy specification:
      # - URL string: "socks5://[user[:pass]@]host:port", "http://[user[:pass]@]host:port",
      #               "mtproxy://secret@host:port"
      # - Hash: { type: :socks5|:http|:mtproxy, host:, port:, username:, password:, secret: }
      # - Array (Telethon tuple): [:socks5, host, port, rdns, user, pass] or [host, port, secret]
      def parse(spec)
        return nil if spec.nil?
        return spec if spec.is_a?(Config)
        return parse_url(spec) if spec.is_a?(String)
        return parse_hash(spec) if spec.is_a?(Hash)
        return parse_array(spec) if spec.is_a?(Array)

        raise ArgumentError, "Unsupported proxy specification #{spec.inspect}"
      end

      def parse_url(url)
        str = url.strip
        return nil if str.empty?

        m = str.match(%r{\A(socks5|socks5h|http|mtproxy|mtproto)://(?:([^/@]+)@)?(\[[^\]]+\]|[^:/]+):(\d+)/?\z}i)
        # The URL may carry a password or an MTProxy secret: name the expected forms, never echo it.
        raise ArgumentError, "Invalid proxy URL (expected socks5://, http:// or mtproxy://[userinfo@]host:port)" unless m

        scheme = m[1].downcase
        userinfo = m[2]
        host = m[3].delete_prefix("[").delete_suffix("]")
        port = m[4].to_i

        if scheme == "mtproxy" || scheme == "mtproto"
          raise ArgumentError, "MTProxy URL must include a secret (mtproxy://SECRET@host:port)" unless userinfo

          Config.new(type: :mtproxy, host: host, port: port, secret: userinfo)
        else
          user = nil
          pass = nil
          if userinfo
            user, pass = userinfo.split(":", 2)
            pass ||= ""
          end
          type = scheme.start_with?("socks5") ? :socks5 : :http
          Config.new(type: type, host: host, port: port, username: user, password: pass)
        end
      end

      def parse_hash(hash)
        get = ->(k) { hash.key?(k) ? hash[k] : hash[k.to_s] }
        raw_type = get.call(:type) || get.call(:proxy_type)
        type = case raw_type.to_s.downcase
               when "socks5", "socks5h" then :socks5
               when "http", "https" then :http
               when "mtproxy", "mtproto" then :mtproxy
               else
                 get.call(:secret) ? :mtproxy : raise(ArgumentError, "Unknown proxy type #{raw_type.inspect}")
               end
        Config.new(type: type, host: get.call(:host) || get.call(:addr), port: get.call(:port),
                   username: get.call(:username), password: get.call(:password), secret: get.call(:secret))
      end

      def parse_array(arr)
        if arr.size == 3 && arr[0].is_a?(String) && arr[2].is_a?(String)
          return Config.new(type: :mtproxy, host: arr[0], port: arr[1], secret: arr[2])
        end

        raw_type = arr[0].to_s.downcase
        type = case raw_type
               when "socks5", "socks5h" then :socks5
               when "http", "https" then :http
               when "mtproxy", "mtproto" then :mtproxy
               else raise ArgumentError, "Unknown proxy type #{arr[0].inspect}"
               end
        if type == :mtproxy
          Config.new(type: :mtproxy, host: arr[1], port: arr[2], secret: arr[3])
        else
          # Telethon tuple: (type, host, port, rdns=True, username=None, password=None)
          user = arr[4]
          pass = arr[5]
          Config.new(type: type, host: arr[1], port: arr[2], username: user, password: pass)
        end
      end

      # Packs an IPv4 address into 4 bytes, or nil if not IPv4.
      def pack_ipv4(host)
        parts = host.split(".")
        return nil unless parts.size == 4

        bytes = []
        parts.each do |p|
          return nil unless p.match?(/\A\d{1,3}\z/)

          n = p.to_i
          return nil if n > 255

          bytes << n
        end
        bytes.pack("C4")
      end

      # Packs an IPv6 address into 16 bytes, or nil if not IPv6.
      def pack_ipv6(host)
        return nil unless host.include?(":")

        addr = host.delete_prefix("[").delete_suffix("]")
        halves = addr.split("::", -1)
        return nil if halves.size > 2

        left = halves[0].empty? ? [] : halves[0].split(":")
        right = halves.size == 2 && !halves[1].empty? ? halves[1].split(":") : []
        missing = 8 - left.size - right.size
        return nil if (halves.size == 2 && missing.negative?) || (halves.size == 1 && missing != 0)

        groups = left + Array.new(missing, "0") + right
        return nil unless groups.size == 8

        vals = []
        groups.each do |g|
          return nil unless g.match?(/\A[0-9a-fA-F]{1,4}\z/)

          vals << g.to_i(16)
        end
        vals.pack("n8")
      end

      # Unpacks 4 bytes into dotted IPv4 text.
      def unpack_ipv4(bytes)
        bytes.unpack("C4").join(".")
      end

      # Unpacks 16 bytes into RFC 5952 compressed IPv6 text (matching Python ipaddress.compressed).
      def unpack_ipv6(bytes)
        groups = bytes.unpack("n8")
        best_start = -1
        best_len = 0
        cur_start = -1
        cur_len = 0
        groups.each_with_index do |val, idx|
          if val.zero?
            cur_start = idx if cur_len.zero?
            cur_len += 1
            if cur_len > best_len
              best_start = cur_start
              best_len = cur_len
            end
          else
            cur_len = 0
          end
        end
        if best_len >= 2
          left = best_start.zero? ? "" : groups[0...best_start].map { |v| v.to_s(16) }.join(":")
          tail_start = best_start + best_len
          right = tail_start >= 8 ? "" : groups[tail_start..].map { |v| v.to_s(16) }.join(":")
          "#{left}::#{right}"
        else
          groups.map { |v| v.to_s(16) }.join(":")
        end
      end

      # Runs the SOCKS5 handshake on an already-connected socket to proxy.
      def connect_socks5(socket, target_host, target_port, username: nil, password: nil)
        stream = SocketStream.new(socket, "socks5")
        use_auth = !username.nil? && !username.empty?
        stream.write(use_auth ? "\x05\x02\x00\x02".b : "\x05\x01\x00".b)
        ver, method = stream.read_exactly(2).unpack("CC")
        raise TransportError, "SOCKS5 bad version #{ver}" unless ver == 5
        raise TransportError, "SOCKS5 proxy rejected authentication methods" if method == 0xff

        if method == 2
          raise TransportError, "SOCKS5 proxy requires username/password" unless use_auth

          u = username.to_s.b
          p = password.to_s.b
          stream.write("\x01".b + [u.bytesize].pack("C") + u + [p.bytesize].pack("C") + p)
          _aver, status = stream.read_exactly(2).unpack("CC")
          raise TransportError, "SOCKS5 authentication failed (#{status})" unless status.zero?
        elsif method != 0
          raise TransportError, "SOCKS5 unsupported auth method #{method}"
        end

        ipv4 = pack_ipv4(target_host)
        ipv6 = ipv4 ? nil : pack_ipv6(target_host)
        addr_part = if ipv4
                      "\x01".b + ipv4
                    elsif ipv6
                      "\x04".b + ipv6
                    else
                      hb = target_host.b
                      "\x03".b + [hb.bytesize].pack("C") + hb
                    end
        stream.write("\x05\x01\x00".b + addr_part + [target_port].pack("n"))

        rver, rep, _rsv, atyp = stream.read_exactly(4).unpack("CCCC")
        raise TransportError, "SOCKS5 bad reply version #{rver}" unless rver == 5
        raise TransportError, "SOCKS5 connect failed (code #{rep})" unless rep.zero?

        case atyp
        when 1 then stream.read_exactly(4)
        when 4 then stream.read_exactly(16)
        when 3
          len = stream.read_exactly(1).unpack1("C")
          stream.read_exactly(len)
        else
          raise TransportError, "SOCKS5 unknown address type #{atyp}"
        end
        stream.read_exactly(2) # bound port
        socket
      end

      # Runs an HTTP CONNECT tunnel handshake on an already-connected socket to proxy.
      def connect_http(socket, target_host, target_port, username: nil, password: nil)
        stream = SocketStream.new(socket, "http-proxy")
        req = +"CONNECT #{target_host}:#{target_port} HTTP/1.1\r\nHost: #{target_host}:#{target_port}\r\n"
        if username && !username.empty?
          cred = ["#{username}:#{password}"].pack("m0")
          req << "Proxy-Authorization: Basic #{cred}\r\n"
        end
        req << "\r\n"
        stream.write(req.b)

        status_line = stream.read_line
        unless status_line.match?(%r{\AHTTP/\d+\.\d+\s+200\b})
          raise TransportError, "HTTP proxy CONNECT failed: #{status_line.strip}"
        end

        loop do
          line = stream.read_line
          break if line == "\r\n" || line == "\n"
        end
        socket
      end

      # Normalizes an MTProxy secret (hex or base64). Answers [raw_16_bytes, is_dd].
      # FakeTLS ("ee" prefix) is rejected because Telethon does not implement FakeTLS.
      def normalize_mtproxy_secret(secret)
        str = secret.to_s.strip
        lower = str.downcase
        if lower.start_with?("ee") && lower.length > 32
          raise ArgumentError, "FakeTLS (ee) MTProxy secrets are not supported (not in Telethon)"
        end

        is_dd = false
        bytes = if lower.match?(/\A[0-9a-f]+\z/) && lower.length.even?
                  if lower.start_with?("dd") && lower.length == 34
                    is_dd = true
                    [lower[2..]].pack("H*")
                  else
                    [lower].pack("H*")
                  end
                else
                  decoded = Utils.decode_telegram_base64(str)
                  raise ArgumentError, "Invalid MTProxy secret" unless decoded

                  if decoded.bytesize == 17 && decoded.getbyte(0) == 0xdd
                    is_dd = true
                    decoded.byteslice(1, 16)
                  elsif decoded.bytesize > 17 && decoded.getbyte(0) == 0xee
                    raise ArgumentError, "FakeTLS (ee) MTProxy secrets are not supported (not in Telethon)"
                  else
                    decoded.byteslice(0, 16)
                  end
                end
        raise ArgumentError, "MTProxy secret must be 16 bytes (32 hex chars, optional dd prefix)" unless bytes.bytesize == 16

        [bytes, is_dd]
      end
    end

    # MTProxy obfuscation wrapper (Telethon's MTProxyIO): derives keys with SHA-256(key + secret)
    # and embeds the 2-byte little-endian signed dc_id at header bytes 60..62.
    class MTProxyStream
      attr_reader :header

      def self.build_header(secret, dc_id, obfuscate_tag, random_header = nil)
        secret_bytes = if secret.bytesize == 17 && secret.getbyte(0) == 0xdd
                         unless obfuscate_tag == RandomizedIntermediateCodec::OBFUSCATE_TAG
                           raise ArgumentError, "Only RandomizedIntermediate can be used with dd-secrets"
                         end

                         secret.byteslice(1, 16)
                       elsif secret.bytesize == 16
                         secret
                       else
                         raise ArgumentError, "MTProxy secret must be 16 bytes"
                       end

        header = random_header || ObfuscatedStream.generate_random_header
        reversed = header.byteslice(8, 48).unpack("C*").reverse.pack("C*")
        enc_key = Crypto.sha256(header.byteslice(8, 32) + secret_bytes)
        enc_iv = header.byteslice(40, 16)
        dec_key = Crypto.sha256(reversed.byteslice(0, 32) + secret_bytes)
        dec_iv = reversed.byteslice(32, 16)
        encrypt = Crypto::Ctr.new(enc_key, enc_iv)
        decrypt = Crypto::Ctr.new(dec_key, dec_iv)

        dc_bytes = [dc_id].pack("s<")
        tagged = header.byteslice(0, 56) + obfuscate_tag + dc_bytes + header.byteslice(62, 2)
        sealed = encrypt.update(tagged)
        [tagged.byteslice(0, 56) + sealed.byteslice(56, 8), encrypt, decrypt]
      end

      def initialize(stream, secret, dc_id, obfuscate_tag, random_header: nil)
        @stream = stream
        @header, @encrypt, @decrypt = MTProxyStream.build_header(secret, dc_id, obfuscate_tag, random_header)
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
  end
end
