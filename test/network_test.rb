# The sender against a scripted server: a fake transport that answers each packet the way Telegram
# does, so the salt, resend, container, gzip and error paths run with no network.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
NET = Telethon::Network

# Plays the server for one session: answers what the client sends from a script of steps.
class FakeServer
  attr_reader :requests

  def initialize(state)
    @state = state
    @inbox = []
    @requests = []
    @server_msg_id = (Time.now.to_i << 32) + 1
  end

  def send_packet(packet)
    msg_id, _seq, body = decrypt_from_client(packet)
    id = body.unpack1("L<")
    ctor = TL.schema.function_with_id(id) || TL.schema.with_id(id)
    name = ctor ? ctor.name : "?"
    @requests << name
    @inbox.concat(yield_answers(name, msg_id, body)) unless name == "msgs_ack"
  end

  def recv_packet
    raise Telethon::TransportError, "the script ran out" if @inbox.empty?

    @inbox.shift
  end

  def ready?(_timeout)
    !@inbox.empty?
  end

  private

  def next_id
    @server_msg_id += 4
  end

  def packet(body, seq = 1)
    @state.encrypt_as_server(next_id, seq, body)
  end

  def rpc_result(req_msg_id, inner)
    TL::Writer.new.uint(TL::RPC_RESULT).long(req_msg_id).raw(inner).to_s
  end

  def yield_answers(name, msg_id, _body)
    case @requests.count(name)
    when 1
      # First try: a container with new_session_created and bad_server_salt, as a fresh session gets.
      created = TL.encode(TL.make("new_session_created", "first_msg_id" => msg_id, "unique_id" => 1, "server_salt" => 9))
      bad = TL.encode(TL.make("bad_server_salt", "bad_msg_id" => msg_id, "bad_msg_seqno" => 1, "error_code" => 48,
                                                 "new_server_salt" => 77))
      w = TL::Writer.new.uint(TL::MSG_CONTAINER).int(2)
      [created, bad].each { |m| w.long(next_id).int(1).int(m.bytesize).raw(m) }
      [packet(w.to_s, 0)]
    else
      case name
      when "help.getNearestDc"
        answer = TL.encode(TL.make("nearestDc", "country" => "UA", "this_dc" => 2, "nearest_dc" => 2))
        packed = TL::Writer.new.uint(TL::GZIP_PACKED).tl_bytes(Zlib.gzip(answer)).to_s
        [packet(rpc_result(msg_id, packed))]
      when "messages.receivedQueue"
        ids = TL::Writer.new.uint(TL::VECTOR_ID).int(2).long(1).long(2).to_s
        [packet(TL.encode(TL.make("updatesTooLong"))), packet(rpc_result(msg_id, ids))]
      else
        error = TL.encode(TL.make("rpc_error", "error_code" => 420, "error_message" => "FLOOD_WAIT_7"))
        [packet(rpc_result(msg_id, error))]
      end
    end
  end

  def decrypt_from_client(packet)
    key = @state.auth_key
    msg_key = packet.byteslice(8, 16)
    aes_key, aes_iv = @state.derive(msg_key, 0)
    plain = Telethon::Crypto.ige_decrypt(packet.byteslice(24, packet.bytesize - 24), aes_key, aes_iv)
    raise "client msg_key mismatch" unless Telethon::Crypto.sha256(key.key.byteslice(88, 32) + plain).byteslice(8, 16) == msg_key

    r = TL::Reader.new(plain)
    r.long
    r.bytes(8)
    msg_id = r.long
    seq = r.int
    [msg_id, seq, r.bytes(r.int)]
  end
end

def session
  state = NET::State.new(NET::AuthKey.new(Telethon::Crypto.sha512("k") * 4))
  server = FakeServer.new(state)
  [NET::Sender.new(server, state), server, state]
end

A.test("resends after bad_server_salt and reads a gzip-packed result") do
  sender, server, state = session
  result = sender.call(TL.make("help.getNearestDc"))
  A.assert_equal "UA", result["country"]
  A.assert_equal 77, state.salt
  A.assert_equal ["help.getNearestDc", "msgs_ack", "help.getNearestDc"], server.requests
