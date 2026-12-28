# Bot APIs against Telethon: reply markups, clicks, callback/inline events, inline builder/results,
# and Bot API file ids. Fixtures come from tools/oracle/telethon_bots.py (`rake oracle`).
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require_relative "fixtures/telethon_bots"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
B = Telethon::Button
BF = TelethonBots

BOT_PEER = TL.make("inputPeerUser", "user_id" => 99, "access_hash" => 7)

BUILT_MARKUPS = {
  "inline_single" => Telethon::Client.build_reply_markup(B.inline("Yes", "yes".b)),
  "inline_default_data" => Telethon::Client.build_reply_markup(B.inline("Click")),
  "inline_styled" => Telethon::Client.build_reply_markup(B.inline("Go", "go".b, style: "primary", icon: 42)),
  "inline_rows" => Telethon::Client.build_reply_markup([
                                                         [B.inline("A", "a".b), B.url("Site", "https://example.com")],
                                                         [B.switch_inline("Search", "q", same_peer: true), B.buy("Pay"), B.game("Play")]
                                                       ]),
  "inline_auth" => Telethon::Client.build_reply_markup(
    B.auth("Login", "https://example.com/auth", bot: BOT_PEER, write_access: true, fwd_text: "Fwd")
  ),
  "inline_new_helpers" => Telethon::Client.build_reply_markup([
                                                                [B.copy("Copy", "secret"), B.copy("SelfCopy"), B.web_view("App", "https://example.com/app")],
                                                                [B.user_profile("ByID", 42), B.user_profile("ByPeer", BOT_PEER, style: "success", icon: 7)],
                                                                [B.switch_inline("Pick", "q", peer_types: [TL.make("inlineQueryPeerTypePM"), TL.make("inlineQueryPeerTypeBroadcast")])]
                                                              ]),
  "keyboard_rows" => Telethon::Client.build_reply_markup([
                                                           [B.text("Hi", resize: true, single_use: true, selective: true, persistent: true, placeholder: "Type...")],
                                                           [B.request_phone("Phone"), B.request_location("Loc"), B.request_poll("Quiz", force_quiz: true)]
                                                         ]),
  "keyboard_new_helpers" => Telethon::Client.build_reply_markup([
                                                                  [B.request_peer("PickUser", TL.make("requestPeerTypeUser", "bot" => false, "premium" => true), 7, 2,
                                                                    name_requested: true, username_requested: true, photo_requested: false,
                                                                    resize: true, style: "primary")],
                                                                  [B.simple_web_view("MiniApp", "https://example.com/mini"), B.simple_web_view("https://example.com/same")]
                                                                ]),
  "clear" => Telethon::Client.build_reply_markup(B.clear(selective: true)),
  "force_reply" => Telethon::Client.build_reply_markup(B.force_reply(single_use: true, selective: false, placeholder: "Reply"))
}.freeze

BF::MARKUPS.each do |name, expected_hex|
  A.test("reply markup matches Telethon: #{name}") do
    got_hex = TL.encode(BUILT_MARKUPS.fetch(name)).unpack1("H*")
    A.assert_equal expected_hex, got_hex
  end
end

A.test("build_reply_markup rejects mixing inline and normal buttons, and >64 byte callback data") do
  [[B.inline("a"), B.text("b")],
   [B.copy("c"), B.simple_web_view("w", "https://example.com")],
   [B.web_view("w", "https://example.com"), B.request_peer("p", TL.make("requestPeerTypeUser"), 1)],
   [B.user_profile("u", 42), B.text("b")]].each do |pair|
    mixed = false
    begin
      Telethon::Client.build_reply_markup(pair)
    rescue ArgumentError
      mixed = true
    end
    A.assert mixed, "expected ArgumentError for mixed buttons"
  end

  A.assert B.inline?(B.copy("c"))
  A.assert B.inline?(B.user_profile("u", 42))
  A.assert B.inline?(B.user_profile("u", TL.make("user", "id" => 7, "access_hash" => 9)))
  A.assert B.inline?(B.web_view("https://example.com"))
  A.assert !B.inline?(B.request_peer("p", TL.make("requestPeerTypeUser"), 1).button)
  A.assert !B.inline?(B.simple_web_view("w", "https://example.com").button)

  too_long = false
  begin
    B.inline("a", "x" * 65)
  rescue ArgumentError
    too_long = true
  end
  A.assert too_long, "expected ArgumentError for >64 byte data"
end

class BotsSender
  attr_reader :requests

  def initialize(&answer)
    @answer = answer
    @requests = []
  end

  def call(request)
    @requests << request
    @answer.call(request)
  end

  def transport = self
  def close; end
end

