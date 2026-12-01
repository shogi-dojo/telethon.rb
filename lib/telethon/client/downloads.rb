# frozen_string_literal: true

module Telethon
  class Client
    # Telethon's client/downloads.py.
    MIN_CHUNK_SIZE = 4096
    MAX_CHUNK_SIZE = 512 * 1024
    TIMED_OUT_SLEEP = 1
    # utils.stripped_photo_to_jpg's JPEG header; bytes 164 and 166 take the stripped photo's size.
    STRIPPED_HEADER = [
      "ffd8ffe000104a46494600010100000100010000ffdb004300281c1e231e19282321232d2b28303c64413c37373c7b58" \
      "5d4964918099968f808c8aa0b4e6c3a0aadaad8a8cc8ffcbdaeef5ffffff9bc1fffffffaffe6fdfff8ffdb0043012b2d" \
      "2d3c353c76414176f8a58ca5f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8f8" \
      "f8f8f8f8f8f8f8f8f8f8f8f8f8f8ffc00011080000000003012200021101031101ffc4001f0000010501010101010100" \
      "000000000000000102030405060708090a0bffc400b5100002010303020403050504040000017d010203000411051221" \
      "31410613516107227114328191a1082342b1c11552d1f02433627282090a161718191a25262728292a3435363738393a" \
      "434445464748494a535455565758595a636465666768696a737475767778797a838485868788898a9293949596979899" \
      "9aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae1e2e3e4e5e6e7e8e9eaf1" \
      "f2f3f4f5f6f7f8f9faffc4001f0100030101010101010101010000000000000102030405060708090a0bffc400b51100" \
      "020102040403040705040400010277000102031104052131061241510761711322328108144291a1b1c109233352f015" \
      "6272d10a162434e125f11718191a262728292a35363738393a434445464748494a535455565758595a63646566676869" \
      "6a737475767778797a82838485868788898a92939495969798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4" \
      "c5c6c7c8c9cad2d3d4d5d6d7d8d9dae2e3e4e5e6e7e8e9eaf2f3f4f5f6f7f8f9faffda000c03010002110311003f00"
    ].pack("H*").freeze
    STRIPPED_FOOTER = ["ffd9"].pack("H*").freeze
    # What download_profile_photo takes as an entity (by TL type), and what it looks up first.
    PROFILE_ENTITY_TYPES = %w[User Chat ChatFull UserFull].freeze
    PROFILE_INPUT_TYPES = %w[InputPeer InputUser InputChannel].freeze

    attr_writer :download_sleep

    # Telethon's utils.stripped_photo_to_jpg: the JPEG a photoStrippedSize stands for.
    def self.stripped_photo_to_jpg(stripped)
      bytes = stripped.b
      head = bytes.unpack("C3")
      return bytes if bytes.bytesize < 3 || head[0] != 1

      header = STRIPPED_HEADER.unpack("C*")
      header[164] = head[1]
      header[166] = head[2]
      header.pack("C*") + bytes.byteslice(3, bytes.bytesize - 3) + STRIPPED_FOOTER
    end

    # utils._photo_size_byte_count.
    def self.photo_size_byte_count(size)
      case size.name
      when "photoSize" then size["size"]
      when "photoStrippedSize"
        bytes = size["bytes"]
        bytes.bytesize < 3 || bytes.getbyte(0) != 1 ? bytes.bytesize : bytes.bytesize + 622
      when "photoCachedSize" then size["bytes"].bytesize
      when "photoSizeEmpty" then 0
      when "photoSizeProgressive" then size["sizes"].max
      end
    end

    # utils.get_appropriated_part_size, in KB.
    def self.appropriated_part_size(file_size)
      return 128 if file_size <= 104_857_600
      return 256 if file_size <= 786_432_000

      512
    end

    # utils.get_extension of a photo or document (with its dot), "" when there is none.
    def self.media_extension(media)
      media = media["document"] if media.is?("messageMediaDocument")
      return ".jpg" if %w[photo messageMediaPhoto userProfilePhoto chatPhoto].include?(media.name)
      return "" unless %w[document webDocument webDocumentNoProxy].include?(media.name)
      return "" if media["mime_type"] == "application/octet-stream"

      Mime.guess_extension(media["mime_type"]) || ""
    end

    # Telethon's _get_kind_and_names: "audio" or "voice" for those, else "document"; and the names the
    # file may be saved under, its own file name first.
    def self.kind_and_names(attributes)
      kind = "document"
      names = []
      attributes.each do |attr|
        if attr.is?("documentAttributeFilename")
          names.unshift(attr["file_name"])
        elsif attr.is?("documentAttributeAudio")
          kind = "audio"
          performer = attr["performer"]
          title = attr["title"]
          if present?(performer) && present?(title)
            names << "#{performer} - #{title}"
          elsif present?(performer)
            names << performer
          elsif present?(title)
            names << title
          elsif attr["voice"]
            kind = "voice"
          end
        end
      end
      [kind, names]
    end

    def self.present?(text)
      !text.nil? && !text.empty?
    end

    # Telethon's _get_thumb: the photo size thumb names among thumbs, sorted smallest first (videos
    # after pictures). nil takes the largest, an Integer indexes, a String is a size's type.
    def self.get_thumb(thumbs, thumb)
      return nil if thumbs.nil? || thumbs.empty?

      order = []
      thumbs.size.times { |i| order << i }
      order = order.sort do |a, b|
        ka = thumb_key(thumbs[a])
        kb = thumb_key(thumbs[b])
        c = ka[0] <=> kb[0]
        c = ka[1] <=> kb[1] if c.zero?
        c = a <=> b if c.zero? # Python's sort is stable
        c
      end
      sorted = []
      order.each { |i| sorted << thumbs[i] unless thumbs[i].is?("photoPathSize") }
      return sorted[-1] if thumb.nil?
      return sorted.fetch(thumb) if thumb.is_a?(Integer)
      return sorted.find { |t| t["type"] == thumb } if thumb.is_a?(String)
      return thumb if %w[photoSize photoCachedSize photoStrippedSize videoSize].include?(thumb.name)

      nil
    end

    def self.thumb_key(thumb)
      case thumb.name
      when "photoStrippedSize", "photoCachedSize" then [1, thumb["bytes"].bytesize]
      when "photoSize" then [1, thumb["size"]]
      when "photoSizeProgressive" then [1, thumb["sizes"].max]
      when "videoSize" then [2, thumb["size"]]
      else [0, 0]
      end
    end

    # utils._get_file_info: [input file location, data center or nil, size or nil] of a location, a
    # message, its media, or a photo or document.
    def self.file_info(file)
      raise ArgumentError, "Cannot cast #{file.class} to any kind of InputFileLocation." unless file.is_a?(TL::Object) || file.is_a?(Message)

      file = file.raw if file.is_a?(Message)
      return [file, nil, nil] if TL.schema.named(file.name).result == "InputFileLocation"

      file = file["media"] if file.is?("message")
      if file && file.is?("messageMediaDocument")
        file = file["document"]
      elsif file && file.is?("messageMediaPhoto")
        file = file["photo"]
      end
      if file && file.is?("document")
        location = TL.make("inputDocumentFileLocation", "id" => file["id"], "access_hash" => file["access_hash"],
                                                        "file_reference" => file["file_reference"], "thumb_size" => "")
        return [location, file["dc_id"], file["size"]]
      end
      if file && file.is?("photo")
        last = file["sizes"][-1]
        location = TL.make("inputPhotoFileLocation", "id" => file["id"], "access_hash" => file["access_hash"],
                                                     "file_reference" => file["file_reference"], "thumb_size" => last["type"])
        return [location, file["dc_id"], photo_size_byte_count(last)]
      end
      raise ArgumentError, "Cannot cast #{file ? file.name : 'nil'} to any kind of InputFileLocation."
    end

    # Python's os.path.basename, os.path.split and os.path.join, which name downloads in Telethon.
    def self.py_basename(path)
      slash = path.rindex("/")
      slash ? path[(slash + 1)..] : path
    end

    def self.py_split(path)
      slash = path.rindex("/")
      return ["", path] unless slash

      head = path[0, slash + 1]
      stripped = head.sub(%r{/+\z}, "")
      [stripped.empty? ? head : stripped, path[(slash + 1)..]]
    end

    def self.py_join(dir, name)
      return name if dir.empty? || name.start_with?("/")

      dir.end_with?("/") ? dir + name : "#{dir}/#{name}"
    end

    # Telethon's _get_proper_filename. file is nil (the current directory), a directory, a file path
    # (taken as it is, and overwritten), :bytes or an IO (given back as they are). In a directory the
    # file takes the first possible name, else kind_YYYY-MM-DD_HH-MM-SS of date (a Unix time, in UTC;
    # local now without one); ext when the name has none; " (1)" and on when the name is taken. A name
    # of "." or ".." counts as none, so a download never leaves the directory.
    def self.proper_filename(file, kind, extension, date = nil, names = nil)
      return file unless file.nil? || file.is_a?(String)

      file = "" if file.nil?
      return file if !file.empty? && File.file?(file)

      if file.empty? || File.directory?(file)
        name = nil
        if names
          first = names.find { |n| present?(n) }
          name = first && py_basename(first)
          name = nil if name == "." || name == ".."
        end
        if name.nil? || name.empty?
          t = date ? Time.at(date).utc : Time.now
          name = format("%s_%d-%02d-%02d_%02d-%02d-%02d", kind, t.year, t.month, t.day, t.hour, t.min, t.sec)
        end
        file = py_join(file, name)
      end
      dir, base = py_split(file)
      root, ext = Mime.splitext(base)
      ext = extension if ext.empty?
      result = py_join(dir, root + ext)
      i = 1
      while File.exist?(result)
        result = py_join(dir, "#{root} (#{i})#{ext}")
        i += 1
      end
      result
    end

    # Saves a message's media (or the media, photo or document given) and answers where it went: the
    # path, the bytes for file :bytes, the IO given, or nil for media that is not a file. file is as
    # proper_filename takes it. thumb picks a thumbnail instead (see get_thumb). progress_callback is
    # called with the bytes so far and the total. Contacts save as a vCard; link previews save their
    # document or photo; a chat photo change saves the new photo.
    def download_media(message, file = nil, thumb: nil, progress_callback: nil)
      msg_data = nil
      date = nil
      wrapped = nil
      if message.is_a?(Message)
        wrapped = message
      elsif message.is_a?(TL::Object) && (message.is?("message") || message.is?("messageService"))
        wrapped = Message.new(message, self)
      end
      if wrapped && wrapped.raw.is?("message")
        date = wrapped.date
        media = wrapped.media
        chat = wrapped.input_chat
        msg_data = [chat, wrapped.id] if chat
      elsif wrapped
        action = wrapped.action
        media = action && action.is?("messageActionChatEditPhoto") ? action["photo"] : nil
      else
        raise ArgumentError, "bot API file ids are not supported" if message.is_a?(String)

        media = message
      end
      return nil if media.nil?

      if media.is?("messageMediaWebPage") && media["webpage"] && media["webpage"].is?("webPage")
        page = media["webpage"]
        media = page["document"] || page["photo"]
        return nil if media.nil?
      end
      if media.is?("messageMediaPhoto") || media.is?("photo")
        download_photo(media, file, date, thumb, progress_callback)
      elsif media.is?("messageMediaDocument") || media.is?("document")
        download_document(media, file, date, thumb, progress_callback, msg_data)
      elsif media.is?("messageMediaContact") && thumb.nil?
        download_contact(media, file)
      elsif (media.is?("webDocument") || media.is?("webDocumentNoProxy")) && thumb.nil?
        raise Error, "web documents are fetched over HTTP, which telethon.rb does not do"
      end
    end

    # Downloads a file location (or what file_info takes) into file: nil or :bytes answer the bytes, a
    # path is written owner-only (and nil answered), an IO is written to. part_size_kb is the request
    # size, from file_size when not given. key and iv decrypt each part with AES-IGE, as Telethon does.
    def download_file(input_location, file = nil, part_size_kb: nil, file_size: nil, progress_callback: nil,
                      dc_id: nil, key: nil, iv: nil)
      download_file_from(input_location, file, part_size_kb, file_size, progress_callback, dc_id, key, iv, nil)
    end

    # Telethon's iter_download: yields the file's chunks (or answers them all without a block). offset,
    # stride and chunk_size select which bytes; limit is how many chunks; request_size how much each
    # request asks for (4 KB to 512 KB).
    def iter_download(file, offset: 0, stride: nil, limit: nil, chunk_size: nil, request_size: MAX_CHUNK_SIZE,
                      file_size: nil, dc_id: nil)
      chunks = []
      download_chunks(file, offset, stride, limit, chunk_size, request_size, file_size, dc_id, nil) do |chunk|
        if block_given?
          yield chunk
        else
          chunks << chunk
        end
      end
      block_given? ? nil : chunks
    end

    # Saves a user's, chat's or channel's profile photo (big, unless download_big is false) and answers
    # where it went, as download_media; nil without one. A channel whose photo location is no longer
    # valid gets its full chat's photo instead.
    def download_profile_photo(entity, file = nil, download_big: true)
      type = entity.is_a?(TL::Object) ? TL.schema.named(entity.name).result : nil
      if type.nil? || PROFILE_INPUT_TYPES.include?(type)
        entity = get_entity(entity)
        type = TL.schema.named(entity.name).result
      end
      thumb = download_big ? -1 : 0
      names = []
      if PROFILE_ENTITY_TYPES.include?(type)
        unless Client.tl_field?(entity, "photo")
          return nil unless Client.tl_field?(entity, "chat_photo")

          return download_photo(entity["chat_photo"], file, nil, thumb, nil)
        end
        %w[username first_name title].each { |field| names << (Client.tl_field?(entity, field) ? entity[field] : nil) }
        photo = entity["photo"]
      else
        photo = entity
      end
      return nil unless photo && (photo.is?("userProfilePhoto") || photo.is?("chatPhoto"))

      dc_id = photo["dc_id"]
      peer = Custom.input_peer_of(self, entity)
      raise ArgumentError, "Cannot cast #{entity.name} to any kind of InputPeer." unless peer

      location = TL.make("inputPeerPhotoFileLocation", "peer" => peer,
                                                       "photo_id" => photo["photo_id"], "big" => download_big)
      file = Client.proper_filename(file, "profile_photo", ".jpg", nil, names)
      begin
        result = download_file_from(location, file, nil, nil, nil, dc_id, nil, nil, nil)
        file == :bytes ? result : file
      rescue RPCError => e
        raise unless e.name == "LOCATION_INVALID"

        peer = get_input_entity(entity)
        return nil unless peer.is?("inputPeerChannel")

        full = call(TL.make("channels.getFullChannel", "channel" => input_channel(peer)))
        download_photo(full["full_chat"]["chat_photo"], file, nil, thumb, nil)
      end
    end

    # Whether the constructor has the field (Python's hasattr on a TL object).
    def self.tl_field?(object, field)
      TL.schema.named(object.name).params.any? { |p| p.name == field }
    end

    private

    def download_photo(photo, file, date, thumb, progress_callback)
      photo = photo["photo"] if photo && photo.is?("messageMediaPhoto")
      return nil unless photo && photo.is?("photo")

      size = Client.get_thumb(photo["sizes"] + (photo["video_sizes"] || []), thumb)
      return nil if size.nil? || size.is?("photoSizeEmpty")

      file = if size.is?("videoSize")
               Client.proper_filename(file, "video", ".mp4", date)
             else
               Client.proper_filename(file, "photo", ".jpg", date)
             end
      return save_cached_size(size, file) if size.is?("photoCachedSize") || size.is?("photoStrippedSize")

      file_size = size.is?("photoSizeProgressive") ? size["sizes"].max : size["size"]
      location = TL.make("inputPhotoFileLocation", "id" => photo["id"], "access_hash" => photo["access_hash"],
                                                   "file_reference" => photo["file_reference"], "thumb_size" => size["type"])
      result = download_file_from(location, file, nil, file_size, progress_callback, nil, nil, nil, nil)
      file == :bytes ? result : file
    end

    def download_document(document, file, date, thumb, progress_callback, msg_data)
      document = document["document"] if document.is?("messageMediaDocument")
      return nil unless document && document.is?("document")

      size = nil
      if thumb.nil?
        kind, names = Client.kind_and_names(document["attributes"])
        file = Client.proper_filename(file, kind, Client.media_extension(document), date, names)
      else
        file = Client.proper_filename(file, "photo", ".jpg", date)
        size = Client.get_thumb(document["thumbs"], thumb)
        return nil if size.nil? || size.is?("photoSizeEmpty")
        return save_cached_size(size, file) if size.is?("photoCachedSize") || size.is?("photoStrippedSize")
      end
      location = TL.make("inputDocumentFileLocation", "id" => document["id"], "access_hash" => document["access_hash"],
                                                      "file_reference" => document["file_reference"],
                                                      "thumb_size" => size ? size["type"] : "")
      result = download_file_from(location, file, nil, size ? size["size"] : document["size"], progress_callback, nil,
                                  nil, nil, msg_data)
      file == :bytes ? result : file
    end

    def save_cached_size(size, file)
      data = size.is?("photoStrippedSize") ? Client.stripped_photo_to_jpg(size["bytes"]) : size["bytes"]
      return data if file == :bytes

      write_whole(file, data)
      file
    end

    # Telethon's _download_contact: a vCard 4.0 of the contact.
    def download_contact(media, file)
      first = media["first_name"].delete(";")
      last = (media["last_name"] || "").delete(";")
      phone = media["phone_number"]
      card = "BEGIN:VCARD\nVERSION:4.0\nN:#{first};#{last};;;\nFN:#{first} #{last}\n" \
             "TEL;TYPE=cell;VALUE=uri:tel:+#{phone}\nEND:VCARD\n"
      result = card.b
      file = Client.proper_filename(file, "contact", ".vcard", nil, [first, phone, last])
      return result if file == :bytes

      write_whole(file, result)
      file
    end

    def write_whole(file, data)
      if file.is_a?(String)
        PrivateFiles.stream(file) { |f| f.write(data) }
      else
        file.write(data)
      end
    end

    def download_file_from(location, file, part_size_kb, file_size, progress_callback, dc_id, key, iv, msg_data)
      if part_size_kb.nil? || part_size_kb.zero?
        part_size_kb = file_size.nil? || file_size.zero? ? 64 : Client.appropriated_part_size(file_size)
      end
      part_size = (part_size_kb * 1024).to_i
      raise ArgumentError, "The part size must be evenly divisible by 4096." unless (part_size % MIN_CHUNK_SIZE).zero?

      if file.nil? || file == :bytes
        out = +"".b
        download_chunks(location, 0, nil, nil, nil, part_size, nil, dc_id, msg_data) do |chunk|
          chunk = Crypto.ige_decrypt(chunk, key, iv) if key && iv
          out << chunk
          progress_callback&.call(out.bytesize, file_size)
        end
        return out
      end
      if file.is_a?(String)
        written = 0
        PrivateFiles.stream(file) do |f|
          download_chunks(location, 0, nil, nil, nil, part_size, nil, dc_id, msg_data) do |chunk|
            chunk = Crypto.ige_decrypt(chunk, key, iv) if key && iv
            f.write(chunk)
            written += chunk.bytesize
            progress_callback&.call(written, file_size)
          end
        end
        return nil
      end
      download_chunks(location, 0, nil, nil, nil, part_size, nil, dc_id, msg_data) do |chunk|
        chunk = Crypto.ige_decrypt(chunk, key, iv) if key && iv
        file.write(chunk)
        progress_callback&.call(file.pos, file_size)
      end
      nil
    end

    # Telethon's _iter_download: picks the direct download (whole requests, aligned) or the generic one,
    # then yields the chunks.
    def download_chunks(file, offset, stride, limit, chunk_size, request_size, file_size, dc_id, msg_data, &block)
      location, info_dc, info_size = Client.file_info(file)
      dc_id = info_dc if info_dc
      file_size = info_size if file_size.nil?
      chunk_size ||= request_size
      limit = (file_size + chunk_size - 1) / chunk_size if limit.nil? && file_size
      if stride.nil?
        stride = chunk_size
      elsif stride < chunk_size
        raise ArgumentError, "stride must be >= chunk_size"
      end
      request_size -= request_size % MIN_CHUNK_SIZE
      request_size = MIN_CHUNK_SIZE if request_size < MIN_CHUNK_SIZE
      request_size = MAX_CHUNK_SIZE if request_size > MAX_CHUNK_SIZE
      # Telethon divides by limit here, and fails on an empty file; the port downloads nothing.
      return if limit&.zero?

      direct = chunk_size == request_size && (offset % MIN_CHUNK_SIZE).zero? && (stride % MIN_CHUNK_SIZE).zero? &&
               (limit.nil? || (offset % limit).zero?)
      download = FileDownload.new(self, location, dc_id, offset, request_size, stride, chunk_size, msg_data,
                                  @download_sleep || ->(seconds) { sleep(seconds) })
      moved = 0
      download.each(limit, direct) do |chunk|
        block.call(chunk)
        moved = Client.collect_every(moved + chunk.bytesize)
      end
    end
  end

  # One download's requests: Telethon's _DirectDownloadIter and _GenericDownloadIter.
  class FileDownload
    def initialize(client, location, dc_id, offset, request_size, stride, chunk_size, msg_data, sleeper)
      @client = client
      @location = location
      @dc_id = dc_id
      @offset = offset
      @limit = request_size
      @stride = stride
      @chunk_size = chunk_size
      @msg_data = msg_data
      @sleeper = sleeper
      @timed_out = false
      @last_part = nil
      @cdn = nil
      @master_dc = nil
      @hashes = {}
    end

    # RequestIter: yields up to limit chunks (all without one), loading them a request (or several) at a
    # time.
    def each(limit, direct)
      left = limit
      buffer = []
      index = 0
      loop do
        break if left && left <= 0

        if index == buffer.size
          index = 0
          buffer = []
          done = direct ? load_direct(buffer) : load_generic(buffer)
          left = buffer.size if done
        end
        break if buffer.empty?

        yield buffer[index]
        index += 1
        left -= 1 if left
      end
    end

    private

    def load_direct(buffer)
      current = fetch
      buffer << current
      return true if current.bytesize < @limit

      @offset += @stride
      false
    end

    def load_generic(buffer)
      data = +"".b
      bad = @offset % @limit
      before = @offset
      @offset -= bad
      done = false
      while !done && data.bytesize - bad < @chunk_size
        current = fetch
        @offset += @limit
        data << current
        done = current.bytesize < @limit
      end
      @offset = before
      i = bad
      while i < data.bytesize
        buffer << data.byteslice(i, @chunk_size)
        @offset += @stride
        i += @stride
      end
      return true if done

      if !buffer.empty? && buffer[-1].bytesize != @chunk_size
        @last_part = buffer.pop
        @offset -= @stride
      end
      false
    end

    # One upload.getFile, following the file to its data center (or CDN) and refreshing an expired
    # reference.
    def fetch
      return fetch_cdn if @cdn

      request = TL.make("upload.getFile", "location" => @location, "offset" => @offset, "limit" => @limit)
      result = @dc_id ? @client.call_on(@dc_id, request) : @client.call(request)
      @timed_out = false
      if result.is?("upload.fileCdnRedirect")
        if @client.session.bot
          raise Error, "FileCdnRedirect but the GetCdnFileRequest API access for bot users is restricted. Try to " \
                       "change api_id to avoid FileCdnRedirect"
        end

        @cdn = result
        @master_dc = @dc_id
        add_hashes(result["file_hashes"])
        return fetch_cdn
      end

      result["bytes"]
    rescue RPCError => e
      if e.code == -503
        raise if @timed_out

        @timed_out = true
        @sleeper.call(Client::TIMED_OUT_SLEEP)
        return fetch
      end
      if e.name == "FILE_MIGRATE"
        @dc_id = e.value
        return fetch
      end
      raise unless %w[FILEREF_UPGRADE_NEEDED FILE_REFERENCE_EXPIRED].include?(e.name)
      raise unless @msg_data && @location.is?("inputDocumentFileLocation") && @location["thumb_size"] == ""

      message = @client.get_messages(@msg_data[0], [@msg_data[1]])[0]
      media = message && message.media
      raise unless media && media.is?("messageMediaDocument")

      document = media["document"]
      raise unless document["id"] == @location["id"]

      @location = TL.make("inputDocumentFileLocation", "id" => @location["id"], "access_hash" => @location["access_hash"],
                                                       "file_reference" => document["file_reference"], "thumb_size" => "")
      fetch
    end

    # https://core.telegram.org/cdn: the part from the CDN, decrypted with AES-256-CTR (the iv's last
    # four bytes are the offset in 16-byte blocks) and checked against the hashes the file's own data
    # center gives. A CDN that does not have the file yet has it reuploaded first. (Telethon asks the
    # CDN with the account's own auth key and decrypts with IGE, which cannot work.)
    def fetch_cdn
      token = @cdn["file_token"]
      request = TL.make("upload.getCdnFile", "file_token" => token, "offset" => @offset, "limit" => @limit)
      result = @client.call_cdn(@cdn["dc_id"], request)
      if result.is?("upload.cdnFileReuploadNeeded")
        add_hashes(master(TL.make("upload.reuploadCdnFile", "file_token" => token,
                                                             "request_token" => result["request_token"])))
        result = @client.call_cdn(@cdn["dc_id"], request)
        raise Error, "the CDN still does not have the file after its reupload" unless result.is?("upload.cdnFile")
      end
      iv = @cdn["encryption_iv"].byteslice(0, 12) + [@offset / 16].pack("N")
      data = Crypto::Ctr.new(@cdn["encryption_key"], iv).update(result["bytes"])
      verify(@offset, data)
      data
    end

    def master(request)
      @master_dc ? @client.call_on(@master_dc, request) : @client.call(request)
    end

    def add_hashes(hashes)
      hashes.each { |h| @hashes[h["offset"]] = h }
    end

    # Every hashed part of data must match its sha256; Telegram hashes files in parts (of 128 KB), so
    # a CDN download goes in whole parts.
    def verify(offset, data)
      pos = 0
      while pos < data.bytesize
        at = offset + pos
        unless @hashes[at]
          add_hashes(master(TL.make("upload.getCdnFileHashes", "file_token" => @cdn["file_token"], "offset" => at)))
        end
        hash = @hashes[at]
        raise Error, "Telegram gave no hash for the CDN file at offset #{at} (CDN downloads go in whole parts)" unless hash

        part = data.byteslice(pos, hash["limit"])
        raise Error, "the CDN file was tampered with at offset #{at}" unless Crypto.sha256(part) == hash["hash"]

        pos += hash["limit"]
      end
    end
  end
end