end

A.test("typed vector results, and updates kept aside") do
  sender, = session
  A.assert_equal [1, 2], sender.call(TL.make("messages.receivedQueue", "max_qts" => 0))
  A.assert_equal ["updatesTooLong"], sender.poll(0).map(&:name)
end

A.test("rpc_error raises with its name and value") do
  sender, = session
  error = nil
  begin
    sender.call(TL.make("help.getConfig"))
  rescue Telethon::FloodWaitError => e
    error = e
  end
  A.assert !error.nil?, "expected a FloodWaitError"
  A.assert error.is_a?(Telethon::FloodError)
  A.assert error.is_a?(Telethon::RPCError)
  A.assert_equal 420, error.code
  A.assert_equal "FLOOD_WAIT", error.name
  A.assert_equal 7, error.value
  A.assert_equal 7, error.seconds
  A.assert error.flood_wait?

  # Verify captured attributes and base-class dispatch.
  mig = Telethon::RPCError.from_rpc(303, "USER_MIGRATE_4", "auth.sendCode")
  A.assert mig.is_a?(Telethon::UserMigrateError)
  A.assert mig.is_a?(Telethon::InvalidDCError)
  A.assert_equal 4, mig.new_dc
  A.assert mig.migrate?

  part = Telethon::RPCError.from_rpc(400, "FILE_PART_3_MISSING", "upload.saveFilePart")
  A.assert part.is_a?(Telethon::FilePartMissingError)
  A.assert_equal 3, part.which

  email = Telethon::RPCError.from_rpc(400, "EMAIL_UNCONFIRMED_6", "account.updatePasswordSettings")
  A.assert email.is_a?(Telethon::EmailUnconfirmedError)
  A.assert_equal 6, email.code_length

  bio = Telethon::RPCError.from_rpc(400, "ABOUT_TOO_LONG", "account.updateProfile")
  A.assert bio.is_a?(Telethon::BadRequestError)
  A.assert_equal "The provided bio is too long", bio.description
end

# A fake transport for Client reconnect tests: decrypts packets with the client's auth key,
# records the session_id and close calls, and either drops mid-call or answers help.getNearestDc.
class ReconnectTransport
  attr_reader :closed, :session_ids, :auth_key_ids

  def initialize(auth_key, error_to_raise = nil)
    @auth_key = auth_key
    @state = NET::State.new(auth_key)
    @error = error_to_raise
    @inbox = []
    @closed = false
    @session_ids = []
    @auth_key_ids = []
    @server_msg_id = (Time.now.to_i << 32) + 1
  end

  def send_packet(packet)
    @auth_key_ids << packet.byteslice(0, 8)
    msg_key = packet.byteslice(8, 16)
    aes_key, aes_iv = @state.derive(msg_key, 0)
    plain = Telethon::Crypto.ige_decrypt(packet.byteslice(24, packet.bytesize - 24), aes_key, aes_iv)
    r = TL::Reader.new(plain)
    r.long # salt
    sid = r.bytes(8)
    @session_ids << sid
    @state.session_id = sid
    msg_id = r.long
    _seq = r.int
    _body = r.bytes(r.int)
    return if @error

    answer = TL.encode(TL.make("nearestDc", "country" => "UA", "this_dc" => 2, "nearest_dc" => 2))
    rpc = TL::Writer.new.uint(TL::RPC_RESULT).long(msg_id).raw(answer).to_s
    @server_msg_id += 4
    @inbox << @state.encrypt_as_server(@server_msg_id, 1, rpc)
  end

  def recv_packet
    raise @error if @error
    raise Telethon::TransportError, "empty" if @inbox.empty?

    @inbox.shift
  end

  def ready?(_timeout)
    !@inbox.empty?
  end

  def close
    @closed = true
  end
end

require "tmpdir"

