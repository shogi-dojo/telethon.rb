# The file methods against Telethon's: test/fixtures/telethon_files.rb holds, for each case, the call
# (method, arguments, keywords), the answers Telegram gave (scripted in tools/oracle/telethon_files.py,
# `rake oracle`), the requests Telethon sent for them and to which data center, and what it answered,
# wrote and reported as progress. The port gets the same call and answers and must do the same.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require_relative "fixtures/telethon_files"
require "tmpdir"
require "digest"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
FDF = TelethonFiles

def fd_unhex(text) = TL.decode([text].pack("H*"))

# A request as the log holds it: hex, or its sha256 and length when long (as the oracle logs it).
def fd_logged(tag, data)
  return "#{tag} sha256:#{Digest::SHA256.hexdigest(data)} len:#{data.bytesize}" if data.bytesize > 2048

  "#{tag} #{data.unpack1('H*')}"
end

# os.urandom as the oracle fixed it: 0, 1, 2... modulo 256, from the start of each case.
def fd_random_stream
  n = [0]
  lambda do |count|
    bytes = []
    count.times { |i| bytes << ((n[0] + i) % 256) }
    n[0] += count
    bytes.pack("C*")
  end
end

# Python's bytes and BytesIO: what upload_file reads (readpartial, as IO and StringIO have it), with a name when the oracle gave one.
class FdSource
  attr_reader :name

  def initialize(data, name)
    @data = data
    @name = name
    @pos = 0
  end

  def readpartial(count)
    raise EOFError, "end of file reached" if @pos >= @data.bytesize

    part = @data.byteslice(@pos, count)
    @pos += part.bytesize
    part
  end

  def size
    @data.bytesize
  end
end

# Telegram, as the oracle scripted it: each request takes the next answer.
class FilesSender
  def initialize(answers, log, tag)
    @answers = answers
    @log = log
    @tag = tag
  end

  def call(request)
    @log << fd_logged(@tag, TL.encode(request))
    raise Telethon::Error, "no answer left for #{request.name}" if @answers.empty?

    answer = @answers.shift
    return answer if answer == true || answer == false

    if answer.is_a?(Array)
      raise Telethon::RPCError.new(answer[1], answer[2], request.name) if answer[0] == "error"

      return answer[1..].map { |h| fd_unhex(h) }
    end
    fd_unhex(answer)
  end

  def transport
    self
  end

  def close; end
end

def fd_argument(value, client, dir, progress)
  marker = value.is_a?(Array) && value[0].is_a?(String) ? value[0] : nil
  if value.is_a?(Array) && marker.nil?
    value.map { |v| fd_argument(v, client, dir, progress) }
  elsif marker == "file"
    path = File.join(dir, value[1])
    File.binwrite(path, [value[2]].pack("H*"))
    path
  elsif marker == "fill"
    path = File.join(dir, value[1])
    File.binwrite(path, [value[3]].pack("C") * value[2])
    path
  elsif marker == "io"
    FdSource.new([value[2]].pack("H*"), value[1])
  elsif marker == "bytes"
    [value[1]].pack("H*")
  elsif value.is_a?(Array) && value[0] == "tl"
    fd_unhex(value[1])
  elsif value.is_a?(Array) && value[0] == "msg"
    entities = {}
    value[2].each do |hexed|
      entity = fd_unhex(hexed)
      entities[Telethon::Client.peer_id(entity)] = entity
    end
    Telethon::Message.new(fd_unhex(value[1]), client, entities)
  elsif value == "DIR"
    dir
  elsif value.is_a?(String) && value.start_with?("DIR/")
    File.join(dir, value[4..])
  elsif value == "BYTES"
    :bytes
  elsif value == "PROGRESS"
    ->(done, total) { progress << "progress #{done}/#{total.nil? ? 'None' : total}" }
  else
    value
  end
end

def fd_call(client, method, args, kw)
  case method
  when "download_media"
    client.download_media(args[0], args[1], thumb: kw["thumb"], progress_callback: kw["progress_callback"])
  when "download_file"
    client.download_file(args[0], args[1], part_size_kb: kw["part_size_kb"], file_size: kw["file_size"],
                                           progress_callback: kw["progress_callback"], dc_id: kw["dc_id"])
  when "iter_download"
    client.iter_download(args[0], offset: kw["offset"] || 0, stride: kw["stride"], limit: kw["limit"],
                                  chunk_size: kw["chunk_size"],
                                  request_size: kw["request_size"] || Telethon::Client::MAX_CHUNK_SIZE)
  when "upload_file"
    client.upload_file(args[0], part_size_kb: kw["part_size_kb"], file_size: kw["file_size"], file_name: kw["file_name"],
                                progress_callback: kw["progress_callback"], key: kw["key"], iv: kw["iv"],
                                streamed: kw["streamed"] || false)
  when "send_file"
    client.send_file(args[0], args[1], caption: kw["caption"], force_document: kw["force_document"] || false,
                                       mime_type: kw["mime_type"], file_size: kw["file_size"],
                                       clear_draft: kw["clear_draft"] || false, progress_callback: kw["progress_callback"],
                                       reply_to: kw["reply_to"], attributes: kw["attributes"], thumb: kw["thumb"],
                                       parse_mode: kw.key?("parse_mode") ? kw["parse_mode"] : :default,
                                       formatting_entities: kw["formatting_entities"],
                                       voice_note: kw["voice_note"] || false, video_note: kw["video_note"] || false,
                                       silent: kw["silent"], background: kw["background"],
                                       supports_streaming: kw["supports_streaming"] || false, schedule: kw["schedule"],
                                       ttl: kw["ttl"], nosound_video: kw["nosound_video"])
  when "download_profile_photo"
    client.download_profile_photo(args[0], args[1], download_big: kw.key?("download_big") ? kw["download_big"] : true)
  else raise "unknown method #{method}"
  end
