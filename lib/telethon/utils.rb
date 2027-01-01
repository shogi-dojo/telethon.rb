# frozen_string_literal: true

module Telethon
  # Telethon's utils.py helpers: Bot API file IDs (base64url + zero-byte RLE + version bytes).
  module Utils
    module_function

    def encode_telegram_base64(bytes)
      return nil unless bytes.is_a?(String)

      [bytes].pack("m0").tr("+/", "-_").delete("=")
    end

    def decode_telegram_base64(str)
      return nil unless str.is_a?(String) && !str.empty?
      return nil unless str.match?(/\A[A-Za-z0-9_-]+=*\z/)

      padded = str.tr("-_", "+/")
      rem = padded.bytesize % 4
      padded += "=" * (4 - rem) unless rem.zero?
      padded.unpack1("m0")
    rescue ArgumentError
      nil
    end

    # Zero-byte run-length encoding (through unpack/pack C*, never Integer#chr: see DEVELOPING.md).
    def rle_encode(bytes)
      out = []
      count = 0
      bytes.unpack("C*").each do |cur|
        if cur.zero?
          count += 1
        else
          if count.positive?
            out << 0
            out << count
            count = 0
          end
          out << cur
        end
      end
      if count.positive?
        out << 0
        out << count
      end
      out.pack("C*")
    end

    def rle_decode(bytes)
      return nil if bytes.nil? || bytes.empty?

      out = []
      prev_zero = false
      bytes.unpack("C*").each do |cur|
        if prev_zero
          cur.times { out << 0 }
          prev_zero = false
        elsif cur.zero?
          prev_zero = true
        else
          out << cur
        end
      end
      out << 0 if prev_zero
      out.pack("C*")
    end

    # Resolves a Bot API-style file_id string into a TL Document or Photo, or nil if invalid.
    def resolve_bot_file_id(file_id)
      decoded = decode_telegram_base64(file_id)
      data = rle_decode(decoded)
      return nil if data.nil? || data.bytesize < 2

      version = data.getbyte(data.bytesize - 1)
      payload = data.byteslice(0, data.bytesize - 1)
      return nil unless version == 2 || version == 4

      if (version == 2 && payload.bytesize == 24) || (version == 4 && payload.bytesize == 25)
        file_type, dc_id, media_id, access_hash = payload.byteslice(0, 24).unpack("l<l<q<q<")
        return nil unless dc_id >= 1 && dc_id <= 5

        attrs = []
        case file_type
        when 3, 9
          attrs << TL.make("documentAttributeAudio", "duration" => 0, "voice" => file_type == 3)
        when 4, 13
          attrs << TL.make("documentAttributeVideo", "duration" => 0, "w" => 0, "h" => 0,
            "round_message" => file_type == 13)
        when 8
          attrs << TL.make("documentAttributeSticker", "alt" => "", "stickerset" => TL.make("inputStickerSetEmpty"))
        when 10
          attrs << TL.make("documentAttributeAnimated")
        end

        TL.make("document", "id" => media_id, "access_hash" => access_hash, "date" => 0,
          "mime_type" => "", "size" => 0, "dc_id" => dc_id,
          "attributes" => attrs, "file_reference" => "".b)
      elsif (version == 2 && payload.bytesize == 44) || (version == 4 && (payload.bytesize == 49 || payload.bytesize == 77))
        if payload.bytesize == 77
          _file_type, dc_id = payload.byteslice(0, 8).unpack("l<l<")
          media_id, access_hash = payload.byteslice(36, 16).unpack("q<q<")
        else
          _file_type, dc_id, media_id, access_hash = payload.byteslice(0, 24).unpack("l<l<q<q<")
        end
        return nil unless dc_id >= 1 && dc_id <= 5

        size_type = media_id != 0 || access_hash != 0 ? "s" : "x"
        TL.make("photo", "id" => media_id, "access_hash" => access_hash, "file_reference" => "".b,
          "date" => 0, "dc_id" => dc_id,
          "sizes" => [TL.make("photoSize", "type" => size_type, "w" => 0, "h" => 0, "size" => 0)])
      end
    end

    # Packs a TL Document, Photo (or MessageMediaDocument/MessageMediaPhoto/FileInfo) into a
    # Bot API file_id string, or nil if unsupported.
    def pack_bot_file_id(file)
      file = file.media if file.is_a?(FileInfo)
      return nil unless file.is_a?(TL::Object)

      file = file["document"] if file.is?("messageMediaDocument")
      file = file["photo"] if file.is?("messageMediaPhoto")
      return nil unless file.is_a?(TL::Object)

      if file.is?("document")
        file_type = 5
        (file["attributes"] || []).each do |attr|
          case attr.name
          when "documentAttributeAudio"
            file_type = attr["voice"] ? 3 : 9
            break
          when "documentAttributeVideo"
            file_type = attr["round_message"] ? 13 : 4
            break
          when "documentAttributeSticker"
            file_type = 8
            break
          when "documentAttributeAnimated"
            file_type = 10
            break
          end
        end
        packed = [file_type, file["dc_id"], file["id"], file["access_hash"], 2].pack("l<l<q<q<c")
        encode_telegram_base64(rle_encode(packed))
      elsif file.is?("photo")
        sizes = file["sizes"] || []
        size = sizes.reverse.find { |s| s.is?("photoSize") || s.is?("photoCachedSize") }
        return nil unless size

        # Modern layers dropped photoSize.location (volume_id/local_id); default to 0 when absent.
        loc = size["location"]
        vol_id = loc ? loc["volume_id"].to_i : 0
        loc_id = loc ? loc["local_id"].to_i : 0
        packed = [2, file["dc_id"], file["id"], file["access_hash"], vol_id, 0, loc_id, 2].pack("l<l<q<q<q<q<l<c")
        encode_telegram_base64(rle_encode(packed))
      end
    end

    # Returns the documentAttributeCustomEmoji TL object for a document, or nil.
    def custom_emoji_attribute(document)
      return nil unless document.is_a?(TL::Object)

      document = document["document"] if document.is?("messageMediaDocument")
      return nil unless document.is_a?(TL::Object) && document.is?("document")

      (document["attributes"] || []).each do |attr|
        return attr if attr.is?("documentAttributeCustomEmoji")
      end
      nil
    end

    # Returns the fallback emoji string (alt) for a custom emoji or sticker document, or "".
    def custom_emoji_alt(document)
      attr = custom_emoji_attribute(document)
      return attr["alt"] || "" if attr

      return "" unless document.is_a?(TL::Object)

      document = document["document"] if document.is?("messageMediaDocument")
      return "" unless document.is_a?(TL::Object) && document.is?("document")

      (document["attributes"] || []).each do |item|
        return item["alt"] || "" if item.is?("documentAttributeSticker")
      end
      ""
    end

    # Builds an HTML <tg-emoji> tag for use with parse_mode: "html" / `tg send --parse-mode html`.
    def custom_emoji_tag(document_id, alt = "⭐")
      fallback = alt.nil? || alt.empty? ? "⭐" : alt.to_s
      escaped = fallback.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
      "<tg-emoji emoji-id=\"#{document_id.to_i}\">#{escaped}</tg-emoji>"
    end

    # Strips emoji presentation variation selector (U+FE0F) so "🀄" and "🀄️" compare equal.
    def normalize_emoji(str) = str.to_s.delete("\uFE0F")
  end
end
