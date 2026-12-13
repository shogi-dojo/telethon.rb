# frozen_string_literal: true

# Runs the Ruby library examples from docs/library.md against a scripted client
# so every documented snippet is verified under both CRuby and Spinel.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)

module DocsExamplesHelper
  class Sender
    attr_reader :requests

    def initialize(answers)
      @answers = answers
      @requests = []
    end

    def call(request)
      @requests << request
      ans = @answers[request.name]
      raise "unscripted #{request.name}" unless ans

      ans.respond_to?(:call) ? ans.call(request) : ans
    end

    def take_updates = []
    def poll(_timeout = 0) = raise(Interrupt)
    def transport = self
    def close; end
  end

  module_function

  def make(name, fields = {}) = TL.make(name, fields)

  def setup_client(answers = {})
    session = Telethon::MemorySession.new
    session.set_dc(2, "149.154.167.51", 443)
    session.auth_key = ("k" * 256).b
    session.user_id = 1
    me = make("user", "id" => 1, "self" => true, "access_hash" => 3, "first_name" => "Me", "username" => "example_user")
    group = make("channel", "id" => 123, "access_hash" => 7, "title" => "Example Group", "megagroup" => true,
                            "username" => "example_group", "photo" => make("chatPhotoEmpty"), "date" => 0)
    session.remember(-1_000_000_000_123, 7, "example_group", "Example Group")
    session.remember(7, 2, "example_user", "Alice")
    alice = make("user", "id" => 7, "access_hash" => 2, "first_name" => "Alice", "username" => "example_user")

    base = {
      "updates.getState" => make("updates.state", "pts" => 1, "qts" => 0, "date" => 1, "seq" => 1, "unread_count" => 0),
      "updates.getDifference" => make("updates.differenceEmpty", "date" => 1, "seq" => 1),
      "users.getUsers" => [me],
      "channels.getChannels" => make("messages.chats", "chats" => [group]),
      "contacts.resolveUsername" => ->(req) {
        if req["username"] == "example_group" || req["username"] == "example_channel"
          make("contacts.resolvedPeer", "peer" => make("peerChannel", "channel_id" => 123), "chats" => [group], "users" => [])
        else
          make("contacts.resolvedPeer", "peer" => make("peerUser", "user_id" => 7), "chats" => [], "users" => [alice])
        end
      }
    }.merge(answers)
    sender = Sender.new(base)
    client = Telethon::Client.new(session, api_id: 12345, api_hash: "0123456789abcdef0123456789abcdef", auto_reconnect: false)
    client.use_sender(sender)
    client.kick_sleep = ->(_s) {}
    [client, sender, me, group, alice]
  end
end

D = DocsExamplesHelper

A.test("docs/library.md section 1: sessions, StringSession, takeout") do
  session = Telethon::MemorySession.new
  session.set_dc(2, "149.154.167.51", 443)
  session.auth_key = ("a" * 256).b
  exported = Telethon::StringSession.save(session)
  reloaded = Telethon::StringSession.new(exported)
  A.assert_equal 2, reloaded.dc_id
  A.assert_equal session.auth_key, reloaded.auth_key

  mem_client = Telethon::Client.new(nil, api_id: 12345, api_hash: "0123456789abcdef0123456789abcdef")
  A.assert mem_client.session.is_a?(Telethon::MemorySession)

  client, sender, _me, group, = D.setup_client(
    "account.initTakeoutSession" => D.make("account.takeout", "id" => 55),
    "invokeWithTakeout" => ->(req) {
      inner = req["query"]
      case inner.name
      when "contacts.resolveUsername"
        D.make("contacts.resolvedPeer", "peer" => D.make("peerChannel", "channel_id" => 123),
                                        "chats" => [group], "users" => [])
      when "messages.getHistory"
        D.make("messages.messages", "messages" => [], "chats" => [], "users" => [])
      else
        true
      end
    }
  )
  client.takeout(files: true, channels: true) do |c|
    c.iter_messages("@example_channel", limit: 10) { |_m| nil }
  end
  A.assert sender.requests.any? { |r| r.name == "account.initTakeoutSession" }
end

