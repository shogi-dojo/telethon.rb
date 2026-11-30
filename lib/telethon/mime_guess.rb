# frozen_string_literal: true

module Telethon
  # Python's mimetypes.guess_type and guess_extension over the tables in mime.rb, which is how Telethon
  # names and types files.
  module Mime
    # Python's posixpath.splitext: [root, ext]; leading dots of the name are not an extension.
    def self.splitext(path)
      sep = path.rindex("/") || -1
      dot = path.rindex(".")
      return [path, ""] if dot.nil? || dot < sep

      i = sep + 1
      while i < dot
        return [path[0, dot], path[dot..]] if path[i] != "."

        i += 1
      end
      [path, ""]
    end

    # [mime type or nil, encoding or nil] for a file name or URL, as mimetypes.guess_type (strict).
    def self.guess_type(name)
      path = name.to_s
      scheme = path[/\A[A-Za-z][A-Za-z0-9+\-.]*(?=:)/]
      if scheme && scheme.size > 1
        path = path[(scheme.size + 1)..]
        if scheme.downcase == "data"
          comma = path.index(",")
          return [nil, nil] unless comma

          semi = path.index(";")
          type = semi && semi < comma ? path[0, semi] : path[0, comma]
          type = "text/plain" if type.include?("=") || !type.include?("/")
          return [type, nil]
        end
        path = path.sub(%r{\A//[^/?#]*}, "")
        path = path.split(/[?#]/, 2)[0] || ""
      end
      base, ext = splitext(path)
      while (stands_for = SUFFIXES[ext.downcase])
        base, ext = splitext(base + stands_for)
      end
      encoding = ENCODINGS[ext]
      _base, ext = splitext(base) if encoding
      [TYPES[ext.downcase], encoding]
    end

    # The extension (with its dot) for a mime type, or nil: mimetypes.guess_extension.
    def self.guess_extension(mime)
      EXTENSIONS[mime.to_s.downcase]
    end
  end
end
