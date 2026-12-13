# Conversations, chat actions and the chat methods' own rules, against a scripted Telegram. What the
# oracle can script is in chats_parity_test.rb; this is what it cannot: a conversation waits on the
# update loop, and some paths fail in Telethon itself (DEVELOPING.md).
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)

def cv_make(name, fields = {}) = TL.make(name, fields)

CV_DATE = 1_795_953_600
CV_SELF = 419_363_983
CV_ALICE = cv_make("inputPeerUser", "user_id" => 11, "access_hash" => 5)

class CvClock
  attr_accessor :now

  def initialize
    @now = 1000.0
  end
end

# Answers requests from a block; poll hands out pushed updates, and lets the clock run on when there
# are none.
class CvTelegram
  attr_reader :requests, :pushed

  def initialize(clock, &answer)
    @clock = clock
    @answer = answer
    @requests = []
    @pushed = []
  end

  def call(request)
    @requests << request
    @answer.call(request)
  end

  def take_updates
    []
  end

  def poll(timeout)
    if @pushed.empty?
      @clock.now += timeout
      return []
    end
    @pushed.shift
  end

  def names
    @requests.map { |r| r.name }
  end

  def transport
    self
  end

  def close; end
end

def cv_client(&extra)
  session = Telethon::Session.new(File.join(Dir.mktmpdir, "s"))
  session.user_id = CV_SELF
  session.bot = false
  session.remember(11, 5, "alice", "Alice")
  client = Telethon::Client.new(session, api_id: 1, api_hash: "h")
  clock = CvClock.new
  client.clock = clock
  pts = [100]
  telegram = CvTelegram.new(clock) do |request|
    answer = extra ? extra.call(request) : nil
    next answer if answer

    case request.name
    when "updates.getState"
      cv_make("updates.state", "pts" => 100, "qts" => 0, "date" => CV_DATE, "seq" => 1, "unread_count" => 0)
    when "updates.getDifference" then cv_make("updates.differenceEmpty", "date" => CV_DATE, "seq" => 1)
    when "messages.sendMessage"
      pts[0] += 1
      cv_make("updateShortSentMessage", "id" => 50 + pts[0] - 101, "pts" => pts[0], "pts_count" => 1, "date" => CV_DATE,
                                        "out" => true)
    when "messages.readHistory" then cv_make("messages.affectedMessages", "pts" => pts[0], "pts_count" => 0)
    else raise "unscripted #{request.name}"
    end
  end
  client.use_sender(telegram)
  client.step_updates(0) # starts the update loop: the state is pts 100 from here on
  telegram.requests.clear
  [client, telegram, clock, pts]
end

# Pushes an update with the next pts, as Telegram would.
def cv_push(telegram, pts, update_name, fields)
  pts[0] += 1
  telegram.pushed << [cv_make("updates", "updates" => [cv_make(update_name, fields.merge("pts" => pts[0], "pts_count" => 1))],
                                         "users" => [], "chats" => [], "date" => CV_DATE, "seq" => 0)]
end

def cv_incoming(id, text, reply_to: nil, edit_date: nil)
  fields = { "id" => id, "peer_id" => cv_make("peerUser", "user_id" => 11), "date" => CV_DATE, "message" => text,
             "from_id" => cv_make("peerUser", "user_id" => 11) }
  fields["reply_to"] = cv_make("messageReplyHeader", "reply_to_msg_id" => reply_to) if reply_to
  fields["edit_date"] = edit_date if edit_date
  cv_make("message", fields)
end

A.test("a conversation answers what is said back after what it sent") do
  client, telegram, _clock, pts = cv_client
  client.conversation(CV_ALICE) do |conv|
    sent = conv.send_message("hi")
    A.assert_equal 50, sent.id
    cv_push(telegram, pts, "updateNewMessage", "message" => cv_incoming(60, "hello"))
    answer = conv.get_response
    A.assert_equal [60, "hello"], [answer.id, answer.raw_text]
    # With replies_are_responses, a reply and a response share one place in what was received.
    cv_push(telegram, pts, "updateNewMessage", "message" => cv_incoming(61, "again", reply_to: 50))
    A.assert_equal 61, conv.get_reply.id
    # Received already: answered at once, for a message it follows.
    A.assert_equal 61, conv.get_response(60).id
    conv.mark_read
    A.assert_equal 61, telegram.requests[-1]["max_id"]
  end
  A.assert_equal({}, client.conversations)
