# frozen_string_literal: true

module Telethon
  # Telethon's StringSession format: '1' + padded base64url of
  #   uint8 dc_id | 4- or 16-byte IP | uint16 big-endian port | 256-byte auth_key
  # Compatible both ways with Python Telethon's StringSession.
  #
  # A session string is the whole account: never log it or pass it on a command line.
  class StringSession < MemorySession
    CURRENT_VERSION = "1"

    def initialize(string = nil)
      super()
      return if string.nil? || string.empty?

      raise ArgumentError, "Not a valid StringSession" unless string.start_with?(CURRENT_VERSION)

      payload = string.byteslice(1, string.bytesize - 1)
      ip_len = payload.bytesize == 352 ? 4 : 16
      raw = StringSession.decode(payload)
      expected = 1 + ip_len + 2 + 256
      raise ArgumentError, "Not a valid StringSession (unexpected length #{raw.bytesize})" unless raw.bytesize == expected

      @dc_id = raw.getbyte(0)
      ip_bytes = raw.byteslice(1, ip_len)
      @address = ip_len == 4 ? Network::Proxy.unpack_ipv4(ip_bytes) : Network::Proxy.unpack_ipv6(ip_bytes)
      @port = raw.byteslice(1 + ip_len, 2).unpack1("n")
      key = raw.byteslice(1 + ip_len + 2, 256)
      @auth_key = key.bytes.any? { |b| !b.zero? } ? key : nil
    end

    def self.encode(bytes)
      [bytes].pack("m0").tr("+/", "-_")
    end

    def self.decode(str)
      raise ArgumentError, "Not a valid StringSession" unless str.match?(/\A[A-Za-z0-9_-]+={0,2}\z/)

      padded = str.tr("-_", "+/")
      rem = padded.bytesize % 4
      padded += "=" * (4 - rem) unless rem.zero?
      padded.unpack1("m0")
    end

    # Encodes a Session/MemorySession/StringSession in Telethon's StringSession format,
    # or "" when no auth key is present.
    def self.save(session)
      return "" unless session.auth_key

      ip = Network::Proxy.pack_ipv4(session.address) || Network::Proxy.pack_ipv6(session.address)
      raise ArgumentError, "Session address must be an IPv4 or IPv6 literal: #{session.address.inspect}" unless ip
      raise ArgumentError, "Session auth_key must be 256 bytes" unless session.auth_key.bytesize == 256

      packed = [session.dc_id].pack("C") + ip + [session.port].pack("n") + session.auth_key
      CURRENT_VERSION + encode(packed)
    end

    def save
      StringSession.save(self)
    end
  end
end
