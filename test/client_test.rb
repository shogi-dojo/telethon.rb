# The client's methods against a scripted Telegram: a fake sender that answers by request name and
# records what was asked.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
CL = Telethon::Client

def make(name, fields = {}) = TL.make(name, fields)

CHANNEL_ID = 1_874_396_477
CHANNEL = make("channel", "id" => CHANNEL_ID, "access_hash" => 99, "title" => "Japan Dojo", "forum" => true,
                          "photo" => make("chatPhotoEmpty"), "date" => 0)
ALICE = make("user", "id" => 11, "access_hash" => 5, "first_name" => "Alice", "last_name" => "K", "username" => "alice")

# Answers requests from a block, records their names, and fakes the transport a client closes.
class FakeSender
  attr_reader :requests

  def initialize(&answer)
    @answer = answer
    @requests = []
  end

  def call(request)
    @requests << request
    @answer.call(request)
  end

  def transport
    self
  end

  def close; end
end

def message(id, from: 11, text: "m#{id}", media: nil)
  make("message", "id" => id, "peer_id" => make("peerChannel", "channel_id" => CHANNEL_ID),
                  "from_id" => from && make("peerUser", "user_id" => from), "date" => 1_795_953_600, "message" => text,
                  "media" => media)
end

def client_with(&answer)
  dir = Dir.mktmpdir
  session = Telethon::Session.new(File.join(dir, "s"))
  session.user_id = 1
  client = CL.new(session, api_id: 1, api_hash: "h")
  sender = FakeSender.new(&answer)
  client.use_sender(sender)
  [client, sender, dir]
end

A.test("marked peer ids and sender ids, as Telethon computes them") do
  A.assert_equal(-1_001_874_396_477, CL.peer_id(CHANNEL))
  A.assert_equal 11, CL.peer_id(make("peerUser", "user_id" => 11))
  A.assert_equal(-42, CL.peer_id(make("peerChat", "chat_id" => 42)))
  A.assert_equal 11, CL.sender_id(message(1))
  post = make("message", "id" => 2, "peer_id" => make("peerChannel", "channel_id" => 5), "post" => true, "date" => 0,
                         "message" => "")
  A.assert_equal(-1_000_000_000_005, CL.sender_id(post))
  dm = make("message", "id" => 3, "peer_id" => make("peerUser", "user_id" => 7), "date" => 0, "message" => "")
  A.assert_equal 7, CL.sender_id(dm)
  A.assert_equal "Alice K", CL.display_name(ALICE)
end

A.test("history pages by offset_id, yields senders, and stops at the limit") do
  client, sender, = client_with do |request|
    offset = request["offset_id"]
    top = offset.zero? ? 250 : offset - 1
    ids = (0...request["limit"]).map { |i| top - i }.select(&:positive?)
    make("messages.channelMessages", "pts" => 0, "count" => 250, "messages" => ids.map { |id| message(id) },
                                     "topics" => [], "chats" => [CHANNEL], "users" => [ALICE])
  end
  seen = []
  client.iter_messages(CHANNEL, limit: 230) { |m| seen << [m.id, m.sender && m.sender["first_name"]] }
  A.assert_equal 230, seen.size
  A.assert_equal [250, "Alice"], seen[0]
  A.assert_equal 21, seen[-1][0]
  A.assert_equal [0, 151, 51], sender.requests.map { |r| r["offset_id"] }
  A.assert_equal [100, 100, 30], sender.requests.map { |r| r["limit"] }
  A.assert_equal [99, nil, "Japan Dojo"], client.session.entity(-1_001_874_396_477)
  A.assert_equal [5, "alice", "Alice K"], client.session.entity(11)
end

A.test("a topic's history is messages.getReplies, and all of it stops at the oldest message") do
  client, sender, = client_with do |request|
    ids = request["offset_id"].zero? ? [5, 4, 3] : []
    make("messages.channelMessages", "pts" => 0, "count" => 3, "messages" => ids.map { |id| message(id) },
                                     "topics" => [], "chats" => [], "users" => [])
  end
  seen = []
  client.iter_messages(CHANNEL, reply_to: 77) { |m| seen << m.id }
  A.assert_equal [5, 4, 3], seen
  A.assert_equal ["messages.getReplies"], sender.requests.map(&:name)
  A.assert_equal 77, sender.requests[0]["msg_id"]