end

A.test("get_response waits no longer than its timeout, then gives up") do
  client, _telegram, clock, = cv_client
  client.conversation(CV_ALICE, timeout: 5) do |conv|
    conv.send_message("anyone?")
    start = clock.now
    begin
      conv.get_response
      raise "expected a timeout"
    rescue Telethon::TimeoutError
      A.assert(clock.now - start >= 5, "waited #{clock.now - start}")
      A.assert(clock.now - start < 6, "waited #{clock.now - start}")
    end
  end
end

A.test("get_edit and wait_read see the other side edit and read") do
  client, telegram, _clock, pts = cv_client
  client.conversation(CV_ALICE) do |conv|
    conv.send_message("edit me")
    cv_push(telegram, pts, "updateNewMessage", "message" => cv_incoming(60, "first"))
    A.assert_equal 60, conv.get_response.id
    cv_push(telegram, pts, "updateEditMessage", "message" => cv_incoming(60, "second", edit_date: CV_DATE + 5))
    edited = conv.get_edit
    A.assert_equal [60, "second"], [edited.id, edited.raw_text]
    A.assert_equal "second", conv.incoming[0].raw_text
    telegram.pushed << [cv_make("updateShort", "update" => cv_make("updateReadHistoryOutbox",
                                                                    "peer" => cv_make("peerUser", "user_id" => 11),
                                                                    "max_id" => 50, "pts" => pts[0] + 1,
                                                                    "pts_count" => 1), "date" => CV_DATE)]
    pts[0] += 1
    A.assert_equal true, conv.wait_read
    A.assert_equal nil, conv.wait_read # read already
  end
end

A.test("wait_event answers the first event its builder lets through") do
  client, telegram, _clock, pts = cv_client
  client.conversation(CV_ALICE) do |conv|
    cv_push(telegram, pts, "updateNewMessage", "message" => cv_incoming(60, "no"))
    cv_push(telegram, pts, "updateNewMessage", "message" => cv_incoming(61, "yes please"))
    event = conv.wait_event(Telethon::Events::NewMessage.new(pattern: /\Ayes/))
    A.assert_equal 61, event.message.id
  end
end

A.test("an exclusive conversation is alone in its chat, and a closed one refuses to wait") do
  client, = cv_client
  conv = client.conversation(CV_ALICE).open
  begin
    client.conversation(CV_ALICE) { raise "opened a second one" }
    raise "expected AlreadyInConversationError"
  rescue Telethon::AlreadyInConversationError
    nil
  end
  client.conversation(CV_ALICE, exclusive: false) { A.assert_equal 2, client.conversations.values[0].size }
  conv.close
  begin
    conv.get_response(1)
    raise "expected CancelledError"
  rescue Telethon::CancelledError
    nil
  end
end

A.test("too many incoming messages cancel what waits") do
  client, telegram, _clock, pts = cv_client
  client.conversation(CV_ALICE, max_messages: 1) do |conv|
    conv.send_message("talk")
    cv_push(telegram, pts, "updateNewMessage", "message" => cv_incoming(60, "one"))
    A.assert_equal 60, conv.get_response.id
    cv_push(telegram, pts, "updateNewMessage", "message" => cv_incoming(61, "two"))
    begin
      conv.get_response
      raise "expected an error"
    rescue Telethon::Error => e
      A.assert_equal "Too many incoming messages", e.message
    end
  end
end

