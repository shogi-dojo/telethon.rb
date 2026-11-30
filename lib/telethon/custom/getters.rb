# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/chatgetter.py: the chat something happened in, for Message and Forward. The
  # class sets @chat_peer (a peer, or nil), @chat, @input_chat, @broadcast and @client.
  module ChatGetter
    # The chat as it came with the message, or nil; get_chat fetches it.
    def chat
      @chat
    end

    def get_chat
      if (@chat.nil? || @chat["min"]) && get_input_chat
        begin
          @chat = @client.get_entity(chat_id)
        rescue Error
          nil
        end
      end
      @chat
    end

    # The input peer of the chat, from the chat or the client's cache; nil when neither has it.
    def input_chat
      if @input_chat.nil? && @chat_peer && @client
        @input_chat = @chat ? Custom.input_peer_of(@client, @chat) : @client.input_peer(chat_id)
      end
      @input_chat
    end

    # As input_chat, but looks the chat up (in the dialogs) when the cache does not have it.
    def get_input_chat
      if input_chat.nil? && @chat_peer && @client
        begin
          @input_chat = @client.input_peer_for(chat_id)
        rescue Error
          nil
        end
      end
      @input_chat
    end

    def chat_id
      @chat_peer && Client.peer_id(@chat_peer)
    end

    # true in a private chat, nil when there is no chat.
    def private?
      @chat_peer && @chat_peer.is?("peerUser")
    end

    # A basic group or megagroup: true or false, or nil for a channel whose kind is not known.
    def group?
      @broadcast = @chat["broadcast"] ? true : false if @broadcast.nil? && @chat && @chat.key?("broadcast")
      if @chat_peer && @chat_peer.is?("peerChannel")
        return @broadcast.nil? ? nil : !@broadcast
      end

      @chat_peer ? @chat_peer.is?("peerChat") : false
    end

    def channel?
      @chat_peer ? @chat_peer.is?("peerChannel") : false
    end
  end

  # Telethon's tl/custom/sendergetter.py: who sent something. The class sets @sender_id, @sender,
  # @input_sender and @client.
  module SenderGetter
    def sender_id
      @sender_id
    end

    # The sender as it came with the message, or nil; get_sender fetches it.
    def sender
      @sender
    end

    def get_sender
      if (@sender.nil? || @sender["min"]) && get_input_sender
        begin
          @sender = @client.get_entity(@sender_id)
        rescue Error
          nil
        end
      end
      @sender
    end

    def input_sender
      if @input_sender.nil? && @sender_id && @client
        @input_sender = @sender ? Custom.input_peer_of(@client, @sender) : @client.input_peer(@sender_id)
      end
      @input_sender
    end

    def get_input_sender
      if input_sender.nil? && @sender_id && @client
        begin
          @input_sender = @client.input_peer_for(@sender_id)
        rescue Error
          nil
        end
      end
      @input_sender
    end
  end

  # Helpers the custom objects share.
  module Custom
    # utils.get_input_peer of a user, chat or channel (inputPeerSelf for the logged-in user).
    def self.input_peer_of(client, entity)
      return TL.make("inputPeerSelf") if entity.is?("user") && entity["self"]

      case entity.name
      when "user"
        entity["access_hash"] ? TL.make("inputPeerUser", "user_id" => entity["id"], "access_hash" => entity["access_hash"]) : client.input_peer(entity["id"])
      when "chat", "chatForbidden", "chatEmpty" then TL.make("inputPeerChat", "chat_id" => entity["id"])
      when "channel", "channelForbidden", "community", "communityForbidden"
        if entity["access_hash"]
          TL.make("inputPeerChannel", "channel_id" => entity["id"], "access_hash" => entity["access_hash"])
        else
          client.input_peer(Client.peer_id(entity))
        end
      end
    end

    # utils.get_display_name: a user's first and last name, a chat's title, "" for anything else.
    def self.display_name(entity)
      return "" if entity.nil?

      if entity.is?("user")
        first = entity["first_name"]
        last = entity["last_name"]
        return "#{first} #{last}" if first && !first.empty? && last && !last.empty?
        return first if first && !first.empty?
        return last if last && !last.empty?

        return ""
      end
      return entity["title"] || "" if %w[chat chatForbidden channel channelForbidden community communityForbidden].include?(entity.name)

      ""
    end

    # The entity for a marked id among those that came with an answer (Telethon's _get_entity_pair,
    # without the input half, which the getters work out when asked).
    def self.entity(entities, id)
      id.nil? ? nil : entities[id]
    end
  end
end