end

A.test("a numeric id the session has not seen loads the dialogs once") do
  client, sender, = client_with do |request|
    case request.name
    when "channels.getChannels" then make("messages.chats", "chats" => [CHANNEL])
    when "messages.getDialogs"
      make("messages.dialogs", "dialogs" => [], "messages" => [], "chats" => [CHANNEL], "users" => [])
    end
  end
  found = client.get_entity("-1001874396477")
  A.assert_equal "Japan Dojo", found["title"]
  A.assert_equal ["messages.getDialogs", "channels.getChannels"], sender.requests.map(&:name)
  A.assert_equal 99, sender.requests[1]["id"][0]["access_hash"]
end

def channel_msg(id)
  make("message", "id" => id, "peer_id" => make("peerChannel", "channel_id" => 1_874_396_477), "date" => 0, "message" => "")
end

A.test("sending finds the new message id by its random_id; channels delete through channels.*") do
  client, sender, = client_with do |request|
    case request.name
    when "messages.sendMessage"
      make("updates", "updates" => [make("updateMessageID", "id" => 501, "random_id" => request["random_id"]),
                                    make("updateNewChannelMessage", "message" => channel_msg(501), "pts" => 1, "pts_count" => 1)],
                      "users" => [], "chats" => [], "date" => 0, "seq" => 0)
    when "channels.deleteMessages" then make("messages.affectedMessages", "pts" => 1, "pts_count" => 1)
    when "messages.forwardMessages"
      ups = []
      request["random_id"].each_with_index do |r, i|
        ups << make("updateMessageID", "id" => 600 + i, "random_id" => r)
        ups << make("updateNewChannelMessage", "message" => channel_msg(600 + i), "pts" => 2 + i, "pts_count" => 1)
      end
      make("updates", "updates" => ups.reverse, "users" => [], "chats" => [], "date" => 0, "seq" => 0)
    end
  end
  client.remember(CHANNEL)
  A.assert_equal 501, client.send_message(CHANNEL, "hi", reply_to: 77).id
  A.assert_equal 77, sender.requests[0]["reply_to"]["reply_to_msg_id"]
  client.delete_messages(CHANNEL, [1, 2])
  A.assert_equal "channels.deleteMessages", sender.requests[1].name
  A.assert_equal [600, 601], client.forward_messages(CHANNEL, [7, 8], make("user", "id" => 1, "self" => true), drop_author: true).map(&:id)
  A.assert_equal "inputPeerSelf", sender.requests[2]["from_peer"].name
  A.assert_equal true, sender.requests[2]["drop_author"]
end