end

def fd_bytes(data) = "bytes #{data.bytesize} #{Digest::SHA256.hexdigest(data)}"

def fd_class(name)
  last = name.split(".")[-1]
  last[0].upcase + last[1..]
end

def fd_describe(value, bytes, dir)
  return ["None"] if value.nil?
  return value.flat_map { |v| fd_describe(v, bytes, dir) } if value.is_a?(Array)
  if value.is_a?(Telethon::Message)
    media = value.media
    return ["message id=#{value.id} text=#{value.raw_text} media=#{media ? fd_class(media.name) : 'None'}"]
  end
  return ["tl #{TL.encode(value).unpack1('H*')}"] if value.is_a?(TL::Object)
  return [fd_bytes(value)] if bytes

  data = File.binread(value)
  ["path #{value.delete_prefix("#{dir}/")} #{data.bytesize} #{Digest::SHA256.hexdigest(data)}"]
end

def fd_listing(dir, base = dir, out = [])
  Dir.children(dir).each do |name|
    path = File.join(dir, name)
    if File.directory?(path)
      fd_listing(path, base, out)
    else
      data = File.binread(path)
      out << "file #{path.delete_prefix("#{base}/")} #{data.bytesize} #{Digest::SHA256.hexdigest(data)}"
    end
  end
  out.sort
end

# What the port raises for what Telethon raised: Python's TypeError and ValueError are ArgumentErrors.
def fd_raised(error)
  case error
  when Telethon::RPCError then "raised #{error.message_text}"
  when ArgumentError then "raised ArgumentError"
  when Telethon::Error then "raised RuntimeError"
  when IndexError then "raised IndexError"
  else raise error
  end
end

# Where the port answers apart from Telethon (DEVELOPING.md): an empty file downloads as nothing
# (Telethon divides by zero), a failed download leaves no file behind (Telethon leaves it empty), and
# Python's TypeError and ValueError are ArgumentErrors, and its RuntimeError a Telethon::Error.
def fd_as_port_gives(name, lines)
  return [] if name == "iter download empty"

  lines.map { |l| l.sub(/\Araised (TypeError|ValueError)\z/, "raised ArgumentError") }
       .reject { |l| name == "profile photo user invalid" && l.start_with?("file ") }
end

FDF::CALLS.each do |name, method, args, kw, answers, requests, want|
  A.test("file call like Telethon's: #{name}") do
    session = Telethon::Session.new(File.join(Dir.mktmpdir, "s"))
    session.user_id = FDF::SELF_ID
    session.bot = false
    session.set_dc(FDF::HOME_DC, "149.154.167.51", 443)
    client = Telethon::Client.new(session, api_id: 1, api_hash: "h")
    client.download_sleep = ->(_seconds) {}
    client.random_source = fd_random_stream
    log = []
    queue = answers.dup
    client.use_sender(FilesSender.new(queue, log, "home"))
    client.use_sender(FilesSender.new(queue, log, "dc4"), 4)
    dir = Dir.mktmpdir
    progress = []
    call_args = args.map { |a| fd_argument(a, client, dir, progress) }
    call_kw = {}
    kw.each { |k, v| call_kw[k] = fd_argument(v, client, dir, progress) }
    bytes = args[1] == "BYTES" || (method == "download_file" && args[1].nil?) || method == "iter_download"
    got = begin
      results = []
      (kw["repeat"] || 1).times { results << fd_call(client, method, call_args, call_kw) }
      fd_describe(results.size == 1 ? results[0] : results, bytes, dir)
    rescue StandardError => e
      [fd_raised(e)]
    end
    got = got + progress + fd_listing(dir)
    A.assert_equal requests, log
    A.assert_equal [], queue
    A.assert_equal fd_as_port_gives(name, want), got
  end
end

FDF::STRIPPED.each do |stripped, jpg|
  A.test("stripped photo to JPEG like Telethon's: #{stripped}") do
    A.assert_equal jpg, Telethon::Client.stripped_photo_to_jpg([stripped].pack("H*")).unpack1("H*")
  end
end

FDF::CDN_KEYS.each do |pem, fingerprint, computed|
  A.test("a CDN key's fingerprint from its PEM, as Telethon's: #{fingerprint}") do
    A.assert_equal fingerprint, computed
    key = Telethon::Crypto::RSA.parse_pem(pem)
    A.assert_equal fingerprint, key[0]
    A.assert_equal Telethon::Crypto::RSA.key_for(fingerprint, use_old: true)[1], key[1]
    A.assert_equal 65_537, key[2]
  end
end

FDF::CDN_CTR.each do |key, iv, offset, plain, cipher|
  A.test("a CDN part decrypts with AES-256-CTR at its offset, as pyaes: #{offset}") do
    counter = [iv].pack("H*").byteslice(0, 12) + [offset / 16].pack("N")
    got = Telethon::Crypto::Ctr.new([key].pack("H*"), counter).update([cipher].pack("H*"))
    A.assert_equal plain, got.unpack1("H*")
  end
end
