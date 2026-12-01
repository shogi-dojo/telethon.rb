# The port against the original: test/fixtures/telethon_fixtures.rb holds what Telethon itself produced
# for these same inputs (tools/oracle/telethon_fixtures.py, `rake oracle`), with its randomness fixed.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require_relative "fixtures/telethon_fixtures"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
F = TelethonFixtures::HEX

def fx(name) = [F.fetch(name)].pack("H*")
def hex(bytes) = bytes.unpack1("H*")
def make(name, fields = {}) = TL.make(name, fields)

PEER = make("inputPeerChannel", "channel_id" => 1_874_396_477, "access_hash" => -4_242_424_242)
DATE = 1_795_953_600 # 2026-11-29 12:00 UTC

A.test("same layer as the oracle") do
  A.assert_equal TelethonFixtures::LAYER, TL::LAYER
end

OBJECTS = {
  "ping" => make("ping", "ping_id" => 0x0123456789abcdef),
  "msgs_ack" => make("msgs_ack", "msg_ids" => [1, 2, -3]),
  "init" => make("invokeWithLayer", "layer" => TL::LAYER, "query" => make(
    "initConnection", "api_id" => 12_345, "device_model" => "arm64", "system_version" => "Darwin 24.6.0",
                      "app_version" => "0.1.0", "system_lang_code" => "en", "lang_pack" => "", "lang_code" => "en",
                      "query" => make("help.getConfig")
  )),
  "get_history" => make("messages.getHistory", "peer" => PEER, "offset_id" => 500, "offset_date" => 0,
                                               "add_offset" => 0, "limit" => 100, "max_id" => 0, "min_id" => 0,
                                               "hash" => 0),
  "get_replies" => make("messages.getReplies", "peer" => PEER, "msg_id" => 77, "offset_id" => 0,
                                               "offset_date" => 0, "add_offset" => 0, "limit" => 100,
                                               "max_id" => 0, "min_id" => 0, "hash" => 0),
  "send_message" => make("messages.sendMessage", "peer" => PEER, "message" => "Привіт, 道場!", "random_id" => -7,
                                                 "silent" => true,
                                                 "reply_to" => make("inputReplyToMessage", "reply_to_msg_id" => 77,
                                                                                           "top_msg_id" => 77)),
  "forward" => make("messages.forwardMessages", "from_peer" => make("inputPeerSelf"), "id" => [10, 11],
                                                "to_peer" => PEER, "random_id" => [5, 6], "drop_author" => true,
                                                "top_msg_id" => 77),
  "edit" => make("messages.editMessage", "peer" => PEER, "id" => 10, "message" => "edited"),
  "delete" => make("channels.deleteMessages",
                   "channel" => make("inputChannel", "channel_id" => 1_874_396_477, "access_hash" => -4_242_424_242),
                   "id" => [1, 2]),
  "delete_private" => make("messages.deleteMessages", "id" => [3], "revoke" => true),
  "save_part" => make("upload.saveFilePart", "file_id" => 99, "file_part" => 0, "bytes" => ("\x00\x01" * 300).b),
  "send_media" => make("messages.sendMedia", "peer" => PEER, "message" => "caption", "random_id" => 8,
                                             "media" => make("inputMediaUploadedDocument",
                                                             "file" => make("inputFile", "id" => 99, "parts" => 1,
                                                                                         "name" => "a.pdf",
                                                                                         "md5_checksum" => "abc"),
                                                             "mime_type" => "application/pdf", "force_file" => true,
                                                             "attributes" => [make("documentAttributeFilename",
                                                                                   "file_name" => "a.pdf")])),
  "get_file" => make("upload.getFile", "precise" => true, "offset" => 524_288, "limit" => 524_288,
                                       "location" => make("inputDocumentFileLocation", "id" => 1, "access_hash" => 2,
                                                                                       "file_reference" => "ref".b,
                                                                                       "thumb_size" => "")),
  "send_code" => make("auth.sendCode", "phone_number" => "+380000000000", "api_id" => 12_345,
                                       "api_hash" => "0123abcd", "settings" => make("codeSettings")),
  "log_out" => make("auth.logOut"),
  "init_takeout" => make("account.initTakeoutSession", "contacts" => true, "message_users" => true,
                                                       "files" => true, "file_max_size" => 1_048_576),
  "invoke_takeout" => make("invokeWithTakeout", "takeout_id" => 999, "query" => make("ping", "ping_id" => 7)),
  "finish_takeout" => make("account.finishTakeoutSession", "success" => true),
  "export_token" => make("auth.exportLoginToken", "api_id" => 12_345, "api_hash" => "0123abcd", "except_ids" => []),
  "forum_topics" => make("messages.getForumTopics", "peer" => PEER, "offset_date" => 0, "offset_id" => 0,
                                                    "offset_topic" => 0, "limit" => 100),
  "resolve" => make("contacts.resolveUsername", "username" => "japan_dojo"),
  "dialogs" => make("messages.getDialogs", "offset_date" => 0, "offset_id" => 0,
                                           "offset_peer" => make("inputPeerEmpty"), "limit" => 100, "hash" => 0),
  "message" => make("message", "id" => 99, "peer_id" => make("peerChannel", "channel_id" => 1_874_396_477),
                               "date" => DATE, "message" => "hi", "out" => true,
                               "from_id" => make("peerUser", "user_id" => 5_708_114_400),
                               "reply_to" => make("messageReplyHeader", "forum_topic" => true, "reply_to_msg_id" => 3,
                                                                        "reply_to_top_id" => 2),
                               "entities" => [make("messageEntityBold", "offset" => 0, "length" => 2)],
                               "media" => make("messageMediaDocument", "document" => make(
                                 "document", "id" => 1, "access_hash" => 2, "file_reference" => "ref".b, "date" => DATE,
                                             "mime_type" => "text/plain", "size" => 12, "dc_id" => 4,
                                             "attributes" => [make("documentAttributeFilename",
                                                                   "file_name" => "notes.txt")]
                               )))
}.freeze

