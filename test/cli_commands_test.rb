# frozen_string_literal: true

# Scripted end-to-end tests for M7 CLI commands: Reading, Writing, Chats, Account, call, completion.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"
require "stringio"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)

module CLICommandsTestHelper
  module_function

  def make(name, fields = {}) = TL.make(name, fields)

  def forum
    make("channel", "id" => 123, "access_hash" => 7, "title" => "Group", "forum" => true, "megagroup" => true,
                    "username" => "example_group", "photo" => make("chatPhotoEmpty"), "date" => 0)
  end

  def tester
    make("user", "id" => 7, "access_hash" => 1, "first_name" => "Test", "username" => "test")
  end

  def me_user
    make("user", "id" => 1, "self" => true, "access_hash" => 3, "first_name" => "Me", "username" => "me_user")
  end

  def msg(id, text = "hello", chat_id: 123, from_id: 7)
    make("message", "id" => id, "peer_id" => make("peerChannel", "channel_id" => chat_id),
                    "from_id" => make("peerUser", "user_id" => from_id), "date" => 1_795_953_600, "message" => text)
  end

  class FakeTTY
    attr_reader :output

    def initialize(tty: false)
      @tty = tty
      @output = +""
    end

    def tty? = @tty
    def print(*args) = args.each { |a| @output << a.to_s }
    def puts(*args)
      if args.empty?
        @output << "\n"
      else
        args.each { |a| @output << "#{a}\n" }
      end
    end
    def flush; end
    def string = @output
  end

  class FakeStdin
    def initialize(text, tty)
      @raw = text.b
      @pos = 0
      @lines = text.lines
      @tty = tty
    end

    def tty? = @tty
    def gets = @lines.shift

    def readpartial(count)
      raise EOFError, "end of file reached" if @pos >= @raw.bytesize

      part = @raw.byteslice(@pos, count)
      @pos += part.bytesize
      part
    end
  end

  class Sender
    attr_reader :requests

    def initialize(answers, updates = [])
      @answers = answers
      @updates = updates.dup
      @requests = []
      @on_update = nil
      @closed = false
    end

    def on_update=(cb)
      @on_update = cb
    end

    def call(request)
      @requests << request
      answer = @answers[request.name]
      raise "unscripted #{request.name}" unless answer

      answer.respond_to?(:call) ? answer.call(request) : answer
    end

    def take_updates
      []
    end

    def poll(_timeout = 0)
      return [] if @closed
      raise Interrupt if @updates.empty?

      nxt = @updates.shift
      raise nxt if nxt.is_a?(Exception)

      [nxt]
    end

    def transport = self
    def close
      @closed = true
    end
  end

  def run_tg(argv, answers = {}, updates: [], tty: false, err_tty: false, input: "")
    home = Dir.mktmpdir
    Telethon::PrivateFiles.write(File.join(home, "config.json"), '{"api_id": 1, "api_hash": "h"}')
    session = Telethon::Session.new(home)
    session.auth_key = ("k" * 256).b
    session.user_id = 1
    session.save
    session.remember(-1_000_000_000_123, 7, "example_group", "Group")
    session.remember(7, 1, "test", "Test")
    session.save_entities
    all = {
      "updates.getState" => make("updates.state", "pts" => 1, "qts" => 0, "date" => 1, "seq" => 1, "unread_count" => 0),
      "updates.getDifference" => make("updates.differenceEmpty", "date" => 1, "seq" => 1),
      "channels.getChannels" => make("messages.chats", "chats" => [forum]),
      "contacts.resolveUsername" => make("contacts.resolvedPeer", "peer" => make("peerUser", "user_id" => 7),
                                                                  "chats" => [], "users" => [tester]),
      "users.getUsers" => ->(req) {
        ids = req["id"]
        if ids.any? { |u| u.is?("inputUserSelf") }
          [me_user]
        else
          [tester]
        end
      }
    }.merge(answers)
    sender = Sender.new(all, updates)
    factory = lambda do |config|
      client = Telethon::Client.new(Telethon::Session.new(home), api_id: config["api_id"], api_hash: config["api_hash"],
                                    auto_reconnect: false)
      client.use_sender(sender)
      client.kick_sleep = ->(_s) {}
      client
    end
    stdin = FakeStdin.new(input, tty)
    out = StringIO.new
    err = FakeTTY.new(tty: err_tty)
    saved = ENV.fetch("TG_HOME", nil)
    ENV["TG_HOME"] = home
    status = Telethon::CLI.run(argv, client_factory: factory, input: stdin, out: out, err: err)
    ENV["TG_HOME"] = saved
    [status, out.string, err.string, sender, home]
  end
end

H = CLICommandsTestHelper

A.test("chats lists dialogs with --archived, --folder, --limit, and --json") do
  dlg = H.make("dialog", "peer" => H.make("peerChannel", "channel_id" => 123), "top_message" => 5,
                         "read_inbox_max_id" => 4, "read_outbox_max_id" => 5, "unread_count" => 2,
                         "unread_mentions_count" => 0, "unread_reactions_count" => 0,
                         "notify_settings" => H.make("peerNotifySettings"), "pinned" => true)
  dialogs_res = H.make("messages.dialogs", "dialogs" => [dlg], "messages" => [H.msg(5, "hi there")],
                                           "chats" => [H.forum], "users" => [H.tester])
  s, o, e, sender = H.run_tg(%w[chats --limit 5], { "messages.getDialogs" => dialogs_res })
  A.assert_equal 0, s
  A.assert_equal "", e
  A.assert_equal "-1000000000123\tsupergroup\tGroup\t2\n", o
  A.assert_equal 5, sender.requests.find { |r| r.name == "messages.getDialogs" }["limit"]

  s2, o2, _e2, sender2 = H.run_tg(%w[chats --archived --json], { "messages.getDialogs" => dialogs_res })
  A.assert_equal 0, s2
  parsed = JSON.parse(o2)
  A.assert_equal 1, parsed.size
  A.assert_equal [-1_000_000_000_123, "supergroup", "Group", 2, true, "hi there"],
                 [parsed[0]["id"], parsed[0]["kind"], parsed[0]["name"], parsed[0]["unread_count"],
                  parsed[0]["pinned"], parsed[0]["last_message"]]
  A.assert_equal 1, sender2.requests.find { |r| r.name == "messages.getDialogs" }["folder_id"]

  # --archived and --folder together refused (exit 2)
  A.assert_equal 2, H.run_tg(%w[chats --archived --folder 0])[0]
