# frozen_string_literal: true

require "digest"
require "securerandom"
require "openssl" unless RUBY_ENGINE == "spinel"

module Telethon
  module Crypto
    module_function

    def sha1(data)
      Digest::SHA1.digest(data).b
    end

    def sha256(data)
      Digest::SHA256.digest(data).b
    end

    def sha512(data)
      if RUBY_ENGINE == "spinel"
        out = Buffers.blank(64)
        TelethonNative.tn_sha512(out, Buffers.of(data), data.bytesize)
        Buffers.read(out, 64)
      else
        OpenSSL::Digest.digest("SHA512", data).b
      end
    end

    def pbkdf2_sha512(password, salt, iterations, length)
      if RUBY_ENGINE == "spinel"
        out = Buffers.blank(length)
        TelethonNative.tn_pbkdf2_sha512(out, length, Buffers.of(password), password.bytesize,
                                        Buffers.of(salt), salt.bytesize, iterations)
        Buffers.read(out, length)
      else
        OpenSSL::KDF.pbkdf2_hmac(password, salt: salt, iterations: iterations, length: length,
                                           hash: "SHA512").b
      end
    end

    def random_bytes(count)
      SecureRandom.random_bytes(count).b
    end
  end
end
