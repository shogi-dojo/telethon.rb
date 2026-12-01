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
      @lines = text.lines
      @tty = tty
    end

    def tty? = @tty
    def gets = @lines.shift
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
