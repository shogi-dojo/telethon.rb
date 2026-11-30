# frozen_string_literal: true

module Telethon
  class Client
    CHANNEL_BASE = 1_000_000_000_000

    # Telethon's marked peer id: users as they are, basic groups negative, channels -100… .
    def self.peer_id(object)
      case object.name
      when "user", "userEmpty", "peerUser", "inputPeerUser" then object["user_id"] || object["id"]
      when "chat", "chatForbidden", "chatEmpty", "peerChat", "inputPeerChat" then -(object["chat_id"] || object["id"])
      # A community (layer 234) is addressed as a channel, as Telethon does.
      when "channel", "channelForbidden", "community", "communityForbidden", "peerChannel", "inputPeerChannel"
        -(CHANNEL_BASE + (object["channel_id"] || object["id"]))
      else raise Error, "#{object.name} has no peer id"
      end
    end

    def self.display_name(entity)
      return nil if entity.nil?

      if entity.name.start_with?("user")
        full = [entity["first_name"], entity["last_name"]].compact.reject(&:empty?).join(" ")
        full.empty? ? nil : full
      else
        entity["title"]
      end
    end

    # The input peer for a marked id, from the entity cache. nil when it was never seen.
    def input_peer(id)
      return TL.make("inputPeerSelf") if id == @session.user_id

      if id.positive?
        cached = @session.entity(id)
        cached && TL.make("inputPeerUser", "user_id" => id, "access_hash" => cached[0])
      elsif id <= -CHANNEL_BASE
        cached = @session.entity(id)
        cached && TL.make("inputPeerChannel", "channel_id" => -id - CHANNEL_BASE, "access_hash" => cached[0])
      else
        TL.make("inputPeerChat", "chat_id" => -id)
      end
    end

    # The input peer for a user, chat or channel, an input peer, a marked id (from the cache, else
    # fetched), or a reference get_entity takes ("me", "@username").
    def input_peer_for(entity)
      entity = get_entity(entity) if entity.is_a?(String)
      if entity.is_a?(Integer)
        cached = input_peer(entity)
        return cached if cached

        entity = get_entity(entity)
      end
      return entity if entity.name.start_with?("inputPeer")

      id = Client.peer_id(entity)
      return TL.make("inputPeerSelf") if entity.name == "user" && entity["self"]

      remember(entity)
      input_peer(id)
    end

    # Telethon's get_input_entity: the input peer for an input peer, a user, chat or channel, "me", a
    # @username or link, or a marked id. An id the cache does not know is asked for with access hash 0,
    # as Telethon does (a user through users.getUsers, a channel through channels.getChannels).
    def get_input_entity(peer)
      return peer if peer.is_a?(TL::Object) && peer.name.start_with?("inputPeer")
      return input_peer_for(peer) if peer.is_a?(TL::Object)
      return TL.make("inputPeerSelf") if %w[me self].include?(peer.to_s)
      return input_peer_for(get_entity(peer)) unless peer.is_a?(Integer)

      cached = input_peer(peer)
      return cached if cached

      if peer.positive?
        users = call(TL.make("users.getUsers", "id" => [TL.make("inputUser", "user_id" => peer, "access_hash" => 0)]))
        found = users[0]
        return input_peer_for(found) if found && !found.is?("userEmpty")
      elsif peer <= -CHANNEL_BASE
        begin
          chats = call(TL.make("channels.getChannels",
                               "id" => [TL.make("inputChannel", "channel_id" => -peer - CHANNEL_BASE, "access_hash" => 0)]))
          return input_peer_for(chats["chats"][0])
        rescue RPCError => e
          raise unless e.name == "CHANNEL_INVALID"
        end
      end
      raise Error, "Could not find the input entity for #{peer}"
    end

    def input_channel(peer)
      TL.make("inputChannel", "channel_id" => peer["channel_id"], "access_hash" => peer["access_hash"])
    end

    def channel?(peer)
      peer.is?("inputPeerChannel")
    end

    # Remembers the users and chats of an answer, as Telethon does with every result.
    def remember_entities(result)
      return unless result.is_a?(TL::Object)

      users = result["users"]
      users&.each { |user| remember(user) }
      chats = result["chats"]
      chats&.each { |chat| remember(chat) }
    end

    def remember(entity)
      return unless entity.is_a?(TL::Object)
      return if entity["min"] && @session.entity(Client.peer_id(entity)) # a min entity's hash is not usable

      case entity.name
      when "user", "channel", "community"
        return if entity["access_hash"].nil?

        @session.remember(Client.peer_id(entity), entity["access_hash"], entity["username"], Client.display_name(entity))
      when "chat"
        @session.remember(Client.peer_id(entity), 0, nil, entity["title"])
      end
    end

    # The user, chat or channel for a CLI reference: "me", a marked id, or a @username. A numeric id
    # the session has not seen yet loads the dialog list once, as tg.py did.
    def get_entity(reference)
      # As Telethon: anything but a reference becomes an input peer, and Telegram is asked for it.
      return fetch_input(get_input_entity(reference)) if reference.is_a?(TL::Object)

      ref = reference.to_s.strip
      return get_me if %w[me self].include?(ref)

      if ref.match?(/\A-?\d+\z/)
        id = ref.to_i
        found = fetch_entity(id)
        return found if found

        load_dialogs
        found = fetch_entity(id)
        raise Error, "no chat or user #{id} among this account's dialogs" unless found

        return found
      end

      username = ref.delete_prefix("@").sub(%r{\Ahttps?://t\.me/}, "")
      resolved = call(TL.make("contacts.resolveUsername", "username" => username))
      peer_id = Client.peer_id(resolved["peer"])
      (resolved["users"] + resolved["chats"]).find { |e| Client.peer_id(e) == peer_id } ||
        raise(Error, "@#{username} did not resolve")
    end

    # Every dialog, paged, which fills the entity cache with what this account can see.
    def load_dialogs
      offset_date = 0
      offset_id = 0
      offset_peer = TL.make("inputPeerEmpty")
      seen = 0
      loop do
        page = call(TL.make("messages.getDialogs", "offset_date" => offset_date, "offset_id" => offset_id,
                                                   "offset_peer" => offset_peer, "limit" => 100, "hash" => 0))
        dialogs = page["dialogs"] || []
        seen += dialogs.size
        break if dialogs.empty? || page.is?("messages.dialogs") || seen >= page["count"].to_i

        last = dialogs[-1]
        last_peer = Client.peer_id(last["peer"])
        message = page["messages"].find { |m| m["id"] == last["top_message"] && Client.peer_id(m["peer_id"]) == last_peer }
        break unless message

        offset_date = message["date"]
        offset_id = message["id"]
        offset_peer = input_peer(last_peer) || TL.make("inputPeerEmpty")
      end
      @session.save_entities
      seen
    end

    private

    def fetch_entity(id)
      peer = input_peer(id)
      return nil unless peer

      fetch_input(peer)
    end

    # The user, chat or channel of an input peer, from Telegram.
    def fetch_input(peer)
      case peer.name
      when "inputPeerSelf" then get_me
      when "inputPeerUser"
        call(TL.make("users.getUsers", "id" => [TL.make("inputUser", "user_id" => peer["user_id"],
                                                                     "access_hash" => peer["access_hash"])]))[0]
      when "inputPeerChat"
        call(TL.make("messages.getChats", "id" => [peer["chat_id"]]))["chats"][0]
      else
        call(TL.make("channels.getChannels", "id" => [input_channel(peer)]))["chats"][0]
      end
    end
  end
end
