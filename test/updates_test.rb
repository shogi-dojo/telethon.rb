# The update loop against a scripted Telegram: what the socket pushes, what requests answer, and what
# the handlers see. The clock is the test's, and moves only when the loop waits on the socket.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
E = Telethon::Events
U = Telethon::Updates

def make(name, fields = {}) = TL.make(name, fields)

DATE = 1_795_953_600
SELF = 419_363_983
CHANNEL_ID = 500

class ManualClock
  attr_accessor :now

  def initialize
    @now = 1000.0
  end
end

# Answers requests from a block and records them; poll hands out pushed updates one batch at a time,
# and lets the clock run on when there is none.
class ScriptedTelegram
  attr_reader :requests, :pushed, :during_calls

  def initialize(clock, &answer)
    @clock = clock
    @answer = answer
    @requests = []
    @pushed = []
    @during_calls = []
  end

  def call(request)
    @requests << request
    @answer.call(request)
  end

  def take_updates
    taken = @during_calls
    @during_calls = []
    taken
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

def state(pts, seq = 1, qts = 0)
  make("updates.state", "pts" => pts, "qts" => qts, "date" => DATE, "seq" => seq, "unread_count" => 0)
end

def user_msg(id, text, out: false)
  make("message", "id" => id, "peer_id" => make("peerUser", "user_id" => 11), "date" => DATE, "message" => text,
                  "out" => out, "from_id" => out ? nil : make("peerUser", "user_id" => 11))
end

def channel_msg(id, text, grouped: nil)
  make("message", "id" => id, "peer_id" => make("peerChannel", "channel_id" => CHANNEL_ID), "date" => DATE,
                  "message" => text, "from_id" => make("peerUser", "user_id" => 12), "grouped_id" => grouped)
end

def updates(list, seq = 0, users = [])
  make("updates", "updates" => list, "users" => users, "chats" => [], "date" => DATE, "seq" => seq)
end

ALICE = make("user", "id" => 11, "access_hash" => 5, "first_name" => "Alice")

# A client on a scripted Telegram whose state starts at pts 100. extra answers anything else.
def scripted(dir = Dir.mktmpdir, catch_up: false, &extra)
  session = Telethon::Session.new(File.join(dir, "s"))
  session.user_id = SELF
  session.remember(-(Telethon::Client::CHANNEL_BASE + CHANNEL_ID), 77, nil, "Chan")
  client = Telethon::Client.new(session, api_id: 1, api_hash: "h", catch_up: catch_up)
  clock = ManualClock.new
  client.clock = clock
  telegram = ScriptedTelegram.new(clock) do |request|
    answer = extra ? extra.call(request) : nil
    next answer if answer

    case request.name
    when "updates.getState" then state(100)
    when "updates.getDifference" then make("updates.differenceEmpty", "date" => DATE, "seq" => 1)
    when "ping" then make("pong", "msg_id" => 0, "ping_id" => request["ping_id"])
    else raise "unscripted #{request.name}"
    end
  end
  client.use_sender(telegram)
  [client, telegram, clock, dir]
end

def steps(client, count)
  count.times { client.step_updates }
end

A.test("starting takes the account's state from getState and the difference to it") do
  client, telegram, = scripted
  client.step_updates
  A.assert_equal %w[updates.getState updates.getDifference], telegram.names
  A.assert_equal({ "pts" => 100, "qts" => 0, "date" => DATE, "seq" => 1 }, client.message_box.session_state[0])
end

A.test("a new message reaches its handler, which replies; the reply's own update is not an event") do
  client, telegram, = scripted do |request|
    if request.name == "messages.sendMessage"
      make("updateShortSentMessage", "id" => 2, "pts" => 102, "pts_count" => 1, "date" => DATE)
    end
  end
  seen = []
  client.on(E::NewMessage.new(incoming: true, pattern: /\Ahi/)) do |event|
    seen << [event.id, event.text, event.chat_id, event.sender_id, event.pattern_match[0]]
    event.reply("hello back")
  end
  telegram.pushed << [updates([make("updateNewMessage", "message" => user_msg(1, "hi there"), "pts" => 101, "pts_count" => 1)], 0, [ALICE])]
  steps(client, 6)
  A.assert_equal [[1, "hi there", 11, 11, "hi"]], seen
  sent = telegram.requests.find { |r| r.name == "messages.sendMessage" }
  A.assert_equal "hello back", sent["message"]
  A.assert_equal 1, sent["reply_to"]["reply_to_msg_id"]
  A.assert_equal "inputPeerUser", sent["peer"].name # Alice came with the update, so her hash is known
  A.assert_equal 102, client.message_box.map[U::ACCOUNT].pts
  A.assert_equal 1, seen.size
