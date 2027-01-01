# frozen_string_literal: true

# Unit tests for custom/premium emoji helpers (Utils, Client, tg emoji), tg forward --topic/--keep-author,
# and layer 239 additions (quick_reply_shortcut on send_file/albums, Message#transcribed?).
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"
require "stringio"
require "json"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)

module EmojisTestHelper
  extend self

  def make(name, fields = {}) = TL.make(name, fields)

  def emoji_doc(id, alt, mime: "image/webp", size: 880)
    make("document", "id" => id, "access_hash" => id + 100, "file_reference" => "ref".b,
      "date" => 1_795_953_600, "mime_type" => mime, "size" => size, "dc_id" => 2,
      "attributes" => [
        make("documentAttributeCustomEmoji", "alt" => alt,
          "stickerset" => make("inputStickerSetID", "id" => 55, "access_hash" => 99))
      ])
  end

  def sticker_set(id: 55, access_hash: 99, short_name: "DemoIcons", title: "Demo Icons", count: 2)
    make("stickerSet", "id" => id, "access_hash" => access_hash, "short_name" => short_name,
      "title" => title, "count" => count, "hash" => 1)
  end

  class ScriptSender
    attr_reader :requests

    def initialize(answers)
      @answers = answers
      @requests = []
    end

    attr_writer :on_update

    def call(request)
      @requests << request
      answer = @answers[request.name]
      raise "unscripted #{request.name}" unless answer

      answer.respond_to?(:call) ? answer.call(request) : answer
    end

    def take_updates = []
    def transport = self
    def close; end
  end

  def client_with(answers)
    sender = ScriptSender.new(answers)
    session = Telethon::MemorySession.new
    session.dc_id = 2
    client = Telethon::Client.new(session, api_id: 1, api_hash: "h", auto_reconnect: false)
    client.use_sender(sender)
    [client, sender]
  end

  def run_tg(args, answers, entities: [])
    Dir.mktmpdir("telethon-emojis-test") do |dir|
      Telethon::PrivateFiles.write(File.join(dir, "config.json"), JSON.generate("api_id" => 1, "api_hash" => "h"))
      session = Telethon::Session.new(dir)
      session.auth_key = ("\x01" * 256).b
      session.dc_id = 2
      session.user_id = 1
      session.save
      entities.each do |e|
        session.remember(e[:id], e[:hash], e[:username], e[:name])
      end
      session.save_entities
      all = {
        "updates.getState" => make("updates.state", "pts" => 1, "qts" => 0, "date" => 1, "seq" => 1, "unread_count" => 0)
      }.merge(answers)
      sender = ScriptSender.new(all)
      factory = lambda do |config|
        client = Telethon::Client.new(Telethon::Session.new(dir), api_id: config["api_id"],
          api_hash: config["api_hash"], auto_reconnect: false)
        client.use_sender(sender)
        client
      end
      out = StringIO.new
      err = StringIO.new
      saved = ENV.fetch("TG_HOME", nil)
      ENV["TG_HOME"] = dir
      begin
        code = Telethon::CLI.run(args, client_factory: factory, out:, err:)
      ensure
        ENV["TG_HOME"] = saved
      end
      [code, out.string, err.string, sender.requests]
    end
  end
end

A.test("Utils custom emoji helpers extract alt, normalize variation selectors, and format tags") do
  doc = EmojisTestHelper.emoji_doc(5_467_470_956_668_693_801, "🀄️")
  attr = Telethon::Utils.custom_emoji_attribute(doc)
  A.assert attr.is?("documentAttributeCustomEmoji")
  A.assert_equal "🀄️", Telethon::Utils.custom_emoji_alt(doc)
  A.assert_equal "🀄", Telethon::Utils.normalize_emoji("🀄️")
  A.assert_equal '<tg-emoji emoji-id="5467470956668693801">🀄️</tg-emoji>',
    Telethon::Utils.custom_emoji_tag(5_467_470_956_668_693_801, "🀄️")
  A.assert_equal '<tg-emoji emoji-id="42">⭐</tg-emoji>', Telethon::Utils.custom_emoji_tag(42, "")
  A.assert_equal '<tg-emoji emoji-id="42">&lt;&amp;&gt;</tg-emoji>', Telethon::Utils.custom_emoji_tag(42, "<&>")
end

