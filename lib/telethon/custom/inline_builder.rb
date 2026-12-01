# frozen_string_literal: true

require "digest"

module Telethon
  # Telethon's tl/custom/inlinebuilder.py: builds InputBotInlineResult objects (article, photo,
  # document, game) for InlineQuery::Event#answer.
  class InlineBuilder
    TYPE_TO_MIMES = {
      "gif" => ["image/gif"],
      "article" => ["text/html"],
      "audio" => ["audio/mpeg"],
      "file" => ["application/pdf", "application/zip"],
      "photo" => ["image/jpeg"],
      "sticker" => ["image/webp", "application/x-tgsticker"],
      "video" => ["video/mp4"],
      "voice" => ["audio/ogg"]
    }.freeze

    def initialize(client)
      @client = client
    end

    def article(title, description = nil, url: nil, thumb: nil, content: nil,
                id: nil, text: nil, parse_mode: :default, link_preview: true,
                geo: nil, period: 60, contact: nil, game: false, buttons: nil)
      msg = build_message(text: text, parse_mode: parse_mode, link_preview: link_preview,
                          media: false, geo: geo, period: period, contact: contact,
                          game: game, buttons: buttons)
      result = TL.make("inputBotInlineResult",
                       "id" => id || "", "type" => "article", "title" => title,
                       "description" => description, "url" => url, "thumb" => thumb,
                       "content" => content, "send_message" => msg)
      result["id"] = Digest::SHA256.hexdigest(TL.encode(result)) if id.nil?
      result
    end

    def photo(file, id: nil, include_media: true, text: nil, parse_mode: :default, link_preview: true,
              geo: nil, period: 60, contact: nil, game: false, buttons: nil)
      fh = resolve_input_photo(file)
      msg = build_message(text: text || "", parse_mode: parse_mode, link_preview: link_preview,
                          media: include_media, geo: geo, period: period, contact: contact,
                          game: game, buttons: buttons)
      result = TL.make("inputBotInlineResultPhoto",
                       "id" => id || "", "type" => "photo", "photo" => fh, "send_message" => msg)
      result["id"] = Digest::SHA256.hexdigest(TL.encode(result)) if id.nil?
      result
    end

    def document(file, title = nil, description: nil, type: nil, mime_type: nil, attributes: nil,
                 force_document: false, voice_note: false, video_note: false, use_cache: true,
                 id: nil, text: nil, parse_mode: :default, link_preview: true,
                 geo: nil, period: 60, contact: nil, game: false, buttons: nil, include_media: true)
      _ = use_cache
      if type.nil?
        if voice_note
          type = "voice"
        elsif mime_type
          TYPE_TO_MIMES.each do |ty, mimes|
            if mimes.include?(mime_type)
              type = ty
              break
            end
          end
        end
        type ||= "file"
      end

      fh = resolve_input_document(file, mime_type: mime_type, attributes: attributes,
                                        force_document: force_document, voice_note: voice_note,
                                        video_note: video_note)
      msg = build_message(text: text || "", parse_mode: parse_mode, link_preview: link_preview,
                          media: include_media, geo: geo, period: period, contact: contact,
                          game: game, buttons: buttons)
      result = TL.make("inputBotInlineResultDocument",
                       "id" => id || "", "type" => type, "title" => title,
                       "description" => description, "document" => fh, "send_message" => msg)
      result["id"] = Digest::SHA256.hexdigest(TL.encode(result)) if id.nil?
      result
    end

    def game(short_name, id: nil, text: nil, parse_mode: :default, link_preview: true,
             geo: nil, period: 60, contact: nil, game: false, buttons: nil)
      msg = build_message(text: text, parse_mode: parse_mode, link_preview: link_preview,
                          media: false, geo: geo, period: period, contact: contact,
                          game: game, buttons: buttons)
      result = TL.make("inputBotInlineResultGame",
                       "id" => id || "", "short_name" => short_name, "send_message" => msg)
      result["id"] = Digest::SHA256.hexdigest(TL.encode(result)) if id.nil?
      result
    end

    private

    def resolve_input_photo(file)
      if file.is_a?(TL::Object)
        return file if file.is?("inputPhoto") || file.is?("inputPhotoEmpty")
        return Client.input_photo(file) if file.is?("photo") || file.is?("photoEmpty")
        return Client.input_photo(file["photo"]) if file.is?("messageMediaPhoto")
      end
      uploaded = @client.upload_file(file)
      media = TL.make("inputMediaUploadedPhoto", "file" => uploaded)
      res = @client.call(TL.make("messages.uploadMedia", "peer" => TL.make("inputPeerSelf"), "media" => media))
      Client.input_photo(res["photo"])
    end

    def resolve_input_document(file, mime_type:, attributes:, force_document:, voice_note:, video_note:)
      if file.is_a?(TL::Object)
        return file if file.is?("inputDocument") || file.is?("inputDocumentEmpty")
        return Client.input_document(file) if file.is?("document") || file.is?("documentEmpty")
        return Client.input_document(file["document"]) if file.is?("messageMediaDocument")
      end
      uploaded = @client.upload_file(file)
      attrs, mime = Client.get_attributes(file, attributes: attributes, mime_type: mime_type,
                                                force_document: force_document, voice_note: voice_note,
                                                video_note: video_note)
      media = TL.make("inputMediaUploadedDocument", "file" => uploaded, "mime_type" => mime, "attributes" => attrs,
                                                    "force_file" => force_document)
      res = @client.call(TL.make("messages.uploadMedia", "peer" => TL.make("inputPeerSelf"), "media" => media))
      Client.input_document(res["document"])
    end

    def build_message(text:, parse_mode:, link_preview:, media:, geo:, period:, contact:, game:, buttons:)
      present = 0
      present += 1 unless text.nil?
      present += 1 unless geo.nil?
      present += 1 unless contact.nil?
      present += 1 if game
      raise ArgumentError, "Must set exactly one of text, geo, contact or game" unless present == 1

      markup = @client.build_reply_markup(buttons)
      if !text.nil?
        msg_text, entities = @client.parse_message_text(text, parse_mode)
        if media
          TL.make("inputBotInlineMessageMediaAuto",
                  "message" => msg_text, "entities" => entities, "reply_markup" => markup)
        else
          TL.make("inputBotInlineMessageText",
                  "message" => msg_text, "no_webpage" => !link_preview,
                  "entities" => entities, "reply_markup" => markup)
        end
      elsif geo && geo.is_a?(TL::Object) && (geo.is?("inputGeoPoint") || geo.is?("geoPoint"))
        gp = geo.is?("inputGeoPoint") ? geo : Client.input_geo(geo)
        TL.make("inputBotInlineMessageMediaGeo", "geo_point" => gp, "period" => period, "reply_markup" => markup)
      elsif geo && geo.is_a?(TL::Object) && (geo.is?("inputMediaVenue") || geo.is?("messageMediaVenue"))
        gp = geo.is?("inputMediaVenue") ? geo["geo_point"] : Client.input_geo(geo["geo"])
        TL.make("inputBotInlineMessageMediaVenue",
                "geo_point" => gp, "title" => geo["title"], "address" => geo["address"],
                "provider" => geo["provider"], "venue_id" => geo["venue_id"],
                "venue_type" => geo["venue_type"], "reply_markup" => markup)
      elsif contact && contact.is_a?(TL::Object) && (contact.is?("inputMediaContact") || contact.is?("messageMediaContact"))
        TL.make("inputBotInlineMessageMediaContact",
                "phone_number" => contact["phone_number"], "first_name" => contact["first_name"],
                "last_name" => contact["last_name"], "vcard" => contact["vcard"],
                "reply_markup" => markup)
      elsif game
        TL.make("inputBotInlineMessageGame", "reply_markup" => markup)
      else
        raise ArgumentError, "No text, game or valid geo or contact given"
      end
    end
  end
end