end

A.test("raw handlers get every update; a type filter, StopPropagation and a failing handler") do
  client, telegram, = scripted
  raw = []
  statuses = []
  errors = []
  client.on_handler_error = ->(e) { errors << e.message }
  client.on { |update| raw << update.name }
  client.on(E::Raw.new(types: ["updateUserStatus"])) { |update| statuses << update["user_id"] }
  client.on(E::Raw.new) { |_update| raise "boom" }
  client.on(E::Raw.new) { |_update| raise E::StopPropagation }
  client.on(E::Raw.new) { |_update| raw << "never" }
  status = make("updateUserStatus", "user_id" => 11, "status" => make("userStatusRecently"))
  telegram.pushed << [make("updateShort", "update" => status, "date" => DATE)]
  steps(client, 4)
  A.assert_equal ["updateUserStatus"], raw
  A.assert_equal [11], statuses
  A.assert_equal ["boom"], errors
end

A.test("a gap fetches the difference, whose messages are dispatched") do
  ready = false
  client, telegram, = scripted do |request|
    if request.name == "updates.getDifference" && request["pts"] == 100 && ready
      make("updates.difference", "new_messages" => [user_msg(5, "missed")], "new_encrypted_messages" => [],
                                 "other_updates" => [], "chats" => [], "users" => [ALICE], "state" => state(103, 3))
    end
  end
  texts = []
  client.on(E::NewMessage.new) { |event| texts << event.text }
  client.step_updates # starts: getState, getDifference (empty)
  ready = true
  # seq jumps from 1 to 3: a gap, so the account fetches its difference.
  telegram.pushed << [updates([make("updateNewMessage", "message" => user_msg(6, "later"), "pts" => 103, "pts_count" => 1)], 3)]
  steps(client, 5)
  A.assert_equal ["missed"], texts
  A.assert_equal 2, telegram.names.count("updates.getDifference")
  A.assert_equal 103, client.message_box.map[U::ACCOUNT].pts
  A.assert_equal 3, client.message_box.seq
end

A.test("a channel gap fetches the channel's difference with its cached hash; a ban forgets the channel") do
  answers = []
  client, telegram, clock = scripted do |request|
    if request.name == "updates.getChannelDifference"
      next answers.shift.call if answers.any?
    end
    nil
  end
  answers << lambda {
    make("updates.channelDifference", "final" => true, "pts" => 13, "new_messages" => [channel_msg(3, "filled")],
                                      "other_updates" => [], "chats" => [], "users" => [])
  }
  answers << -> { raise Telethon::RPCError.new(400, "CHANNEL_PRIVATE", "updates.getChannelDifference") }
  texts = []
  client.on(E::NewMessage.new(chats: [CHANNEL_ID])) { |event| texts << event.text }
  client.step_updates
  client.message_box.try_set_channel_state(CHANNEL_ID, 10)
  telegram.pushed << [updates([make("updateNewChannelMessage", "message" => channel_msg(1, "first"), "pts" => 11, "pts_count" => 1)])]
  telegram.pushed << [updates([make("updateNewChannelMessage", "message" => channel_msg(4, "after gap"), "pts" => 14, "pts_count" => 1)])]
  steps(client, 4)
  A.assert_equal ["first"], texts
  clock.now += 1 # the gap does not close by itself
  steps(client, 6)
  request = telegram.requests.find { |r| r.name == "updates.getChannelDifference" }
  A.assert_equal 77, request["channel"]["access_hash"]
  A.assert_equal 11, request["pts"]
  A.assert_equal %w[first filled], texts
  A.assert_equal 13, client.message_box.map[CHANNEL_ID].pts

  telegram.pushed << [updates([make("updateChannelTooLong", "channel_id" => CHANNEL_ID)])]
  steps(client, 4)
  A.assert !client.message_box.map.key?(CHANNEL_ID)
end

A.test("an album's parts are held, then given to Album handlers as one event") do
  client, telegram, clock = scripted
  albums = []
  singles = []
  client.on(E::Album.new) { |event| albums << [event.size, event.text, event.grouped_id] }
  client.on(E::NewMessage.new) { |event| singles << event.id }
  client.step_updates
  telegram.pushed << [updates([make("updateNewChannelMessage", "message" => channel_msg(20, "caption", grouped: 9), "pts" => 1, "pts_count" => 1)])]
  telegram.pushed << [updates([make("updateNewChannelMessage", "message" => channel_msg(21, "", grouped: 9), "pts" => 2, "pts_count" => 1)])]
  steps(client, 4)
  A.assert_equal [20, 21], singles
  A.assert_equal [], albums
  clock.now += 0.6
  steps(client, 2)
  A.assert_equal [[2, "caption", 9]], albums
