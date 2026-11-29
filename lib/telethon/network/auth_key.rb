# frozen_string_literal: true

module Telethon
  module Network
    # A 256-byte authorization key, with the id and aux hash derived from it.
    class AuthKey
      attr_reader :key, :id, :aux_hash

      def initialize(key)
        @key = key.b
        digest = Crypto.sha1(@key)
        @aux_hash = digest.byteslice(0, 8)
        @id = digest.byteslice(12, 8)
      end

      def new_nonce_hash(new_nonce, number)
        Crypto.sha1(new_nonce + [number].pack("C") + @aux_hash).byteslice(4, 16)
      end
    end
  end
end
