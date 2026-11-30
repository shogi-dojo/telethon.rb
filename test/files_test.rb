# The file methods' own rules, against a scripted Telegram: what the oracle (files_parity_test.rb)
# does not reach, such as writing owner-only, into the current directory or an IO, and AES-IGE parts.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)

FT_DATE = 1_795_953_600

def ft_make(name, fields = {}) = TL.make(name, fields)

# Answers every upload.getFile from a block given the request; records the requests.
class FtTelegram
  attr_reader :requests

  def initialize(&answer)
    @answer = answer
    @requests = []
  end

  def call(request)
    @requests << request
    @answer.call(request)
  end

  def transport
    self
  end

  def close; end
end

# An IO the downloads write to: write and pos are all they use.
class FtSink
  attr_reader :data

  def initialize
    @data = +"".b
  end

  def write(bytes)
    @data << bytes
    bytes.bytesize
  end

  def pos
    @data.bytesize
  end
end

def ft_client(&answer)
  session = Telethon::Session.new(File.join(Dir.mktmpdir, "s"))
  session.user_id = 1
  session.set_dc(2, "149.154.167.51", 443)
  client = Telethon::Client.new(session, api_id: 1, api_hash: "h")
  telegram = FtTelegram.new(&answer)
  client.use_sender(telegram)
  [client, telegram]
end

def ft_part(bytes) = ft_make("upload.file", "type" => ft_make("storage.filePartial"), "mtime" => 0, "bytes" => bytes)

def ft_document(name, size)
  ft_make("document", "id" => 1, "access_hash" => 2, "file_reference" => "r".b, "date" => FT_DATE,
                      "mime_type" => "text/plain", "size" => size, "dc_id" => 2,
                      "attributes" => [ft_make("documentAttributeFilename", "file_name" => name)])
end

A.test("a download is written owner-only, and the directories made for it too") do
  client, = ft_client { |_r| ft_part("hello".b) }
  dir = Dir.mktmpdir
  path = client.download_media(ft_document("a.txt", 5), File.join(dir, "new", "deeper", "a.txt"))
  A.assert_equal File.join(dir, "new", "deeper", "a.txt"), path
  A.assert_equal "hello", File.binread(path)
  A.assert_equal 0o600, File.stat(path).mode & 0o777
  A.assert_equal 0o700, File.stat(File.join(dir, "new")).mode & 0o777
  A.assert_equal ["a.txt"], Dir.children(File.join(dir, "new", "deeper"))
end

A.test("without a file, a download goes into the current directory") do
  client, = ft_client { |_r| ft_part("here".b) }
  dir = Dir.mktmpdir
  path = Dir.chdir(dir) { client.download_media(ft_document("here.txt", 4)) }
  A.assert_equal "here.txt", path
  A.assert_equal "here", File.binread(File.join(dir, "here.txt"))
end

A.test("an IO gets the bytes, and progress follows its position") do
  client, = ft_client { |r| ft_part(r["offset"].zero? ? ("a" * 4096).b : "bc".b) }
  sink = FtSink.new
  seen = []
  location = ft_make("inputDocumentFileLocation", "id" => 1, "access_hash" => 2, "file_reference" => "r".b,
                                                  "thumb_size" => "")
  answer = client.download_file(location, sink, part_size_kb: 4, file_size: 4098,
                                                progress_callback: ->(done, total) { seen << [done, total] })
  A.assert_equal nil, answer
  A.assert_equal 4098, sink.data.bytesize
  A.assert_equal [[4096, 4098], [4098, 4098]], seen
end

A.test("key and iv decrypt each part with AES-IGE, as Telethon does") do
  key = ("k" * 32).b
  iv = ("i" * 32).b
  plain = ("secret-16-bytes!" * 2).b
  client, = ft_client { |_r| ft_part(Telethon::Crypto.ige_encrypt(plain, key, iv)) }
  location = ft_make("inputDocumentFileLocation", "id" => 1, "access_hash" => 2, "file_reference" => "r".b,
                                                  "thumb_size" => "")
  A.assert_equal plain, client.download_file(location, key: key, iv: iv)
end

A.test("a failed download leaves no file behind") do
  client, = ft_client { |r| raise Telethon::RPCError.new(400, "FILE_ID_INVALID", r.name) }
  dir = Dir.mktmpdir
  begin
    client.download_media(ft_document("gone.txt", 4), dir)
    raise "expected an RPCError"
  rescue Telethon::RPCError => e
    A.assert_equal "FILE_ID_INVALID", e.name
  end
  A.assert_equal [], Dir.children(dir)
end

A.test("message.download_media downloads through its client") do
  client, telegram = ft_client { |_r| ft_part("msg".b) }
  raw = ft_make("message", "id" => 3, "peer_id" => ft_make("peerUser", "user_id" => 1), "date" => FT_DATE,
                           "message" => "", "media" => ft_make("messageMediaDocument", "document" => ft_document("m.txt", 3)))
  A.assert_equal "msg", Telethon::Message.new(raw, client).download_media(:bytes)
  A.assert_equal ["upload.getFile"], telegram.requests.map(&:name)
end

A.test("an open File uploads under its own name, read whole") do
  client, telegram = ft_client { |_r| true }
  path = File.join(Dir.mktmpdir, "open.txt")
  File.binwrite(path, "opened")
  uploaded = File.open(path, "rb") { |f| client.upload_file(f) }
  A.assert_equal ["open.txt", 1], [uploaded["name"], uploaded["parts"]]
  A.assert_equal "opened", telegram.requests[0]["bytes"]
end