end

A.test("own deletions move the right pts: the account's, or a channel's") do
  client, telegram, = scripted do |request|
    case request.name
    when "messages.deleteMessages" then make("messages.affectedMessages", "pts" => 101, "pts_count" => 1)
    when "channels.deleteMessages" then make("messages.affectedMessages", "pts" => 31, "pts_count" => 1)
    end
  end
  client.session.remember(11, 5, "alice", "Alice")
  deleted = []
  client.on(E::MessageDeleted.new) { |event| deleted << event.deleted_ids }
  client.step_updates
  client.message_box.try_set_channel_state(CHANNEL_ID, 30)
  client.delete_messages(11, [1])
  client.delete_messages(-(Telethon::Client::CHANNEL_BASE + CHANNEL_ID), [2])
  steps(client, 3)
  A.assert_equal %w[messages.deleteMessages channels.deleteMessages], telegram.names.select { |n| n.end_with?("deleteMessages") }
  A.assert_equal 101, client.message_box.map[U::ACCOUNT].pts
  A.assert_equal 31, client.message_box.map[CHANNEL_ID].pts
  A.assert_equal [], deleted
end

A.test("disconnect saves the update state; catch_up resumes from it") do
  dir = Dir.mktmpdir
  client, = scripted(dir)
  client.step_updates
  client.message_box.try_set_channel_state(CHANNEL_ID, 40)
  client.disconnect
  saved = JSON.parse(File.read(File.join(dir, "s", "session.json")))
  A.assert_equal 100, saved["update_state"]["pts"]
  A.assert_equal({ CHANNEL_ID.to_s => 40 }, saved["channel_pts"])

  again, telegram, = scripted(dir, catch_up: true) do |request|
    if request.name == "updates.getDifference"
      make("updates.difference", "new_messages" => [user_msg(7, "while away")], "new_encrypted_messages" => [],
                                 "other_updates" => [], "chats" => [], "users" => [], "state" => state(101))
    end
  end
  texts = []
  again.on(E::NewMessage.new) { |event| texts << event.text }
  steps(again, 4)
  A.assert_equal ["updates.getDifference"], telegram.names # no getState: the saved state is used
  A.assert_equal 100, telegram.requests[0]["pts"]
  A.assert_equal ["while away"], texts
  A.assert_equal 40, again.message_box.map[CHANNEL_ID].pts
end

A.test("handlers can be listed and removed; run_until_disconnected ends when a handler disconnects") do
  client, telegram, = scripted
  first = client.on(E::NewMessage.new) { |_event| nil }
  second = client.on(E::Raw.new) { |_update| client.disconnect }
  client.on(E::NewMessage.new) { |_event| nil }
  A.assert_equal 3, client.list_event_handlers.size
  A.assert_equal 1, client.remove_event_handler(first) + client.remove_event_handler(second, "NewMessage")
  A.assert_equal 2, client.list_event_handlers.size
  telegram.pushed << [updates([make("updateNewMessage", "message" => user_msg(1, "x"), "pts" => 101, "pts_count" => 1)])]
  client.run_until_disconnected
  A.assert !client.connected?
end

A.test("an idle loop pings once a minute") do
  client, telegram, clock = scripted
  client.step_updates
  start = clock.now
  steps(client, 3)
  A.assert_equal 180.0, clock.now - start
  A.assert_equal 3, telegram.names.count("ping")
end

A.test("edits and deletions that only a difference brings reach their handlers (Telethon drops them)") do
  differences = 0
  client, = scripted do |request|
    case request.name
    when "updates.getDifference"
      differences += 1
      next nil unless differences == 2 # the first is the one at start, for the state only

      make("updates.difference",
           "new_messages" => [], "new_encrypted_messages" => [], "chats" => [], "users" => [],
           "other_updates" => [make("updateEditMessage", "message" => user_msg(1, "edited"), "pts" => 101, "pts_count" => 1),
                               make("updateDeleteMessages", "messages" => [2], "pts" => 102, "pts_count" => 1)],
           "state" => state(102))
    when "updates.getChannelDifference"
      make("updates.channelDifference", "final" => true, "pts" => 31, "new_messages" => [], "chats" => [], "users" => [],
                                        "other_updates" => [make("updateEditChannelMessage", "message" => channel_msg(5, "chan edit"),
                                                                                             "pts" => 31, "pts_count" => 1)])
    end
  end
  seen = []
  client.on(E::MessageEdited.new) { |event| seen << "edited #{event.id} #{event.text}" }
  client.on(E::MessageDeleted.new) { |event| seen << "deleted #{event.deleted_ids.inspect}" }
  client.step_updates
  client.catch_up
  steps(client, 4)
  client.message_box.try_set_channel_state(CHANNEL_ID, 30)
  client.message_box.try_begin_get_diff(CHANNEL_ID)
  steps(client, 2)
  A.assert_equal ["edited 1 edited", "deleted [2]", "edited 5 chan edit"], seen
  A.assert_equal 102, client.message_box.map[U::ACCOUNT].pts
  A.assert_equal 31, client.message_box.map[CHANNEL_ID].pts
