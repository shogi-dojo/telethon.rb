# tg's commands end to end against a scripted Telegram: the cases of tg.py's tests/test_export.py and
# tests/test_download.py, and the refusals.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"
require "stringio"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)

def make(name, fields = {}) = TL.make(name, fields)

FORUM = make("channel", "id" => 123, "access_hash" => 7, "title" => "Group", "forum" => true,
                        "photo" => make("chatPhotoEmpty"), "date" => 0)
TESTER = make("user", "id" => 7, "access_hash" => 1, "first_name" => "Test", "username" => "test")

# stdin with a say over whether it is a terminal.
class FakeInput
  def initialize(text, tty)
    @lines = text.lines
    @tty = tty
  end

  def tty?
    @tty
  end

  def gets
    @lines.shift
  end
end

class ScriptedSender
  attr_reader :requests

  def initialize(answers)
    @answers = answers
    @requests = []
  end

  def call(request)
    @requests << request
    answer = @answers[request.name]
    raise "unscripted #{request.name}" unless answer

    answer.respond_to?(:call) ? answer.call(request) : answer
  end

  def transport = self
  def close; end
end

# Runs tg in a fresh $TG_HOME with a logged-in session and the given answers. Answers [status, out, err, sender, home].
def tg(argv, answers = {}, tty = false, input = "")
  home = Dir.mktmpdir
  Telethon::PrivateFiles.write(File.join(home, "config.json"), '{"api_id": 1, "api_hash": "h"}')
  session = Telethon::Session.new(home)
  session.auth_key = ("k" * 256).b
  session.user_id = 1
  session.save
  session.remember(-1_000_000_000_123, 7, nil, "Group")
  session.save_entities
  all = { "updates.getState" => make("updates.state", "pts" => 0, "qts" => 0, "date" => 0, "seq" => 0,
                                                      "unread_count" => 0),
          "channels.getChannels" => make("messages.chats", "chats" => [FORUM]) }.merge(answers)
  sender = ScriptedSender.new(all)
  factory = lambda do |config|
    client = Telethon::Client.new(Telethon::Session.new(home), api_id: config["api_id"], api_hash: config["api_hash"],
                                  auto_reconnect: false)
    client.use_sender(sender)
    client
  end
  stdin = FakeInput.new(input, tty)
  out = StringIO.new
  err = StringIO.new
  saved = ENV.fetch("TG_HOME", nil)
  ENV["TG_HOME"] = home
  status = Telethon::CLI.run(argv, client_factory: factory, input: stdin, out: out, err: err)
  ENV["TG_HOME"] = saved
  [status, out.string, err.string, sender, home]
end

def history(*messages)
  make("messages.channelMessages", "pts" => 0, "count" => 2, "messages" => messages, "topics" => [],
                                   "chats" => [FORUM], "users" => [TESTER])
end

def text_message(id, text = "hello", media: nil)
  make("message", "id" => id, "peer_id" => make("peerChannel", "channel_id" => 123),
                  "from_id" => make("peerUser", "user_id" => 7), "date" => 1_795_953_600, "message" => text,
                  "media" => media)
end

SERVICE = make("messageService", "id" => 48, "peer_id" => make("peerChannel", "channel_id" => 123), "date" => 0,
                                 "action" => make("messageActionPinMessage"))

A.test("export: the cursor counts skipped service messages; owner-only file; General topic links") do
  home = Dir.mktmpdir
  out_file = File.join(home, "export.json")
  status, _out, err, sender = tg(["export", "-1000000000123", "--limit", "2", "--before", "50", "--out", out_file],
                                 "messages.getHistory" => history(text_message(49), SERVICE))
  A.assert_equal 0, status
  result = JSON.parse(File.read(out_file))
  A.assert_equal 48, result["next_before"]
  A.assert_equal false, result["complete"]
  A.assert_equal 2, result["fetched"]
  A.assert_equal 1, result["messages"].size
  m = result["messages"][0]
  A.assert_equal "https://t.me/c/123/1/49", m["link"]
  A.assert_equal "2026-11-29T12:00:00+00:00", m["date"]
  A.assert_equal ["test", "Test", 7, 1], [m["from_username"], m["from_name"], m["from_id"], m["topic_id"]]
  A.assert_equal(-1_000_000_000_123, result["chat_id"])
  A.assert_equal 50, sender.requests.find { |r| r.name == "messages.getHistory" }["offset_id"]
  A.assert_equal "600", (File.stat(out_file).mode & 0o777).to_s(8)
  A.assert_equal "1 messages -> #{out_file}\n", err
end