A.test("client auto-reconnects with same auth key, fresh session, and exponential backoff") do
  dir = Dir.mktmpdir
  sess = Telethon::Session.new(File.join(dir, "s"))
  key_bytes = Telethon::Crypto.sha512("reconnect-key") * 4
  sess.auth_key = key_bytes
  auth_key = NET::AuthKey.new(key_bytes)

  transports = []
  errors = [Telethon::TransportError.new("socket dropped"), EOFError.new("eof"), nil]
  sleeps = []

  client = Telethon::Client.new(sess, api_id: 1, api_hash: "h")
  client.retry_sleep = ->(secs) { sleeps << secs }
  client.transport_factory = lambda do |_host, _port|
    t = ReconnectTransport.new(auth_key, errors[transports.size])
    transports << t
    t
  end

  result = client.call(TL.make("help.getNearestDc"))
  A.assert_equal "UA", result["country"]
  A.assert_equal 3, transports.size
  A.assert_equal [1, 2], sleeps
  A.assert transports[0].closed && transports[1].closed && !transports[2].closed
  # Same auth key id on every attempt, distinct fresh session_id on each reconnect.
  A.assert_equal [auth_key.id, auth_key.id, auth_key.id], transports.map { |t| t.auth_key_ids[0] }
  sids = transports.map { |t| t.session_ids[0] }
  A.assert_equal 3, sids.uniq.size
  client.disconnect
end

A.test("client gives up with TransportError after 5 retries, and respects auto_reconnect: false") do
  dir = Dir.mktmpdir
  sess = Telethon::Session.new(File.join(dir, "s"))
  key_bytes = Telethon::Crypto.sha512("fail-key") * 4
  sess.auth_key = key_bytes
  auth_key = NET::AuthKey.new(key_bytes)

  opened = 0
  sleeps = []
  client = Telethon::Client.new(sess, api_id: 1, api_hash: "h")
  client.retry_sleep = ->(secs) { sleeps << secs }
  client.transport_factory = lambda do |_host, _port|
    opened += 1
    ReconnectTransport.new(auth_key, Telethon::TransportError.new("dead"))
  end

  err = nil
  begin
    client.call(TL.make("help.getNearestDc"))
  rescue Telethon::TransportError => e
    err = e
  end
  A.assert !err.nil?, "expected TransportError"
  A.assert err.message.include?("5 reconnects"), err.message
  A.assert_equal 6, opened # 1 initial + 5 retries
  A.assert_equal [1, 2, 4, 8, 16], sleeps

  # With auto_reconnect: false, fails immediately with no retry.
  opened2 = 0
  sleeps2 = []
  client2 = Telethon::Client.new(sess, api_id: 1, api_hash: "h", auto_reconnect: false)
  client2.retry_sleep = ->(secs) { sleeps2 << secs }
  client2.transport_factory = lambda do |_host, _port|
    opened2 += 1
    ReconnectTransport.new(auth_key, Telethon::TransportError.new("dead"))
  end
  err2 = nil
  begin
    client2.call(TL.make("help.getNearestDc"))
  rescue Telethon::TransportError => e
    err2 = e
  end
  A.assert !err2.nil?, "expected TransportError"
  A.assert_equal 1, opened2
  A.assert_equal [], sleeps2
end

A.test("transport seam separates socket stream, obfuscation, and intermediate codec") do
  s1, s2 = UNIXSocket.pair
  t = NET::Transport.new("local", 443).attach_socket(s1)
  header = s2.read(64)
  A.assert_equal 64, header.bytesize
  rev = header.byteslice(8, 48).unpack("C*").reverse.pack("C*")
  srv_dec = Telethon::Crypto::Ctr.new(header.byteslice(8, 32), header.byteslice(40, 16))
  srv_enc = Telethon::Crypto::Ctr.new(rev.byteslice(0, 32), rev.byteslice(32, 16))
  srv_dec.update(header) # advance past 64-byte header

  t.send_packet("ping1234".b)
  wire = srv_dec.update(s2.read(12))
  A.assert_equal 8, wire.byteslice(0, 4).unpack1("l<")
  A.assert_equal "ping1234".b, wire.byteslice(4, 8)

  s2.write(srv_enc.update([4].pack("l<") + "pong".b))
  A.assert t.ready?(1.0)
  A.assert_equal "pong".b, t.recv_packet
  t.close
  s2.close
end
