# frozen_string_literal: true

require "openssl" unless RUBY_ENGINE == "spinel"

module Telethon
  module Crypto
    module_function

    # AES-256-IGE, which MTProto encrypts every message with. iv is 32 bytes.
    def ige_encrypt(data, key, iv)
      ige(data, key, iv, true)
    end

    def ige_decrypt(data, key, iv)
      ige(data, key, iv, false)
    end

    def ige(data, key, iv, encrypt)
      raise ArgumentError, "IGE data must be a multiple of 16 bytes" unless (data.bytesize % 16).zero?

      if RUBY_ENGINE == "spinel"
        out = Buffers.blank(data.bytesize)
        TelethonNative.tn_aes_ige(out, Buffers.of(data), data.bytesize, Buffers.of(key), Buffers.of(iv),
                                  encrypt ? 1 : 0)
        Buffers.read(out, data.bytesize)
      else
        ige_openssl(data, key, iv, encrypt)
      end
    end

    def ige_openssl(data, key, iv, encrypt)
      cipher = OpenSSL::Cipher.new("aes-256-ecb")
      encrypt ? cipher.encrypt : cipher.decrypt
      cipher.key = key
      cipher.padding = 0
      c_prev = iv.byteslice(0, 16)
      p_prev = iv.byteslice(16, 16)
      out = +"".b
      offset = 0
      while offset < data.bytesize
        block = data.byteslice(offset, 16)
        if encrypt
          y = xor(cipher.update(xor(block, c_prev)), p_prev)
          p_prev = block
          c_prev = y
        else
          y = xor(cipher.update(xor(block, p_prev)), c_prev)
          c_prev = block
          p_prev = y
        end
        out << y
        offset += 16
      end
      out
    end

    def xor(left, right)
      a = left.unpack("Q>Q>")
      b = right.unpack("Q>Q>")
      [a[0] ^ b[0], a[1] ^ b[1]].pack("Q>Q>")
    end

    # One raw AES-256 block, for the FIPS-197 test vector.
    def aes_block(block, key)
      if RUBY_ENGINE == "spinel"
        out = Buffers.blank(16)
        TelethonNative.tn_aes_block(out, Buffers.of(block), Buffers.of(key))
        Buffers.read(out, 16)
      else
        cipher = OpenSSL::Cipher.new("aes-256-ecb")
        cipher.encrypt
        cipher.key = key
        cipher.padding = 0
        cipher.update(block).b
      end
    end

    # AES-256-CTR as a stream, for the obfuscated transport: one per direction, kept for the connection.
    class Ctr
      def initialize(key, iv)
        @key = key.b
        if RUBY_ENGINE == "spinel"
          @state = Buffers.of(iv.b + ("\0" * 16).b + [16].pack("C"))
        else
          @cipher = OpenSSL::Cipher.new("aes-256-ctr")
          @cipher.encrypt
          @cipher.key = key
          @cipher.iv = iv
        end
      end

      def update(data)
        return "".b if data.empty?

        if RUBY_ENGINE == "spinel"
          out = Buffers.blank(data.bytesize)
          TelethonNative.tn_aes_ctr(out, Buffers.of(data), data.bytesize, Buffers.of(@key), @state)
          Buffers.read(out, data.bytesize)
        else
          @cipher.update(data).b
        end
      end
    end
  end
end