A.test("export options: --all, the default limit, positive ids, and --limit with --all refused") do
  status, out, = tg(%w[export -1000000000123 --all], "messages.getHistory" => history(text_message(5)))
  A.assert_equal 0, status
  A.assert_equal true, JSON.parse(out)["complete"]
  _s, _o, _e, sender = tg(%w[export -1000000000123], "messages.getHistory" => history)
  A.assert_equal 100, sender.requests.find { |r| r.name == "messages.getHistory" }["limit"]
  A.assert_equal 2, tg(%w[export -1000000000123 --before 0])[0]
  A.assert_equal 2, tg(%w[export -1000000000123 --limit 5 --all])[0]
end

A.test("message_topic: a topic's top id, General, none outside forums, or the one asked for") do
  message = make("message", "reply_to" => make("messageReplyHeader", "forum_topic" => true, "reply_to_top_id" => 2599,
                                                                     "reply_to_msg_id" => 10))
  A.assert_equal 2599, Telethon::CLI.message_topic(FORUM, message, nil)
  plain = make("message", "reply_to" => nil)
  A.assert_equal 1, Telethon::CLI.message_topic(FORUM, plain, nil)
  A.assert_equal nil, Telethon::CLI.message_topic(make("channel", "forum" => false), plain, nil)
  A.assert_equal 20, Telethon::CLI.message_topic(FORUM, message, 20)
end

DOC = make("document", "id" => 1, "access_hash" => 2, "file_reference" => "r".b, "date" => 0, "mime_type" => "text/plain",
                       "size" => 5, "dc_id" => 2, "attributes" => [make("documentAttributeFilename", "file_name" => "a.txt")])

A.test("download saves attachments owner-only and skips text") do
  target = File.join(Dir.mktmpdir, "files")
  answers = { "channels.getMessages" => history(text_message(10, "x", media: make("messageMediaDocument", "document" => DOC)),
                                                text_message(11)),
              "upload.getFile" => make("upload.file", "type" => make("storage.fileUnknown"), "mtime" => 0, "bytes" => "hello".b) }
  status, out, err = tg(["download", "-1000000000123", "10", "11", "12", "--out", target], answers)
  A.assert_equal 0, status
  A.assert_equal "10\t#{File.join(target, 'a.txt')}\n", out
  A.assert_equal "11\tno media\n12\tno such message\n", err
  A.assert_equal "hello", File.read(File.join(target, "a.txt"))
  A.assert_equal "700", (File.stat(target).mode & 0o777).to_s(8)
  A.assert_equal "600", (File.stat(File.join(target, "a.txt")).mode & 0o777).to_s(8)
end

A.test("download fails when nothing was saved, and ids must be positive") do
  status, _out, err = tg(%w[download -1000000000123 11], "channels.getMessages" => history(text_message(11)))
  A.assert_equal 1, status
  A.assert err.end_with?("Nothing downloaded.\n"), err
  A.assert_equal 2, tg(%w[download -1000000000123 0])[0]
end

A.test("delete lists what it would delete and refuses without a terminal or --yes") do
  answers = { "channels.getMessages" => history(text_message(10, "line one\nline two")) }
  status, out, err, sender = tg(%w[delete -1000000000123 10], answers)
  A.assert_equal 1, status
  A.assert_equal "10\tTest\tline one line two\n", out
  A.assert err.include?("pass --yes"), err
  A.assert sender.requests.none? { |r| r.name == "channels.deleteMessages" }
  answers["channels.deleteMessages"] = make("messages.affectedMessages", "pts" => 1, "pts_count" => 1)
  status, out, = tg(%w[delete -1000000000123 10], answers, true, "yes\n")
  A.assert_equal 0, status
  A.assert out.end_with?("Deleted 1 messages.\n"), out
end

A.test("send refuses a missing file; forward sends from Saved without the header and deletes the source") do
  status, _out, err = tg(["send", "-1000000000123", "hi", "--file", "/nonexistent/file.pdf"])
  A.assert_equal 1, status
  A.assert_equal "no such file: /nonexistent/file.pdf\n", err
  me = make("user", "id" => 1, "self" => true, "access_hash" => 3, "first_name" => "Me")
  forward = lambda do |request|
    sent = make("message", "id" => 900, "peer_id" => make("peerChannel", "channel_id" => 123), "date" => 0, "message" => "")
    make("updates", "updates" => [make("updateMessageID", "id" => 900, "random_id" => request["random_id"][0]),
                                  make("updateNewChannelMessage", "message" => sent, "pts" => 1, "pts_count" => 1)],
                    "users" => [], "chats" => [], "date" => 0, "seq" => 0)
  end
  answers = { "users.getUsers" => [me], "messages.forwardMessages" => forward,
              "messages.deleteMessages" => make("messages.affectedMessages", "pts" => 1, "pts_count" => 1) }
  status, out, _err, sender = tg(%w[forward -1000000000123 5 --delete-source], answers)
  A.assert_equal 0, status
  A.assert_equal "Forwarded as message 900.\nDeleted 1 source messages.\n", out
  A.assert_equal true, sender.requests.find { |r| r.name == "messages.forwardMessages" }["drop_author"]
end