def bots_client(&)
  dir = Dir.mktmpdir
  sess = Telethon::Session.new(File.join(dir, "s"))
  sess.user_id = 1
  client = Telethon::Client.new(sess, api_id: 1, api_hash: "h", auto_reconnect: false)
  sender = BotsSender.new(&)
  client.use_sender(sender)
  [client, sender]
end

A.test("Message#buttons, button_count, and click match Telethon wire requests") do
  group_peer = TL.make("inputPeerChannel", "channel_id" => 600, "access_hash" => 88)
  markup = Telethon::Client.build_reply_markup([
                                                 [B.inline("Yes", "yes".b), B.url("Docs", "https://example.com")],
                                                 [B.game("Play")]
                                               ])
  raw = TL.make("message", "id" => 42, "peer_id" => TL.make("peerChannel", "channel_id" => 600),
    "date" => 0, "message" => "Choose", "reply_markup" => markup)

  client, sender = bots_client do |req|
    case req.name
    when "messages.getBotCallbackAnswer"
      TL.make("messages.botCallbackAnswer", "message" => "Done!", "cache_time" => 0)
    when "messages.sendMessage"
      TL.make("updateShortSentMessage", "id" => 99, "pts" => 1, "pts_count" => 1, "date" => 0)
    end
  end

  msg = Telethon::Message.new(raw, client, {}, group_peer)
  A.assert_equal 3, msg.button_count
  A.assert_equal 2, msg.buttons.size
  A.assert_equal "Yes", msg.buttons[0][0].text
  A.assert_equal "yes".b, msg.buttons[0][0].data
  A.assert_equal "https://example.com", msg.buttons[0][1].url

  # Click by index 0 (callback) matches Telethon wire bytes!
  ans = msg.click(0)
  A.assert_equal "Done!", ans["message"]
  A.assert_equal BF::REQUESTS.fetch("click_callback"), TL.encode(sender.requests[-1]).unpack1("H*")

  # Click URL button by (row, col) returns URL string.
  A.assert_equal "https://example.com", msg.click(0, 1)

  # Click game button by text: matches Telethon wire bytes!
  msg.click(text: "Play")
  A.assert_equal BF::REQUESTS.fetch("click_game"), TL.encode(sender.requests[-1]).unpack1("H*")

  # Direct data: click sends getBotCallbackAnswer.
  msg.click(data: "yes".b)
  A.assert_equal BF::REQUESTS.fetch("click_callback"), TL.encode(sender.requests[-1]).unpack1("H*")

  # Reply-keyboard button click sends the button's text.
  kb_raw = TL.make("message", "id" => 43, "peer_id" => TL.make("peerChannel", "channel_id" => 600),
    "date" => 0, "message" => "Menu",
    "reply_markup" => Telethon::Client.build_reply_markup([B.text("Help")]))
  kb_msg = Telethon::Message.new(kb_raw, client, {}, group_peer)
  sent = kb_msg.click(filter: ->(b) { b.text == "Help" })
  A.assert_equal 99, sent.id
  A.assert_equal "Help", sender.requests[-1]["message"]
end

A.test("Message#click with password: computes SRP check for protected callback buttons") do
  algo = TL.make("passwordKdfAlgoSHA256SHA256PBKDF2HMACSHA512iter100000SHA256ModPow",
    "salt1" => ("s1" * 16).b, "salt2" => ("s2" * 16).b, "g" => 3, "p" => Telethon::Crypto::SRP::GOOD_PRIME)
  srp_b = Telethon::Num.pad(
    Telethon::Num.modpow(Telethon::Num.from_int(3, 1), Telethon::Crypto.sha512("b") * 4, Telethon::Crypto::SRP::GOOD_PRIME),
    256
  )
  pwd = TL.make("account.password", "new_algo" => algo, "new_secure_algo" => TL.make("securePasswordKdfAlgoUnknown"),
    "secure_random" => "".b, "has_password" => true, "current_algo" => algo,
    "srp_B" => srp_b, "srp_id" => 55)
  client, sender = bots_client do |req|
    case req.name
    when "account.getPassword" then pwd
    when "messages.getBotCallbackAnswer" then TL.make("messages.botCallbackAnswer", "message" => "OK", "cache_time" => 0)
    end
  end
  group_peer = TL.make("inputPeerChannel", "channel_id" => 600, "access_hash" => 88)
  raw = TL.make("message", "id" => 44, "peer_id" => TL.make("peerChannel", "channel_id" => 600),
    "date" => 0, "message" => "Confirm",
    "reply_markup" => Telethon::Client.build_reply_markup(B.inline("Confirm", "ok".b)))
  msg = Telethon::Message.new(raw, client, {}, group_peer)
  msg.click(0, password: "secret")
  cb_req = sender.requests.find { |r| r.name == "messages.getBotCallbackAnswer" }
  A.assert_equal "inputCheckPasswordSRP", cb_req["password"].name
  A.assert_equal 55, cb_req["password"]["srp_id"]
