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

A.test("an open File uploads under its own name") do
  client, telegram = ft_client { |_r| true }
  path = File.join(Dir.mktmpdir, "open.txt")
  File.binwrite(path, "opened")
  uploaded = File.open(path, "rb") { |f| client.upload_file(f) }
  A.assert_equal ["open.txt", 1], [uploaded["name"], uploaded["parts"]]
  A.assert_equal "opened", telegram.requests[0]["bytes"]
end

# An IO that counts what has been read from it; with sized, it answers size as File and StringIO do.
class FtCountingIO
  attr_reader :taken

  def initialize(data, sized)
    @data = data
    @sized = sized
    @taken = 0
  end

  def readpartial(count)
    raise EOFError, "end of file reached" if @taken >= @data.bytesize

    part = @data.byteslice(@taken, count)
    @taken += part.bytesize
    part
  end

  def size
    @sized ? @data.bytesize : nil
  end
end

A.test("an IO uploads a part at a time: each part is read only when it is sent") do
  data = ("0123456789abcdef" * 640).b # 10240 bytes: two parts of 4 KB and one of 2 KB
  io = FtCountingIO.new(data, true)
  read_when_sent = []
  client, telegram = ft_client do |_r|
    read_when_sent << io.taken
    true
  end
  uploaded = client.upload_file(io, part_size_kb: 4)
  A.assert_equal [4096, 8192, 10_240], read_when_sent
  A.assert_equal 3, uploaded["parts"]
  A.assert_equal data, telegram.requests.map { |r| r["bytes"] }.join
end

A.test("an IO of unknown size is spooled to a temporary file, then removed") do
  data = ("spooled!" * 1000).b
  io = FtCountingIO.new(data, false)
  before = Dir.children(Dir.tmpdir).select { |n| n.start_with?("telethon-upload-") }
  client, telegram = ft_client { |_r| true }
  uploaded = client.upload_file(io, part_size_kb: 4)
  A.assert_equal 2, uploaded["parts"]
  A.assert_equal data, telegram.requests.map { |r| r["bytes"] }.join
  A.assert_equal before, Dir.children(Dir.tmpdir).select { |n| n.start_with?("telethon-upload-") }
end

A.test("upload_file(streamed: true) streams parts via saveBigFilePart with -1 until the final part") do
  data = ("0123456789abcdef" * 640).b # 10240 bytes: 4 KB + 4 KB + 2 KB
  io = FtCountingIO.new(data, false)
  before = Dir.children(Dir.tmpdir).select { |n| n.start_with?("telethon-upload-") }
  seen = []
  client, telegram = ft_client { |_r| true }
  uploaded = client.upload_file(io, part_size_kb: 4, file_name: "stream.bin", streamed: true,
                                    progress_callback: ->(sent, total) { seen << [sent, total] })
  A.assert_equal "inputFileBig", uploaded.name
  A.assert_equal 3, uploaded["parts"]
  A.assert_equal "stream.bin", uploaded["name"]
  A.assert_equal %w[upload.saveBigFilePart upload.saveBigFilePart upload.saveBigFilePart],
                 telegram.requests.map(&:name)
  A.assert_equal [0, 1, 2], telegram.requests.map { |r| r["file_part"] }
  A.assert_equal [-1, -1, 3], telegram.requests.map { |r| r["file_total_parts"] }
  A.assert_equal [uploaded["id"]], telegram.requests.map { |r| r["file_id"] }.uniq
  A.assert_equal data, telegram.requests.map { |r| r["bytes"] }.join
  A.assert_equal [[4096, nil], [8192, nil], [10_240, nil]], seen
  A.assert_equal before, Dir.children(Dir.tmpdir).select { |n| n.start_with?("telethon-upload-") }
end