end

class DroppingPollTransport
  attr_reader :closed

  def initialize(auth_key, drop_on_poll:, &answer)
    @auth_key = auth_key
    @state = Telethon::Network::State.new(auth_key)
    @drop_on_poll = drop_on_poll
    @answer = answer
    @inbox = []
    @closed = false
    @server_msg_id = (Time.now.to_i << 32) + 1
  end

  def send_packet(packet)
    msg_key = packet.byteslice(8, 16)
    aes_key, aes_iv = @state.derive(msg_key, 0)
    plain = Telethon::Crypto.ige_decrypt(packet.byteslice(24, packet.bytesize - 24), aes_key, aes_iv)
    r = TL::Reader.new(plain)
    r.long
    @state.session_id = r.bytes(8)
    msg_id = r.long
    _seq = r.int
    body = r.bytes(r.int)
    req_name = decode_request_name(body)
    return if req_name == "msgs_ack"

    resp = @answer.call(req_name)
    encoded = TL.encode(resp)
    rpc = TL::Writer.new.uint(TL::RPC_RESULT).long(msg_id).raw(encoded).to_s
    @server_msg_id += 4
    @inbox << @state.encrypt_as_server(@server_msg_id, 1, rpc)
  end

  def recv_packet
    @inbox.shift
  end

  def ready?(_timeout)
    raise Telethon::TransportError, "connection reset" if @drop_on_poll

    !@inbox.empty?
  end

  def close
    @closed = true
  end

  private

  def decode_request_name(body)
    reader = TL::Reader.new(body)
    loop do
      id = reader.uint
      if id == TL::GZIP_PACKED
        reader = TL::Reader.new(Zlib.gunzip(reader.tl_bytes))
        next
      end
      ctor = TL.schema.function_with_id(id) || TL.schema.with_id(id)
      return "?" unless ctor
      if ctor.name == "invokeWithLayer"
        reader.int # layer
        next
      end
      if ctor.name == "initConnection"
        reader.uint # flags
        reader.int  # api_id
        6.times { reader.tl_string } # device_model..lang_code
        next
      end
      return ctor.name
    end
  end
end

A.test("update loop reconnects on transport drop and catches up missed updates") do
  dir = Dir.mktmpdir
  sess = Telethon::Session.new(File.join(dir, "s"))
  key_bytes = Telethon::Crypto.sha512("updates-reconnect") * 4
  sess.auth_key = key_bytes
  sess.user_id = SELF
  auth_key = Telethon::Network::AuthKey.new(key_bytes)

  diff_calls = 0
  connects = 0
  sleeps = []
  client = Telethon::Client.new(sess, api_id: 1, api_hash: "h")
  clock = ManualClock.new
  client.clock = clock
  client.retry_sleep = ->(secs) { sleeps << secs }
  client.transport_factory = lambda do |_host, _port|
    connects += 1
    DroppingPollTransport.new(auth_key, drop_on_poll: connects == 1) do |req_name|
      case req_name
      when "updates.getState" then state(100)
      when "updates.getDifference"
        diff_calls += 1
        if diff_calls == 1
          make("updates.differenceEmpty", "date" => DATE, "seq" => 1)
        else
          make("updates.difference", "new_messages" => [user_msg(9, "missed during drop")],
                                     "new_encrypted_messages" => [], "other_updates" => [],
                                     "chats" => [], "users" => [ALICE], "state" => state(101, 2))
        end
      else raise "unscripted #{req_name}"
      end
    end
  end

  seen = []
  client.on(E::NewMessage.new) do |event|
    seen << event.text
    client.disconnect
  end
  client.run_until_disconnected
  A.assert_equal 2, connects
  A.assert_equal [1], sleeps
  A.assert_equal ["missed during drop"], seen
end