A.test("logout calls auth.logOut and removes the session files") do
  status, out, err, sender, home = tg(["logout"], "auth.logOut" => make("auth.loggedOut"))
  A.assert_equal 0, status
  A.assert_equal "Logged out.\n", out
  A.assert_equal "", err
  A.assert sender.requests.any? { |r| r.name == "auth.logOut" }
  A.assert !File.exist?(File.join(home, "session.json"))
  A.assert !File.exist?(File.join(home, "entities.json"))

  status2, out2, = tg(["logout", "--json"], "auth.logOut" => make("auth.loggedOut"))
  A.assert_equal 0, status2
  A.assert_equal({ "ok" => true }, JSON.parse(out2))
end

A.test("2fa set and remove update 2FA settings and support --json") do
  algo = make("passwordKdfAlgoSHA256SHA256PBKDF2HMACSHA512iter100000SHA256ModPow",
              "salt1" => ("s1" * 16).b, "salt2" => ("s2" * 16).b, "g" => 3, "p" => Telethon::Crypto::SRP::GOOD_PRIME)
  srp_b = Telethon::Num.pad(
    Telethon::Num.modpow(Telethon::Num.from_int(3, 1), (Telethon::Crypto.sha512("b") * 4), Telethon::Crypto::SRP::GOOD_PRIME),
    256
  )
  pwd_off = make("account.password", "new_algo" => algo, "new_secure_algo" => make("securePasswordKdfAlgoUnknown"),
                                     "secure_random" => "".b, "has_password" => false)
  pwd_on = make("account.password", "new_algo" => algo, "new_secure_algo" => make("securePasswordKdfAlgoUnknown"),
                                    "secure_random" => "".b, "has_password" => true, "current_algo" => algo,
                                    "srp_B" => srp_b, "srp_id" => 9)

  # Refuses without a tty.
  A.assert_equal 1, tg(%w[2fa set], {}, false)[0]
  # Refuses invalid subcommand with usage exit 2.
  A.assert_equal 2, tg(%w[2fa bogus], {}, true)[0]

  status, out, err, sender = tg(%w[2fa set --hint myhint],
                                { "account.getPassword" => pwd_off, "account.updatePasswordSettings" => true },
                                true, "pass123\npass123\n")
  A.assert_equal 0, status
  A.assert out.end_with?("2FA password updated.\n"), out
  A.assert_equal "", err
  upd = sender.requests.find { |r| r.name == "account.updatePasswordSettings" }
  A.assert_equal "myhint", upd["new_settings"]["hint"]
  A.assert_equal 256, upd["new_settings"]["new_password_hash"].bytesize

  status2, out2, = tg(%w[2fa remove --json],
                      { "account.getPassword" => pwd_on, "account.updatePasswordSettings" => true },
                      true, "pass123\n")
  A.assert_equal 0, status2
  A.assert_equal({ "ok" => true, "action" => "remove" }, JSON.parse(out2.lines.last))
end

A.test("exit codes distinguish not-logged-in (3), Telegram refused + FLOOD_WAIT (4), and connection failed (5)") do
  # 3: not set up (no config.json)
  empty_home = Dir.mktmpdir
  saved = ENV.fetch("TG_HOME", nil)
  ENV["TG_HOME"] = empty_home
  out = StringIO.new
  err = StringIO.new
  status_unauth = Telethon::CLI.run(["whoami"], out: out, err: err)
  ENV["TG_HOME"] = saved
  A.assert_equal 3, status_unauth
  A.assert err.string.include?("tg login"), err.string

  # 3: unauthorized session
  s_unauth, _o, e_unauth = tg(["whoami"], "updates.getState" => ->(_r) { raise Telethon::RPCError.from_rpc(401, "AUTH_KEY_UNREGISTERED", "updates.getState") })
  A.assert_equal 3, s_unauth
  A.assert e_unauth.include?("not logged in"), e_unauth

  # 4: Telegram refused (FLOOD_WAIT prints "wait N seconds")
  s_flood, _o, e_flood = tg(["whoami"], "users.getUsers" => ->(_r) { raise Telethon::RPCError.from_rpc(420, "FLOOD_WAIT_120", "users.getUsers") })
  A.assert_equal 4, s_flood
  A.assert e_flood.include?("wait 120 seconds"), e_flood

  # 4: other RPCError
  s_rpc, _o, e_rpc = tg(["whoami"], "users.getUsers" => ->(_r) { raise Telethon::RPCError.from_rpc(400, "USER_ID_INVALID", "users.getUsers") })
  A.assert_equal 4, s_rpc
  A.assert e_rpc.include?("Telegram refused:"), e_rpc

  # 5: connection failed
  s_conn, _o, e_conn = tg(["whoami"], "users.getUsers" => ->(_r) { raise Telethon::TransportError, "socket reset" })
  A.assert_equal 5, s_conn
  A.assert e_conn.include?("Connection failed:"), e_conn

  # 1: a local IO error is a plain failure, not a connection failure
  s_io, _o, e_io = tg(["whoami"], "users.getUsers" => ->(_r) { raise IOError, "closed stream" })
  A.assert_equal 1, s_io
  A.assert e_io.include?("tg: closed stream"), e_io