A.test("uploads in 128 KB parts with an md5, downloads in chunks, named as Telethon names them") do
  data = (0...700_000).map { |i| (i % 251).chr }.join.b
  stored = nil
  client, sender, dir = client_with do |request|
    case request.name
    when "upload.saveFilePart"
      stored = (stored || "".b) + request["bytes"]
      true
    when "upload.getFile"
      make("upload.file", "type" => make("storage.filePartial"), "mtime" => 0,
                          "bytes" => data.byteslice(request["offset"], request["limit"]) || "".b)
    end
  end
  path = File.join(dir, "notes.txt")
  File.binwrite(path, data)
  file = client.upload_file(path)
  A.assert_equal 6, file["parts"] # Telethon's 128 KB parts below 100 MB
  A.assert_equal Digest::MD5.hexdigest(data), file["md5_checksum"]
  A.assert_equal data, stored

  doc = make("document", "id" => 1, "access_hash" => 2, "file_reference" => "r".b, "date" => 0,
                         "mime_type" => "text/plain", "size" => data.bytesize, "dc_id" => 2,
                         "attributes" => [make("documentAttributeFilename", "file_name" => "../notes.txt")])
  out = File.join(dir, "out")
  Telethon::PrivateFiles.directory(out)
  with_name = message(9, media: make("messageMediaDocument", "document" => doc))
  first = client.download_media(with_name, out)
  second = client.download_media(with_name, out)
  A.assert_equal File.join(out, "notes.txt"), first
  A.assert_equal File.join(out, "notes (1).txt"), second
  A.assert_equal data, File.binread(first)
  A.assert_equal "600", (File.stat(first).mode & 0o777).to_s(8)
  doc["attributes"] = []
  A.assert_equal File.join(out, "document_2026-11-29_12-00-00.txt"), client.download_media(with_name, out)
  A.assert_equal "notes.txt", CL.file_name(message(9, media: make("messageMediaDocument", "document" => make(
    "document", "id" => 1, "access_hash" => 2, "file_reference" => "".b, "date" => 0, "mime_type" => "x", "size" => 1,
                "dc_id" => 2, "attributes" => [make("documentAttributeFilename", "file_name" => "notes.txt")]
  ))))
  A.assert_equal nil, CL.file_name(message(10)) # tg.py's media_name: no media, no name
  A.assert_equal nil, CL.file_name(message(11, media: make("messageMediaGeo", "geo" => make("geoPointEmpty"))))
  A.assert_equal ["upload.getFile"] * 2, sender.requests.select { |r| r.name == "upload.getFile" }.first(2).map(&:name)
end

A.test("a link preview downloads its page's photo, as Telethon does") do
  client, = client_with do |_request|
    make("upload.file", "type" => make("storage.fileJpeg"), "mtime" => 0, "bytes" => "jpeg".b)
  end
  photo = make("photo", "id" => 1, "access_hash" => 2, "file_reference" => "r".b, "date" => 0, "dc_id" => 2,
                        "sizes" => [make("photoSize", "type" => "m", "w" => 1, "h" => 1, "size" => 4)])
  page = make("webPage", "id" => 1, "url" => "u", "display_url" => "u", "hash" => 0, "photo" => photo)
  dir = Dir.mktmpdir
  path = client.download_media(message(5, media: make("messageMediaWebPage", "webpage" => page)), dir)
  A.assert_equal File.join(dir, "photo_2026-11-29_12-00-00.jpg"), path
  A.assert_equal "jpeg", File.read(path)
end

A.test("get_me remembers the account's id, which makes messages to Saved Messages outgoing") do
  me = make("user", "id" => 419, "self" => true, "access_hash" => 8, "first_name" => "Me")
  saved = make("message", "id" => 4, "peer_id" => make("peerUser", "user_id" => 419), "date" => 0, "message" => "note")
  client, sender, = client_with do |request|
    case request.name
    when "users.getUsers" then [me]
    when "messages.getMessages" then make("messages.messages", "messages" => [saved], "chats" => [], "users" => [me])
    end
  end
  client.session.user_id = nil
  A.assert_equal false, Telethon::Message.new(saved, client, {}).out?
  client.get_me
  A.assert_equal 419, client.session.user_id
  A.assert_equal 419, Telethon::Session.new(client.session.directory).user_id
  found = client.get_messages("me", [4])[0]
  A.assert_equal true, found.out?
  A.assert_equal "inputPeerSelf", found.input_chat.name
  A.assert_equal %w[users.getUsers messages.getMessages], sender.requests.map(&:name)
end

A.test("log_out sends auth.logOut, disconnects, and deletes session files") do
  client, sender, = client_with do |request|
    case request.name
    when "auth.logOut" then make("auth.loggedOut")
    end
  end
  client.session.auth_key = ("k" * 256).b
  client.session.remember(11, 5, "alice", "Alice")
  client.session.save
  A.assert File.exist?(client.session.session_path)
  A.assert File.exist?(client.session.entities_path)
  A.assert_equal true, client.log_out
  A.assert_equal ["auth.logOut"], sender.requests.map(&:name)
  A.assert !client.connected?
  A.assert !File.exist?(client.session.session_path)
  A.assert !File.exist?(client.session.entities_path)

  # Returns false on RPCError without deleting session.
  client2, = client_with { |r| raise Telethon::RPCError.from_rpc(401, "AUTH_KEY_UNREGISTERED", r.name) }
  client2.session.auth_key = ("k" * 256).b
  client2.session.save
  A.assert_equal false, client2.log_out
  A.assert File.exist?(client2.session.session_path)
