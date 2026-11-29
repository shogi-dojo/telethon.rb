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
  rescue Telethon::RPCError => e
    error = e
  end
  A.assert !error.nil?, "expected an RPCError"
  A.assert_equal 420, error.code
  A.assert_equal "FLOOD_WAIT", error.name
  A.assert_equal 7, error.value
  A.assert error.flood_wait?
end
