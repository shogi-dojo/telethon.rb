# frozen_string_literal: true

module Telethon
  class Client
    # Telegram caps messages.getCustomEmojiDocuments at 100 document IDs per request.
    CUSTOM_EMOJI_DOC_BATCH = 100

    # Lists the account's installed custom emoji sticker sets (Array of TL stickerSet objects).
    def get_emoji_sets(hash: 0)
      result = call(TL.make("messages.getEmojiStickers", "hash" => hash))
      return [] unless result.is_a?(TL::Object)

      result["sets"] || []
    end

    # Fetches one custom emoji (or sticker) set by short name, "id:access_hash", TL stickerSet,
    # TL InputStickerSet, or numeric id + access_hash:. Returns the messages.stickerSet TL object.
    def get_emoji_set(pack, access_hash: nil, hash: 0)
      stickerset = input_sticker_set_for(pack, access_hash:)
      call(TL.make("messages.getStickerSet", "stickerset" => stickerset, "hash" => hash))
    end

    # Resolves one or more custom emoji document IDs to their TL document objects, batching at 100.
    def get_custom_emoji_documents(ids)
      list = ids.is_a?(Array) ? ids.map(&:to_i) : [ids.to_i]
      return [] if list.empty?

      docs = []
      index = 0
      while index < list.size
        batch = list[index, CUSTOM_EMOJI_DOC_BATCH]
        result = call(TL.make("messages.getCustomEmojiDocuments", "document_id" => batch))
        docs.concat(result) if result.is_a?(Array)
        index += CUSTOM_EMOJI_DOC_BATCH
      end
      docs
    end

    # Searches Telegram for custom emoji document IDs matching a standard emoji (e.g. "❄️" or "🀄").
    def search_custom_emoji(emoticon, hash: 0)
      result = call(TL.make("messages.searchCustomEmoji", "emoticon" => emoticon.to_s, "hash" => hash))
      return [] unless result.is_a?(TL::Object)

      result["document_id"] || []
    end

    private

    def input_sticker_set_for(pack, access_hash: nil)
      return input_sticker_set_from_tl(pack) if pack.is_a?(TL::Object)
      return input_sticker_set_from_id(pack, access_hash) if pack.is_a?(Integer)

      input_sticker_set_from_string(pack.to_s)
    end

    def input_sticker_set_from_tl(pack)
      return pack if TL.schema.named(pack.name).result == "InputStickerSet"
      return TL.make("inputStickerSetID", "id" => pack["id"], "access_hash" => pack["access_hash"]) if pack.is?("stickerSet")

      raise ArgumentError, "Cannot build InputStickerSet from #{pack.name}"
    end

    def input_sticker_set_from_id(id, access_hash)
      raise ArgumentError, "access_hash is required for numeric sticker set id" if access_hash.nil?

      TL.make("inputStickerSetID", "id" => id, "access_hash" => access_hash.to_i)
    end

    def input_sticker_set_from_string(str)
      if str.include?(":")
        raw_id, raw_hash = str.split(":", 2)
        if raw_id.match?(/\A-?\d+\z/) && raw_hash.match?(/\A-?\d+\z/)
          return TL.make("inputStickerSetID", "id" => raw_id.to_i, "access_hash" => raw_hash.to_i)
        end
      end
      raise ArgumentError, "Sticker set name cannot be empty" if str.empty?

      TL.make("inputStickerSetShortName", "short_name" => str)
    end
  end
end