A.test("Client custom emoji methods list sets, fetch a pack, batch document lookups, and search") do
  set = EmojisTestHelper.sticker_set
  doc_a = EmojisTestHelper.emoji_doc(101, "🀄️")
  doc_b = EmojisTestHelper.emoji_doc(102, "❄️", mime: "application/x-tgsticker")
  answers = {
    "messages.getEmojiStickers" => EmojisTestHelper.make("messages.allStickers", "hash" => 1, "sets" => [set]),
    "messages.getStickerSet" => EmojisTestHelper.make("messages.stickerSet", "set" => set, "packs" => [],
      "keywords" => [], "documents" => [doc_a, doc_b]),
    "messages.getCustomEmojiDocuments" => lambda do |req|
      req["document_id"].map { |id| EmojisTestHelper.emoji_doc(id, "⭐") }
    end,
    "messages.searchCustomEmoji" => EmojisTestHelper.make("emojiList", "hash" => 1, "document_id" => [101, 102])
  }
  client, sender = EmojisTestHelper.client_with(answers)

  sets = client.get_emoji_sets
  A.assert_equal 1, sets.size
  A.assert_equal "DemoIcons", sets[0]["short_name"]

  res_short = client.get_emoji_set("DemoIcons")
  A.assert_equal 2, res_short["documents"].size
  A.assert sender.requests[-1]["stickerset"].is?("inputStickerSetShortName")

  client.get_emoji_set("55:-99")
  A.assert sender.requests[-1]["stickerset"].is?("inputStickerSetID")
  A.assert_equal(-99, sender.requests[-1]["stickerset"]["access_hash"])

  client.get_emoji_set(set)
  A.assert_equal 55, sender.requests[-1]["stickerset"]["id"]

  client.get_emoji_set(55, access_hash: 99)
  A.assert_equal 99, sender.requests[-1]["stickerset"]["access_hash"]

  ids = (1..125).to_a
  docs = client.get_custom_emoji_documents(ids)
  A.assert_equal 125, docs.size
  batch_calls = sender.requests.select { |r| r.name == "messages.getCustomEmojiDocuments" }
  A.assert_equal 2, batch_calls.size
  A.assert_equal 100, batch_calls[0]["document_id"].size
  A.assert_equal 25, batch_calls[1]["document_id"].size

  found = client.search_custom_emoji("❄️")
  A.assert_equal [101, 102], found
end

A.test("tg emoji sets, list (with --filter and --download), and search run in one session") do
  set = EmojisTestHelper.sticker_set
  doc_a = EmojisTestHelper.emoji_doc(101, "🀄️", mime: "image/webp", size: 4)
  doc_b = EmojisTestHelper.emoji_doc(102, "❄️", mime: "application/x-tgsticker", size: 3)
  answers = {
    "messages.getEmojiStickers" => EmojisTestHelper.make("messages.allStickers", "hash" => 1, "sets" => [set]),
    "messages.getStickerSet" => EmojisTestHelper.make("messages.stickerSet", "set" => set, "packs" => [],
      "keywords" => [], "documents" => [doc_a, doc_b]),
    "messages.searchCustomEmoji" => EmojisTestHelper.make("emojiList", "hash" => 1, "document_id" => [102]),
    "messages.getCustomEmojiDocuments" => [doc_b],
    "upload.getFile" => lambda do |req|
      bytes = req["location"]["id"] == 101 ? "WEBP".b : "TGS".b
      EmojisTestHelper.make("upload.file", "type" => EmojisTestHelper.make("storage.fileWebp"), "mtime" => 0,
        "bytes" => bytes)
    end
  }

  code, out, _err, = EmojisTestHelper.run_tg(%w[emoji sets --json], answers)
  A.assert_equal 0, code
  parsed_sets = JSON.parse(out)
  A.assert_equal "DemoIcons", parsed_sets[0]["short_name"]

  Dir.mktmpdir("telethon-emoji-dl") do |dl_dir|
    code, out, _err, = EmojisTestHelper.run_tg(["emoji", "list", "DemoIcons", "--filter", "🀄",
                                                "--download", dl_dir, "--json"], answers)
    A.assert_equal 0, code
    payload = JSON.parse(out)
    A.assert_equal 1, payload["emojis"].size
    A.assert_equal 101, payload["emojis"][0]["id"]
    A.assert_equal '<tg-emoji emoji-id="101">🀄️</tg-emoji>', payload["emojis"][0]["tag"]
    saved = payload["emojis"][0]["path"]
    A.assert saved.end_with?("101.webp"), saved
    A.assert_equal "WEBP".b, File.binread(saved)

    code, out, _err, = EmojisTestHelper.run_tg(["emoji", "search", "❄️", "--limit", "1",
                                                "--download", dl_dir, "--json"], answers)
    A.assert_equal 0, code
    search_rows = JSON.parse(out)
    A.assert_equal 1, search_rows.size
    A.assert search_rows[0]["path"].end_with?("102.tgs"), search_rows[0]["path"]
    A.assert_equal "TGS".b, File.binread(search_rows[0]["path"])
  end

  code, = EmojisTestHelper.run_tg(%w[emoji nope], answers)
  A.assert_equal 2, code