end

A.test("info prints entity metadata in human and --json formats") do
  s, o, e = H.run_tg(%w[info -1000000000123])
  A.assert_equal 0, s
  A.assert_equal "", e
  A.assert o.include?("id: -1000000000123\n"), o
  A.assert o.include?("kind: supergroup\n"), o
  A.assert o.include?("name: Group\n"), o
  A.assert o.include?("username: @example_group\n"), o
  A.assert o.include?("forum: true\n"), o

  s2, o2, = H.run_tg(%w[info -1000000000123 --json])
  A.assert_equal 0, s2
  parsed = JSON.parse(o2)
  A.assert_equal [-1_000_000_000_123, "supergroup", "example_group", true],
                 [parsed["id"], parsed["kind"], parsed["username"], parsed["forum"]]
end

A.test("listen streams new, edited, and deleted messages and exits 0 on Interrupt") do
  upd_new = H.make("updates", "updates" => [H.make("updateNewChannelMessage", "message" => H.msg(10, "hi"),
                                                   "pts" => 2, "pts_count" => 1)],
                              "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  upd_edit = H.make("updates", "updates" => [H.make("updateEditChannelMessage", "message" => H.msg(10, "edited"),
                                                    "pts" => 3, "pts_count" => 1)],
                               "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  upd_del = H.make("updates", "updates" => [H.make("updateDeleteChannelMessages", "channel_id" => 123,
                                                   "messages" => [10, 11], "pts" => 4, "pts_count" => 1)],
                              "users" => [], "chats" => [], "date" => 1, "seq" => 0)
  s, o, e = H.run_tg(%w[listen], {}, updates: [upd_new, upd_edit, upd_del])
  A.assert_equal 0, s
  A.assert_equal "", e
  lines = o.lines
  A.assert_equal 3, lines.size
  A.assert lines[0].start_with?("new\t-1000000000123\t10\t"), lines[0]
  A.assert lines[1].start_with?("edit\t-1000000000123\t10\t"), lines[1]
  A.assert_equal "delete\t-1000000000123\t10,11\n", lines[2]

  s2, o2, = H.run_tg(%w[listen --json], {}, updates: [upd_new, upd_edit, upd_del])
  A.assert_equal 0, s2
  jlines = o2.lines.map { |l| JSON.parse(l) }
  A.assert_equal %w[new edit delete], jlines.map { |j| j["event"] }
  A.assert_equal "hi", jlines[0]["text"]
  A.assert_equal "edited", jlines[1]["text"]
  A.assert_equal [10, 11], jlines[2]["deleted_ids"]
end

A.test("reply, pin, unpin, mark-read, react, typing send exact requests and support --json") do
  send_ans = lambda do |req|
    m = H.msg(77, req["message"])
    H.make("updates", "updates" => [H.make("updateMessageID", "id" => 77, "random_id" => req["random_id"]),
                                    H.make("updateNewChannelMessage", "message" => m, "pts" => 2, "pts_count" => 1)],
                      "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  end
  empty_upd = H.make("updates", "updates" => [], "users" => [], "chats" => [], "date" => 1, "seq" => 0)
  answers = {
    "messages.sendMessage" => send_ans,
    "messages.updatePinnedMessage" => empty_upd,
    "messages.unpinAllMessages" => H.make("messages.affectedHistory", "pts" => 1, "pts_count" => 0, "offset" => 0),
    "channels.readHistory" => true,
    "messages.readMentions" => H.make("messages.affectedHistory", "pts" => 1, "pts_count" => 0, "offset" => 0),
    "messages.sendReaction" => empty_upd,
    "messages.setTyping" => true
  }

  # reply
  s, o, _e, sender = H.run_tg(%w[reply -1000000000123 42 hi there --json], answers)
  A.assert_equal 0, s
  A.assert_equal 77, JSON.parse(o)["id"]
  req = sender.requests.find { |r| r.name == "messages.sendMessage" }
  A.assert_equal 42, req["reply_to"]["reply_to_msg_id"]
  A.assert_equal "hi there", req["message"]

  # pin & unpin
  s, o, _e, sender = H.run_tg(%w[pin -1000000000123 42 --notify --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "id" => 42 }, JSON.parse(o))
  pin_req = sender.requests.find { |r| r.name == "messages.updatePinnedMessage" }
  A.assert_equal [42, false, false], [pin_req["id"], pin_req["silent"], pin_req["unpin"]]

  s, o, _e, sender = H.run_tg(%w[unpin -1000000000123], answers)
  A.assert_equal 0, s
  A.assert_equal "Unpinned all messages.\n", o
  A.assert sender.requests.any? { |r| r.name == "messages.unpinAllMessages" }

  # mark-read
  s, o, _e, sender = H.run_tg(%w[mark-read -1000000000123 100 --clear-mentions --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "max_id" => 100 }, JSON.parse(o))
  A.assert sender.requests.any? { |r| r.name == "messages.readMentions" }
  A.assert_equal 100, sender.requests.find { |r| r.name == "channels.readHistory" }["max_id"]

  # react + clear
  s, o, _e, sender = H.run_tg(["react", "-1000000000123", "42", "👍", "--big", "--json"], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "id" => 42, "reaction" => "👍" }, JSON.parse(o))
  rreq = sender.requests.find { |r| r.name == "messages.sendReaction" }
  A.assert_equal "👍", rreq["reaction"][0]["emoticon"]
  A.assert_equal true, rreq["big"]

  s, o, _e, sender = H.run_tg(%w[react -1000000000123 42], answers)
  A.assert_equal 0, s
  A.assert_equal "Cleared reaction.\n", o
  A.assert_equal [], sender.requests.find { |r| r.name == "messages.sendReaction" }["reaction"]

  # typing
  s, o, _e, sender = H.run_tg(%w[typing -1000000000123 --action record-voice --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "action" => "record-voice" }, JSON.parse(o))
  A.assert_equal "sendMessageRecordAudioAction", sender.requests.find { |r| r.name == "messages.setTyping" }["action"].name
  A.assert_equal 2, H.run_tg(%w[typing -1000000000123 --action bogus], answers)[0]
end