end

A.test("edit_2fa sets, removes, and confirms email via SRP") do
  algo = make("passwordKdfAlgoSHA256SHA256PBKDF2HMACSHA512iter100000SHA256ModPow",
              "salt1" => ("s1" * 16).b, "salt2" => ("s2" * 16).b, "g" => 3, "p" => Telethon::Crypto::SRP::GOOD_PRIME)
  srp_b = Telethon::Num.pad(
    Telethon::Num.modpow(Telethon::Num.from_int(3, 1), (Telethon::Crypto.sha512("b") * 4), Telethon::Crypto::SRP::GOOD_PRIME),
    256
  )
  pwd_no_2fa = make("account.password", "new_algo" => algo, "new_secure_algo" => make("securePasswordKdfAlgoUnknown"),
                                        "secure_random" => "".b, "has_password" => false)
  pwd_with_2fa = make("account.password", "new_algo" => algo, "new_secure_algo" => make("securePasswordKdfAlgoUnknown"),
                                          "secure_random" => "".b, "has_password" => true, "current_algo" => algo,
                                          "srp_B" => srp_b, "srp_id" => 77)

  # 1. Both nil -> false, no calls.
  client0, sender0, = client_with { |_r| raise "should not call" }
  A.assert_equal false, client0.edit_2fa
  A.assert_equal [], sender0.requests

  # 2. Set new password on account without 2FA + email confirmation flow.
  client, sender, = client_with do |request|
    case request.name
    when "account.getPassword" then pwd_no_2fa
    when "account.updatePasswordSettings"
      raise Telethon::RPCError.from_rpc(400, "EMAIL_UNCONFIRMED_6", request.name)
    when "account.confirmPasswordEmail" then true
    end
  end
  asked_len = nil
  ok = client.edit_2fa(new_password: "secret", hint: "hint1", email: "a@b.com",
                       email_code_callback: lambda { |len| asked_len = len; "123456" })
  A.assert_equal true, ok
  A.assert_equal 6, asked_len
  A.assert_equal %w[account.getPassword account.updatePasswordSettings account.confirmPasswordEmail], sender.requests.map(&:name)
  upd = sender.requests[1]
  A.assert_equal "inputCheckPasswordEmpty", upd["password"].name
  A.assert_equal 256, upd["new_settings"]["new_password_hash"].bytesize
  A.assert_equal "hint1", upd["new_settings"]["hint"]
  A.assert_equal "123456", sender.requests[2]["code"]

  # 3. Remove existing 2FA password.
  client2, sender2, = client_with do |request|
    case request.name
    when "account.getPassword" then pwd_with_2fa
    when "account.updatePasswordSettings" then true
    end
  end
  A.assert_equal true, client2.edit_2fa(current_password: "secret")
  upd2 = sender2.requests[1]
  A.assert_equal "inputCheckPasswordSRP", upd2["password"].name
  A.assert_equal 77, upd2["password"]["srp_id"]
  A.assert_equal "".b, upd2["new_settings"]["new_password_hash"]
end

