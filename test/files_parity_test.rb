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

# Telegram, as the oracle scripted it: each request takes the next answer.
class FilesSender
  def initialize(answers, log, tag)
    @answers = answers
    @log = log
    @tag = tag
  end

  def call(request)
    @log << "#{@tag} #{TL.encode(request).unpack1('H*')}"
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
  if value.is_a?(Array) && value[0] == "tl"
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
  when "download_profile_photo"
    client.download_profile_photo(args[0], args[1], download_big: kw.key?("download_big") ? kw["download_big"] : true)
  else raise "unknown method #{method}"
  end
end

def fd_bytes(data) = "bytes #{data.bytesize} #{Digest::SHA256.hexdigest(data)}"

def fd_describe(value, bytes, dir)
  return ["None"] if value.nil?
  return value.flat_map { |v| fd_describe(v, bytes, dir) } if value.is_a?(Array)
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
  when IndexError then "raised IndexError"
  else raise error
  end
end

# Where the port answers apart from Telethon (DEVELOPING.md): an empty file downloads as nothing
# (Telethon divides by zero), a failed download leaves no file behind (Telethon leaves it empty), and
# Python's TypeError and ValueError are ArgumentErrors.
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
