# frozen_string_literal: true

require "digest"
require "tmpdir"

module Telethon
  class Client
    # Telethon's client/uploads.py and the utils it uses (get_attributes, get_input_media, is_image...).
    BIG_FILE = 10 * 1024 * 1024
    ALBUM_MAX = 10
    PART_READ = 512 * 1024
    # A big upload or download collects garbage every so many bytes. Each part is copied a few times on
    # its way (TL, gzip, AES, framing), and neither CRuby's GC nor Spinel's counts those strings' bytes
    # soon enough to keep a 2 GB transfer near its live size (`rake bench:memory`).
    COLLECT_EVERY = 32 * 1024 * 1024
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

    # utils.is_video, by the extension's mime type (Telethon reads no metadata either without hachoir;
    # is_audio only decides whether to read it).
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
    # does. With streamed: true, uploads without knowing the size up front via saveBigFilePart
    # (file_total_parts: -1 until the last part) and answers inputFileBig. An inputFile given is answered as it is.
    def upload_file(file, part_size_kb: nil, file_size: nil, file_name: nil, use_cache: nil,
                    progress_callback: nil, key: nil, iv: nil, streamed: false)
      _ = use_cache
      return file if file.is_a?(TL::Object) && (file.is?("inputFile") || file.is?("inputFileBig"))
      return upload_streamed(file, part_size_kb, file_name, progress_callback, key, iv) if streamed

      if file.is_a?(String)
        return upload_stream(PathParts.new(file), File.basename(file), File.size(file), part_size_kb, file_name,
                             progress_callback, key, iv)
      end
      # Any other IO is read a part at a time, so a big file never sits in memory whole. Its size is
      # file_size, else what is left of it (size less pos); one of unknown size (a pipe) is spooled to
      # an owner-only temporary file first, since Telegram needs the part count up front.
      size = file_size || Client.io_left(file)
      name = Client.file_name_of(file)
      return upload_spooled(file, name, part_size_kb, file_name, progress_callback, key, iv) if size.nil?

      upload_stream(IOParts.new(file), name, size, part_size_kb, file_name, progress_callback, key, iv)
    end

    # Adds bytes to the count moved since the last collection; collects and answers 0 past COLLECT_EVERY.
    def self.collect_every(moved)
      return moved if moved < COLLECT_EVERY

      GC.start
      0
    end

    # An upload's part size in bytes from part_size_kb, which Telegram takes as a positive multiple of
    # 1 KB up to 512 KB. Both upload paths check this; a streamed one also needs it to divide 512 KB.
    def self.upload_part_size(part_size_kb)
      raise ArgumentError, "The part size must be less or equal to 512KB" if part_size_kb > 512

      part_size = (part_size_kb * 1024).to_i
      raise ArgumentError, "The part size must be evenly divisible by 1024" if part_size <= 0 || !(part_size % 1024).zero?

      part_size
    end

    # The name an upload goes by: file_name when given, else the source's own name, else the file id.
    def self.upload_name(file_name, name, file_id)
      return file_name unless file_name.nil? || file_name.empty?

      name.nil? || name.empty? ? file_id.to_s : name
    end

    # The bytes left in an IO that knows its size (File, StringIO), or nil.
    def self.io_left(io)
      return nil unless io.respond_to?(:size)

      size = io.size
      return nil unless size.is_a?(Integer)

      io.respond_to?(:pos) ? size - io.pos : size
    end

    # The parts of a file on disk, read at their offset.
    class PathParts
      def initialize(path)
        @path = path
      end

      def part(size, pos)
        File.binread(@path, size, pos) || "".b
      end
    end

    # The parts of a binary String, sliced at their offset.
    class BytesParts
      def initialize(bytes)
        @bytes = bytes
      end

      def part(size, pos)
        @bytes.byteslice(pos, size) || "".b
      end
    end

    # The parts of an IO, read in order through readpartial: under Spinel, read(n) on an object of
    # unknown class would also dispatch to IO::Buffer#read, which answers an Integer (DEVELOPING.md).
    class IOParts
      def initialize(io)
        @io = io
      end

      def part(size, _pos)
        part = +"".b
        while part.bytesize < size
          begin
            part << @io.readpartial(size - part.bytesize)
          rescue EOFError
            break
          end
        end
        part
      end
    end

    # Sends a file (path, http(s) URL, IO, uploaded inputFile, or media sent before) with caption in
    # parse_mode, or several as albums of ten (caption then a list, one per file). Images go as photos
    # unless force_document; other files as documents with Telethon's attributes (file name; video for
    # video names unless force_document; voice for voice_note; round for video_note), replaced by
    # attributes of the same kind. Answers the sent Message, or the Messages for a list.
    def send_file(entity, file, caption: nil, force_document: false, mime_type: nil, file_size: nil,
                  clear_draft: false, progress_callback: nil, reply_to: nil, attributes: nil, thumb: nil,
                  allow_cache: true, parse_mode: :default, formatting_entities: nil, voice_note: false,
                  video_note: false, buttons: nil, silent: nil, background: nil, supports_streaming: false,
                  schedule: nil, comment_to: nil, ttl: nil, nosound_video: nil, send_as: nil,
                  message_effect_id: nil)
      _ = allow_cache
      raise ArgumentError, "Cannot use #{file.inspect} as file" if file.nil? || (file.is_a?(Array) && file.empty?)

      caption = "" if caption.nil? || (caption.is_a?(Array) && caption.empty?)
      formatting_entities ||= []
      peer = get_input_entity(entity)
      reply_to = reply_to.id if reply_to.is_a?(Message)
      if comment_to
        peer, reply_to = get_comment_data(peer, comment_to)
      end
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
                 "send_as" => sender, "effect" => message_effect_id, "random_id" => random_id,
                 "reply_markup" => build_reply_markup(buttons) }
      fields["reply_to"] = TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_to) if reply_to
      request = TL.make("messages.sendMedia", fields)
      response_message(request, call(request), peer)
    end

    private

    # Uploads an unknown-size stream in parts via upload.saveBigFilePart with one-part lookahead
    # (file_total_parts: -1 until the final part) and answers inputFileBig.
    def upload_streamed(file, part_size_kb, file_name, progress_callback, key, iv)
      if file.is_a?(String)
        if file.encoding == Encoding::BINARY
          source = BytesParts.new(file)
          name = nil
        else
          source = PathParts.new(file)
          name = File.basename(file)
        end
      elsif file.respond_to?(:readpartial)
        source = IOParts.new(file)
        name = Client.file_name_of(file)
      else
        raise ArgumentError, "For streamed: true, file must be a path, binary String, or a readable IO"
      end

      part_size = Client.upload_part_size(part_size_kb.nil? || part_size_kb.zero? ? 512 : part_size_kb)
      raise ArgumentError, "The part size must evenly divide 512KB" unless ((512 * 1024) % part_size).zero?

      file_id = random_long
      file_name = Client.upload_name(file_name, name, file_id)

      pos = 0
      part = source.part(part_size, pos)
      raise ArgumentError, "Cannot upload an empty stream" if part.empty?

      pos += part.bytesize
      part_index = 0
      sent_size = 0
      moved = 0
      cb = progress_callback.is_a?(Proc) ? progress_callback : nil

      loop do
        next_part = source.part(part_size, pos)
        pos += next_part.bytesize
        is_last = next_part.empty?

        upload_part = key && iv ? Crypto.ige_encrypt(pad_to_block(part), key, iv) : part
        total_parts = is_last ? part_index + 1 : -1
        request = TL.make("upload.saveBigFilePart", "file_id" => file_id, "file_part" => part_index,
                                                    "file_total_parts" => total_parts, "bytes" => upload_part)
        raise Error, "Failed to upload file part #{part_index}." unless call(request)

        sent_size += part.bytesize
        moved = Client.collect_every(moved + part.bytesize)
        cb.call(sent_size, nil) if cb

        break if is_last

        part = next_part
        part_index += 1
      end

      TL.make("inputFileBig", "id" => file_id, "parts" => part_index + 1, "name" => file_name)
    end

    # Copies an IO of unknown size to an owner-only temporary file, uploads that, and removes it.
    def upload_spooled(io, name, part_size_kb, file_name, progress_callback, key, iv)
      spool = File.join(Dir.tmpdir, "telethon-upload-#{Crypto.random_bytes(8).unpack1('H*')}")
      PrivateFiles.stream(spool) do |f|
        loop do
          begin
            f.write(io.readpartial(PART_READ))
          rescue EOFError
            break
          end
        end
      end
      upload_stream(PathParts.new(spool), name, File.size(spool), part_size_kb, file_name, progress_callback, key, iv)
    ensure
      File.delete(spool) if spool && File.exist?(spool)
    end

    # Uploads what source gives, a part at a time: only the part being sent is in memory.
    def upload_stream(source, name, file_size, part_size_kb, file_name, progress_callback, key, iv)
      part_kb = part_size_kb.nil? || part_size_kb.zero? ? Client.appropriated_part_size(file_size) : part_size_kb
      part_size = Client.upload_part_size(part_kb)

      file_id = random_long
      file_name = Client.upload_name(file_name, name, file_id)
      if Mime.splitext(file_name)[1].empty? && name
        file_name += Mime.splitext(name)[1]
      end
      big = file_size > BIG_FILE
      md5 = Digest::MD5.new
      part_count = (file_size + part_size - 1) / part_size
      pos = 0
      moved = 0
      part_count.times do |index|
        part = source.part(part_size, pos)
        moved = Client.collect_every(moved + part.bytesize)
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
      elsif file.is_a?(String)
        resolved = Utils.resolve_bot_file_id(file)
        media = Client.input_media_of(resolved, ttl: ttl) if resolved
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
