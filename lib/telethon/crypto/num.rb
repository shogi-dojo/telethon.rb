# frozen_string_literal: true

module Telethon
  # Unsigned big integers held as big-endian byte strings. A Spinel build has fixed-width Integers, so
  # the DH, RSA and SRP math never makes a Ruby Integer past 64 bits: under Spinel it runs in
  # native/bignum.c, under CRuby on Integer. Results of a modular operation are as long as the modulus.
  module Num
    module_function

    def from_int(value, length)
      raise ArgumentError, "negative" if value.negative?

      # Built from an Array: under Spinel, String#reverse and Integer#chr treat bytes past 127 as UTF-8.
      out = Array.new(length, 0)
      v = value
      i = length - 1
      while i >= 0
        out[i] = v & 0xff
        v >>= 8
        i -= 1
      end
      out.pack("C*")
    end

    # The value of a short byte string (at most 8 bytes).
    def to_small(bytes)
      value = 0
      bytes.each_byte { |b| value = (value << 8) | b }
      value
    end

    def pad(bytes, length)
      return bytes.byteslice(bytes.bytesize - length, length) if bytes.bytesize > length

      ("\0" * (length - bytes.bytesize)).b + bytes
    end

    def strip(bytes)
      i = 0
      i += 1 while i < bytes.bytesize - 1 && bytes.getbyte(i).zero?
      bytes.byteslice(i, bytes.bytesize - i)
    end

    def cmp(left, right)
      n = [left.bytesize, right.bytesize].max
      pad(left, n) <=> pad(right, n)
    end

    def zero?(bytes)
      i = 0
      while i < bytes.bytesize
        return false unless bytes.getbyte(i).zero?

        i += 1
      end
      true
    end

    def mod(value, modulus)
      if RUBY_ENGINE == "spinel"
        out = Crypto::Buffers.blank(modulus.bytesize)
        TelethonNative.tn_bn_mod(out, Crypto::Buffers.of(value), value.bytesize, Crypto::Buffers.of(modulus),
                                 modulus.bytesize)
        Crypto::Buffers.read(out, modulus.bytesize)
      else
        from_int(int(value) % int(modulus), modulus.bytesize)
      end
    end

    def mul(left, right)
      size = left.bytesize + right.bytesize
      if RUBY_ENGINE == "spinel"
        out = Crypto::Buffers.blank(size)
        TelethonNative.tn_bn_mul(out, Crypto::Buffers.of(left), left.bytesize, Crypto::Buffers.of(right),
                                 right.bytesize)
        Crypto::Buffers.read(out, size)
      else
        from_int(int(left) * int(right), size)
      end
    end

    def add(left, right)
      size = [left.bytesize, right.bytesize].max + 1
      if RUBY_ENGINE == "spinel"
        out = Crypto::Buffers.blank(size)
        TelethonNative.tn_bn_add(out, Crypto::Buffers.of(left), left.bytesize, Crypto::Buffers.of(right),
                                 right.bytesize)
        Crypto::Buffers.read(out, size)
      else
        from_int(int(left) + int(right), size)
      end
    end

    # left - right, which must not be negative; as long as the longer of the two.
    def sub(left, right)
      size = [left.bytesize, right.bytesize].max
      a = pad(left, size)
      b = pad(right, size)
      raise ArgumentError, "negative difference" if (a <=> b).negative?

      if RUBY_ENGINE == "spinel"
        out = Crypto::Buffers.blank(size)
        TelethonNative.tn_bn_sub(out, Crypto::Buffers.of(a), Crypto::Buffers.of(b), size)
        Crypto::Buffers.read(out, size)
      else
        from_int(int(a) - int(b), size)
      end
    end

    def modpow(base, exponent, modulus)
      if RUBY_ENGINE == "spinel"
        out = Crypto::Buffers.blank(modulus.bytesize)
        status = TelethonNative.tn_bn_modpow(out, Crypto::Buffers.of(base), base.bytesize,
                                             Crypto::Buffers.of(exponent), exponent.bytesize,
                                             Crypto::Buffers.of(modulus), modulus.bytesize)
        raise ArgumentError, "modpow needs an odd modulus" if status.negative?

        Crypto::Buffers.read(out, modulus.bytesize)
      else
        from_int(int(base).pow(int(exponent), int(modulus)), modulus.bytesize)
      end
    end

    def mulmod(left, right, modulus)
      mod(mul(left, right), modulus)
    end

    def addmod(left, right, modulus)
      mod(add(left, right), modulus)
    end

    # (left - right) mod modulus, for any left and right.
    def submod(left, right, modulus)
      mod(sub(add(mod(left, modulus), modulus), mod(right, modulus)), modulus)
    end

    def int(bytes)
      bytes.empty? ? 0 : bytes.unpack1("H*").to_i(16)
    end

    # The two prime factors of the 64-bit pq of the auth-key exchange, smaller first.
    def factor(pq)
      small = if RUBY_ENGINE == "spinel"
                TelethonNative.tn_pq_factor(pq)
              else
                pollard_brent(pq)
              end
      [small, pq / small]
    end

    def pollard_brent(pq)
      return 2 if pq.even?

      seed = 1
      loop do
        y = seed
        c = (seed * 3) + 1
        m = 128
        g = r = q = 1
        x = ys = 0
        while g == 1
          x = y
          r.times { y = ((y * y) + c) % pq }
          k = 0
          while k < r && g == 1
            ys = y
            [m, r - k].min.times do
              y = ((y * y) + c) % pq
              q = (q * (x - y).abs) % pq
            end
            g = q.gcd(pq)
            k += m
          end
          r *= 2
        end
        if g == pq
          loop do
            ys = ((ys * ys) + c) % pq
            g = (x - ys).abs.gcd(pq)
            break if g > 1
          end
        end
        return [g, pq / g].min if g != pq

        seed += 1
      end
    end
  end
end
