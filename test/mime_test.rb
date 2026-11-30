# Python's mimetypes, as Telethon has it (its own types added), against the port's Mime. The answers
# are what CPython 3.15 printed for these names with Telethon imported (tools/oracle/mime_table.py
# copies the tables; this checks the lookup rules: suffixes, encodings, case, URLs, leading dots).
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"

A = Telethon::Assertions unless defined?(A)

MIME_CASES = [
  ["a.jpg", "image/jpeg", nil, ".jpg"],
  ["A.JPG", "image/jpeg", nil, ".jpg"],
  ["x.tar.gz", "application/x-tar", "gzip", ".tar"],
  ["x.tgz", "application/x-tar", "gzip", ".tar"],
  ["x.TGZ", "application/x-tar", "gzip", ".tar"],
  ["x.gz", nil, "gzip", nil],
  ["x.Z", nil, "compress", nil],
  ["x.svgz", "image/svg+xml", "gzip", ".svg"],
  [".bashrc", nil, nil, nil],
  ["..a.mp4", "video/mp4", nil, ".mp4"],
  ["a.", nil, nil, nil],
  ["dir.d/file", nil, nil, nil],
  ["song.MP3", "audio/mpeg", nil, ".mp3"],
  ["v.mkv", "video/x-matroska", nil, ".mkv"],
  ["s.tgs", "application/x-tgsticker", nil, ".tgs"],
  ["a.m4a", "audio/m4a", nil, ".m4a"],
  ["data:image/png;base64,xx", "image/png", nil, ".png"],
  ["data:foo,bar", "text/plain", nil, ".txt"],
  ["http://h/p/a.ogg?x=1\#y", "audio/ogg", nil, ".ogg"],
  ["ftp://h/a.flac", "audio/flac", nil, ".flac"],
  ["c:/x.mp4", "video/mp4", nil, ".mp4"],
  ["file.unknownext", nil, nil, nil],
  ["noext", nil, nil, nil],
  ["a.tar.bz2", "application/x-tar", "bzip2", ".tar"],
  ["a.webp", "image/webp", nil, ".webp"],
  ["a.avi", "video/avi", nil, ".avi"],
  ["a.ogg", "audio/ogg", nil, ".ogg"],
  ["a.oga", "audio/ogg", nil, ".ogg"],
].freeze

MIME_CASES.each do |name, type, encoding, ext|
  A.test("mime type of #{name} as Python's") do
    A.assert_equal [type, encoding], Telethon::Mime.guess_type(name)
    A.assert_equal ext, Telethon::Mime.guess_extension(type || "x/y")
  end
end

A.test("splitext as Python's posixpath") do
  A.assert_equal ["a", ".b"], Telethon::Mime.splitext("a.b")
  A.assert_equal [".a", ""], Telethon::Mime.splitext(".a")
  A.assert_equal ["d.x/f", ""], Telethon::Mime.splitext("d.x/f")
  A.assert_equal ["a", "."], Telethon::Mime.splitext("a.")
end

A.test("an unknown file is application/octet-stream to send") do
  A.assert_equal "application/octet-stream", Telethon::Client.mime_type("x.unknownext")
  A.assert_equal "audio/m4a", Telethon::Client.mime_type("a.M4A")
end
