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
  "keyboard_rows" => Telethon::Client.build_reply_markup([
    [B.text("Hi", resize: true, single_use: true, selective: true, persistent: true, placeholder: "Type...")],
    [B.request_phone("Phone"), B.request_location("Loc"), B.request_poll("Quiz", force_quiz: true)]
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
  mixed = false
  begin
    Telethon::Client.build_reply_markup([B.inline("a"), B.text("b")])
  rescue ArgumentError
    mixed = true
  end
  A.assert mixed, "expected ArgumentError for mixed buttons"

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

def bots_client(&answer)
  dir = Dir.mktmpdir
  sess = Telethon::Session.new(File.join(dir, "s"))
  sess.user_id = 1
  client = Telethon::Client.new(sess, api_id: 1, api_hash: "h", auto_reconnect: false)
  sender = BotsSender.new(&answer)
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
    Telethon::Num.modpow(Telethon::Num.from_int(3, 1), (Telethon::Crypto.sha512("b") * 4), Telethon::Crypto::SRP::GOOD_PRIME),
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