A.test("upload_file(streamed: true) accepts path, binary String, and AES key/iv") do
  # Single-part path upload with default 512 KB part size.
  dir = Dir.mktmpdir
  path = File.join(dir, "clip.mp4")
  File.binwrite(path, "hello-stream".b)
  client, telegram = ft_client { |_r| true }
  uploaded = client.upload_file(path, streamed: true)
  A.assert_equal ["inputFileBig", 1, "clip.mp4"], [uploaded.name, uploaded["parts"], uploaded["name"]]
  A.assert_equal [1], telegram.requests.map { |r| r["file_total_parts"] }
  A.assert_equal "hello-stream".b, telegram.requests[0]["bytes"]

  # Binary String with AES-IGE encryption across two parts.
  key = ("k" * 32).b
  iv = ("i" * 32).b
  plain = ("a" * 1024 + "tail").b
  client2, telegram2 = ft_client { |_r| true }
  uploaded2 = client2.upload_file(plain, part_size_kb: 1, streamed: true, key: key, iv: iv)
  A.assert_equal ["inputFileBig", 2], [uploaded2.name, uploaded2["parts"]]
  A.assert_equal [-1, 2], telegram2.requests.map { |r| r["file_total_parts"] }
  p0 = Telethon::Crypto.ige_decrypt(telegram2.requests[0]["bytes"], key, iv)
  p1 = Telethon::Crypto.ige_decrypt(telegram2.requests[1]["bytes"], key, iv)
  A.assert_equal "a" * 1024, p0
  A.assert_equal "tail", p1.byteslice(0, 4)
  A.assert_equal 16, p1.bytesize
end

A.test("upload_file(streamed: true) validates empty streams, part sizes, inputs, and server refusal") do
  client, = ft_client { |_r| true }
  [
    ["".b, {}],
    [FtCountingIO.new("".b, false), {}],
    ["abc".b, { part_size_kb: 513 }],
    ["abc".b, { part_size_kb: 1.5 }],
    ["abc".b, { part_size_kb: 3 }],
    ["abc".b, { part_size_kb: -4 }],
    [123, {}]
  ].each do |input, opts|
    raised = false
    begin
      client.upload_file(input, **opts, streamed: true)
    rescue ArgumentError
      raised = true
    end
    A.assert raised, "expected ArgumentError for #{input.inspect} #{opts.inspect}"
  end

  refusing, = ft_client { |_r| false }
  refused = false
  begin
    refusing.upload_file("data".b, streamed: true)
  rescue Telethon::Error => e
    refused = e.message.include?("Failed to upload file part 0.")
  end
  A.assert refused, "expected Telethon::Error when server refuses part"
end

# A file on a CDN, as https://core.telegram.org/cdn serves it: 200,000 bytes in two hashed parts.
CDN_PART = 131_072
CDN_KEY = ("K" * 32).b
CDN_IV = ("I" * 16).b
CDN_DATA = Array.new(200_000) { |i| (i * 31) % 256 }.pack("C*")

def cdn_hash(offset, data = CDN_DATA)
  part = data.byteslice(offset, CDN_PART)
  ft_make("fileHash", "offset" => offset, "limit" => part.bytesize, "hash" => Telethon::Crypto.sha256(part))
end

def cdn_encrypted(offset, limit)
  counter = CDN_IV.byteslice(0, 12) + [offset / 16].pack("N")
  Telethon::Crypto::Ctr.new(CDN_KEY, counter).update(CDN_DATA.byteslice(offset, limit) || "".b)
end

def cdn_client(hashes: [cdn_hash(0)], reupload: false, tampered: false)
  client, home = ft_client do |r|
    case r.name
    when "upload.getFile"
      ft_make("upload.fileCdnRedirect", "dc_id" => 203, "file_token" => "tok".b, "encryption_key" => CDN_KEY,
                                        "encryption_iv" => CDN_IV, "file_hashes" => hashes)
    when "upload.getCdnFileHashes" then r["offset"] == CDN_PART ? [cdn_hash(CDN_PART)] : []
    when "upload.reuploadCdnFile" then [cdn_hash(0)]
    end
  end
  asked = [reupload]
  cdn = FtTelegram.new do |r|
    if asked[0]
      asked[0] = false
      next ft_make("upload.cdnFileReuploadNeeded", "request_token" => "rt".b)
    end
    bytes = cdn_encrypted(r["offset"], r["limit"])
    bytes = "x".b + bytes.byteslice(1, bytes.bytesize - 1) if tampered && r["offset"] == CDN_PART
    ft_make("upload.cdnFile", "bytes" => bytes)
  end
  client.use_cdn_sender(cdn, 203)
  [client, home, cdn]