A.test("docs/library.md section 2: sending, editing, pinning, forwarding, searching messages") do
  msg_raw = D.make("message", "id" => 42, "peer_id" => D.make("peerUser", "user_id" => 1),
                              "from_id" => D.make("peerUser", "user_id" => 1), "date" => 1_795_953_600, "message" => "hi")
  send_ans = lambda do |req|
    m = D.make("message", "id" => 42, "peer_id" => D.make("peerUser", "user_id" => 1),
                          "date" => 1_795_953_600, "message" => req["message"])
    D.make("updates", "updates" => [D.make("updateMessageID", "id" => 42, "random_id" => req["random_id"]),
                                    D.make("updateNewMessage", "message" => m, "pts" => 2, "pts_count" => 1)],
                      "users" => [], "chats" => [], "date" => 1, "seq" => 0)
  end
  empty_upd = D.make("updates", "updates" => [], "users" => [], "chats" => [], "date" => 1, "seq" => 0)
  client, sender, = D.setup_client(
    "messages.sendMessage" => send_ans,
    "messages.editMessage" => ->(req) {
      m = D.make("message", "id" => req["id"], "peer_id" => D.make("peerUser", "user_id" => 1),
                            "date" => 1_795_953_600, "message" => req["message"])
      D.make("updates", "updates" => [D.make("updateEditMessage", "message" => m, "pts" => 3, "pts_count" => 1)],
                        "users" => [], "chats" => [], "date" => 1, "seq" => 0)
    },
    "messages.updatePinnedMessage" => empty_upd,
    "channels.readHistory" => true,
    "messages.readMentions" => D.make("messages.affectedHistory", "pts" => 1, "pts_count" => 0, "offset" => 0),
    "messages.forwardMessages" => ->(req) {
      m = D.make("message", "id" => 99, "peer_id" => D.make("peerChannel", "channel_id" => 123), "date" => 1, "message" => "")
      D.make("updates", "updates" => [D.make("updateMessageID", "id" => 99, "random_id" => req["random_id"][0]),
                                      D.make("updateNewChannelMessage", "message" => m, "pts" => 1, "pts_count" => 1)],
                        "users" => [], "chats" => [], "date" => 1, "seq" => 0)
    },
    "messages.deleteMessages" => D.make("messages.affectedMessages", "pts" => 4, "pts_count" => 1),
    "messages.getHistory" => D.make("messages.messages", "messages" => [msg_raw], "chats" => [], "users" => []),
    "messages.search" => D.make("messages.messages", "messages" => [msg_raw], "chats" => [], "users" => []),
    "messages.searchGlobal" => D.make("messages.messages", "messages" => [msg_raw], "chats" => [], "users" => []),
    "messages.getMessages" => D.make("messages.messages", "messages" => [msg_raw], "chats" => [], "users" => [])
  )

  sent = client.send_message("me", "**bold** and __italic__")
  A.assert_equal 42, sent.id
  client.send_message("me", "Replying", reply_to: sent.id)
  client.send_message("me", "Reminder", schedule: Time.now + 3600)
  client.edit_message("me", sent.id, "**updated** text")
  client.pin_message("me", sent.id, notify: false)
  client.unpin_message("me", sent.id)
  client.send_read_acknowledge("@example_group", max_id: 42, clear_mentions: true)
  client.forward_messages("@example_group", [sent.id], "me", drop_author: true)
  client.delete_messages("me", [sent.id], revoke: true)

  seen = []
  client.iter_messages("@example_group", limit: 20) { |m| seen << m.id }
  A.assert_equal [42], seen

  hits = client.get_messages(nil, search: "telethon", limit: 5)
  A.assert_equal [42], hits.map(&:id)
  A.assert_equal 42, client.get_messages("me", ids: 42).id
  A.assert sender.requests.any? { |r| r.name == "messages.forwardMessages" }
end

A.test("docs/library.md section 3: files upload, download, iter_download, Bot API file ID") do
  dir = Dir.mktmpdir
  src = File.join(dir, "sample.txt")
  File.binwrite(src, "file-payload")
  doc = D.make("document", "id" => 10, "access_hash" => 20, "file_reference" => "r".b, "date" => 0,
                           "mime_type" => "text/plain", "size" => 12, "dc_id" => 2,
                           "attributes" => [D.make("documentAttributeFilename", "file_name" => "sample.txt")])
  doc_msg = D.make("message", "id" => 42, "peer_id" => D.make("peerUser", "user_id" => 1), "date" => 1,
                              "message" => "", "media" => D.make("messageMediaDocument", "document" => doc))
  client, = D.setup_client(
    "upload.saveFilePart" => true,
    "messages.sendMedia" => ->(req) {
      D.make("updates", "updates" => [D.make("updateMessageID", "id" => 42, "random_id" => req["random_id"]),
                                      D.make("updateNewMessage", "message" => doc_msg, "pts" => 2, "pts_count" => 1)],
                        "users" => [], "chats" => [], "date" => 1, "seq" => 0)
    },
    "upload.getFile" => D.make("upload.file", "type" => D.make("storage.fileUnknown"), "mtime" => 0, "bytes" => "file-payload".b)
  )

  progress = []
  sent = client.send_file("me", src, caption: "Backup", force_document: true,
                                     progress_callback: ->(done, total) { progress << [done, total] })
  A.assert_equal 42, sent.id
  A.assert_equal [[12, 12]], progress

  dl_dir = File.join(dir, "downloads")
  saved = client.download_media(sent, dl_dir)
  A.assert_equal "file-payload", File.binread(saved)

  chunks = +"".b
  client.iter_download(sent.media) { |c| chunks << c }
  A.assert_equal "file-payload".b, chunks

  fid = sent.file.id
  A.assert fid && !fid.empty?
  client.send_file("me", fid, caption: "Re-sent")
end