A.test("send supports --at scheduling, --voice/--video-note, documents unless --media, and TTY progress on stderr") do
  send_ans = lambda do |req|
    m = H.msg(88, req["message"])
    H.make("updates", "updates" => [H.make("updateMessageID", "id" => 88, "random_id" => req["random_id"]),
                                    H.make("updateNewScheduledMessage", "message" => m)],
                      "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  end
  s, o, _e, sender = H.run_tg(%w[send -1000000000123 scheduled --at 2026-12-01T15:00:00Z --json],
                              { "messages.sendMessage" => send_ans })
  A.assert_equal 0, s
  A.assert_equal [88], JSON.parse(o)["ids"]
  A.assert_equal Time.utc(2026, 12, 1, 15, 0, 0).to_i,
                 sender.requests.find { |r| r.name == "messages.sendMessage" }["schedule_date"]

  # Bad --at -> exit 2
  A.assert_equal 2, H.run_tg(%w[send -1000000000123 hi --at not-a-date])[0]

  # --file with --voice and TTY progress
  dir = Dir.mktmpdir
  audio = File.join(dir, "note.ogg")
  File.binwrite(audio, "OggS-audio-bytes")
  media_ans = lambda do |req|
    m = H.msg(89, req["message"])
    H.make("updates", "updates" => [H.make("updateMessageID", "id" => 89, "random_id" => req["random_id"]),
                                    H.make("updateNewChannelMessage", "message" => m, "pts" => 2, "pts_count" => 1)],
                      "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  end
  s, o, e, sender = H.run_tg(["send", "-1000000000123", "cap", "--file", audio, "--voice", "--json"],
                             { "upload.saveFilePart" => true, "messages.sendMedia" => media_ans }, err_tty: true)
  A.assert_equal 0, s
  A.assert_equal [89], JSON.parse(o)["ids"]
  A.assert e.include?("Uploading 16/16 bytes"), e
  mreq = sender.requests.find { |r| r.name == "messages.sendMedia" }
  A.assert mreq["media"]["attributes"].any? { |a| a.is?("documentAttributeAudio") && a["voice"] }

  # A photo goes as a document, as tg send always did; --media sends it as a photo
  photo = File.join(dir, "pic.jpg")
  File.binwrite(photo, "\xFF\xD8\xFF\xE0jpeg-bytes".b)
  s, _o, _e, sender = H.run_tg(["send", "-1000000000123", "cap", "--file", photo],
                               { "upload.saveFilePart" => true, "messages.sendMedia" => media_ans })
  A.assert_equal "inputMediaUploadedDocument", sender.requests.find { |r| r.name == "messages.sendMedia" }["media"].name
  s, _o, _e, sender = H.run_tg(["send", "-1000000000123", "cap", "--file", photo, "--media"],
                               { "upload.saveFilePart" => true, "messages.sendMedia" => media_ans })
  A.assert_equal 0, s
  A.assert_equal "inputMediaUploadedPhoto", sender.requests.find { |r| r.name == "messages.sendMedia" }["media"].name

  # --file - from a pipe under 10 MB goes up as a small file of the size read, without spooling
  s, o, e, sender = H.run_tg(["send", "-1000000000123", "piped", "--file", "-", "--json"],
                             { "upload.saveFilePart" => true, "messages.sendMedia" => media_ans },
                             input: "streamed-raw", err_tty: true)
  A.assert_equal 0, s
  A.assert_equal [89], JSON.parse(o)["ids"]
  A.assert e.include?("Uploading 12/12 bytes"), e
  part_req = sender.requests.find { |r| r.name == "upload.saveFilePart" }
  A.assert_equal [0, "streamed-raw".b], [part_req["file_part"], part_req["bytes"]]
  A.assert sender.requests.none? { |r| r.name == "upload.saveBigFilePart" }
  A.assert_equal "inputFile", sender.requests.find { |r| r.name == "messages.sendMedia" }["media"]["file"].name

  # A pipe past 10 MB streams through saveBigFilePart, its part count unknown until the last part
  big = ("x" * (Telethon::Client::BIG_FILE + 1000)).b
  s, _o, _e, sender = H.run_tg(["send", "-1000000000123", "piped", "--file", "-", "--json"],
                               { "upload.saveBigFilePart" => true, "messages.sendMedia" => media_ans }, input: big)
  A.assert_equal 0, s
  parts = sender.requests.select { |r| r.name == "upload.saveBigFilePart" }
  A.assert_equal 21, parts.size
  A.assert_equal [-1] * 20 + [21], parts.map { |r| r["file_total_parts"] }
  A.assert_equal big, parts.map { |r| r["bytes"] }.join
  media = sender.requests.find { |r| r.name == "messages.sendMedia" }["media"]["file"]
  A.assert_equal ["inputFileBig", 21], [media.name, media["parts"]]
end

A.test("draft lists, inspects, sets, sends, and clears drafts with --json") do
  draft_obj = H.make("draftMessage", "message" => "work in progress", "date" => 1_795_953_600)
  peer_dlgs = H.make("messages.peerDialogs",
                     "dialogs" => [H.make("dialog", "peer" => H.make("peerChannel", "channel_id" => 123),
                                                    "top_message" => 1, "read_inbox_max_id" => 0, "read_outbox_max_id" => 0,
                                                    "unread_count" => 0, "unread_mentions_count" => 0,
                                                    "unread_reactions_count" => 0, "notify_settings" => H.make("peerNotifySettings"),
                                                    "draft" => draft_obj)],
                     "messages" => [], "chats" => [H.forum], "users" => [],
                     "state" => H.make("updates.state", "pts" => 1, "qts" => 0, "date" => 1, "seq" => 1, "unread_count" => 0))
  all_drafts = H.make("updates", "updates" => [H.make("updateDraftMessage", "peer" => H.make("peerChannel", "channel_id" => 123),
                                                      "draft" => draft_obj)],
                                 "users" => [], "chats" => [H.forum], "date" => 1, "seq" => 0)
  answers = {
    "messages.getAllDrafts" => all_drafts,
    "messages.getPeerDialogs" => peer_dlgs,
    "messages.saveDraft" => true
  }

  s, o, = H.run_tg(%w[draft --json], answers)
  A.assert_equal 0, s
  A.assert_equal "work in progress", JSON.parse(o)[0]["text"]

  s, o, _e, sender = H.run_tg(%w[draft -1000000000123 new text --json], answers)
  A.assert_equal 0, s
  A.assert_equal "new text", JSON.parse(o)["text"]
  A.assert_equal "new text", sender.requests.find { |r| r.name == "messages.saveDraft" }["message"]

  s, o, _e, sender = H.run_tg(%w[draft -1000000000123 --clear --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "cleared" => true }, JSON.parse(o))
  A.assert_equal "", sender.requests.find { |r| r.name == "messages.saveDraft" }["message"]
end

A.test("members, admin, ban, kick, unban, permissions work with human and --json output") do
  empty_upd = H.make("updates", "updates" => [], "users" => [], "chats" => [], "date" => 1, "seq" => 0)
  p_admin = H.make("channelParticipantAdmin", "user_id" => 7, "inviter_id" => 1, "promoted_by" => 1, "date" => 1,
                                              "admin_rights" => H.make("chatAdminRights", "delete_messages" => true, "ban_users" => true))
  answers = {
    "channels.getParticipants" => H.make("channels.channelParticipants", "count" => 1, "participants" => [p_admin],
                                                                         "chats" => [], "users" => [H.tester]),
    "channels.editAdmin" => empty_upd,
    "channels.editBanned" => empty_upd,
    "channels.getParticipant" => H.make("channels.channelParticipant", "participant" => p_admin, "chats" => [], "users" => [H.tester])
  }

  s, o, _e, sender = H.run_tg(%w[members -1000000000123 --admins --json], answers)
  A.assert_equal 0, s
  parsed = JSON.parse(o)
  A.assert_equal [7, "channelParticipantAdmin"], [parsed[0]["id"], parsed[0]["role"]]
  A.assert sender.requests.any? { |r| r.name == "channels.getParticipants" && r["filter"].is?("channelParticipantsAdmins") }

  s, o, _e, sender = H.run_tg(%w[admin -1000000000123 @test --delete-messages --title Mod --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "admin" => true }, JSON.parse(o))
  adm_req = sender.requests.find { |r| r.name == "channels.editAdmin" }
  A.assert_equal [true, false, "Mod"], [adm_req["admin_rights"]["delete_messages"], adm_req["admin_rights"]["ban_users"], adm_req["rank"]]

  s, o, _e, sender = H.run_tg(%w[ban -1000000000123 @test --until 1800000000 --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "until_date" => 1_800_000_000 }, JSON.parse(o))
  ban_req = sender.requests.find { |r| r.name == "channels.editBanned" }
  A.assert_equal [true, 1_800_000_000], [ban_req["banned_rights"]["view_messages"], ban_req["banned_rights"]["until_date"]]

  s, o, _e, sender = H.run_tg(%w[kick -1000000000123 @test --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true }, JSON.parse(o))
  A.assert_equal 2, sender.requests.count { |r| r.name == "channels.editBanned" }

  s, o, _e, sender = H.run_tg(%w[unban -1000000000123 @test --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true }, JSON.parse(o))
  A.assert_equal false, sender.requests.find { |r| r.name == "channels.editBanned" }["banned_rights"]["view_messages"]

  s, o, = H.run_tg(%w[permissions -1000000000123 @test --json], answers)
  A.assert_equal 0, s
  perms = JSON.parse(o)
  A.assert_equal [true, false, true, true], [perms["admin"], perms["creator"], perms["delete_messages"], perms["ban_users"]]
end

A.test("admin-log, stats, join, leave, archive, unarchive, delete-chat, profile-photos work") do
  empty_upd = H.make("updates", "updates" => [], "users" => [], "chats" => [], "date" => 1, "seq" => 0)
  log_ev = H.make("channelAdminLogEvent", "id" => 99, "date" => 1_795_953_600, "user_id" => 7,
                                          "action" => H.make("channelAdminLogEventActionChangeTitle", "prev_value" => "Old", "new_value" => "New"))
  stats_res = H.make("stats.messageStats", "views_graph" => H.make("statsGraphError", "error" => "none"),
                                           "reactions_by_emotion_graph" => H.make("statsGraphError", "error" => "none"))
  photo_obj = H.make("photo", "id" => 501, "access_hash" => 9, "file_reference" => "r".b, "date" => 1_795_953_600,
                              "sizes" => [], "dc_id" => 2)
  answers = {
    "channels.getAdminLog" => H.make("channels.adminLogResults", "events" => [log_ev], "chats" => [H.forum], "users" => [H.tester]),
    "stats.getMessageStats" => stats_res,
    "channels.joinChannel" => empty_upd,
    "messages.importChatInvite" => empty_upd,
    "channels.leaveChannel" => empty_upd,
    "folders.editPeerFolders" => empty_upd,
    "photos.getUserPhotos" => H.make("photos.photos", "photos" => [photo_obj], "users" => [H.tester])
  }

  s, o, = H.run_tg(%w[admin-log -1000000000123 --limit 5 --json], answers)
  A.assert_equal 0, s
  A.assert_equal [99, "channelAdminLogEventActionChangeTitle"], [JSON.parse(o)[0]["id"], JSON.parse(o)[0]["action"]]

  s, o, = H.run_tg(%w[stats -1000000000123 42 --json], answers)
  A.assert_equal 0, s
  A.assert_equal "stats.messageStats", JSON.parse(o)["_"]

  s, o, _e, sender = H.run_tg(%w[join -1000000000123 --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "target" => "-1000000000123" }, JSON.parse(o))
  A.assert sender.requests.any? { |r| r.name == "channels.joinChannel" }

  s, _o, _e, sender = H.run_tg(%w[join https://t.me/+abc123], answers)
  A.assert_equal 0, s
  A.assert_equal "abc123", sender.requests.find { |r| r.name == "messages.importChatInvite" }["hash"]

  s, o, _e, sender = H.run_tg(%w[leave -1000000000123 --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "chat" => "-1000000000123" }, JSON.parse(o))
  A.assert sender.requests.any? { |r| r.name == "channels.leaveChannel" }

  s, o, _e, sender = H.run_tg(%w[archive -1000000000123 --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "folder" => 1, "count" => 1 }, JSON.parse(o))
  A.assert_equal 1, sender.requests.find { |r| r.name == "folders.editPeerFolders" }["folder_peers"][0]["folder_id"]

  s, o, _e, sender = H.run_tg(%w[unarchive -1000000000123 --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "folder" => 0, "count" => 1 }, JSON.parse(o))
  A.assert_equal 0, sender.requests.find { |r| r.name == "folders.editPeerFolders" }["folder_peers"][0]["folder_id"]

  # delete-chat refuses without --yes on non-tty
  A.assert_equal 1, H.run_tg(%w[delete-chat -1000000000123], answers)[0]
  s, o, _e, sender = H.run_tg(%w[delete-chat -1000000000123 --yes --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "chat" => "-1000000000123", "revoke" => false }, JSON.parse(o))
  A.assert sender.requests.any? { |r| r.name == "channels.leaveChannel" }

  s, o, = H.run_tg(%w[profile-photos @test --limit 5 --json], answers)
  A.assert_equal 0, s
  A.assert_equal 501, JSON.parse(o)[0]["id"]
end

A.test("sessions lists authorizations and terminates by hash; profile shows and updates account") do
  auth = H.make("authorization", "current" => true, "hash" => 0, "device_model" => "Mac", "platform" => "macOS",
                                 "system_version" => "15", "api_id" => 1, "app_name" => "tg", "app_version" => "0.4",
                                 "date_created" => 1_795_953_600, "date_active" => 1_795_953_600,
                                 "ip" => "127.0.0.1", "country" => "UA", "region" => "")
  full_user = H.make("users.userFull", "full_user" => H.make("userFull", "id" => 1, "about" => "Hello bio",
                                                                         "settings" => H.make("peerSettings"),
                                                                         "notify_settings" => H.make("peerNotifySettings"),
                                                                         "common_chats_count" => 0),
                                       "chats" => [], "users" => [H.me_user])
  answers = {
    "account.getAuthorizations" => H.make("account.authorizations", "authorization_ttl_days" => 180, "authorizations" => [auth]),
    "account.resetAuthorization" => true,
    "users.getFullUser" => full_user,
    "account.updateProfile" => H.me_user,
    "account.updateUsername" => H.me_user,
    "upload.saveFilePart" => true,
    "photos.uploadProfilePhoto" => H.make("photos.photo", "photo" => H.make("photoEmpty", "id" => 1), "users" => [])
  }

  s, o, = H.run_tg(%w[sessions --json], answers)
  A.assert_equal 0, s
  list = JSON.parse(o)
  A.assert_equal [0, true, "tg"], [list[0]["hash"], list[0]["current"], list[0]["app_name"]]

  s, _o, e, sender = H.run_tg(%w[sessions --terminate 98765 --json], answers)
  A.assert_equal 1, s
  A.assert e.include?("pass --yes"), e
  A.assert sender.requests.none? { |r| r.name == "account.resetAuthorization" }

  s, o, _e, sender = H.run_tg(%w[sessions --terminate 98765 --yes --json], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "terminated" => 98765 }, JSON.parse(o))
  A.assert_equal 98765, sender.requests.find { |r| r.name == "account.resetAuthorization" }["hash"]

  s, o, = H.run_tg(%w[profile --json], answers)
  A.assert_equal 0, s
  A.assert_equal "Hello bio", JSON.parse(o)["bio"]

  pic = File.join(Dir.mktmpdir, "pic.jpg")
  File.binwrite(pic, "jpg-bytes")
  s, o, _e, sender = H.run_tg(["profile", "--first-name", "Ada", "--bio", "Coder", "--username", "@ada", "--photo", pic, "--json"], answers)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "updated" => %w[first_name bio username photo] }, JSON.parse(o))
  A.assert_equal "Ada", sender.requests.find { |r| r.name == "account.updateProfile" }["first_name"]
  A.assert_equal "ada", sender.requests.find { |r| r.name == "account.updateUsername" }["username"]
  A.assert sender.requests.any? { |r| r.name == "photos.uploadProfilePhoto" }

  A.assert_equal 1, H.run_tg(%w[profile --photo /no/such/file.jpg], answers)[0]
end

A.test("tg call invokes arbitrary TL methods, resolves peers, decodes base64 bytes, and rejects bad methods/fields") do
  hist = H.make("messages.messages", "messages" => [H.msg(5, "hi")], "chats" => [], "users" => [])
  cfg = H.make("nearestDc", "country" => "UA", "this_dc" => 2, "nearest_dc" => 2)
  cb_ans = H.make("messages.botCallbackAnswer", "message" => "ok", "cache_time" => 0)
  answers = {
    "messages.getHistory" => hist,
    "help.getNearestDc" => cfg,
    "messages.getBotCallbackAnswer" => cb_ans
  }

  # Peer resolution + scalar defaults
  s, o, e, sender = H.run_tg(["call", "messages.getHistory", '{"peer": "me", "limit": 5}'], answers)
  A.assert_equal 0, s
  A.assert_equal "", e
  parsed = JSON.parse(o)
  A.assert_equal "messages.messages", parsed["_"]
  A.assert_equal 5, parsed["messages"][0]["id"]
  hreq = sender.requests.find { |r| r.name == "messages.getHistory" }
  A.assert_equal "inputPeerSelf", hreq["peer"].name
  A.assert_equal [5, 0, 0], [hreq["limit"], hreq["offset_id"], hreq["hash"]]

  # Zero-arg method without explicit JSON
  s, o, = H.run_tg(%w[call help.getNearestDc], answers)
  A.assert_equal 0, s
  A.assert_equal({ "_" => "nearestDc", "country" => "UA", "this_dc" => 2, "nearest_dc" => 2 }, JSON.parse(o))

  # Base64 bytes decoding
  b64 = ["hello-bytes".b].pack("m0")
  s, o, _e, sender = H.run_tg(["call", "messages.getBotCallbackAnswer",
                               "{\"peer\": \"-1000000000123\", \"msg_id\": 42, \"data\": \"#{b64}\"}"], answers)
  A.assert_equal 0, s
  A.assert_equal "ok", JSON.parse(o)["message"]
  A.assert_equal "hello-bytes".b, sender.requests.find { |r| r.name == "messages.getBotCallbackAnswer" }["data"]

  # Unknown method, unknown field, invalid JSON -> exit 2
  A.assert_equal 2, H.run_tg(%w[call nope.doesNotExist {}], answers)[0]
  A.assert_equal 2, H.run_tg(["call", "messages.getHistory", '{"peer": "me", "bogus": 1}'], answers)[0]
  A.assert_equal 2, H.run_tg(["call", "messages.getHistory", "{not-json"], answers)[0]
  # Missing required object field (peer) -> exit 2
  A.assert_equal 2, H.run_tg(["call", "messages.getHistory", '{"limit": 5}'], answers)[0]
end

A.test("send, reply and edit take --parse-mode markdown (default), html or plain") do
  send_ans = lambda do |req|
    m = H.msg(90, req["message"])
    H.make("updates", "updates" => [H.make("updateMessageID", "id" => 90, "random_id" => req["random_id"]),
                                    H.make("updateNewChannelMessage", "message" => m, "pts" => 2, "pts_count" => 1)],
                      "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  end
  edit_ans = lambda do |req|
    m = H.msg(req["id"], req["message"])
    H.make("updates", "updates" => [H.make("updateEditChannelMessage", "message" => m, "pts" => 2, "pts_count" => 1)],
                      "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  end
  answers = { "messages.sendMessage" => send_ans, "messages.editMessage" => edit_ans }
  sent = lambda do |argv, method = "messages.sendMessage"|
    s, _o, e, sender = H.run_tg(argv, answers)
    A.assert s.zero?, e
    req = sender.requests.find { |r| r.name == method }
    entities = req["entities"] || []
    [req["message"], entities.map(&:name)]
  end

  text = "**bold** <b>tag</b> [link](https://example.com) a__b__c"
  A.assert_equal ["bold <b>tag</b> link abc", %w[messageEntityBold messageEntityTextUrl messageEntityItalic]],
                 sent.call(["send", "-1000000000123", text])
  A.assert_equal ["bold <b>tag</b> link abc", %w[messageEntityBold messageEntityTextUrl messageEntityItalic]],
                 sent.call(["send", "-1000000000123", text, "--parse-mode", "markdown"])
  A.assert_equal [text, []], sent.call(["send", "-1000000000123", text, "--parse-mode", "plain"])
  A.assert_equal ["**bold** tag [link](https://example.com) a__b__c", ["messageEntityBold"]],
                 sent.call(["send", "-1000000000123", text, "--parse-mode=HTML"])
  A.assert_equal [text, []], sent.call(["reply", "-1000000000123", "42", text, "--parse-mode", "plain"])
  A.assert_equal ["x tag", ["messageEntityBold"]],
                 sent.call(["edit", "-1000000000123", "55", "x <b>tag</b>", "--parse-mode", "html"], "messages.editMessage")

  # A caption follows the same mode
  photo = File.join(Dir.mktmpdir, "pic.jpg")
  File.binwrite(photo, "\xFF\xD8\xFF\xE0jpeg-bytes".b)
  media_ans = lambda do |req|
    m = H.msg(91, req["message"])
    H.make("updates", "updates" => [H.make("updateMessageID", "id" => 91, "random_id" => req["random_id"]),
                                    H.make("updateNewChannelMessage", "message" => m, "pts" => 2, "pts_count" => 1)],
                      "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  end
  s, _o, _e, sender = H.run_tg(["send", "-1000000000123", "<i>cap</i>", "--file", photo, "--media", "--parse-mode", "html"],
                               { "upload.saveFilePart" => true, "messages.sendMedia" => media_ans })
  A.assert_equal 0, s
  req = sender.requests.find { |r| r.name == "messages.sendMedia" }
  A.assert_equal "cap", req["message"]
  A.assert_equal ["messageEntityItalic"], req["entities"].map(&:name)

  # An unknown mode is a usage error, before anything is sent
  s, _o, e, sender = H.run_tg(["send", "-1000000000123", "hi", "--parse-mode", "rtf"], answers)
  A.assert_equal 2, s
  A.assert e.include?("--parse-mode must be markdown, html or plain: rtf"), e
  A.assert sender.requests.none? { |r| r.name == "messages.sendMessage" }
end

A.test("send-batch sends JSON lines over one connection and reports each line") do
  next_id = 100
  send_ans = lambda do |req|
    next_id += 1
    m = H.msg(next_id, req["message"])
    H.make("updates", "updates" => [H.make("updateMessageID", "id" => next_id, "random_id" => req["random_id"]),
                                    H.make("updateNewChannelMessage", "message" => m, "pts" => 2, "pts_count" => 1)],
                      "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  end
  no_dialogs = H.make("messages.dialogs", "dialogs" => [], "messages" => [], "chats" => [], "users" => [])
  answers = { "messages.sendMessage" => send_ans, "messages.sendMedia" => send_ans, "upload.saveFilePart" => true,
              "messages.getDialogs" => no_dialogs }
  dir = Dir.mktmpdir
  photo = File.join(dir, "pic.jpg")
  File.binwrite(photo, "\xFF\xD8\xFF\xE0jpeg-bytes".b)
  input = [
    JSON.generate("chat" => "-1000000000123", "text" => "<b>one</b>"),
    "",
    "{not json",
    JSON.generate("text" => "no chat"),
    JSON.generate("chat" => "-1000000000123", "text" => "**two**", "parse_mode" => "markdown"),
    JSON.generate("chat" => "-1000000000123", "text" => "<i>cap</i>", "files" => [photo], "media" => true),
    JSON.generate("chat" => "-1000000000123", "files" => [File.join(dir, "missing.jpg")]),
    JSON.generate("chat" => "-1000000000123", "text" => "x", "parse_mode" => "rtf"),
    JSON.generate("chat" => "-1000000000999", "text" => "unknown chat"),
    JSON.generate("chat" => "-1000000000123")
  ].join("\n") + "\n"

  s, o, e, sender = H.run_tg(%w[send-batch --parse-mode html --pause 0 --json], answers, input: input)
  A.assert_equal 1, s # some lines failed
  results = o.lines.map { |l| JSON.parse(l) }
  A.assert_equal [1, 3, 4, 5, 6, 7, 8, 9, 10], results.map { |r| r["line"] } # line numbers count the blank line
  A.assert_equal [true, false, false, true, true, false, false, false, false], results.map { |r| r["ok"] }
  A.assert_equal [101], results[0]["ids"]
  A.assert results[1]["error"].start_with?("not JSON"), results[1]["error"]
  A.assert_equal "\"chat\" must be a non-empty string", results[2]["error"]
  A.assert_equal "no such file: #{File.join(dir, 'missing.jpg')}", results[5]["error"]
  A.assert results[6]["error"].include?("--parse-mode must be markdown, html or plain: rtf"), results[6]["error"]
  A.assert_equal "nothing to send: no text and no files", results[8]["error"]
  A.assert e.include?("6 of 9 messages failed"), e

  texts = sender.requests.select { |r| %w[messages.sendMessage messages.sendMedia].include?(r.name) }
  A.assert_equal ["one", "two", "cap"], texts.map { |r| r["message"] } # html default; markdown where a line says so
  A.assert_equal "inputMediaUploadedPhoto", texts[2]["media"].name
  A.assert_equal ["messageEntityItalic"], texts[2]["entities"].map(&:name)
  # The chat is looked up once for the whole batch, not once per line
  A.assert sender.requests.count { |r| r.name == "channels.getChannels" } <= 1

  # A file argument, plain text output, and a clean exit when every line goes
  path = File.join(dir, "batch.jsonl")
  File.write(path, [JSON.generate("chat" => "-1000000000123", "text" => "**literal**", "parse_mode" => "plain"),
                    JSON.generate("chat" => "-1000000000123", "text" => "b")].join("\n"))
  s, o, e, sender = H.run_tg(["send-batch", path, "--pause", "0"], answers)
  A.assert s.zero?, e
  A.assert_equal "line 1: sent message 104\nline 2: sent message 105\n", o
  A.assert_equal "**literal**", sender.requests.find { |r| r.name == "messages.sendMessage" }["message"]

  A.assert_equal 2, H.run_tg(%w[send-batch --pause -1], answers)[0]
  A.assert_equal 2, H.run_tg(%w[send-batch --pause soon], answers)[0]
  A.assert_equal 1, H.run_tg(["send-batch", File.join(dir, "nope.jsonl")], answers)[0]
end

A.test("read, search, listen, and export preserve rich formatting via html, entities, --format, and --id") do
  rich_msg = H.make(
    "message",
    "id" => 100,
    "peer_id" => H.make("peerChannel", "channel_id" => 123),
    "from_id" => H.make("peerUser", "user_id" => 7),
    "date" => 1_795_953_600,
    "message" => "Title\n21.11",
    "entities" => [
      H.make("messageEntityUnderline", "offset" => 0, "length" => 5),
      H.make("messageEntityTextUrl", "offset" => 6, "length" => 5, "url" => "https://example.com/rec")
    ]
  )
  page = H.make("messages.channelMessages", "pts" => 0, "count" => 1, "messages" => [rich_msg],
                                            "topics" => [], "chats" => [H.forum], "users" => [H.tester])
  answers = {
    "messages.getHistory" => page,
    "channels.getMessages" => page,
    "messages.search" => page
  }

  # read --format html / markdown / plain
  s, o, e = H.run_tg(%w[read -1000000000123 --format html], answers)
  A.assert_equal 0, s
  A.assert_equal "", e
  A.assert_equal "100\t2026-11-29T12:00:00+00:00\tTest\t<u>Title</u> <a href=\"https://example.com/rec\">21.11</a>\n", o

  s, o, = H.run_tg(%w[read -1000000000123 --format markdown], answers)
  A.assert_equal 0, s
  A.assert_equal "100\t2026-11-29T12:00:00+00:00\tTest\tTitle [21.11](https://example.com/rec)\n", o

  # read --id fetches specific message IDs and --json includes html + entities
  s, o, _e, sender = H.run_tg(%w[read -1000000000123 --id 100 --json], answers)
  A.assert_equal 0, s
  parsed = JSON.parse(o)
  A.assert_equal 1, parsed.size
  A.assert_equal "Title\n21.11", parsed[0]["text"]
  A.assert_equal "<u>Title</u>\n<a href=\"https://example.com/rec\">21.11</a>", parsed[0]["html"]
  A.assert_equal [
    { "_" => "messageEntityUnderline", "offset" => 0, "length" => 5 },
    { "_" => "messageEntityTextUrl", "offset" => 6, "length" => 5, "url" => "https://example.com/rec" }
  ], parsed[0]["entities"]
  A.assert sender.requests.any? { |r| r.name == "channels.getMessages" }

  # Usage errors: bad --format, or --id combined with --limit / --topic
  A.assert_equal 2, H.run_tg(%w[read -1000000000123 --format rtf], answers)[0]
  A.assert_equal 2, H.run_tg(%w[read -1000000000123 --id 100 --limit 5], answers)[0]
  A.assert_equal 2, H.run_tg(%w[read -1000000000123 --id 100 --topic 1], answers)[0]

  # search --format html and --json
  s, o, = H.run_tg(%w[search -1000000000123 Title --format html], answers)
  A.assert_equal 0, s
  A.assert o.include?("<u>Title</u> <a href=\"https://example.com/rec\">21.11</a>"), o

  # listen --format html and --json
  upd = H.make("updates", "updates" => [H.make("updateNewChannelMessage", "message" => rich_msg, "pts" => 2, "pts_count" => 1)],
                          "users" => [H.tester], "chats" => [H.forum], "date" => 1, "seq" => 0)
  s, o, = H.run_tg(%w[listen --format html], {}, updates: [upd])
  A.assert_equal 0, s
  A.assert o.include?("<u>Title</u> <a href=\"https://example.com/rec\">21.11</a>"), o

  s, o, = H.run_tg(%w[listen --json], {}, updates: [upd])
  A.assert_equal 0, s
  ev = JSON.parse(o.lines.first)
  A.assert_equal "<u>Title</u>\n<a href=\"https://example.com/rec\">21.11</a>", ev["html"]
  A.assert_equal 2, ev["entities"].size

  # export includes html and entities
  s, o, = H.run_tg(%w[export -1000000000123 --limit 5], answers)
  A.assert_equal 0, s
  exp = JSON.parse(o)["messages"][0]
  A.assert_equal "<u>Title</u>\n<a href=\"https://example.com/rec\">21.11</a>", exp["html"]
  A.assert_equal 2, exp["entities"].size
end

A.test("edit supports --keep-formatting, --replace/--with/--all, --entities, and --no-preview") do
  existing = H.make(
    "message",
    "id" => 100,
    "peer_id" => H.make("peerChannel", "channel_id" => 123),
    "from_id" => H.make("peerUser", "user_id" => 1),
    "date" => 1_795_953_600,
    "message" => "Посилання на заняття https://meet.google.com/qft-mtrb-mhd\n\nЗаписи попередніх занять\n21.11 - запис\n28.11 - запис",
    "entities" => [
      H.make("messageEntityUrl", "offset" => 21, "length" => 36),
      H.make("messageEntityUnderline", "offset" => 59, "length" => 24),
      H.make("messageEntityTextUrl", "offset" => 92, "length" => 5, "url" => "https://drive.google.com/1"),
      H.make("messageEntityTextUrl", "offset" => 106, "length" => 5, "url" => "https://drive.google.com/2")
    ]
  )
  edit_ans = lambda do |req|
    m = H.make("message", "id" => req["id"], "peer_id" => H.make("peerChannel", "channel_id" => 123),
                          "from_id" => H.make("peerUser", "user_id" => 1), "date" => 1_795_953_600,
                          "message" => req["message"], "entities" => req["entities"])
    H.make("updates", "updates" => [H.make("updateEditChannelMessage", "message" => m, "pts" => 3, "pts_count" => 1)],
                      "users" => [H.me_user], "chats" => [H.forum], "date" => 1, "seq" => 0)
  end
  page = H.make("messages.channelMessages", "pts" => 0, "count" => 1, "messages" => [existing],
                                            "topics" => [], "chats" => [H.forum], "users" => [H.me_user])
  empty_page = H.make("messages.channelMessages", "pts" => 0, "count" => 0, "messages" => [],
                                                  "topics" => [], "chats" => [H.forum], "users" => [])
  answers = { "channels.getMessages" => page, "messages.editMessage" => edit_ans }

  # --keep-formatting preserves underline on unchanged heading while replacing recording links
  new_html = "Посилання на заняття https://meet.google.com/qft-mtrb-mhd\n\nЗаписи попередніх занять\n" \
             "<a href=\"https://drive.google.com/1\">21.11</a>\n" \
             "<a href=\"https://drive.google.com/2\">28.11</a>"
  s, o, e, sender = H.run_tg(["edit", "-1000000000123", "100", new_html,
                              "--parse-mode", "html", "--keep-formatting", "--no-preview", "--json"], answers)
  A.assert_equal 0, s
  A.assert_equal "", e
  req = sender.requests.find { |r| r.name == "messages.editMessage" }
  A.assert_equal true, req["no_webpage"]
  A.assert_equal %w[messageEntityUrl messageEntityUnderline messageEntityTextUrl messageEntityTextUrl],
                 req["entities"].map(&:name)
  A.assert_equal [59, 24], [req["entities"][1]["offset"], req["entities"][1]["length"]]
  res_json = JSON.parse(o)
  A.assert res_json["message"]["html"].include?("<u>Записи попередніх занять</u>"), res_json["message"]["html"]

  # --replace / --with preserves underline and shifts subsequent link offsets
  s, o, e, sender = H.run_tg(["edit", "-1000000000123", "100", "--replace", "21.11 - запис",
                              "--with", '<a href="https://drive.google.com/1">21.11</a>',
                              "--parse-mode", "html", "--json"], answers)
  A.assert_equal 0, s
  A.assert_equal "", e
  req = sender.requests.find { |r| r.name == "messages.editMessage" }
  A.assert req["message"].include?("\n21.11\n28.11 - запис"), req["message"]
  A.assert_equal %w[messageEntityUrl messageEntityUnderline messageEntityTextUrl messageEntityTextUrl],
                 req["entities"].map(&:name)
  A.assert_equal [59, 24], [req["entities"][1]["offset"], req["entities"][1]["length"]]
  A.assert_equal [84, 5], [req["entities"][2]["offset"], req["entities"][2]["length"]]
  A.assert_equal [98, 5], [req["entities"][3]["offset"], req["entities"][3]["length"]]
  A.assert JSON.parse(o)["message"]["html"].include?("<u>Записи попередніх занять</u>")

  # --replace --all updates every occurrence
  s, _o, _e, sender = H.run_tg(["edit", "-1000000000123", "100", "--replace", " - запис",
                                "--with", "", "--all"], answers)
  A.assert_equal 0, s
  req = sender.requests.find { |r| r.name == "messages.editMessage" }
  A.assert !req["message"].include?("запис"), req["message"]
  A.assert_equal %w[messageEntityUrl messageEntityUnderline], req["entities"].map(&:name)

  # --entities passes explicit TL entities and upgrades messageEntityMentionName to inputMessageEntityMentionName
  ents_json = JSON.generate([
    { "_" => "messageEntityUnderline", "offset" => 0, "length" => 2 },
    { "_" => "messageEntityMentionName", "offset" => 3, "length" => 4, "user_id" => 7 }
  ])
  s, _o, e, sender = H.run_tg(["edit", "-1000000000123", "100", "Hi Test", "--entities", ents_json], answers)
  A.assert_equal 0, s
  A.assert_equal "", e
  req = sender.requests.find { |r| r.name == "messages.editMessage" }
  A.assert_equal %w[messageEntityUnderline inputMessageEntityMentionName], req["entities"].map(&:name)
  A.assert_equal 7, req["entities"][1]["user_id"]["user_id"]

  # Runtime failures (exit 1): needle not found, message not found
  s, _o, e = H.run_tg(["edit", "-1000000000123", "100", "--replace", "missing", "--with", "x"], answers)
  A.assert_equal 1, s
  A.assert e.include?("text not found"), e

  s, _o, e = H.run_tg(["edit", "-1000000000123", "999", "--replace", "x", "--with", "y"],
                      { "channels.getMessages" => empty_page })
  A.assert_equal 1, s
  A.assert e.include?("Message 999 not found"), e

  # Usage errors (exit 2), validated before connecting
  A.assert_equal 2, H.run_tg(%w[edit -1000000000123 100])[0]
  A.assert_equal 2, H.run_tg(%w[edit -1000000000123 100 --replace foo])[0]
  A.assert_equal 2, H.run_tg(["edit", "-1000000000123", "100", "--replace", "", "--with", "x"])[0]
  A.assert_equal 2, H.run_tg(%w[edit -1000000000123 100 text --replace foo --with bar])[0]
  A.assert_equal 2, H.run_tg(%w[edit -1000000000123 100 text --with bar])[0]
  A.assert_equal 2, H.run_tg(%w[edit -1000000000123 100 text --all])[0]
  A.assert_equal 2, H.run_tg(["edit", "-1000000000123", "100", "hi", "--entities", "[]", "--parse-mode", "html"])[0]
  A.assert_equal 2, H.run_tg(["edit", "-1000000000123", "100", "hi", "--entities", "[]", "--keep-formatting"])[0]
  A.assert_equal 2, H.run_tg(["edit", "-1000000000123", "100", "hi", "--entities", "{bad"])[0]
end