end

A.test("a malformed proxy URL is refused without echoing its password") do
  message = begin
              Telethon::Network::Proxy.parse("socks5://user:hunter2@host")
              "parsed"
            rescue ArgumentError => e
              e.message
            end
  A.assert message.include?("Invalid proxy URL"), message
  A.assert !message.include?("hunter2"), message
end

A.test("read prints human-readable history oldest-first and supports --topic and --json") do
  answers = { "messages.getHistory" => history(text_message(20, "second"), text_message(19, "first")),
              "messages.getReplies" => history(text_message(30, "in topic")) }
  status, out, err, sender = tg(%w[read -1000000000123 --limit 2], answers)
  A.assert_equal 0, status
  A.assert_equal "", err
  lines = out.lines
  A.assert_equal 2, lines.size
  A.assert_equal "19\t2026-11-29T12:00:00+00:00\tTest\tfirst\n", lines[0]
  A.assert_equal "20\t2026-11-29T12:00:00+00:00\tTest\tsecond\n", lines[1]
  A.assert_equal 2, sender.requests.find { |r| r.name == "messages.getHistory" }["limit"]

  status2, out2, _err2, sender2 = tg(%w[read -1000000000123 --topic 77 --json], answers)
  A.assert_equal 0, status2
  parsed = JSON.parse(out2)
  A.assert_equal 1, parsed.size
  A.assert_equal [30, "in topic"], [parsed[0]["id"], parsed[0]["text"]]
  A.assert_equal 77, sender2.requests.find { |r| r.name == "messages.getReplies" }["msg_id"]
end

A.test("search searches in a chat with --filter/--from or globally, and supports --json") do
  answers = {
    "messages.search" => history(text_message(5, "hello dojo")),
    "messages.searchGlobal" => history(text_message(9, "global hit")),
    "contacts.resolveUsername" => make("contacts.resolvedPeer", "peer" => make("peerUser", "user_id" => 7),
                                                                "chats" => [], "users" => [TESTER])
  }
  status, out, err, sender = tg(%w[search -1000000000123 dojo --filter photos --from @test --limit 5], answers)
  A.assert_equal 0, status
  A.assert_equal "", err
  A.assert_equal "5\t2026-11-29T12:00:00+00:00\tTest\thello dojo\n", out
  req = sender.requests.find { |r| r.name == "messages.search" }
  A.assert_equal "dojo", req["q"]
  A.assert_equal "inputMessagesFilterPhotos", req["filter"].name
  A.assert_equal 7, req["from_id"]["user_id"]

  # Global search with --json (1 positional = query only).
  status2, out2, _err2, sender2 = tg(%w[search globalhit --json], answers)
  A.assert_equal 0, status2
  parsed = JSON.parse(out2)
  A.assert_equal 9, parsed[0]["id"]
  A.assert_equal "globalhit", sender2.requests.find { |r| r.name == "messages.searchGlobal" }["q"]

  # Missing query/filter/from -> usage exit 2.
  A.assert_equal 2, tg(["search"])[0]
end

A.test("login --bot-token reads token from stdin or TG_BOT_TOKEN (never argv)") do
  bot = make("user", "id" => 88, "bot" => true, "access_hash" => 9, "first_name" => "Bot", "username" => "mybot")
  home = Dir.mktmpdir
  Telethon::PrivateFiles.write(File.join(home, "config.json"), '{"api_id": 1, "api_hash": "h"}')
  sender = ScriptedSender.new(
    "auth.importBotAuthorization" => make("auth.authorization", "user" => bot),
    "users.getUsers" => [bot]
  )
  factory = lambda do |config|
    client = Telethon::Client.new(Telethon::Session.new(home), api_id: config["api_id"], api_hash: config["api_hash"],
                                  auto_reconnect: false)
    client.use_sender(sender)
    client
  end
  out = StringIO.new
  err = StringIO.new
  saved_home = ENV.fetch("TG_HOME", nil)
  saved_tok = ENV.fetch("TG_BOT_TOKEN", nil)
  ENV["TG_HOME"] = home
  ENV.delete("TG_BOT_TOKEN")
  status = Telethon::CLI.run(["login", "--bot-token"], client_factory: factory,
                             input: FakeInput.new("88:FROM_STDIN\n", false), out: out, err: err)
  ENV["TG_HOME"] = saved_home
  ENV["TG_BOT_TOKEN"] = saved_tok if saved_tok
  A.assert_equal 0, status
  A.assert out.string.include?("Logged in as @mybot (88)"), out.string
  A.assert_equal "88:FROM_STDIN", sender.requests.find { |r| r.name == "auth.importBotAuthorization" }["bot_auth_token"]

  # --bot-token refuses a value on argv (--bot-token=...)
  A.assert_equal 2, tg(["login", "--bot-token=secret"])[0]