A.test("start connects and signs in with phone/code/2FA or bot_token, or skips if authorized") do
  me = make("user", "id" => 10, "self" => true, "access_hash" => 1, "first_name" => "Me")
  bot = make("user", "id" => 20, "bot" => true, "access_hash" => 2, "first_name" => "Bot")
  algo = make("passwordKdfAlgoSHA256SHA256PBKDF2HMACSHA512iter100000SHA256ModPow",
              "salt1" => ("s1" * 16).b, "salt2" => ("s2" * 16).b, "g" => 3, "p" => Telethon::Crypto::SRP::GOOD_PRIME)
  srp_b = Telethon::Num.pad(
    Telethon::Num.modpow(Telethon::Num.from_int(3, 1), (Telethon::Crypto.sha512("b") * 4), Telethon::Crypto::SRP::GOOD_PRIME),
    256
  )
  pwd_info = make("account.password", "new_algo" => algo, "new_secure_algo" => make("securePasswordKdfAlgoUnknown"),
                                      "secure_random" => "".b, "has_password" => true, "current_algo" => algo,
                                      "srp_B" => srp_b, "srp_id" => 5)

  # 1. Already authorized: returns self without sending code.
  c0, s0, = client_with { |r| r.name == "updates.getState" ? make("updates.state", "pts" => 1, "qts" => 0, "date" => 0, "seq" => 1, "unread_count" => 0) : raise("unexpected #{r.name}") }
  A.assert_equal c0, c0.start("+380000000000")
  A.assert_equal ["updates.getState"], s0.requests.map(&:name)

  # 2. Phone + code retry + 2FA password callback.
  codes = %w[bad 12345]
  passwords = %w[wrong secret]
  c1, s1, = client_with do |r|
    case r.name
    when "updates.getState" then raise Telethon::RPCError.from_rpc(401, "AUTH_KEY_UNREGISTERED", r.name)
    when "auth.sendCode" then make("auth.sentCode", "type" => make("auth.sentCodeTypeApp", "length" => 5), "phone_code_hash" => "pch")
    when "auth.signIn"
      raise Telethon::RPCError.from_rpc(400, "PHONE_CODE_INVALID", r.name) if r["phone_code"] == "bad"
      raise Telethon::RPCError.from_rpc(401, "SESSION_PASSWORD_NEEDED", r.name)
    when "account.getPassword" then pwd_info
    when "auth.checkPassword"
      if passwords.size == 1
        raise Telethon::RPCError.from_rpc(400, "PASSWORD_HASH_INVALID", r.name)
      end
      make("auth.authorization", "user" => me)
    end
  end
  res = c1.start("+380000000000", -> { passwords.shift }, code_callback: -> { codes.shift })
  A.assert_equal c1, res
  A.assert_equal 10, c1.session.user_id
  A.assert_equal %w[updates.getState auth.sendCode auth.signIn auth.signIn account.getPassword auth.checkPassword account.getPassword auth.checkPassword], s1.requests.map(&:name)

  # 3. Bot token login via bot_token keyword.
  c2, s2, = client_with do |r|
    case r.name
    when "updates.getState" then raise Telethon::RPCError.from_rpc(401, "AUTH_KEY_UNREGISTERED", r.name)
    when "auth.importBotAuthorization" then make("auth.authorization", "user" => bot)
    end
  end
  c2.start(bot_token: "20:TOKEN")
  A.assert_equal 20, c2.session.user_id
  A.assert_equal "20:TOKEN", s2.requests[1]["bot_auth_token"]

  # 4. Both phone and bot_token refused.
  raised = false
  begin
    c0.start("+380", bot_token: "20:TOKEN")
  rescue ArgumentError
    raised = true
  end
  A.assert raised, "expected ArgumentError"
end

A.test("takeout wraps calls in invokeWithTakeout and finishes cleanly or preserves id") do
  client, sender, = client_with do |request|
    case request.name
    when "account.initTakeoutSession" then make("account.takeout", "id" => 4242)
    when "invokeWithTakeout"
      inner = request["query"]
      case inner.name
      when "help.getNearestDc" then make("nearestDc", "country" => "UA", "this_dc" => 2, "nearest_dc" => 2)
      when "account.finishTakeoutSession" then true
      end
    end
  end

  # 1. Normal block finalizes with success: true.
  client.takeout(users: true, files: true, max_file_size: 1024) do |c|
    dc = c.call(make("help.getNearestDc"))
    A.assert_equal "UA", dc["country"]
  end
  A.assert_equal nil, client.session.takeout_id
  A.assert_equal %w[account.initTakeoutSession invokeWithTakeout invokeWithTakeout], sender.requests.map(&:name)
  A.assert_equal 4242, sender.requests[1]["takeout_id"]
  A.assert_equal "help.getNearestDc", sender.requests[1]["query"].name
  A.assert_equal "account.finishTakeoutSession", sender.requests[2]["query"].name
  A.assert_equal true, sender.requests[2]["query"]["success"]

  # 2. Exception inside block finalizes with success: false.
  sender.requests.clear
  caught = false
  begin
    client.takeout(contacts: true) do |_c|
      raise "boom"
    end
  rescue RuntimeError
    caught = true
  end
  A.assert caught
  A.assert_equal nil, client.session.takeout_id
  A.assert_equal false, sender.requests[1]["query"]["success"]

  # 3. finalize: false preserves takeout_id until end_takeout is called.
  sender.requests.clear
  client.takeout(false, channels: true) do |c|
    c.call(make("help.getNearestDc"))
  end
  A.assert_equal 4242, client.session.takeout_id
  A.assert_equal true, client.end_takeout(true)
  A.assert_equal nil, client.session.takeout_id
  A.assert_equal false, client.end_takeout(true)