A.test("a basic group's admin follows the rights given when is_admin is not (Telethon's fails there)") do
  client, telegram, = cv_client { |r| r.name == "messages.editChatAdmin" ? true : nil }
  basic = cv_make("inputPeerChat", "chat_id" => 42)
  client.edit_admin(basic, CV_ALICE, ban_users: true)
  client.edit_admin(basic, CV_ALICE)
  A.assert_equal [true, false], telegram.requests.map { |r| r["is_admin"] }
end

A.test("a basic group's participants stop at the limit (Telethon's yields them all)") do
  participants = cv_make("chatParticipants", "chat_id" => 42, "version" => 1, "participants" => [
                           cv_make("chatParticipant", "user_id" => 11, "inviter_id" => 12, "date" => CV_DATE),
                           cv_make("chatParticipant", "user_id" => 12, "inviter_id" => 11, "date" => CV_DATE)
                         ])
  users = [cv_make("user", "id" => 11, "access_hash" => 5, "first_name" => "Alice"),
           cv_make("user", "id" => 12, "access_hash" => 6, "first_name" => "Bob")]
  client, = cv_client do |r|
    next nil unless r.name == "messages.getFullChat"

    cv_make("messages.chatFull", "full_chat" => cv_make("chatFull", "id" => 42, "about" => "", "participants" => participants,
                                                                    "notify_settings" => cv_make("peerNotifySettings")),
                                 "chats" => [], "users" => users)
  end
  got = client.get_participants(cv_make("inputPeerChat", "chat_id" => 42), limit: 1)
  A.assert_equal [11], got.map { |u| u["id"] }
  A.assert_equal 2, got.total
  A.assert_equal "chatParticipant", got[0].participant.name
end

A.test("edit_folder validates arguments and unpacks a folder via folders.deleteFolder") do
  client, telegram, = cv_client do |r|
    r.name == "folders.deleteFolder" ? cv_make("updates", "updates" => [], "users" => [], "chats" => [], "date" => CV_DATE, "seq" => 0) : nil
  end
  begin
    client.edit_folder
    raise "expected ArgumentError"
  rescue ArgumentError
    nil
  end
  begin
    client.edit_folder(CV_ALICE, 1, unpack: 1)
    raise "expected ArgumentError"
  rescue ArgumentError
    nil
  end
  res = client.edit_folder(unpack: 1)
  A.assert_equal "updates", res.name
  A.assert_equal ["folders.deleteFolder"], telegram.names
  A.assert_equal 1, telegram.requests[0]["folder_id"]
end

A.test("chat actions: names, upload progress, and refusals") do
  photo = Telethon::ChatAction.named("Photo")
  A.assert_equal ["sendMessageUploadPhotoAction", 1], [photo.name, photo["progress"]]
  A.assert_equal "sendMessageRecordAudioAction", Telethon::ChatAction.named("record-voice").name
  client, = cv_client
  action = client.action(CV_ALICE, "document")
  action.progress(1, 2)
  A.assert_equal 0, action.action["progress"] # Python's round: half to even
  action.progress(3, 4)
  A.assert_equal 100, action.action["progress"]
  [["nope", ArgumentError], [cv_make("inputPeerEmpty"), ArgumentError]].each do |bad, error|
    client.action(CV_ALICE, bad)
    raise "expected #{error}"
  rescue error
    nil
  end
end

A.test("is_bot asks get_me once, then the session knows") do
  client, telegram, = cv_client do |r|
    next nil unless r.name == "users.getUsers"

    [cv_make("user", "id" => CV_SELF, "access_hash" => 8, "first_name" => "Me", "self" => true, "bot" => false)]
  end
  client.session.bot = nil
  A.assert_equal false, client.is_bot
  A.assert_equal false, client.bot?
  A.assert_equal ["users.getUsers"], telegram.names
  A.assert_equal false, Telethon::Session.new(client.session.directory).bot
end

A.test("a message no client was given has no text, as Telethon's") do
  raw = cv_incoming(1, "**x**")
  A.assert_equal nil, Telethon::Message.new(raw).text
  A.assert_equal "**x**", Telethon::Message.new(raw).raw_text
end
