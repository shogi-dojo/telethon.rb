require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)

def hex(bytes) = bytes.unpack1("H*")

A.test("schema parses the embedded layer") do
  schema = TL.schema
  A.assert_equal 234, TL::LAYER
  A.assert schema.size > 2000, "expected the whole layer, got #{schema.size}"
  A.assert_equal 0xfef48f62, schema.named("messages.sendMessage").id
  A.assert_equal "message", schema.with_id(0x7600b9d3).name
  A.assert schema.named("messages.getHistory").function
  puts "constructors #{schema.size}"
end

A.test("encodes a call with flags, vectors and strings") do
  bytes = TL.encode(TL.make("ping", "ping_id" => 0x0123456789abcdef))
  A.assert_equal "ec77be7aefcdab8967452301", hex(bytes)
  peer = TL.make("inputPeerChannel", "channel_id" => 1_874_396_477, "access_hash" => -42)
  call = TL.make("messages.sendMessage", "peer" => peer, "message" => "привіт", "random_id" => 7,
                                         "silent" => true,
                                         "reply_to" => TL.make("inputReplyToMessage", "reply_to_msg_id" => 5))
  puts "sendMessage #{hex(TL.encode(call))}"
end

A.test("decodes what it encodes, flags and optional fields included") do
  message = TL.make("message", "out" => true, "id" => 99, "peer_id" => TL.make("peerChannel", "channel_id" => 5),
                               "date" => 1_700_000_000, "message" => "hi",
                               "reply_to" => TL.make("messageReplyHeader", "forum_topic" => true,
                                                                           "reply_to_msg_id" => 3, "reply_to_top_id" => 2),
                               "entities" => [TL.make("messageEntityBold", "offset" => 0, "length" => 2)])
  back = TL.decode(TL.encode(message))
  A.assert_equal "message", back.name
  A.assert_equal 99, back["id"]
  A.assert_equal true, back["out"]
  A.assert_equal false, back["pinned"]
  A.assert_equal nil, back["media"]
  A.assert_equal 2, back["reply_to"]["reply_to_top_id"]
  A.assert_equal true, back["reply_to"]["forum_topic"]
  A.assert_equal "messageEntityBold", back["entities"][0].name
  A.assert_equal "hi", back["message"]
  A.assert_equal hex(TL.encode(message)), hex(TL.encode(back))
end

A.test("long strings, gzip_packed and typed results") do
  long = "й" * 300
  back = TL.decode(TL.encode(TL.make("rpc_error", "error_code" => 420, "error_message" => long)))
  A.assert_equal long, back["error_message"]
  inner = TL.encode(TL.make("pong", "msg_id" => 1, "ping_id" => 2))
  packed = TL::Writer.new.uint(TL::GZIP_PACKED).tl_bytes(Zlib.gzip(inner)).to_s
  A.assert_equal 2, TL.decode(packed)["ping_id"]
  ids = TL::Writer.new.uint(TL::VECTOR_ID).int(2).long(10).long(-11).to_s
  A.assert_equal [10, -11], TL.read_result(TL::Reader.new(ids), "messages.receivedQueue")
  A.assert_equal true, TL.decode([TL::BOOL_TRUE].pack("L<"))
end

A.test("bare vectors of bare constructors (future_salts)") do
  salts = TL.make("future_salts", "req_msg_id" => 1, "now" => 2,
                                  "salts" => [TL.make("future_salt", "valid_since" => 3, "valid_until" => 4, "salt" => 5)])
  bytes = TL.encode(salts)
  A.assert_equal 4 + 8 + 4 + 4 + (4 + 4 + 8), bytes.bytesize
  A.assert_equal 5, TL.decode(bytes)["salts"][0]["salt"]
end

A.test("namespaced boxed types are not bare (auth.SentCode, messages.Messages)") do
  A.assert !TL.bare?("auth.SentCode")
  A.assert !TL.bare?("messages.Messages")
  A.assert TL.bare?("future_salt")
  sent = TL.make("auth.sentCode", "type" => TL.make("auth.sentCodeTypeApp", "length" => 5), "phone_code_hash" => "h")
  back = TL.read_result(TL::Reader.new(TL.encode(sent)), "auth.sendCode")
  A.assert_equal "auth.sentCodeTypeApp", back["type"].name
end