end

A.test("inline lists inline bot results and --pick sends the chosen result") do
  bot = make("user", "id" => 99, "bot" => true, "access_hash" => 7, "first_name" => "InlineBot", "username" => "inbot")
  res_obj = make("messages.botResults", "query_id" => 555, "cache_time" => 30, "users" => [], "results" => [
    make("botInlineResult", "id" => "a1", "type" => "article", "title" => "First", "description" => "Desc 1",
                            "send_message" => make("botInlineMessageText", "message" => "m1")),
    make("botInlineResult", "id" => "a2", "type" => "article", "title" => "Second", "description" => "Desc 2",
                            "send_message" => make("botInlineMessageText", "message" => "m2"))
  ])
  send_inline = lambda do |req|
    sent = text_message(701, "m2")
    make("updates", "updates" => [make("updateMessageID", "id" => 701, "random_id" => req["random_id"]),
                                  make("updateNewChannelMessage", "message" => sent, "pts" => 1, "pts_count" => 1)],
                    "users" => [], "chats" => [], "date" => 0, "seq" => 0)
  end
  answers = {
    "contacts.resolveUsername" => make("contacts.resolvedPeer", "peer" => make("peerUser", "user_id" => 99),
                                                                "chats" => [], "users" => [bot]),
    "messages.getInlineBotResults" => res_obj,
    "messages.sendInlineBotResult" => send_inline
  }
  status, out, err = tg(%w[inline @inbot hello], answers)
  A.assert_equal 0, status
  A.assert_equal "", err
  A.assert_equal "0\tarticle\tFirst\tDesc 1\n1\tarticle\tSecond\tDesc 2\n", out

  status2, out2, = tg(%w[inline @inbot hello --json], answers)
  A.assert_equal 0, status2
  A.assert_equal "a1", JSON.parse(out2)[0]["id"]

  status3, out3, _err3, sender3 = tg(%w[inline @inbot hello --pick 1 --to -1000000000123 --json], answers)
  A.assert_equal 0, status3
  A.assert_equal({ "id" => 701, "query_id" => 555, "result_id" => "a2" }, JSON.parse(out3))
  A.assert_equal "a2", sender3.requests.find { |r| r.name == "messages.sendInlineBotResult" }["id"]
end

A.test("click triggers inline callback or URL button by index or text, with --json") do
  markup = Telethon::Client.build_reply_markup([
    [Telethon::Button.inline("Approve", "ok".b), Telethon::Button.url("Open", "https://example.com")]
  ])
  btn_msg = make("message", "id" => 42, "peer_id" => make("peerChannel", "channel_id" => 123),
                            "from_id" => make("peerUser", "user_id" => 7), "date" => 1_795_953_600,
                            "message" => "Choose", "reply_markup" => markup)
  answers = {
    "channels.getMessages" => history(btn_msg),
    "messages.getBotCallbackAnswer" => make("messages.botCallbackAnswer", "message" => "Approved!", "cache_time" => 0)
  }
  status, out, err, sender = tg(%w[click -1000000000123 42 0], answers)
  A.assert_equal 0, status
  A.assert_equal "Approved!\n", out
  A.assert_equal "", err
  A.assert_equal "ok".b, sender.requests.find { |r| r.name == "messages.getBotCallbackAnswer" }["data"]

  status2, out2, = tg(%w[click -1000000000123 42 Approve --json], answers)
  A.assert_equal 0, status2
  A.assert_equal({ "ok" => true, "message" => "Approved!", "url" => nil, "alert" => false }, JSON.parse(out2))

  status3, out3, = tg(%w[click -1000000000123 42 Open], answers)
  A.assert_equal 0, status3
  A.assert_equal "https://example.com\n", out3

  A.assert_equal 1, tg(%w[click -1000000000123 42 Missing], answers)[0]
  A.assert_equal 1, tg(%w[click -1000000000123 42 99], answers)[0]
end

