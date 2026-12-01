# Peak memory on a big file: `rake bench:memory` runs this under CRuby and compiled by Spinel, inside
# /usr/bin/time, once per mode. The real Sender encodes, gzips and encrypts every part; a server in
# this process answers without decrypting them (it reads the request's msg_id from the shared state),
# so what grows with the file is the client's.
#
#   membench path MB      upload_file(path)
#   membench io MB        upload_file(File) with file_size
#   membench download MB  download_file into a sink that keeps nothing
require_relative "../lib/telethon"
require "tmpdir"

PART = 512 * 1024

# The session state, remembering the last msg_id the client drew: the server answers that one.
class BenchState < Telethon::Network::State
  def next_msg_id
    id = super
    @seen = id
    id
  end

  def seen
    @seen
  end
end

# Plays Telegram for uploads (boolTrue) and downloads (upload.file parts of PART bytes).
class BenchServer
  def initialize(state, total, block)
    @state = state
    @left = total
    @block = block
    @inbox = []
    @server_msg_id = (Time.now.to_i << 32) + 1
    @download = false
    @true_bytes = Telethon::TL.encode(Telethon::TL.make("boolTrue"))
  end

  def download!
    @download = true
  end

  # Every packet is a request: the server sends content-unrelated (even) seq_nos, so no acks come.
  def send_packet(_packet)
    body = @download ? next_part : @true_bytes
    result = Telethon::TL::Writer.new.uint(Telethon::TL::RPC_RESULT).long(@state.seen).raw(body).to_s
    @server_msg_id += 4
    @inbox << @state.encrypt_as_server(@server_msg_id, 0, result)
  end

  def recv_packet
    raise Telethon::TransportError, "nothing to answer" if @inbox.empty?

    @inbox.shift
  end

  def ready?(_timeout)
    !@inbox.empty?
  end

  def close; end

  private

  def next_part
    size = @left < PART ? @left : PART
    @left -= size
    bytes = size == PART ? @block : @block.byteslice(0, size)
    Telethon::TL.encode(Telethon::TL.make("upload.file", "type" => Telethon::TL.make("storage.filePartial"),
                                                         "mtime" => 0, "bytes" => bytes))
  end
end

# A download target that keeps only its position.
class NullSink
  def initialize
    @pos = 0
  end

  def write(bytes)
    @pos += bytes.bytesize
    bytes.bytesize
  end

  def pos
    @pos
  end
end

mode = ARGV[0] || "path"
megabytes = (ARGV[1] || "64").to_i
total = megabytes * 1024 * 1024
dir = Dir.mktmpdir
block = Telethon::Crypto.random_bytes(PART)

session = Telethon::Session.new(File.join(dir, "s"))
session.user_id = 1
session.set_dc(2, "149.154.167.51", 443)
client = Telethon::Client.new(session, api_id: 1, api_hash: "h")
state = BenchState.new(Telethon::Network::AuthKey.new(Telethon::Crypto.sha512("k") * 4))
server = BenchServer.new(state, total, block)
client.use_sender(Telethon::Network::Sender.new(server, state))

started = Time.now.to_f
if mode == "download"
  server.download!
  location = Telethon::TL.make("inputDocumentFileLocation", "id" => 1, "access_hash" => 2,
                                                            "file_reference" => "r".b, "thumb_size" => "")
  sink = NullSink.new
  client.download_file(location, sink, part_size_kb: 512, file_size: total)
  done = sink.pos
else
  # The file: the random part again and again, so every part is incompressible, as real media is.
  path = File.join(dir, "big.bin")
  File.open(path, "wb") do |f|
    (total / PART).times { f.write(block) }
  end
  uploaded = if mode == "io"
               File.open(path, "rb") { |f| client.upload_file(f, file_size: total, part_size_kb: 512) }
             else
               client.upload_file(path, part_size_kb: 512)
             end
  done = uploaded["parts"] * PART
  File.delete(path)
end
File.delete(File.join(dir, "s", "session.json")) if File.exist?(File.join(dir, "s", "session.json"))
puts "membench #{mode} #{megabytes} MB: #{done / (1024 * 1024)} MB in #{(Time.now.to_f - started).round(1)} s"
