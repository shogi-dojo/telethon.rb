# frozen_string_literal: true

require "digest"

module Telethon
  class Client
    PART_SIZE = 512 * 1024
    BIG_FILE = 10 * 1024 * 1024
    DOWNLOAD_CHUNK = 512 * 1024
    ALBUM_MAX = 10
    IMAGE = /\.(png|jpe?g)\z/i
    MIME = {
      "pdf" => "application/pdf", "txt" => "text/plain", "md" => "text/markdown", "csv" => "text/csv",
      "json" => "application/json", "html" => "text/html", "xml" => "application/xml",
      "zip" => "application/zip", "gz" => "application/gzip", "tar" => "application/x-tar",
      "png" => "image/png", "jpg" => "image/jpeg", "jpeg" => "image/jpeg", "gif" => "image/gif",
      "webp" => "image/webp", "svg" => "image/svg+xml", "mp4" => "video/mp4", "mov" => "video/quicktime",
      "webm" => "video/webm", "mp3" => "audio/mpeg", "ogg" => "audio/ogg", "m4a" => "audio/mp4",
      "wav" => "audio/x-wav", "doc" => "application/msword",
      "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
      "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      "pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation"
    }.freeze
    EXTENSION = { "image/jpeg" => ".jpg", "image/png" => ".png", "image/gif" => ".gif", "image/webp" => ".webp",
                  "video/mp4" => ".mp4", "audio/mpeg" => ".mp3", "audio/ogg" => ".oga", "application/pdf" => ".pdf",
                  "text/plain" => ".txt", "application/zip" => ".zip", "application/x-tgsticker" => ".tgs",
                  "video/quicktime" => ".mov", "video/webm" => ".webm" }.freeze

    def self.mime_type(path)
      MIME.fetch(File.extname(path).delete_prefix(".").downcase, "application/octet-stream")
    end

    # Uploads a file in parts (saveBigFilePart past 10 MB) and answers the inputFile for it.
    def upload_file(path)
      size = File.size(path)
      big = size > BIG_FILE
      file_id = random_long
      parts = [(size + PART_SIZE - 1) / PART_SIZE, 1].max
      md5 = Digest::MD5.new unless big
      File.open(path, "rb") do |file|
        parts.times do |part|
          chunk = file.read(PART_SIZE) || "".b
          md5&.update(chunk)
          request = if big
                      TL.make("upload.saveBigFilePart", "file_id" => file_id, "file_part" => part,
                                                        "file_total_parts" => parts, "bytes" => chunk)
                    else
                      TL.make("upload.saveFilePart", "file_id" => file_id, "file_part" => part, "bytes" => chunk)
                    end
          raise Error, "Telegram refused part #{part} of #{path}" unless call(request) == true
        end
      end
      name = File.basename(path)
      if big
        TL.make("inputFileBig", "id" => file_id, "parts" => parts, "name" => name)
      else
        TL.make("inputFile", "id" => file_id, "parts" => parts, "name" => name, "md5_checksum" => md5.hexdigest)
      end
    end

    # Sends files as one message (an album past one file; ten per album, as Telegram allows), the caption
    # on the first, in parse_mode as send_message reads text. Images go as photos unless force_document.
    # Answers the sent Messages.
    def send_file(entity, paths, caption: "", reply_to: nil, force_document: false, parse_mode: :default)
      peer = input_peer_for(entity)
      list = paths.is_a?(Array) ? paths : [paths]
      reply = reply_to && TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_to)
      text, entities = parse_message_text(caption.to_s, parse_mode)
      if list.size == 1
        fields = { "peer" => peer, "media" => uploaded_media(list[0], force_document), "message" => text,
                   "random_id" => random_long, "entities" => entities }
        fields["reply_to"] = reply if reply
        request = TL.make("messages.sendMedia", fields)
        return [response_message(request, call(request), peer)]
      end

      sent = []
      start = 0
      while start < list.size
        singles = []
        list[start, ALBUM_MAX].each do |path|
          uploaded = call(TL.make("messages.uploadMedia", "peer" => peer, "media" => uploaded_media(path, force_document)))
          first = start.zero? && singles.empty?
          singles << TL.make("inputSingleMedia", "media" => stored_media(uploaded), "random_id" => random_long,
                                                "message" => first ? text : "", "entities" => first ? entities : [])
        end
        start += ALBUM_MAX
        fields = { "peer" => peer, "multi_media" => singles }
        fields["reply_to"] = reply if reply
        request = TL.make("messages.sendMultiMedia", fields)
        result = call(request)
        found = response_parts(request, result, peer)
        singles.each do |single|
          id = found[0][single["random_id"]]
          sent << (id && found[1][id])
        end
      end
      sent
    end

    # Saves a message's photo or document into directory (owner-only) and answers the path, or nil for
    # media that is not a file. Names it as Telethon does: the file's own name, else kind_date.ext,
    # with " (1)" and on added rather than overwriting.
    def download_media(message, directory)
      media = message["media"]
      return nil unless media

      plan = download_plan(media, message["date"])
      return nil unless plan

      location, dc_id, kind, extension, names, date, inline = plan
      path = proper_filename(directory, kind, extension, date, names)
      PrivateFiles.write(path, inline || fetch_file(location, dc_id))
      path
    end

    private

    def uploaded_media(path, force_document)
      file = upload_file(path)
      return TL.make("inputMediaUploadedPhoto", "file" => file) if !force_document && path.match?(IMAGE)

      TL.make("inputMediaUploadedDocument", "file" => file, "mime_type" => Client.mime_type(path),
                                            "force_file" => force_document,
                                            "attributes" => [TL.make("documentAttributeFilename",
                                                                     "file_name" => File.basename(path))])
    end

    def stored_media(uploaded)
      if uploaded.is?("messageMediaPhoto")
        photo = uploaded["photo"]
        TL.make("inputMediaPhoto", "id" => TL.make("inputPhoto", "id" => photo["id"], "access_hash" => photo["access_hash"],
                                                                 "file_reference" => photo["file_reference"]))
      else
        doc = uploaded["document"]
        TL.make("inputMediaDocument", "id" => TL.make("inputDocument", "id" => doc["id"], "access_hash" => doc["access_hash"],
                                                                       "file_reference" => doc["file_reference"]))
      end
    end

    # [location, dc_id, kind, extension, possible names, date, inline bytes or nil] for downloadable media.
    def download_plan(media, date)
      # As Telethon: a link preview downloads its page's document, else its photo.
      if media.is?("messageMediaWebPage") && media["webpage"]&.is?("webPage")
        page = media["webpage"]
        if page["document"]
          media = TL.make("messageMediaDocument", "document" => page["document"])
        elsif page["photo"]
          media = TL.make("messageMediaPhoto", "photo" => page["photo"])
        end
      end
      if media.is?("messageMediaPhoto") && media["photo"]&.is?("photo")
        photo = media["photo"]
        size = photo["sizes"].max_by { |s| photo_size_bytes(s) }
        return nil unless size

        inline = %w[photoCachedSize photoStrippedSize].include?(size.name) ? size["bytes"] : nil
        location = TL.make("inputPhotoFileLocation", "id" => photo["id"], "access_hash" => photo["access_hash"],
                                                     "file_reference" => photo["file_reference"], "thumb_size" => size["type"])
        return [location, photo["dc_id"], "photo", ".jpg", [], date, inline]
      end
      return nil unless media.is?("messageMediaDocument") && media["document"]&.is?("document")

      doc = media["document"]
      kind, names = kind_and_names(doc["attributes"])
      location = TL.make("inputDocumentFileLocation", "id" => doc["id"], "access_hash" => doc["access_hash"],
                                                      "file_reference" => doc["file_reference"], "thumb_size" => "")
      [location, doc["dc_id"], kind, EXTENSION.fetch(doc["mime_type"], ""), names, date, nil]
    end

    def photo_size_bytes(size)
      case size.name
      when "photoSize" then size["size"]
      when "photoSizeProgressive" then size["sizes"].max
      when "photoCachedSize", "photoStrippedSize" then size["bytes"].bytesize
      else 0
      end
    end

    # Telethon's _get_kind_and_names.
    def kind_and_names(attributes)
      kind = "document"
      names = []
      attributes.each do |attr|
        case attr.name
        when "documentAttributeFilename" then names.unshift(attr["file_name"])
        when "documentAttributeAudio"
          kind = attr["voice"] ? "voice" : "audio"
          names << "#{attr['performer']} - #{attr['title']}" if attr["performer"] && attr["title"]
          names << attr["performer"] if attr["performer"]
          names << attr["title"] if attr["title"]
        when "documentAttributeVideo" then kind = "video"
        when "documentAttributeSticker" then kind = "sticker"
        when "documentAttributeAnimated" then kind = "animation"
        end
      end
      [kind, names]
    end

    # Telethon's _get_proper_filename for a directory: never a path outside it, never an overwrite.
    def proper_filename(directory, kind, extension, date, names)
      name = names.map { |n| File.basename(n.to_s) }.find { |n| !n.empty? && n != "." && n != ".." }
      unless name
        t = Time.at(date || Time.now.to_i).utc
        name = format("%s_%04d-%02d-%02d_%02d-%02d-%02d", kind, t.year, t.month, t.day, t.hour, t.min, t.sec)
      end
      ext = File.extname(name)
      base = ext.empty? ? name : name[0, name.size - ext.size]
      ext = extension if ext.empty?
      path = File.join(directory, base + ext)
      i = 1
      while File.exist?(path)
        path = File.join(directory, "#{base} (#{i})#{ext}")
        i += 1
      end
      path
    end

    # The file's bytes, from the data center that stores it.
    def fetch_file(location, dc_id)
      out = +"".b
      offset = 0
      loop do
        request = TL.make("upload.getFile", "location" => location, "offset" => offset, "limit" => DOWNLOAD_CHUNK)
        part = begin
          call_on(dc_id, request)
        rescue RPCError => e
          raise unless e.name == "FILE_MIGRATE"

          dc_id = e.value
          call_on(dc_id, request)
        end
        raise Error, "the file is on a CDN, which this client does not support" unless part.is?("upload.file")

        bytes = part["bytes"]
        out << bytes
        break if bytes.bytesize < DOWNLOAD_CHUNK

        offset += DOWNLOAD_CHUNK
      end
      out
    end
  end
end