A.test("export-session and import-session --string round-trip without exposing secrets in argv") do
  Dir.mktmpdir do |dir|
    src = File.join(dir, "src")
    dst = File.join(dir, "dst")
    empty_dir = File.join(dir, "empty")
    prev_home = ENV["TG_HOME"]
    prev_str = ENV["TG_SESSION_STRING"]
    begin
      # Not logged in -> exit 3
      ENV["TG_HOME"] = empty_dir
      out = StringIO.new
      err = StringIO.new
      A.assert_equal 3, Telethon::CLI.run(%w[export-session], out: out, err: err)
      A.assert_equal "", out.string

      # Create logged-in session and export
      s = Telethon::Session.new(src)
      s.set_dc(4, "149.154.167.91", 443)
      s.auth_key = ("s" * 256).b
      s.save

      ENV["TG_HOME"] = src
      out = StringIO.new
      err = StringIO.new
      A.assert_equal 0, Telethon::CLI.run(%w[export-session], out: out, err: err)
      exported = out.string.strip
      A.assert exported.start_with?("1")
      A.assert err.string.include?("WARNING:")
      A.assert !err.string.include?(exported)

      # Passing string as argv is refused (exit 2)
      ENV["TG_HOME"] = dst
      out = StringIO.new
      err = StringIO.new
      A.assert_equal 2, Telethon::CLI.run(["import-session", "--string", exported], out: out, err: err)

      # Import via stdin
      ENV.delete("TG_SESSION_STRING")
      out = StringIO.new
      err = StringIO.new
      A.assert_equal 0, Telethon::CLI.run(%w[import-session --string], input: StringIO.new("#{exported}\n"), out: out, err: err)
      A.assert !out.string.include?(exported)
      reloaded = Telethon::Session.new(dst)
      A.assert_equal 4, reloaded.dc_id
      A.assert_equal "149.154.167.91", reloaded.address
      A.assert_equal ("s" * 256).b, reloaded.auth_key

      # Refuses to overwrite existing session
      out = StringIO.new
      err = StringIO.new
      A.assert_equal 1, Telethon::CLI.run(%w[import-session --string], input: StringIO.new("#{exported}\n"), out: out, err: err)

      # --json on export-session and import-session
      ENV["TG_HOME"] = src
      jout = StringIO.new
      jerr = StringIO.new
      A.assert_equal 0, Telethon::CLI.run(%w[export-session --json], out: jout, err: jerr)
      A.assert_equal exported, JSON.parse(jout.string)["session"]
      A.assert jerr.string.include?("WARNING:")

      dst2 = File.join(dir, "dst2")
      ENV["TG_HOME"] = dst2
      iout = StringIO.new
      A.assert_equal 0, Telethon::CLI.run(%w[import-session --string --json], input: StringIO.new("#{exported}\n"), out: iout, err: StringIO.new)
      parsed_import = JSON.parse(iout.string)
      A.assert_equal true, parsed_import["ok"]
      A.assert_equal 4, parsed_import["dc_id"]
    ensure
      prev_home ? ENV["TG_HOME"] = prev_home : ENV.delete("TG_HOME")
      prev_str ? ENV["TG_SESSION_STRING"] = prev_str : ENV.delete("TG_SESSION_STRING")
    end
  end
end

A.test("--json works on whoami, topics, download, delete, send, edit, forward") do
  me = make("user", "id" => 1, "self" => true, "access_hash" => 3, "first_name" => "Me", "username" => "me_user")
  s, o, = tg(%w[whoami --json], "users.getUsers" => [me])
  A.assert_equal 0, s
  who = JSON.parse(o)
  A.assert_equal [1, "user", "me_user", "Me"], [who["id"], who["kind"], who["username"], who["name"]]

  s, o, = tg(%w[topics -1000000000123 --json],
             "messages.getForumTopics" => make("messages.forumTopics", "count" => 1,
                                               "topics" => [make("forumTopic", "id" => 1, "title" => "General")],
                                               "messages" => [], "chats" => [], "users" => [], "pts" => 0))
  A.assert_equal 0, s
  A.assert_equal([{ "id" => 1, "title" => "General" }], JSON.parse(o))

  target = File.join(Dir.mktmpdir, "dl")
  dl_answers = { "channels.getMessages" => history(text_message(10, "x", media: make("messageMediaDocument", "document" => DOC))),
                 "upload.getFile" => make("upload.file", "type" => make("storage.fileUnknown"), "mtime" => 0, "bytes" => "hello".b) }
  s, o, = tg(["download", "-1000000000123", "10", "--out", target, "--json"], dl_answers)
  A.assert_equal 0, s
  A.assert_equal([{ "id" => 10, "path" => File.join(target, "a.txt") }], JSON.parse(o))

  s, o, = tg(%w[delete -1000000000123 10 --yes --json],
             "channels.getMessages" => history(text_message(10, "bye")),
             "channels.deleteMessages" => make("messages.affectedMessages", "pts" => 1, "pts_count" => 1))
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "deleted" => [10], "count" => 1 }, JSON.parse(o))

  send_ans = lambda do |req|
    msg = text_message(55, req["message"])
    make("updates", "updates" => [make("updateMessageID", "id" => 55, "random_id" => req["random_id"]),
                                  make("updateNewChannelMessage", "message" => msg, "pts" => 1, "pts_count" => 1)],
                    "users" => [TESTER], "chats" => [FORUM], "date" => 0, "seq" => 0)
  end
  s, o, = tg(%w[send -1000000000123 hello --json], "messages.sendMessage" => send_ans)
  A.assert_equal 0, s
  sent_json = JSON.parse(o)
  A.assert_equal true, sent_json["ok"]
  A.assert_equal [55], sent_json["ids"]
  A.assert_equal "hello", sent_json["messages"][0]["text"]

  edit_ans = lambda do |req|
    msg = text_message(req["id"], req["message"])
    make("updates", "updates" => [make("updateEditChannelMessage", "message" => msg, "pts" => 1, "pts_count" => 1)],
                    "users" => [TESTER], "chats" => [FORUM], "date" => 0, "seq" => 0)
  end
  s, o, = tg(%w[edit -1000000000123 55 updated --json], "messages.editMessage" => edit_ans)
  A.assert_equal 0, s
  edited_json = JSON.parse(o)
  A.assert_equal true, edited_json["ok"]
  A.assert_equal 55, edited_json["id"]
  A.assert_equal "updated", edited_json["message"]["text"]

  fwd_ans = lambda do |req|
    msg = text_message(901, "")
    make("updates", "updates" => [make("updateMessageID", "id" => 901, "random_id" => req["random_id"][0]),
                                  make("updateNewChannelMessage", "message" => msg, "pts" => 1, "pts_count" => 1)],
                    "users" => [], "chats" => [], "date" => 0, "seq" => 0)
  end
  s, o, = tg(%w[forward -1000000000123 5 --json],
             "users.getUsers" => [me], "messages.forwardMessages" => fwd_ans)
  A.assert_equal 0, s
  A.assert_equal({ "ok" => true, "ids" => [901], "deleted_source" => [] }, JSON.parse(o))