end

A.test("CallbackQuery builds, filters, answers, edits, deletes and matches Telethon traces") do
  # Compare build trace lines with Telethon's CallbackQuery.build.
  %w[callback_normal callback_inline].each do |key|
    raw_hex, expected_trace = BF::EVENT_TRACES.fetch(key)
    upd = TL.decode([raw_hex].pack("H*"))
    ev = Telethon::Events::CallbackQuery.new.build(upd, 1)
    got_trace = "#{ev.id}|#{ev.sender_id}|#{ev.chat_id}|#{ev.message_id}|#{ev.data}|#{ev.via_inline ? "True" : "False"}"
    A.assert_equal expected_trace, got_trace
  end

  client, sender = bots_client do |req|
    case req.name
    when "messages.setBotCallbackAnswer", "messages.editInlineBotMessage" then true
    when "channels.deleteMessages" then TL.make("messages.affectedMessages", "pts" => 1, "pts_count" => 1)
    when "channels.getMessages"
      TL.make("messages.channelMessages", "pts" => 1, "count" => 1, "topics" => [], "chats" => [], "users" => [],
        "messages" => [TL.make("message", "id" => 42,
          "peer_id" => TL.make("peerChannel", "channel_id" => 600),
          "date" => 0, "message" => "orig")])
    end
  end
  client.session.remember(-1_000_000_000_600, 88, nil, "Group")

  # Filter by exact bytes and by regexp, and test answer wire bytes.
  upd1 = TL.decode([BF::EVENT_TRACES.fetch("callback_normal")[0]].pack("H*"))
  b_exact = Telethon::Events::CallbackQuery.new(data: "act:1")
  b_exact.resolve(client)
  b_re = Telethon::Events::CallbackQuery.new(data: /\Aact:(\d+)/)
  b_re.resolve(client)
  b_miss = Telethon::Events::CallbackQuery.new(data: "other")
  b_miss.resolve(client)

  ev = b_exact.build(upd1, 1).attach(client, upd1, {})
  A.assert b_exact.filter(ev)
  A.assert b_re.filter(ev)
  A.assert_equal "1", ev.data_match[1]
  A.assert !b_miss.filter(ev)

  # Answer wire bytes match Telethon!
  ev_ans = Telethon::Events::CallbackQuery::Event.new(
    TL.make("updateBotCallbackQuery", "query_id" => 12_345, "user_id" => 11,
      "peer" => TL.make("peerChannel", "channel_id" => 600),
      "msg_id" => 42, "chat_instance" => 555, "data" => "x".b),
    TL.make("peerChannel", "channel_id" => 600), 42
  ).attach(client, upd1, {})
  ev_ans.answer("Saved!", cache_time: 5, alert: true, url: "https://t.me/bot?start=x")
  A.assert_equal BF::REQUESTS.fetch("answer_callback"), TL.encode(sender.requests[-1]).unpack1("H*")

  # get_message and delete on normal callback.
  A.assert_equal "orig", ev.get_message.raw_text
  ev.delete
  A.assert_equal "channels.deleteMessages", sender.requests[-1].name

  # edit on inline callback matches Telethon's editInlineBotMessage bytes!
  upd2 = TL.decode([BF::EVENT_TRACES.fetch("callback_inline")[0]].pack("H*"))
  ev2 = Telethon::Events::CallbackQuery.new.build(upd2, 1).attach(client, upd2, {})
  ev2.edit("updated", buttons: B.inline("Ok", "ok".b))
  A.assert_equal BF::REQUESTS.fetch("edit_inline"), TL.encode(sender.requests[-1]).unpack1("H*")
end

