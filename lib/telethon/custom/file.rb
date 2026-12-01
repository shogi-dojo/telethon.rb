# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/file.py: a message's photo or document with its attributes by name. What the
  # media does not have is nil. The TL photo or document is in media.
  class FileInfo
    attr_reader :media

    def initialize(media)
      @media = media
    end

    # The Bot API-style file_id for this photo or document (Telethon's File.id).
    def id
      Utils.pack_bot_file_id(@media)
    end

    def photo?
      @media.is?("photo")
    end

    def document?
      @media.is?("document")
    end

    # The documentAttributeFilename's name.
    def name
      from_attr(%w[documentAttributeFilename], "file_name")
    end

    # The extension for the mime type, else the name's (with its dot), else nil.
    def ext
      mime = mime_type
      known = mime && Mime.guess_extension(mime)
      return known if known

      ext = File.extname(name || "")
      ext.empty? ? nil : ext
    end

    def mime_type
      return "image/jpeg" if photo?

      @media["mime_type"] if document?
    end

    # In pixels, for a photo (its largest size) or a picture or video.
    def width
      return photo_max("w") if photo?

      from_attr(%w[documentAttributeImageSize documentAttributeVideo], "w")
    end

    def height
      return photo_max("h") if photo?

      from_attr(%w[documentAttributeImageSize documentAttributeVideo], "h")
    end

    # In seconds, for audio or video.
    def duration
      from_attr(%w[documentAttributeAudio documentAttributeVideo], "duration")
    end

    def title
      from_attr(%w[documentAttributeAudio], "title")
    end

    def performer
      from_attr(%w[documentAttributeAudio], "performer")
    end

    # A sticker's emoji.
    def emoji
      from_attr(%w[documentAttributeSticker], "alt")
    end

    def sticker_set
      from_attr(%w[documentAttributeSticker], "stickerset")
    end

    # In bytes: a document's size, or a photo's heaviest size.
    def size
      if photo?
        best = nil
        @media["sizes"].each do |s|
          n = FileInfo.photo_size_bytes(s)
          best = n if n && n.positive? && (best.nil? || n > best)
        end
        return best
      end
      @media["size"] if document?
    end

    # Telethon's utils._photo_size_byte_count.
    def self.photo_size_bytes(size)
      case size.name
      when "photoSize" then size["size"]
      when "photoStrippedSize"
        bytes = size["bytes"]
        bytes.bytesize < 3 || bytes.getbyte(0) != 1 ? bytes.bytesize : bytes.bytesize + 622
      when "photoCachedSize" then size["bytes"].bytesize
      when "photoSizeProgressive" then size["sizes"].max
      end
    end

    def to_s
      "#<Telethon::FileInfo #{mime_type} #{name.inspect} #{size.inspect}>"
    end

    def inspect
      to_s
    end

    private

    def photo_max(field)
      best = 0
      @media["sizes"].each do |s|
        v = s.key?(field) ? s[field] : 0
        best = v if v > best
      end
      best
    end

    def from_attr(names, field)
      return nil unless document?

      @media["attributes"].each do |attr|
        return attr.key?(field) ? attr[field] : nil if names.include?(attr.name)
      end
      nil
    end
  end
end