end

A.test("TG_CONNECTION picks a transport, and an unknown one is refused before connecting") do
  home = Dir.mktmpdir
  Telethon::PrivateFiles.write(File.join(home, "config.json"), '{"api_id": 1, "api_hash": "h"}')
  saved = [ENV.fetch("TG_HOME", nil), ENV.fetch("TG_CONNECTION", nil)]
  ENV["TG_HOME"] = home
  results = %w[http tcp_full carrier-pigeon].map do |name|
    ENV["TG_CONNECTION"] = name
    out = StringIO.new
    err = StringIO.new
    [Telethon::CLI.run(["whoami"], input: FakeInput.new("", false), out: out, err: err), err.string]
  end
  ENV["TG_HOME"] = saved[0]
  ENV["TG_CONNECTION"] = saved[1]
  # A known transport gets as far as the missing session (exit 3) without touching the network.
  A.assert_equal 3, results[0][0]
  A.assert_equal 3, results[1][0]
  A.assert_equal 1, results[2][0]
  A.assert results[2][1].include?("TG_CONNECTION: unknown transport \"carrier-pigeon\""), results[2][1]
end

A.test("--account and TG_ACCOUNT pick accounts/NAME, borrowing the default account's API id") do
  home = Dir.mktmpdir
  Telethon::PrivateFiles.write(File.join(home, "config.json"), '{"api_id": 7, "api_hash": "h", "account": "main"}')
  Telethon::PrivateFiles.write(File.join(home, "session.json"), '{"user_id": 5}')
  work = File.join(home, "accounts", "work")
  Telethon::PrivateFiles.directory(work)
  Telethon::PrivateFiles.write(File.join(work, "config.json"), '{"account": "other"}')
  saved = [ENV.fetch("TG_HOME", nil), ENV.fetch("TG_ACCOUNT", nil)]
  ENV["TG_HOME"] = home
  ENV["TG_ACCOUNT"] = nil
  seen = []
  factory = ->(config) { seen << config["api_id"]; raise Telethon::CLI::NotLoggedIn, "stop" }
  run = lambda do |argv|
    out = StringIO.new
    err = StringIO.new
    [Telethon::CLI.run(argv, client_factory: factory, input: FakeInput.new("", false), out: out, err: err),
     out.string, err.string]
  end
  A.assert_equal 3, run.call(["--account", "work", "whoami"])[0]
  A.assert_equal 3, run.call(["whoami", "--account=work"])[0]
  A.assert_equal [7, 7], seen

  listed = run.call(["accounts", "--account", "work", "--json"])
  A.assert_equal 0, listed[0]
  A.assert_equal [{ "name" => "default", "username" => "main", "id" => 5, "logged_in" => true, "current" => false },
                  { "name" => "work", "username" => "other", "id" => nil, "logged_in" => false, "current" => true }],
                 JSON.parse(listed[1])

  ENV["TG_ACCOUNT"] = "work"
  plain = run.call(["accounts"])
  A.assert plain[1].include?("* work\t@other\t-\tnot logged in"), plain[1]
  A.assert plain[1].include?("  default\t@main\t5\tlogged in"), plain[1]

  bad = run.call(["--account", "../x", "whoami"])
  A.assert_equal 2, bad[0]
  A.assert bad[2].include?("bad account name"), bad[2]
  A.assert_equal 2, run.call(["whoami", "--account"])[0]
  # After `--`, --account is text, not an option.
  A.assert_equal ["send", "me", "--", "--account"], begin
    args = ["send", "me", "--", "--account"]
    ENV["TG_ACCOUNT"] = nil
    Telethon::CLI.extract_account(args)
    args
  end