OBJECTS.each do |name, object|
  A.test("TL #{name} encodes as Telethon does, and decodes back") do
    expected = F.fetch("tl_#{name}")
    A.assert_equal expected, hex(TL.encode(object))
    A.assert_equal expected, hex(TL.encode(TL.decode(fx("tl_#{name}")))) unless TL.schema.named(object.name).function
  end
end

A.test("a Telethon message decodes field by field") do
  m = TL.decode(fx("tl_message"))
  A.assert_equal 5_708_114_400, m["from_id"]["user_id"]
  A.assert_equal "notes.txt", m["media"]["document"]["attributes"][0]["file_name"]
  A.assert_equal 2, m["reply_to"]["reply_to_top_id"]
  A.assert_equal DATE, m["date"]
end

A.test("auth-key exchange: key and iv from the nonces, key id, new nonce hash") do
  key, iv = Telethon::Network::Authenticator.key_from_nonces(Telethon::Crypto.sha256("server_nonce").byteslice(0, 16),
                                                             Telethon::Crypto.sha256("new_nonce"))
  A.assert_equal F.fetch("nonce_key"), hex(key)
  A.assert_equal F.fetch("nonce_iv"), hex(iv)
  auth = Telethon::Network::AuthKey.new(fx("auth_key"))
  A.assert_equal F.fetch("auth_key_id"), hex(auth.id)
  A.assert_equal F.fetch("new_nonce_hash1"), hex(auth.new_nonce_hash(Telethon::Crypto.sha256("new_nonce"), 1))
end

A.test("RSA encryption of p_q_inner_data") do
  fingerprint = fx("rsa_fingerprint").unpack1("q<")
  out = Telethon::Crypto::RSA.encrypt(fingerprint, fx("rsa_inner"), padding: fx("rsa_padding"))
  A.assert_equal F.fetch("rsa_cipher"), hex(out)
end

A.test("MTProto 2.0 encryption of a message") do
  state = Telethon::Network::State.new(Telethon::Network::AuthKey.new(fx("auth_key")))
  state.salt = 0x1122334455667788
  state.session_id = [0x0102030405060708].pack("q<")
  sealed = state.encrypt(0x6000000000000004, 1, fx("mtproto_body"), padding: fx("mtproto_padding"))
  A.assert_equal F.fetch("mtproto_sealed"), hex(sealed)
end

