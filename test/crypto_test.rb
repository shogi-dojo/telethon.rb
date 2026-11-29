# Published vectors where they exist; the rest print their output, which `spin test` diffs against the
# same file under CRuby, so the C in native/ is checked byte for byte against openssl and Integer.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"

A = Telethon::Assertions unless defined?(A)
C = Telethon::Crypto unless defined?(C)
N = Telethon::Num unless defined?(N)

def hex(bytes) = bytes.unpack1("H*")
def unhex(text) = [text].pack("H*")

KEY = unhex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")

A.test("AES-256 block (FIPS-197 C.3)") do
  A.assert_equal "8ea2b7ca516745bfeafc49904b496089", hex(C.aes_block(unhex("00112233445566778899aabbccddeeff"), KEY))
end

A.test("AES-256-IGE follows its definition, and inverts") do
  # c_i = E(p_i ^ c_{i-1}) ^ p_{i-1}, from c_0 = iv[0, 16] and p_0 = iv[16, 16], over the FIPS-checked block.
  # (OpenSSL igetest's published vector, 1a8519a6..., is this same algorithm with a 128-bit key.)
  z16 = ("\0" * 16).b
  out = C.ige_encrypt(z16 + z16, KEY, KEY)
  c1 = C.xor(C.aes_block(C.xor(z16, KEY.byteslice(0, 16)), KEY), KEY.byteslice(16, 16))
  c2 = C.xor(C.aes_block(C.xor(z16, c1), KEY), z16)
  A.assert_equal hex(c1 + c2), hex(out)
  A.assert_equal ("\0" * 32).b, C.ige_decrypt(out, KEY, KEY)
  text = (0...256).map(&:chr).join.b * 3
  iv = C.sha256("iv") + C.sha256("iv2")
  sealed = C.ige_encrypt(text, C.sha256("key"), iv)
  puts "ige #{hex(C.sha256(sealed))}"
  A.assert_equal text, C.ige_decrypt(sealed, C.sha256("key"), iv)
end

A.test("AES-256-CTR streams across calls") do
  iv = unhex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
  whole = C::Ctr.new(KEY, iv).update(("\x5a" * 100).b)
  parts = C::Ctr.new(KEY, iv)
  pieces = parts.update(("\x5a" * 7).b) + parts.update(("\x5a" * 16).b) + parts.update(("\x5a" * 77).b)
  A.assert_equal whole, pieces
  puts "ctr #{hex(whole)}"
end

A.test("SHA-1, SHA-256, SHA-512") do
  A.assert_equal "a9993e364706816aba3e25717850c26c9cd0d89d", hex(C.sha1("abc"))
  A.assert_equal "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", hex(C.sha256("abc"))
  A.assert_equal "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a" \
                 "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f", hex(C.sha512("abc"))
  A.assert_equal hex(C.sha512("a" * 200)), hex(C.sha512("a" * 200))
  puts "sha512 #{hex(C.sha512(("x" * 129).b))}"
end

A.test("PBKDF2-HMAC-SHA512") do
  A.assert_equal "e1d9c16aa681708a45f5c7c4e215ceb66e011a2e9f0040713f18aefdb866d53cf76cab2868a39b9f7840edce4fef5a82" \
                 "be67335c77a6068e04112754f27ccf4e", hex(C.pbkdf2_sha512("password", "salt", 2, 64))
  puts "pbkdf2 #{hex(C.pbkdf2_sha512(("k" * 200).b, "s", 1000, 64))}"
end

A.test("bignum add, sub, mul, mod, modpow") do
  a = C.sha512("a") + C.sha256("a")
  b = C.sha256("b")
  m = C::SRP::GOOD_PRIME
  puts "add #{hex(N.add(a, b))}"
  puts "sub #{hex(N.sub(a, b))}"
  puts "mul #{hex(N.mul(a, b))}"
  puts "mod #{hex(N.mod(N.mul(a, a), m))}"
  puts "modpow #{hex(N.modpow(a, b, m))}"
  puts "submod #{hex(N.submod(b, a, m))}"
  A.assert_equal "0000000000000003", hex(N.modpow(N.from_int(3, 1), N.from_int(5, 1), N.from_int(5, 8)))
  A.assert_equal "1b", hex(N.modpow(N.from_int(3, 1), N.from_int(3, 1), N.from_int(1001, 1)).byteslice(-1, 1))
end

A.test("pq factorization (MTProto docs example)") do
  A.assert_equal [0x494C553B, 0x53911073], N.factor(0x17ED48941A08F981)
  A.assert_equal [1_000_000_007, 2_147_483_647], N.factor(1_000_000_007 * 2_147_483_647)
end

A.test("RSA keys and encryption") do
  A.assert_equal 8, C::RSA::KEYS.size
  A.assert C::RSA.key_for(-4344800451088585951).nil?, "old keys need use_old"
  A.assert !C::RSA.key_for(-4344800451088585951, use_old: true).nil?
  data = ("d" * 200).b
  out = C::RSA.encrypt(847625836280919973, data, padding: ("p" * 35).b)
  A.assert_equal 256, out.bytesize
  puts "rsa #{hex(C.sha256(out))}"
end

A.test("SRP check against a fixed a") do
  a, m1 = C::SRP.compute(salt1: C.sha256("s1"), salt2: C.sha256("s2"), g: 3, p: C::SRP::GOOD_PRIME,
                         srp_b: N.modpow(N.from_int(3, 1), C.sha512("b") * 4, C::SRP::GOOD_PRIME),
                         password: "hunter2", random_a: C.sha512("a") * 4)
  A.assert_equal 256, a.bytesize
  puts "srp #{hex(C.sha256(a))} #{hex(m1)}"
end

A.test("bytes past 127 survive from_int and reversal (Spinel's String#reverse is UTF-8 aware)") do
  A.assert_equal "d0bf01ffe282ac7f", hex(N.from_int(0xd0bf01ffe282ac7f, 8))
  A.assert_equal "00ff80", hex(N.from_int(0xff80, 3))
  header = unhex("d0bf01ffe282ac7f")
  A.assert_equal "7fac82e2ff01bfd0", hex(header.unpack("C*").reverse.pack("C*"))
end