ensure
  ENV["TG_HOME"] = saved[0]
  ENV["TG_ACCOUNT"] = saved[1]
end

A.test("an account mid-login is not logged in, and runs on the default account's API id without a config") do
  home = Dir.mktmpdir
  Telethon::PrivateFiles.write(File.join(home, "config.json"), '{"api_id": 7, "api_hash": "h"}')
  Telethon::PrivateFiles.write(File.join(home, "session.json"), '{"user_id": 1}')
  half = File.join(home, "accounts", "half")
  Telethon::PrivateFiles.directory(half)
  Telethon::PrivateFiles.write(File.join(half, "session.json"), '{"user_id": null}')
  saved = [ENV.fetch("TG_HOME", nil), ENV.fetch("TG_ACCOUNT", nil)]
  ENV["TG_HOME"] = home
  ENV["TG_ACCOUNT"] = nil
  seen = []
  factory = ->(config) { seen << config["api_id"]; raise Telethon::CLI::NotLoggedIn, "stop" }
  out = StringIO.new
  A.assert_equal 0, Telethon::CLI.run(["accounts", "--json"], client_factory: factory,
                                      input: FakeInput.new("", false), out: out, err: StringIO.new)
  A.assert_equal [true, false], JSON.parse(out.string).map { |a| a["logged_in"] }
  A.assert_equal 3, Telethon::CLI.run(["--account", "half", "whoami"], client_factory: factory,
                                      input: FakeInput.new("", false), out: StringIO.new, err: StringIO.new)
  A.assert_equal [7], seen
ensure
  ENV["TG_HOME"] = saved[0]
  ENV["TG_ACCOUNT"] = saved[1]
end

A.test("--account matches a saved account by @username or user id, and accounts rename renames one") do
  home = Dir.mktmpdir
  Telethon::PrivateFiles.write(File.join(home, "config.json"), '{"api_id": 7, "api_hash": "h", "account": "Main"}')
  Telethon::PrivateFiles.write(File.join(home, "session.json"), '{"user_id": 5}')
  dojo = File.join(home, "accounts", "second")
  Telethon::PrivateFiles.directory(dojo)
  Telethon::PrivateFiles.write(File.join(dojo, "config.json"), '{"account": "Dojo"}')
  Telethon::PrivateFiles.write(File.join(dojo, "session.json"), '{"user_id": 42}')
  saved = [ENV.fetch("TG_HOME", nil), ENV.fetch("TG_ACCOUNT", nil)]
  ENV["TG_HOME"] = home
  ENV["TG_ACCOUNT"] = nil
  run = lambda do |argv|
    out = StringIO.new
    err = StringIO.new
    [Telethon::CLI.run(argv, input: FakeInput.new("", false), out: out, err: err), out.string, err.string]
  end
  current = ->(argv) { JSON.parse(run.call(argv + ["accounts", "--json"])[1]).find { |a| a["current"] }["name"] }
  A.assert_equal "second", current.call(["--account", "@dojo"])
  A.assert_equal "second", current.call(["--account", "42"])
  A.assert_equal "default", current.call(["--account", "@main"])
  A.assert_equal "default", current.call(["--account", "5"])
  A.assert_equal "default", current.call(["--account", "default"])
  missing = run.call(["--account", "@nobody", "accounts"])
  A.assert_equal 3, missing[0]
  A.assert missing[2].include?("No saved account is @nobody"), missing[2]

  A.assert_equal 2, run.call(%w[accounts rename second])[0]
  A.assert_equal 2, run.call(%w[accounts rename second 123])[0]
  A.assert_equal 2, run.call(%w[accounts rename second default])[0]
  A.assert_equal 1, run.call(%w[accounts rename default x])[0]
  A.assert_equal 1, run.call(%w[accounts rename nope x])[0]
  renamed = run.call(%w[accounts rename @Dojo dojo])
  A.assert_equal [0, "Renamed account second to dojo.\n"], renamed[0, 2]
  A.assert File.exist?(File.join(home, "accounts", "dojo", "session.json"))
  A.assert !File.exist?(dojo)
  A.assert_equal "dojo", current.call(["--account", "42"])
  gone = run.call(%w[--account second whoami])
  A.assert_equal 3, gone[0]
  A.assert gone[2].include?("No saved account is second"), gone[2]
  Telethon::PrivateFiles.directory(File.join(home, "accounts", "other"))
  A.assert_equal 1, run.call(%w[accounts rename dojo other])[0]
ensure
  ENV["TG_HOME"] = saved[0]
  ENV["TG_ACCOUNT"] = saved[1]
end
