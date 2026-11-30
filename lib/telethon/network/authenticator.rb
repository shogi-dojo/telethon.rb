# frozen_string_literal: true

module Telethon
  module Network
    # Creates an authorization key with a data center: the DH exchange of
    # https://core.telegram.org/mtproto/auth_key, ported from Telethon's network/authenticator.py.
    # Answers [AuthKey, time offset in seconds].
    module Authenticator
      SAFETY = ("\x01".b + ("\0" * 248).b).freeze # 2**(2048 - 64)

      module_function

      # keys are the RSA keys the data center may ask for: Telegram's own unless given (a CDN's).
      def run(transport, keys = Crypto::RSA::KEYS)
        plain = PlainSender.new(transport)

        nonce = Crypto.random_bytes(16)
        res_pq = plain.call(TL.make("req_pq_multi", "nonce" => nonce))
        check(res_pq.is?("resPQ"), "step 1 answer was #{res_pq.name}")
        check(res_pq["nonce"] == nonce, "step 1 invalid nonce")

        pq_bytes = res_pq["pq"]
        p_int, q_int = Num.factor(Num.to_small(pq_bytes))
        p_bytes = Num.strip(Num.from_int(p_int, 8))
        q_bytes = Num.strip(Num.from_int(q_int, 8))
        new_nonce = Crypto.random_bytes(32)
        inner = TL.encode(TL.make("p_q_inner_data", "pq" => pq_bytes, "p" => p_bytes, "q" => q_bytes,
                                                    "nonce" => nonce, "server_nonce" => res_pq["server_nonce"],
                                                    "new_nonce" => new_nonce))
        fingerprint, cipher = encrypt_inner(res_pq["server_public_key_fingerprints"], inner, keys)

        params = plain.call(TL.make("req_DH_params", "nonce" => nonce, "server_nonce" => res_pq["server_nonce"],
                                                     "p" => p_bytes, "q" => q_bytes,
                                                     "public_key_fingerprint" => fingerprint,
                                                     "encrypted_data" => cipher))
        check(params["nonce"] == nonce, "step 2 invalid nonce")
        check(params["server_nonce"] == res_pq["server_nonce"], "step 2 invalid server nonce")
        check(params.is?("server_DH_params_ok"), "step 2 answer was #{params.name}")

        key, iv = key_from_nonces(res_pq["server_nonce"], new_nonce)
        answer = params["encrypted_answer"]
        check((answer.bytesize % 16).zero?, "step 3 AES block size mismatch")
        plain_answer = Crypto.ige_decrypt(answer, key, iv)
        dh_inner = TL.read_boxed(TL::Reader.new(plain_answer.byteslice(20, plain_answer.bytesize - 20)))
        check(dh_inner.is?("server_DH_inner_data"), "step 3 answer was #{dh_inner.name}")
        check(dh_inner["nonce"] == nonce, "step 3 invalid nonce")
        check(dh_inner["server_nonce"] == res_pq["server_nonce"], "step 3 invalid server nonce")

        prime = dh_inner["dh_prime"]
        check(prime == Crypto::SRP::GOOD_PRIME, "step 3 unknown DH prime")
        g = Num.from_int(dh_inner["g"], 1)
        g_a = dh_inner["g_a"]
        time_offset = dh_inner["server_time"] - Time.now.to_i

        b = Crypto.random_bytes(256)
        g_b = Num.modpow(g, b, prime)
        gab = Num.modpow(g_a, b, prime)
        check(in_safe_range?(g_a, prime), "g_a is outside the safe range")
        check(in_safe_range?(g_b, prime), "g_b is outside the safe range")

        client_inner = TL.encode(TL.make("client_DH_inner_data", "nonce" => nonce,
                                                                 "server_nonce" => res_pq["server_nonce"],
                                                                 "retry_id" => 0, "g_b" => Num.strip(g_b)))
        hashed = Crypto.sha1(client_inner) + client_inner
        hashed += Crypto.random_bytes((16 - (hashed.bytesize % 16)) % 16)
        gen = plain.call(TL.make("set_client_DH_params", "nonce" => nonce, "server_nonce" => res_pq["server_nonce"],
                                                         "encrypted_data" => Crypto.ige_encrypt(hashed, key, iv)))
        check(gen["nonce"] == nonce, "step 3 invalid #{gen.name} nonce")
        check(gen["server_nonce"] == res_pq["server_nonce"], "step 3 invalid #{gen.name} server nonce")

        auth_key = AuthKey.new(Num.pad(gab, 256))
        number = { "dh_gen_ok" => 1, "dh_gen_retry" => 2, "dh_gen_fail" => 3 }.fetch(gen.name, 0)
        check(number.positive?, "step 3 answer was #{gen.name}")
        check(gen["new_nonce_hash#{number}"] == auth_key.new_nonce_hash(new_nonce, number), "step 3 invalid new nonce hash")
        check(gen.is?("dh_gen_ok"), "step 3 answer was #{gen.name}")
        [auth_key, time_offset]
      end

      def encrypt_inner(fingerprints, inner, keys = Crypto::RSA::KEYS)
        [false, true].each do |use_old|
          fingerprints.each do |fingerprint|
            cipher = Crypto::RSA.encrypt(fingerprint, inner, use_old: use_old, keys: keys)
            return [fingerprint, cipher] if cipher
          end
        end
        raise SecurityError, "no known RSA key among #{fingerprints.inspect}"
      end

      def key_from_nonces(server_nonce, new_nonce)
        hash1 = Crypto.sha1(new_nonce + server_nonce)
        hash2 = Crypto.sha1(server_nonce + new_nonce)
        hash3 = Crypto.sha1(new_nonce + new_nonce)
        key = hash1 + hash2.byteslice(0, 12)
        iv = hash2.byteslice(12, 8) + hash3 + new_nonce.byteslice(0, 4)
        [key, iv]
      end

      def in_safe_range?(value, prime)
        Num.cmp(value, SAFETY) >= 0 && Num.cmp(value, Num.sub(prime, SAFETY)) <= 0
      end

      def check(condition, message)
        raise SecurityError, message unless condition
      end
    end

    # Unencrypted messages, which only the auth-key exchange uses.
    class PlainSender
      def initialize(transport)
        @transport = transport
        @last_msg_id = 0
      end

      def call(request)
        body = TL.encode(request)
        msg_id = next_msg_id
        @transport.send_packet([0, msg_id, body.bytesize].pack("q<q<l<") + body)
        reader = TL::Reader.new(@transport.recv_packet)
        raise SecurityError, "bad auth_key_id in a plain message" unless reader.long.zero?

        reader.long # msg_id
        length = reader.int
        TL.read_boxed(TL::Reader.new(reader.bytes(length)))
      end

      def next_msg_id
        now = Time.now
        id = (now.to_i << 32) | ((now.nsec / 1000) << 2)
        id = @last_msg_id + 4 if id <= @last_msg_id
        @last_msg_id = id
      end
    end
  end
end
