# frozen_string_literal: true

module Telethon
  module Crypto
    # The 2FA password check (InputCheckPasswordSRP), ported from Telethon's password.py, which follows
    # Telegram Desktop's core_cloud_password.cpp. All numbers are big-endian byte strings (see Num).
    module SRP
      # The prime Telegram uses; any other is refused rather than tested for primality.
      GOOD_PRIME = [
        "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d22530f4db" \
        "fa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f64" \
        "2477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a695811051907e162753b56b0f6b41" \
        "0dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4" \
        "e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f0d8115f635b105ee2e4e15d04b2454bf" \
        "6f4fadf034b10403119cd8e3b92fcc5b"
      ].pack("H*").freeze
      SIZE = 256

      class Error < StandardError
      end

      module_function

      def sha256(*parts)
        Crypto.sha256(parts.join.b)
      end

      def for_hash(bytes)
        Num.pad(bytes, SIZE)
      end

      def bit_length(bytes)
        stripped = Num.strip(bytes)
        first = stripped.getbyte(0)
        return 0 if first.zero?

        ((stripped.bytesize - 1) * 8) + first.bit_length
      end

      def good_mod_exp_first?(modexp, prime)
        return false if Num.cmp(modexp, prime).positive?

        diff = Num.sub(prime, modexp)
        bit_length(diff) >= 1984 && bit_length(modexp) >= 1984 && Num.strip(modexp).bytesize <= SIZE
      end

      def password_hash(salt1, salt2, password)
        hash1 = sha256(salt1, password.b, salt1)
        hash2 = sha256(salt2, hash1, salt2)
        hash3 = Crypto.pbkdf2_sha512(hash2, salt1, 100_000, 64)
        sha256(salt2, hash3, salt2)
      end

      # Telethon's password.compute_digest: g^x mod p for setting a new 2FA password.
      def compute_digest(salt1:, salt2:, g:, p:, password:)
        raise Error, "unknown 2FA prime" unless p == GOOD_PRIME && [3, 4, 5, 7].include?(g)

        x = password_hash(salt1, salt2, password)
        g_bytes = Num.from_int(g, 1)
        for_hash(Num.modpow(g_bytes, x, p))
      end

      # Answers [A, M1] for InputCheckPasswordSRP. random_a is for tests; it is 256 random bytes otherwise.
      def compute(salt1:, salt2:, g:, p:, srp_b:, password:, random_a: nil)
        raise Error, "unknown 2FA prime" unless p == GOOD_PRIME && [3, 4, 5, 7].include?(g)

        g_bytes = Num.from_int(g, 1)
        b = for_hash(srp_b)
        raise Error, "bad srp_B" if Num.zero?(b) || Num.cmp(b, p) >= 0

        x = password_hash(salt1, salt2, password)
        p_for_hash = for_hash(p)
        g_for_hash = for_hash(g_bytes)
        g_x = Num.modpow(g_bytes, x, p)
        k = sha256(p_for_hash, g_for_hash)
        kg_x = Num.mulmod(k, g_x, p)

        a = random_a
        a_for_hash = nil
        u = nil
        loop do
          a ||= Crypto.random_bytes(SIZE)
          big_a = Num.modpow(g_bytes, a, p)
          if good_mod_exp_first?(big_a, p)
            a_for_hash = for_hash(big_a)
            u = sha256(a_for_hash, b)
            break unless Num.zero?(u)
          end
          raise Error, "the given random a is not usable" if random_a

          a = nil
        end

        g_b = Num.submod(b, kg_x, p)
        raise Error, "bad g_b" unless good_mod_exp_first?(g_b, p)

        a_ux = Num.add(a, Num.mul(u, x))
        s = Num.modpow(g_b, a_ux, p)
        key = sha256(for_hash(s))
        hp = sha256(p_for_hash)
        hg = sha256(g_for_hash)
        xored = Array.new(32) { |i| hp.getbyte(i) ^ hg.getbyte(i) }.pack("C*")
        m1 = sha256(xored, sha256(salt1), sha256(salt2), a_for_hash, b, key)
        [a_for_hash, m1]
      end
    end
  end
end