end

CDN_LOCATION = TL.make("inputDocumentFileLocation", "id" => 1, "access_hash" => 2, "file_reference" => "r".b,
                                                    "thumb_size" => "")

A.test("a CDN download decrypts each part and checks it against the file's hashes") do
  client, home, cdn = cdn_client
  A.assert_equal CDN_DATA, client.download_file(CDN_LOCATION, file_size: CDN_DATA.bytesize)
  A.assert_equal %w[upload.getFile upload.getCdnFileHashes], home.requests.map(&:name)
  A.assert_equal [[0, CDN_PART], [CDN_PART, CDN_PART]], cdn.requests.map { |r| [r["offset"], r["limit"]] }
  A.assert_equal ["tok".b], cdn.requests.map { |r| r["file_token"] }.uniq
end

A.test("a CDN without the file has it reuploaded, then serves it") do
  client, home, cdn = cdn_client(hashes: [], reupload: true)
  A.assert_equal CDN_DATA, client.download_file(CDN_LOCATION, file_size: CDN_DATA.bytesize)
  A.assert_equal %w[upload.getFile upload.reuploadCdnFile upload.getCdnFileHashes], home.requests.map(&:name)
  A.assert_equal "rt".b, home.requests[1]["request_token"]
  A.assert_equal 3, cdn.requests.size
end

A.test("a CDN part that does not match its hash fails the download") do
  client, = cdn_client(tampered: true)
  begin
    client.download_file(CDN_LOCATION, file_size: CDN_DATA.bytesize)
    raise "expected a tampered file"
  rescue Telethon::Error => e
    A.assert_equal "the CDN file was tampered with at offset 131072", e.message
  end
end

A.test("CDN downloads go in whole hashed parts, and bots get none") do
  client, = cdn_client
  begin
    client.iter_download(CDN_LOCATION, offset: 4096, request_size: 4096, limit: 1)
    raise "expected no hash"
  rescue Telethon::Error => e
    A.assert e.message.start_with?("Telegram gave no hash for the CDN file at offset 4096"), e.message
  end
  bot, = cdn_client
  bot.session.bot = true
  begin
    bot.download_file(CDN_LOCATION)
    raise "expected the bot refusal"
  rescue Telethon::Error => e
    A.assert e.message.start_with?("FileCdnRedirect but"), e.message
  end
end

A.test("both upload paths share the part size checks and the upload name fallback") do
  A.assert_equal 512 * 1024, Telethon::Client.upload_part_size(512)
  A.assert_equal 3 * 1024, Telethon::Client.upload_part_size(3)
  [513, 1.5, 0, -4].each do |kb|
    raised = false
    begin
      Telethon::Client.upload_part_size(kb)
    rescue ArgumentError
      raised = true
    end
    A.assert raised, "expected ArgumentError for part_size_kb #{kb}"
  end

  A.assert_equal "given.txt", Telethon::Client.upload_name("given.txt", "own.bin", 7)
  A.assert_equal "own.bin", Telethon::Client.upload_name(nil, "own.bin", 7)
  A.assert_equal "own.bin", Telethon::Client.upload_name("", "own.bin", 7)
  A.assert_equal "7", Telethon::Client.upload_name(nil, nil, 7)
  A.assert_equal "7", Telethon::Client.upload_name(nil, "", 7)

  # The normal path refuses a bad part size too, not only the streamed one
  client, = ft_client { |_r| true }
  raised = false
  begin
    client.upload_file(FtCountingIO.new("abc".b, false), file_size: 3, part_size_kb: -4)
  rescue ArgumentError
    raised = true
  end
  A.assert raised, "expected ArgumentError for a negative part size on the normal path"
end