A.test("SRP 2FA check") do
  c = Telethon::Crypto
  a, m1 = c::SRP.compute(salt1: fx("srp_salt1"), salt2: fx("srp_salt2"), g: 3, p: c::SRP::GOOD_PRIME,
                         srp_b: fx("srp_b"), password: "hunter2 пароль", random_a: fx("srp_random_a"))
  A.assert_equal F.fetch("srp_a"), hex(a)
  A.assert_equal F.fetch("srp_m1"), hex(m1)
  check = make("auth.checkPassword", "password" => make("inputCheckPasswordSRP", "srp_id" => 42, "A" => a, "M1" => m1))
  A.assert_equal F.fetch("tl_check_password"), hex(TL.encode(check))

  digest = c::SRP.compute_digest(salt1: fx("srp_salt1"), salt2: fx("srp_salt2"), g: 3, p: c::SRP::GOOD_PRIME,
                                 password: "new пароль")
  A.assert_equal F.fetch("srp_digest"), hex(digest)
  algo = make("passwordKdfAlgoSHA256SHA256PBKDF2HMACSHA512iter100000SHA256ModPow",
              "salt1" => fx("srp_salt1"), "salt2" => fx("srp_salt2"), "g" => 3, "p" => c::SRP::GOOD_PRIME)
  set_req = make("account.updatePasswordSettings",
                 "password" => make("inputCheckPasswordEmpty"),
                 "new_settings" => make("account.passwordInputSettings",
                                        "new_algo" => algo, "new_password_hash" => digest, "hint" => "my hint"))
  A.assert_equal F.fetch("tl_edit_2fa_set"), hex(TL.encode(set_req))
  rm_req = make("account.updatePasswordSettings",
                "password" => make("inputCheckPasswordSRP", "srp_id" => 42, "A" => a, "M1" => m1),
                "new_settings" => make("account.passwordInputSettings",
                                       "new_algo" => algo, "new_password_hash" => "".b, "hint" => ""))
  A.assert_equal F.fetch("tl_edit_2fa_remove"), hex(TL.encode(rm_req))
end

QR_URL = "tg://login?token=AQJxk3Vb9pZ0sT4mQwErTyUi8OpAsDfGhJkLzXcVbNm-_0aZ"

A.test("QR codes match qrcode module for module, for every mask") do
  8.times do |mask|
    code = Telethon::QR.new(QR_URL, mask: mask)
    flat = code.rows.map(&:join).join
    A.assert_equal fx("qr_mask#{mask}"), flat
  end
end

A.test("QR version, chosen mask and terminal drawing match qrcode") do
  code = Telethon::QR.new(QR_URL)
  A.assert_equal fx("qr_version"), code.version.to_s
  A.assert_equal fx("qr_best_mask"), code.mask.to_s
  drawn = fx("qr_terminal").dup.force_encoding(Encoding::UTF_8)
  A.assert_equal drawn, code.to_terminal
end

ERROR_PARITY = [
  ["flood_wait", 420, "FLOOD_WAIT_7", true],
  ["flood_premium", 420, "FLOOD_PREMIUM_WAIT_15", true],
  ["slowmode", 420, "SLOWMODE_WAIT_30", true],
  ["takeout_delay", 420, "TAKEOUT_INIT_DELAY_120", true],
  ["user_migrate", 303, "USER_MIGRATE_4", true],
  ["file_migrate", 303, "FILE_MIGRATE_5", true],
  ["email_unconfirmed", 400, "EMAIL_UNCONFIRMED_6", true],
  ["file_part_missing", 400, "FILE_PART_3_MISSING", true],
  ["session_password", 401, "SESSION_PASSWORD_NEEDED", true],
  ["phone_code_invalid", 400, "PHONE_CODE_INVALID", true],
  ["channel_private", 400, "CHANNEL_PRIVATE", true],
  ["chat_write_forbidden", 403, "CHAT_WRITE_FORBIDDEN", true],
  ["auth_key_duplicated", 406, "AUTH_KEY_DUPLICATED", true],
  ["not_found", 404, "METHOD_INVALID", false],
  ["server_error", -500, "NO_WORKERS_RUNNING", false],
  ["timed_out", -503, "Timeout", false],
  ["unknown_400", 400, "ABOUT_TOO_LONG", false]
].freeze

A.test("RPC error mapping matches Telethon's hierarchy and descriptions") do
  ERROR_PARITY.each do |label, code, raw_msg, has_specific|
    expected_cls, expected_base, expected_desc = fx("err_#{label}").split("|", 3)
    err = Telethon::RPCError.from_rpc(code, raw_msg, "ping")
    actual_cls = err.class.name.split("::").last
    actual_base = err.class.superclass.name.split("::").last
    if has_specific
      A.assert_equal [label, expected_cls], [label, actual_cls]
      A.assert_equal [label, expected_base], [label, actual_base]
      A.assert_equal [label, expected_desc], [label, err.description]
    else
      # Unlisted specific errors fall back to their Telethon base class and keep the table description.
      want_cls = expected_base == "RPCError" ? expected_cls : expected_base
      A.assert_equal [label, want_cls], [label, actual_cls]
      A.assert_equal [label, expected_desc], [label, err.description] if Telethon::ErrorData::EXACT.key?(raw_msg.upcase)
    end
  end
end