A.test("InlineQuery, InlineBuilder, inline_query and InlineResult#click match Telethon bytes") do
  raw_hex, expected_trace = BF::EVENT_TRACES.fetch("inline_query")
  upd = TL.decode([raw_hex].pack("H*"))
  iq_builder = Telethon::Events::InlineQuery.new(pattern: /\Ahel/)
  client, sender = bots_client do |req|
    case req.name
    when "messages.setInlineBotResults" then true
    when "messages.getInlineBotResults"
      TL.make("messages.botResults", "query_id" => 7007, "cache_time" => 60, "users" => [],
        "gallery" => false, "next_offset" => nil,
        "results" => [
          TL.make("botInlineResult", "id" => "r1", "type" => "article",
            "title" => "Hello", "description" => "World",
            "url" => "https://example.com",
            "send_message" => TL.make("botInlineMessageText", "message" => "hi"))
        ])
    when "messages.sendInlineBotResult"
      sent = TL.make("message", "id" => 808, "peer_id" => TL.make("peerChannel", "channel_id" => 600),
        "date" => 0, "message" => "hi")
      TL.make("updates", "updates" => [TL.make("updateMessageID", "id" => 808, "random_id" => req["random_id"]),
                                       TL.make("updateNewChannelMessage", "message" => sent, "pts" => 1, "pts_count" => 1)],
        "users" => [], "chats" => [], "date" => 0, "seq" => 0)
    end
  end
  iq_builder.resolve(client)
  ev = iq_builder.build(upd, 1).attach(client, upd, {})
  A.assert iq_builder.filter(ev)
  A.assert_equal expected_trace, "#{ev.id}|#{ev.sender_id}|#{ev.chat_id}|#{ev.text}|#{ev.offset}"

  b = ev.builder
  art = b.article("Title", "Desc", text: "**bold**", buttons: B.inline("Go", "go".b))
  ph = b.photo(TL.make("inputPhoto", "id" => 10, "access_hash" => 20, "file_reference" => "r".b), text: "pic")
  doc = b.document(TL.make("inputDocument", "id" => 30, "access_hash" => 40, "file_reference" => "d".b),
    "File", mime_type: "application/pdf", text: "doc")
  gm = b.game("chess", game: true)

  A.assert_equal BF::REQUESTS.fetch("inline_article"), TL.encode(art).unpack1("H*")
  A.assert_equal BF::REQUESTS.fetch("inline_photo"), TL.encode(ph).unpack1("H*")
  A.assert_equal BF::REQUESTS.fetch("inline_document"), TL.encode(doc).unpack1("H*")
  A.assert_equal BF::REQUESTS.fetch("inline_game"), TL.encode(gm).unpack1("H*")

  ev.answer([art, gm], cache_time: 60, gallery: true, next_offset: "n2", private: true,
    switch_pm: "Start", switch_pm_param: "go")
  A.assert_equal BF::REQUESTS.fetch("set_inline_results"), TL.encode(sender.requests[-1]).unpack1("H*")

  group_peer = TL.make("inputPeerChannel", "channel_id" => 600, "access_hash" => 88)
  results = client.inline_query(BOT_PEER, "hello", entity: group_peer, offset: "p1")
  A.assert_equal BF::REQUESTS.fetch("get_inline_results"), TL.encode(sender.requests[-1]).unpack1("H*")
  A.assert_equal 1, results.size
  A.assert_equal "Hello", results[0].title
  A.assert results.results_valid?

  client.random_source = ->(_n) { [123_456_789].pack("q>") }
  sent = results[0].click(reply_to: 5, silent: true, clear_draft: true, hide_via: true)
  A.assert_equal 808, sent.id
  A.assert_equal BF::REQUESTS.fetch("send_inline_result"), TL.encode(sender.requests[-1]).unpack1("H*")
end

A.test("Bot API file IDs pack and resolve identically to Telethon, FileInfo#id and send_file work") do
  BF::BOT_FILE_IDS.each do |label, pair|
    fid, expected_hex = pair
    resolved = Telethon::Utils.resolve_bot_file_id(fid)
    A.assert !resolved.nil?, "expected #{label} to resolve"
    A.assert_equal expected_hex, TL.encode(resolved).unpack1("H*")
    # Documents round-trip identically through pack_bot_file_id and FileInfo#id.
    if label.start_with?("doc_")
      A.assert_equal fid, Telethon::Utils.pack_bot_file_id(resolved)
      A.assert_equal fid, Telethon::FileInfo.new(resolved).id
    end
  end

  # Invalid IDs return nil.
  A.assert_equal nil, Telethon::Utils.resolve_bot_file_id("not-a-valid-file-id")
  A.assert_equal nil, Telethon::Utils.resolve_bot_file_id("")

  # send_file accepts a Bot API file_id string directly!
  fid = BF::BOT_FILE_IDS.fetch("doc_plain")[0]
  group_peer = TL.make("inputPeerChannel", "channel_id" => 600, "access_hash" => 88)
  client, sender = bots_client do |req|
    sent = TL.make("message", "id" => 901, "peer_id" => TL.make("peerChannel", "channel_id" => 600),
      "date" => 0, "message" => "from bot id")
    TL.make("updates", "updates" => [TL.make("updateMessageID", "id" => 901, "random_id" => req["random_id"]),
                                     TL.make("updateNewChannelMessage", "message" => sent, "pts" => 1, "pts_count" => 1)],
      "users" => [], "chats" => [], "date" => 0, "seq" => 0)
  end
  msg = client.send_file(group_peer, fid, caption: "from bot id")
  A.assert_equal 901, msg.id
  media = sender.requests[0]["media"]
  A.assert_equal "inputMediaDocument", media.name
  A.assert_equal 1_234_567_890_123, media["id"]["id"]
  A.assert_equal(-9_876_543_210_987, media["id"]["access_hash"])
end