end

A.test("iter_messages supports global search with from_user (where Telethon raises TypeError)") do
  client, sender, = client_with do |_request|
    make("messages.messages", "messages" => [message(7, from: 11, text: "found")], "topics" => [],
                              "chats" => [CHANNEL], "users" => [ALICE])
  end
  client.remember(ALICE)
  found = client.get_messages(nil, from_user: ALICE, limit: 2)
  A.assert_equal [7], found.map(&:id)
  A.assert_equal "messages.search", sender.requests[0].name
  A.assert_equal "inputPeerEmpty", sender.requests[0]["peer"].name
  A.assert_equal "inputPeerUser", sender.requests[0]["from_id"].name
end

A.test("sign_in supports bot_token and remembers bot flag, while keeping positional phone login") do
  bot = make("user", "id" => 99, "bot" => true, "access_hash" => 7, "first_name" => "MyBot", "username" => "mybot")
  client, sender, = client_with do |r|
    case r.name
    when "auth.importBotAuthorization" then make("auth.authorization", "user" => bot)
    when "auth.signIn" then make("auth.authorization", "user" => ALICE)
    end
  end
  signed = client.sign_in(bot_token: "99:SECRET")
  A.assert_equal 99, signed["id"]
  A.assert_equal true, client.session.bot
  A.assert_equal true, client.bot?
  req = sender.requests[0]
  A.assert_equal "auth.importBotAuthorization", req.name
  A.assert_equal [0, 1, "h", "99:SECRET"], [req["flags"], req["api_id"], req["api_hash"], req["bot_auth_token"]]

  user = client.sign_in("+380000", "12345", "hash1")
  A.assert_equal 11, user["id"]
  A.assert_equal false, client.session.bot
end

