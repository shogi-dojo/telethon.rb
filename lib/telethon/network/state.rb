# frozen_string_literal: true

module Telethon
  module Network
    # Encryption, message ids and sequence numbers of one MTProto 2.0 session, ported from Telethon's
    # network/mtprotostate.py.
    class State
      attr_accessor :salt, :time_offset
      attr_reader :auth_key
      attr_accessor :session_id

      def initialize(auth_key, time_offset = 0)
        @auth_key = auth_key
        @time_offset = time_offset
        @salt = 0
        reset
      end

      def reset
        @session_id = Crypto.random_bytes(8)
        @sequence = 0
        @last_msg_id = 0
      end

      def next_msg_id
        now = Time.now
        id = ((now.to_i + @time_offset) << 32) | ((now.nsec / 1000) << 2)
        id = @last_msg_id + 4 if id <= @last_msg_id
        @last_msg_id = id
      end

      def next_seq_no(content_related)
        return @sequence * 2 unless content_related

        value = (@sequence * 2) + 1
        @sequence += 1
        value
      end

      # Sets the clock offset from a msg_id the server sent, which carries its time in the high half.
      def update_time_offset(server_msg_id)
        offset = (server_msg_id >> 32) - Time.now.to_i
        @last_msg_id = 0 if offset != @time_offset
        @time_offset = offset
      end

      # One message (msg_id, seq_no, length, body) as its encrypted packet.
      # padding is for tests; it is 12 to 27 random bytes otherwise.
      def encrypt(msg_id, seq_no, body, padding: nil)
        data = [@salt].pack("q<") + @session_id + [msg_id, seq_no, body.bytesize].pack("q<l<l<") + body
        padding ||= Crypto.random_bytes(((-(data.bytesize + 12)) % 16) + 12)
        key = @auth_key.key
        msg_key = Crypto.sha256(key.byteslice(88, 32) + data + padding).byteslice(8, 16)
        aes_key, aes_iv = derive(msg_key, 0)
        @auth_key.id + msg_key + Crypto.ige_encrypt(data + padding, aes_key, aes_iv)
      end

      # Answers [msg_id, seq_no, body] of a packet from the server.
      def decrypt(packet)
        raise SecurityError, "short packet" if packet.bytesize < 24
        raise SecurityError, "server answered with another auth key" unless packet.byteslice(0, 8) == @auth_key.id

        msg_key = packet.byteslice(8, 16)
        aes_key, aes_iv = derive(msg_key, 8)
        plain = Crypto.ige_decrypt(packet.byteslice(24, packet.bytesize - 24), aes_key, aes_iv)
        ours = Crypto.sha256(@auth_key.key.byteslice(96, 32) + plain).byteslice(8, 16)
        raise SecurityError, "msg_key mismatch" unless ours == msg_key

        reader = TL::Reader.new(plain)
        reader.long # server salt
        raise SecurityError, "wrong session id" unless reader.bytes(8) == @session_id

        msg_id = reader.long
        raise SecurityError, "server sent an even msg_id" if msg_id.even?

        seq_no = reader.int
        length = reader.int
        raise SecurityError, "message longer than its packet" if length > reader.remaining

        [msg_id, seq_no, reader.bytes(length)]
      end

      # The AES key and iv for a msg_key: x is 0 for what the client sends, 8 for what the server sends.
      def derive(msg_key, x)
        key = @auth_key.key
        a = Crypto.sha256(msg_key + key.byteslice(x, 36))
        b = Crypto.sha256(key.byteslice(x + 40, 36) + msg_key)
        aes_key = a.byteslice(0, 8) + b.byteslice(8, 16) + a.byteslice(24, 8)
        aes_iv = b.byteslice(0, 8) + a.byteslice(8, 16) + b.byteslice(24, 8)
        [aes_key, aes_iv]
      end

      # What a server would send: for tests, which play the server.
      def encrypt_as_server(msg_id, seq_no, body)
        data = [@salt].pack("q<") + @session_id + [msg_id, seq_no, body.bytesize].pack("q<l<l<") + body
        data += Crypto.random_bytes(((-(data.bytesize + 12)) % 16) + 12)
        msg_key = Crypto.sha256(@auth_key.key.byteslice(96, 32) + data).byteslice(8, 16)
        aes_key, aes_iv = derive(msg_key, 8)
        @auth_key.id + msg_key + Crypto.ige_encrypt(data, aes_key, aes_iv)
      end
    end
  end
end
