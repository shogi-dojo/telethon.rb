# frozen_string_literal: true

require "digest"

module Telethon
  class Client
    PART_SIZE = 512 * 1024
    BIG_FILE = 10 * 1024 * 1024
    ALBUM_MAX = 10
    IMAGE = /\.(png|jpe?g)\z/i
    # The mime type Telethon sends a file as: Python's guess from the name, else application/octet-stream.
    def self.mime_type(path)
      Mime.guess_type(path)[0] || "application/octet-stream"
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
  end
end