A.test("send_message, edit_message, forward_messages support schedule/send_as/comment_to; Dialog#delete, QRLogin#token, get_me(input_peer:)") do
  client, sender, = client_with do |r|
    case r.name
    when "messages.sendMessage"
      msg = message(101, from: 11, text: r["message"])
      make("updates", "updates" => [make("updateMessageID", "id" => 101, "random_id" => r["random_id"]),
                                    make("updateNewScheduledMessage", "message" => msg)],
                      "users" => [ALICE], "chats" => [CHANNEL], "date" => 0, "seq" => 0)
    when "messages.editMessage"
      msg = message(r["id"], from: 11, text: r["message"])
      make("updates", "updates" => [make("updateEditChannelMessage", "message" => msg, "pts" => 1, "pts_count" => 1)],
                      "users" => [ALICE], "chats" => [CHANNEL], "date" => 0, "seq" => 0)
    when "messages.forwardMessages"
      msg = message(202, from: 11, text: "")
      make("updates", "updates" => [make("updateMessageID", "id" => 202, "random_id" => r["random_id"][0]),
                                    make("updateNewChannelMessage", "message" => msg, "pts" => 1, "pts_count" => 1)],
                      "users" => [], "chats" => [], "date" => 0, "seq" => 0)
    when "channels.leaveChannel"
      make("updates", "updates" => [], "users" => [], "chats" => [], "date" => 0, "seq" => 0)
    when "auth.exportLoginToken"
      make("auth.loginToken", "expires" => 1000, "token" => "tok-bytes".b)
    when "users.getUsers"
      [ALICE]
    end
  end
  client.remember(ALICE)
  client.remember(CHANNEL)

  sent = client.send_message(CHANNEL, "later", schedule: Time.at(1_800_000_000), send_as: ALICE, background: true)
  A.assert_equal 101, sent.id
  send_req = sender.requests.find { |r| r.name == "messages.sendMessage" }
  A.assert_equal 1_800_000_000, send_req["schedule_date"]
  A.assert_equal 11, send_req["send_as"]["user_id"]
  A.assert_equal true, send_req["background"]

  client.edit_message(CHANNEL, 101, "edited", schedule: 1_800_000_060)
  edit_req = sender.requests.find { |r| r.name == "messages.editMessage" }
  A.assert_equal 1_800_000_060, edit_req["schedule_date"]

  client.forward_messages(CHANNEL, [101], ALICE, schedule: 1_800_000_120, send_as: ALICE, reply_to: 5, noforwards: true)
  fwd_req = sender.requests.find { |r| r.name == "messages.forwardMessages" }
  A.assert_equal 1_800_000_120, fwd_req["schedule_date"]
  A.assert_equal 11, fwd_req["send_as"]["user_id"]
  A.assert_equal 5, fwd_req["reply_to"]["reply_to_msg_id"]
  A.assert_equal true, fwd_req["noforwards"]

  # Dialog#delete delegates to delete_dialog
  raw_dialog = make("dialog", "peer" => make("peerChannel", "channel_id" => CHANNEL["id"]), "top_message" => 1,
                              "read_inbox_max_id" => 0, "read_outbox_max_id" => 0, "unread_count" => 0,
                              "unread_mentions_count" => 0, "unread_reactions_count" => 0,
                              "notify_settings" => make("peerNotifySettings"))
  dlg = Telethon::Dialog.new(client, raw_dialog, { Telethon::Client.peer_id(CHANNEL) => CHANNEL }, nil)
  dlg.delete
  A.assert sender.requests.any? { |r| r.name == "channels.leaveChannel" }

  # QRLogin#token
  qr = client.qr_login(ignored_ids: [1])
  A.assert_equal "tok-bytes".b, qr.token

  # get_me(input_peer: true)
  ip = client.get_me(input_peer: true)
  A.assert_equal "inputPeerUser", ip.name
  A.assert_equal 11, ip["user_id"]
end

A.test("input_user takes input peers, users and input users, as Telethon's get_input_user") do
  user = make("inputUser", "user_id" => 5, "access_hash" => 6)
  A.assert_equal user, CL.input_user(make("inputPeerUser", "user_id" => 5, "access_hash" => 6))
  A.assert_equal "inputUserSelf", CL.input_user(make("inputPeerSelf")).name
  A.assert_equal user, CL.input_user(make("user", "id" => 5, "access_hash" => 6))
  A.assert_equal "inputUserSelf", CL.input_user(make("user", "id" => 5, "self" => true)).name
  A.assert CL.input_user(user).equal?(user), "an input user is answered as it is"
  self_user = make("inputUserSelf")
  A.assert CL.input_user(self_user).equal?(self_user), "inputUserSelf is answered as it is"

  raised = false
  begin
    CL.input_user(make("inputPeerChat", "chat_id" => 1))
  rescue Telethon::Error
    raised = true
  end
  A.assert raised, "a chat is not a user"

  # Buttons take a user the same way and refuse what is not one
  btn = Telethon::Button.user_profile("Profile", make("user", "id" => 5, "access_hash" => 6))
  A.assert_equal user, btn["type"]["user_id"]
  A.assert_equal user, Telethon::Button.auth("Log in", "https://x.test", bot: make("user", "id" => 5, "access_hash" => 6))["type"]["bot"]
  ["@name", :sym].each do |bad|
    refused = false
    begin
      Telethon::Button.user_profile("Profile", bad)
    rescue ArgumentError
      refused = true
    end
    A.assert refused, "expected ArgumentError for #{bad.inspect}"
  end
end
