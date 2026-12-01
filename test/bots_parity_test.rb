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