A.test("docs/library.md section 3: streamed uploads read binary Strings as bytes and others as paths") do
  dir = Dir.mktmpdir
  path = File.join(dir, "dump.sql")
  File.binwrite(path, "select 1;")
  parts = []
  client, = D.setup_client("upload.saveBigFilePart" => ->(req) { parts << req["bytes"]; true })

  A.assert_equal "inputFileBig", client.upload_file(File.binread(path), streamed: true).name
  client.upload_file("text built in UTF-8".b, streamed: true)
  named = client.upload_file(path, streamed: true)
  A.assert_equal ["select 1;".b, "text built in UTF-8".b, "select 1;".b], parts
  A.assert_equal "dump.sql", named["name"]

  # A UTF-8 String of bytes is taken as a path, which is why the docs say to call .b
  raised = false
  begin
    client.upload_file("not a file on disk", streamed: true)
  rescue SystemCallError
    raised = true
  end
  A.assert raised, "expected a UTF-8 String to be opened as a path"
end

A.test("docs/library.md sections 4-8: events, buttons, inline, chats, errors, proxies") do
  markup = Telethon::Client.build_reply_markup([
    [Telethon::Button.inline("Approve", "ok"), Telethon::Button.url("Docs", "https://example.com")]
  ])
  btn_raw = D.make("message", "id" => 50, "peer_id" => D.make("peerChannel", "channel_id" => 123),
                              "date" => 1, "message" => "Choose:", "reply_markup" => markup)
  p_admin = D.make("channelParticipantAdmin", "user_id" => 7, "inviter_id" => 1, "promoted_by" => 1, "date" => 1,
                                              "admin_rights" => D.make("chatAdminRights", "delete_messages" => true, "ban_users" => true))
  empty_upd = D.make("updates", "updates" => [], "users" => [], "chats" => [], "date" => 1, "seq" => 0)
  alice_u = D.make("user", "id" => 7, "access_hash" => 2, "first_name" => "Alice", "username" => "example_user")
  client, sender, = D.setup_client(
    "messages.sendMessage" => ->(req) {
      D.make("updates", "updates" => [D.make("updateMessageID", "id" => 50, "random_id" => req["random_id"]),
                                      D.make("updateNewChannelMessage", "message" => btn_raw, "pts" => 1, "pts_count" => 1)],
                        "users" => [], "chats" => [], "date" => 1, "seq" => 0)
    },
    "messages.getBotCallbackAnswer" => D.make("messages.botCallbackAnswer", "message" => "Approved!", "cache_time" => 0),
    "channels.getParticipants" => D.make("channels.channelParticipants", "count" => 1, "participants" => [p_admin],
                                                                         "chats" => [], "users" => [alice_u]),
    "channels.editAdmin" => empty_upd,
    "channels.editBanned" => empty_upd,
    "channels.getParticipant" => D.make("channels.channelParticipant", "participant" => p_admin, "chats" => [], "users" => [alice_u]),
    "folders.editPeerFolders" => empty_upd
  )

  # Events registration
  client.on(Telethon::Events::NewMessage.new(incoming: true, pattern: /\A\/ping\b/)) { |e| e.reply("pong") }
  client.on(Telethon::Events::CallbackQuery.new(data: "ok")) { |e| e.answer("Approved!") }
  client.on(Telethon::Events::InlineQuery.new) { |e| e.answer([e.builder.article("R", text: e.text)]) }
  A.assert_equal 3, client.list_event_handlers.size

  # Buttons and click
  sent = client.send_message("@example_group", "Choose:", buttons: [
    [Telethon::Button.inline("Approve", "ok"), Telethon::Button.url("Docs", "https://example.com")]
  ])
  A.assert_equal 2, sent.button_count
  ans = sent.click(0)
  A.assert_equal "Approved!", ans["message"]

  # Chats & permissions
  admins = client.get_participants("@example_group", filter: "channelParticipantsAdmins")
  A.assert_equal 1, admins.size
  client.edit_admin("@example_group", "@example_user", delete_messages: true, title: "Mod")
  client.edit_permissions("@example_group", "@example_user", Time.now + 3600, send_messages: false)
  client.kick_participant("@example_group", "@example_user")
  perms = client.get_permissions("@example_group", "@example_user")
  A.assert_equal [true, true], [perms.admin?, perms.ban_users?]
  client.edit_folder("@example_group", 1)

  # run_until_disconnected exits cleanly on Interrupt and disconnects
  client.run_until_disconnected
  A.assert_equal false, client.connected?

  # Typed FloodWaitError
  err = Telethon::RPCError.from_rpc(420, "FLOOD_WAIT_30", "messages.sendMessage")
  A.assert err.is_a?(Telethon::FloodWaitError)
  A.assert_equal 30, err.seconds

  # Transports and set_proxy
  c_proxy = Telethon::Client.new(nil, api_id: 12345, api_hash: "0123456789abcdef0123456789abcdef",
                                      connection: :abridged, proxy: "socks5://127.0.0.1:1080")
  c_proxy.set_proxy("http://proxy.example.com:8080")
  c_proxy.set_proxy("mtproxy://0123456789abcdef0123456789abcdef@proxy.example.com:443")
  c_proxy.set_proxy(nil)
  A.assert sender.requests.any? { |r| r.name == "folders.editPeerFolders" }
end
