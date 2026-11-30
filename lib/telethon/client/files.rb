# frozen_string_literal: true

require "digest"

module Telethon
  class Client
    # Telethon's client/uploads.py and the utils it uses (get_attributes, get_input_media, is_image...).
    BIG_FILE = 10 * 1024 * 1024
    ALBUM_MAX = 10
    PART_READ = 512 * 1024
    IMAGE_EXTENSION = /\A\.(png|jpe?g)/i

    # The mime type Telethon sends a file as: Python's guess from the name, else application/octet-stream.
    def self.mime_type(path)
      Mime.guess_type(path)[0] || "application/octet-stream"
    end

    # The name a file goes by: a path itself, an IO's name (or its path), an uploaded file's name.
    def self.file_name_of(file)
      return file if file.is_a?(String)
      return file["name"] if file.is_a?(TL::Object) && (file.is?("inputFile") || file.is?("inputFileBig"))
      return nil if file.is_a?(TL::Object) || file.is_a?(Message)
      return file.name if file.respond_to?(:name)
      return File.basename(file.path) if file.respond_to?(:path)

      nil
    end

    # utils._get_extension: the extension of the file's name (with its dot), else of its media.
    def self.file_extension(file)
      name = file_name_of(file)
      return Mime.splitext(name)[1] if name
      return media_extension(file) if file.is_a?(TL::Object)

      ""
    end

    # utils.is_image: an extension that starts with .png, .jpg or .jpeg.
    def self.image?(file)
      file_extension(file).match?(IMAGE_EXTENSION)
    end

    # utils.is_audio and is_video, by the extension's mime type (Telethon reads no metadata either
    # without hachoir).
    def self.audio?(file) = major_type?(file, "audio/")
    def self.video?(file) = major_type?(file, "video/")

    def self.major_type?(file, major)
      ext = file_extension(file)
      return false if ext.empty?

      (Mime.guess_type("a#{ext}")[0] || "").start_with?(major)
    end

    # utils.get_attributes: [document attributes, mime type] for a file sent as a document. The
    # attributes given replace those of their kind, in place.
    def self.get_attributes(file, attributes: nil, mime_type: nil, force_document: false, voice_note: false,
                            video_note: false, supports_streaming: false)
      name = file_name_of(file) || "unnamed"
      mime_type ||= Mime.guess_type(name)[0]
      kinds = ["documentAttributeFilename"]
      values = [TL.make("documentAttributeFilename", "file_name" => py_basename(name))]
      if !force_document && video?(file)
        kinds << "documentAttributeVideo"
        values << TL.make("documentAttributeVideo", "duration" => 0.0, "w" => 1, "h" => 1, "round_message" => video_note,
                                                    "supports_streaming" => supports_streaming)
      end
      if voice_note
        kinds << "documentAttributeAudio"
        values << TL.make("documentAttributeAudio", "duration" => 0, "voice" => true)
      end
      attributes&.each do |attr|
        at = kinds.index(attr.name)
        if at
          values[at] = attr
        else
          kinds << attr.name
          values << attr
        end
      end
      [values, mime_type || "application/octet-stream"]
    end

    # utils.get_input_media for media that already exists (sent before, or a message's): the InputMedia
    # that sends it again. Raises ArgumentError for what cannot be sent so.
    def self.input_media_of(media, ttl: nil)
      media = media.raw if media.is_a?(Message)
      raise ArgumentError, "Cannot cast #{media.class} to any kind of InputMedia." unless media.is_a?(TL::Object)

      type = TL.schema.named(media.name).result
      return media if type == "InputMedia"
      return TL.make("inputMediaPhoto", "id" => media, "ttl_seconds" => ttl) if type == "InputPhoto"
      return TL.make("inputMediaDocument", "id" => media, "ttl_seconds" => ttl) if type == "InputDocument"

      case media.name
      when "messageMediaPhoto"
        TL.make("inputMediaPhoto", "id" => input_photo(media["photo"]), "spoiler" => media["spoiler"],
                                   "ttl_seconds" => ttl || media["ttl_seconds"])
      when "photo", "photoEmpty" then TL.make("inputMediaPhoto", "id" => input_photo(media), "ttl_seconds" => ttl)
      when "messageMediaDocument"
        TL.make("inputMediaDocument", "id" => input_document(media["document"]), "spoiler" => media["spoiler"],
                                      "ttl_seconds" => ttl || media["ttl_seconds"])
      when "document", "documentEmpty"
        TL.make("inputMediaDocument", "id" => input_document(media), "ttl_seconds" => ttl)
      when "messageMediaContact"
        TL.make("inputMediaContact", "phone_number" => media["phone_number"], "first_name" => media["first_name"],
                                     "last_name" => media["last_name"], "vcard" => "")
      when "messageMediaGeo" then TL.make("inputMediaGeoPoint", "geo_point" => input_geo(media["geo"]))
      when "messageMediaDice" then TL.make("inputMediaDice", "emoticon" => media["emoticon"])
      when "messageMediaEmpty", "messageMediaUnsupported", "chatPhotoEmpty", "userProfilePhotoEmpty", "chatPhoto",
           "userProfilePhoto"
        TL.make("inputMediaEmpty")
      when "message" then input_media_of(media["media"], ttl: ttl)
      else raise ArgumentError, "Cannot cast #{media.name} to any kind of InputMedia."
      end
    end

    def self.input_photo(photo)
      return TL.make("inputPhotoEmpty") if photo.nil? || photo.is?("photoEmpty")

      TL.make("inputPhoto", "id" => photo["id"], "access_hash" => photo["access_hash"],
                            "file_reference" => photo["file_reference"])
    end

    def self.input_document(document)
      return TL.make("inputDocumentEmpty") if document.nil? || document.is?("documentEmpty")

      TL.make("inputDocument", "id" => document["id"], "access_hash" => document["access_hash"],
                               "file_reference" => document["file_reference"])
    end

    def self.input_geo(geo)
      return TL.make("inputGeoPointEmpty") if geo.nil? || geo.is?("geoPointEmpty")

      TL.make("inputGeoPoint", "lat" => geo["lat"], "long" => geo["long"], "accuracy_radius" => geo["accuracy_radius"])
    end

    # Uploads a file in parts (saveBigFilePart past 10 MB) and answers the inputFile (or inputFileBig)
    # for it. file is a path, or an IO (readpartial; name or path when it has one). part_size_kb
    # is from the size unless given (at most 512). key and iv encrypt each part with AES-IGE, as Telethon
    # does. An inputFile given is answered as it is.
    def upload_file(file, part_size_kb: nil, file_size: nil, file_name: nil, progress_callback: nil, key: nil,
                    iv: nil)
      return file if file.is_a?(TL::Object) && (file.is?("inputFile") || file.is?("inputFileBig"))

      if file.is_a?(String)
        return upload_stream(file, nil, File.basename(file), File.size(file), part_size_kb, file_name,
                             progress_callback, key, iv)
      end
      # Any other IO is read whole first (Telethon streams one it can seek in), up to file_size when
      # given, through readpartial: under Spinel, read(n) on an object of unknown class would also
      # dispatch to IO::Buffer#read, which answers an Integer (DEVELOPING.md).
      data = +"".b
      loop do
        begin
          data << file.readpartial(PART_READ)
        rescue EOFError
          break
        end
        break if file_size && data.bytesize >= file_size
      end
      upload_stream(nil, data, Client.file_name_of(file), file_size || data.bytesize, part_size_kb, file_name,
                    progress_callback, key, iv)
    end

    # Sends a file (path, http(s) URL, IO, uploaded inputFile, or media sent before) with caption in
    # parse_mode, or several as albums of ten (caption then a list, one per file). Images go as photos
    # unless force_document; other files as documents with Telethon's attributes (file name; video for
    # video names unless force_document; voice for voice_note; round for video_note), replaced by
    # attributes of the same kind. Answers the sent Message, or the Messages for a list.
    def send_file(entity, file, caption: nil, force_document: false, mime_type: nil, file_size: nil,
                  clear_draft: false, progress_callback: nil, reply_to: nil, attributes: nil, thumb: nil,
                  parse_mode: :default, formatting_entities: nil, voice_note: false, video_note: false,
                  silent: nil, background: nil, supports_streaming: false, schedule: nil, ttl: nil,
                  nosound_video: nil, send_as: nil, message_effect_id: nil)
      raise ArgumentError, "Cannot use #{file.inspect} as file" if file.nil? || (file.is_a?(Array) && file.empty?)

      caption = "" if caption.nil? || (caption.is_a?(Array) && caption.empty?)
      formatting_entities ||= []
      peer = get_input_entity(entity)
      reply_to = reply_to.id if reply_to.is_a?(Message)
      schedule = schedule.to_i if schedule.is_a?(Time)
      sender = send_as && get_input_entity(send_as)
      if file.is_a?(Array)
        return send_albums(peer, file, caption, formatting_entities, progress_callback, reply_to, parse_mode, silent,
                           schedule, supports_streaming, clear_draft, force_document, background, sender,
                           message_effect_id)
      end

      if formatting_entities.empty?
        caption, entities = parse_message_text(caption, parse_mode)
      else
        entities = formatting_entities
      end
      media = file_to_media(file, force_document, file_size, progress_callback, attributes, thumb, voice_note,
                            video_note, supports_streaming, mime_type, ttl, nosound_video)
      raise ArgumentError, "Cannot use #{file.inspect} as file" unless media

      fields = { "peer" => peer, "media" => media, "message" => caption, "entities" => entities, "silent" => silent,
                 "schedule_date" => schedule, "clear_draft" => clear_draft, "background" => background,
                 "send_as" => sender, "effect" => message_effect_id, "random_id" => random_id }
      fields["reply_to"] = TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_to) if reply_to
      request = TL.make("messages.sendMedia", fields)
      response_message(request, call(request), peer)
    end

    private

    # Uploads the file at path (read a part at a time), or data when path is nil.
    def upload_stream(io, data, name, file_size, part_size_kb, file_name, progress_callback, key, iv)
      part_size_kb = Client.appropriated_part_size(file_size) if part_size_kb.nil? || part_size_kb.zero?
      raise ArgumentError, "The part size must be less or equal to 512KB" if part_size_kb > 512

      part_size = (part_size_kb * 1024).to_i
      raise ArgumentError, "The part size must be evenly divisible by 1024" unless (part_size % 1024).zero?

      file_id = random_long
      if file_name.nil? || file_name.empty?
        file_name = name.nil? || name.empty? ? file_id.to_s : name
      end
      if Mime.splitext(file_name)[1].empty? && name
        file_name += Mime.splitext(name)[1]
      end
      big = file_size > BIG_FILE
      md5 = Digest::MD5.new
      part_count = (file_size + part_size - 1) / part_size
      pos = 0
      part_count.times do |index|
        part = if io
                 File.binread(io, part_size, pos) || "".b
               else
                 data.byteslice(pos, part_size) || "".b
               end
        if part.bytesize != part_size && index < part_count - 1
          raise ArgumentError, "read less than #{part_size} before reaching the end; either `file_size` or `read` are wrong"
        end

        pos += part.bytesize
        part = Crypto.ige_encrypt(pad_to_block(part), key, iv) if key && iv
        md5.update(part) unless big
        request = if big
                    TL.make("upload.saveBigFilePart", "file_id" => file_id, "file_part" => index,
                                                      "file_total_parts" => part_count, "bytes" => part)
                  else
                    TL.make("upload.saveFilePart", "file_id" => file_id, "file_part" => index, "bytes" => part)
                  end
        raise Error, "Failed to upload file part #{index}." unless call(request)

        progress_callback&.call(pos, file_size)
      end
      if big
        TL.make("inputFileBig", "id" => file_id, "parts" => part_count, "name" => file_name)
      else
        TL.make("inputFile", "id" => file_id, "parts" => part_count, "name" => file_name,
                             "md5_checksum" => md5.hexdigest)
      end
    end

    # AES.encrypt_ige's padding: random bytes up to a whole block.
    def pad_to_block(data)
      extra = data.bytesize % 16
      extra.zero? ? data : data + random_bytes(16 - extra)
    end

    # Telethon's _file_to_media: the InputMedia for a file, uploading it when it is one; nil when it
    # cannot be sent.
    def file_to_media(file, force_document, file_size, progress_callback, attributes, thumb, voice_note, video_note,
                      supports_streaming, mime_type, ttl, nosound_video)
      return nil if file.nil?

      is_image = Client.image?(file)
      as_image = is_image && !force_document
      uploaded = file.is_a?(TL::Object) && (file.is?("inputFile") || file.is?("inputFileBig"))
      if !file.is_a?(String) && !uploaded && (file.is_a?(TL::Object) || file.is_a?(Message) || !file.respond_to?(:readpartial))
        begin
          return Client.input_media_of(file, ttl: ttl)
        rescue ArgumentError
          return nil
        end
      end
      handle = nil
      media = nil
      if uploaded
        handle = file
      elsif !file.is_a?(String) || File.file?(file)
        handle = upload_file(file, file_size: file_size, progress_callback: progress_callback)
      elsif file.match?(%r{\Ahttps?://})
        media = if as_image
                  TL.make("inputMediaPhotoExternal", "url" => file, "ttl_seconds" => ttl)
                else
                  TL.make("inputMediaDocumentExternal", "url" => file, "ttl_seconds" => ttl)
                end
      end
      return media if media
      unless handle
        raise ArgumentError, "Failed to convert #{file} to media. Not an existing file, an HTTP URL or a valid " \
                             "bot-API-like file ID"
      end
      return TL.make("inputMediaUploadedPhoto", "file" => handle, "ttl_seconds" => ttl) if as_image

      attrs, mime = Client.get_attributes(file, attributes: attributes, mime_type: mime_type,
                                                force_document: force_document && !is_image, voice_note: voice_note,
                                                video_note: video_note, supports_streaming: supports_streaming)
      thumb_file = thumb ? upload_file(thumb, file_size: file_size) : nil
      TL.make("inputMediaUploadedDocument", "file" => handle, "mime_type" => mime, "attributes" => attrs,
                                            "thumb" => thumb_file, "force_file" => force_document && !is_image,
                                            "ttl_seconds" => ttl,
                                            "nosound_video" => mime.split("/")[0] == "video" ? nosound_video : nil)
    end

    # send_file for a list: albums of ten. progress_callback hears files done (a fraction for the one
    # uploading) out of the files left.
    def send_albums(peer, files, caption, formatting_entities, progress_callback, reply_to, parse_mode, silent,
                    schedule, supports_streaming, clear_draft, force_document, background, sender, effect)
      captions = caption.is_a?(Array) ? caption : [caption]
      entity_lists = if formatting_entities.all? { |e| e.is_a?(Array) }
                       formatting_entities
                     else
                       [formatting_entities]
                     end
      sent_count = 0
      used = nil
      if progress_callback
        used = ->(done, _total) { progress_callback.call(sent_count + done, files.size) }
      end
      sent = []
      until files.empty?
        sent.concat(send_album(peer, files[0, ALBUM_MAX], captions[0, ALBUM_MAX] || [],
                               entity_lists[0, ALBUM_MAX] || [], used, reply_to, parse_mode, silent, schedule,
                               supports_streaming, clear_draft, force_document, background, sender, effect))
        files = files[ALBUM_MAX..] || []
        captions = captions[ALBUM_MAX..] || []
        entity_lists = entity_lists[ALBUM_MAX..] || []
        sent_count += ALBUM_MAX
      end
      sent
    end

    # Telethon's _send_album: each file uploaded as media first, then one sendMultiMedia.
    def send_album(peer, files, captions, entity_lists, progress_callback, reply_to, parse_mode, silent, schedule,
                   supports_streaming, clear_draft, force_document, background, sender, effect)
      pending = []
      if entity_lists.empty?
        captions.reverse_each { |c| pending << parse_message_text(c || "", parse_mode) }
      else
        reversed_captions = captions.reverse
        reversed_lists = entity_lists.reverse
        [reversed_captions.size, reversed_lists.size].max.times do |i|
          pending << [reversed_captions[i], reversed_lists[i]]
        end
      end
      sent_count = 0
      used = nil
      if progress_callback
        used = lambda do |done, total|
          progress_callback.call(done == total ? sent_count + 1 : sent_count + (done.to_f / total), files.size)
        end
      end
      singles = []
      files.each_with_index do |file, index|
        sent_count = index
        media = file_to_media(file, force_document, nil, used, nil, nil, false, false, supports_streaming, nil, nil,
                              true)
        if media && (media.is?("inputMediaUploadedPhoto") || media.is?("inputMediaPhotoExternal"))
          uploaded = call(TL.make("messages.uploadMedia", "peer" => peer, "media" => media))
          media = Client.input_media_of(uploaded["photo"])
        elsif media && (media.is?("inputMediaUploadedDocument") || media.is?("inputMediaDocumentExternal"))
          uploaded = call(TL.make("messages.uploadMedia", "peer" => peer, "media" => media))
          media = Client.input_media_of(uploaded["document"])
        end
        text, entities = pending.empty? ? ["", nil] : pending.pop
        singles << TL.make("inputSingleMedia", "media" => media, "message" => text, "entities" => entities,
                                               "random_id" => random_id)
      end
      fields = { "peer" => peer, "multi_media" => singles, "silent" => silent, "schedule_date" => schedule,
                 "clear_draft" => clear_draft, "background" => background, "send_as" => sender, "effect" => effect }
      fields["reply_to"] = TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_to) if reply_to
      request = TL.make("messages.sendMultiMedia", fields)
      found = response_parts(request, call(request), peer)
      singles.map do |single|
        id = found[0][single["random_id"]]
        id && found[1][id]
      end
    end
  end
end