end

A.test("tg forward supports --topic and --keep-author while keeping drop_author default") do
  channel = EmojisTestHelper.make("channel", "id" => 100, "access_hash" => 5, "title" => "Chan",
    "username" => "chan", "photo" => EmojisTestHelper.make("chatPhotoEmpty"), "date" => 0)
  forum = EmojisTestHelper.make("channel", "id" => 200, "access_hash" => 6, "title" => "Forum",
    "forum" => true, "megagroup" => true, "username" => "grp",
    "photo" => EmojisTestHelper.make("chatPhotoEmpty"), "date" => 0)
  answers = {
    "contacts.resolveUsername" => lambda do |req|
      is_chan = req["username"] == "chan"
      peer = EmojisTestHelper.make("peerChannel", "channel_id" => is_chan ? 100 : 200)
      EmojisTestHelper.make("contacts.resolvedPeer", "peer" => peer, "chats" => [is_chan ? channel : forum],
        "users" => [])
    end,
    "channels.getChannels" => lambda do |req|
      id = req["id"][0]["channel_id"]
      EmojisTestHelper.make("messages.chats", "chats" => [id == 100 ? channel : forum])
    end,
    "messages.forwardMessages" => lambda do |req|
      upd = EmojisTestHelper.make("updateMessageID", "id" => 777, "random_id" => req["random_id"][0])
      msg = EmojisTestHelper.make("message", "id" => 777, "peer_id" => EmojisTestHelper.make("peerChannel", "channel_id" => 200),
        "date" => 0, "message" => "forwarded")
      new_msg = EmojisTestHelper.make("updateNewChannelMessage", "message" => msg, "pts" => 2, "pts_count" => 1)
      EmojisTestHelper.make("updates", "updates" => [upd, new_msg], "users" => [], "chats" => [forum], "date" => 0, "seq" => 0)
    end
  }
  cached = [
    { id: -1_000_000_000_100, hash: 5, username: "chan", name: "Chan" },
    { id: -1_000_000_000_200, hash: 6, username: "grp", name: "Forum" }
  ]

  code, out, _err, reqs = EmojisTestHelper.run_tg(%w[forward @grp 42 --from @chan --topic 2599 --keep-author --json],
    answers, entities: cached)
  A.assert_equal 0, code
  A.assert_equal [777], JSON.parse(out)["ids"]
  fwd = reqs.find { |r| r.name == "messages.forwardMessages" }
  A.assert_equal 2599, fwd["top_msg_id"]
  A.assert_equal nil, fwd["drop_author"]

  code, _out, _err, reqs2 = EmojisTestHelper.run_tg(%w[forward @grp 42 --from @chan --json],
    answers, entities: cached)
  A.assert_equal 0, code
  fwd2 = reqs2.find { |r| r.name == "messages.forwardMessages" }
  A.assert_equal true, fwd2["drop_author"]
  A.assert_equal nil, fwd2["top_msg_id"]
end

A.test("layer 239: Message#transcribed?, transcription_timestamps, and quick_reply_shortcut on send_file") do
  raw = EmojisTestHelper.make("message", "id" => 5, "peer_id" => EmojisTestHelper.make("peerUser", "user_id" => 1),
    "date" => 0, "message" => "hi", "transcribed" => true, "transcription_timestamps" => [])
  msg = Telethon::Message.new(raw)
  A.assert_equal true, msg.transcribed?
  A.assert_equal [], msg.transcription_timestamps

  shortcut = EmojisTestHelper.make("inputQuickReplyShortcut", "shortcut" => "welcome")
  media_doc = EmojisTestHelper.emoji_doc(900, "⭐")
  sent_media = nil
  answers = {
    "messages.sendMedia" => lambda do |req|
      sent_media = req
      upd = EmojisTestHelper.make("updateMessageID", "id" => 55, "random_id" => req["random_id"])
      EmojisTestHelper.make("updates", "updates" => [upd], "users" => [], "chats" => [], "date" => 0, "seq" => 0)
    end
  }
  client, = EmojisTestHelper.client_with(answers)
  client.send_message("me", "caption", file: media_doc, quick_reply_shortcut: shortcut)
  A.assert_equal shortcut, sent_media["quick_reply_shortcut"]
end
