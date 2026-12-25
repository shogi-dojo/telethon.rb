# frozen_string_literal: true

module Telethon
  # A list of results with how many there are in all, as Telethon's helpers.TotalList: get_dialogs,
  # get_participants and the other get_* methods answer one. total is nil when Telegram did not say.
  class TotalList < Array
    attr_accessor :total
  end

  class Client
    MAX_DIALOGS_CHUNK = 100

    # helpers._entity_type of an input peer: :user, :chat or :channel.
    def self.entity_type(peer)
      case peer.name
      when "inputPeerUser", "inputPeerSelf", "inputPeerUserFromMessage" then :user
      when "inputPeerChat" then :chat
      when "inputPeerChannel", "inputPeerChannelFromMessage" then :channel
      else raise Error, "#{peer.name} is not a user, chat or channel"
      end
    end

    # utils.get_input_user: the input user of an input peer, a user, or an input user (answered as it is).
    def self.input_user(peer)
      case peer.name
      when "inputPeerSelf" then TL.make("inputUserSelf")
      when "inputPeerUser" then TL.make("inputUser", "user_id" => peer["user_id"], "access_hash" => peer["access_hash"])
      when "inputUser", "inputUserSelf", "inputUserFromMessage" then peer
      when "user"
        return TL.make("inputUserSelf") if peer["self"]

        TL.make("inputUser", "user_id" => peer["id"], "access_hash" => peer["access_hash"])
      else raise Error, "#{peer.name} is not a user"
      end
    end

    # ---- dialogs ----

    # Yields the account's dialogs as Dialogs, pinned first and then newest first, as Telethon's
    # iter_dialogs. limit nil means all of them, 0 none (the answer still has the total). offset_date
    # (a Time or Unix time) keeps those whose last message is not newer. folder 1 is the archive, 0
    # the rest; archived: true or false says the same. Answers how many dialogs there are in all.
    def iter_dialogs(limit: nil, offset_date: nil, offset_id: 0, offset_peer: nil, ignore_pinned: false,
                     ignore_migrated: false, folder: nil, archived: nil)
      folder = archived ? 1 : 0 unless archived.nil?
      offset_date = offset_date.to_i if offset_date.is_a?(Time)
      request = TL.make("messages.getDialogs", "offset_date" => offset_date || 0, "offset_id" => offset_id,
                                               "offset_peer" => offset_peer || TL.make("inputPeerEmpty"), "limit" => 1,
                                               "hash" => 0, "exclude_pinned" => ignore_pinned, "folder_id" => folder)
      left = limit.nil? ? nil : [limit, 0].max
      if left&.zero?
        dialogs = call(request)
        return dialogs["count"] || dialogs["dialogs"].size
      end

      seen = {}
      total = nil
      loop do
        request["limit"] = left.nil? || left > MAX_DIALOGS_CHUNK ? MAX_DIALOGS_CHUNK : left
        r = call(request)
        total = r["count"] || r["dialogs"].size
        entities = {}
        (r["users"] + r["chats"]).each do |x|
          entities[Client.peer_id(x)] = x unless x.is?("userEmpty") || x.is?("chatEmpty")
        end
        messages = {}
        r["messages"].each do |raw|
          m = Message.new(raw, self, entities, nil)
          messages[Client.dialog_message_key(raw["peer_id"], raw["id"])] = m
        end

        buffer = []
        r["dialogs"].each do |d|
          message = messages[Client.dialog_message_key(d["peer"], d["top_message"])]
          if offset_date && offset_date != 0
            date = message&.date
            next if date.nil? || date > offset_date
          end
          peer_id = Client.peer_id(d["peer"])
          next if seen.key?(peer_id)

          seen[peer_id] = true
          next unless entities.key?(peer_id)

          dialog = Dialog.new(self, d, entities, message)
          @message_box.try_set_channel_state(d["peer"]["channel_id"], d["pts"]) if d["pts"] && d["peer"].is?("peerChannel")
          buffer << dialog unless ignore_migrated && dialog.entity["migrated_to"]
        end
        last_chunk = buffer.empty? || r["dialogs"].size < request["limit"] || !r.is?("messages.dialogsSlice")
        buffer.each do |dialog|
          yield dialog
          next if left.nil?

          left -= 1
          return total if left.zero?
        end
        break if last_chunk

        last_message = nil
        r["dialogs"].reverse_each do |d|
          last_message = messages[Client.dialog_message_key(d["peer"], d["top_message"])]
          break if last_message
        end
        request["exclude_pinned"] = true
        request["offset_id"] = last_message ? last_message.id : 0
        request["offset_date"] = last_message ? last_message.date : 0
        request["offset_peer"] = buffer[-1].input_entity
      end
      total
    end

    # The dialogs iter_dialogs yields, as a TotalList.
    def get_dialogs(limit: nil, offset_date: nil, offset_id: 0, offset_peer: nil, ignore_pinned: false,
                    ignore_migrated: false, folder: nil, archived: nil)
      list = TotalList.new
      list.total = iter_dialogs(limit: limit, offset_date: offset_date, offset_id: offset_id, offset_peer: offset_peer,
                                ignore_pinned: ignore_pinned, ignore_migrated: ignore_migrated, folder: folder,
                                archived: archived) { |d| list << d }
      list
    end

    # A dialog's top message is found by (channel id or nil, message id), as Telethon keys it.
    def self.dialog_message_key(peer, id)
      peer.is?("peerChannel") ? "#{peer['channel_id']}:#{id}" : ":#{id}"
    end

    # Yields the Drafts of the given chats (one, or a list), or of every chat with one.
    def iter_drafts(entity = nil)
      entities = entity.nil? || entity.is_a?(Array) ? entity : [entity]
      if entities.nil? || entities.empty?
        r = call(TL.make("messages.getAllDrafts"))
        items = r["updates"]
      else
        peers = entities.map { |e| TL.make("inputDialogPeer", "peer" => get_input_entity(e)) }
        r = call(TL.make("messages.getPeerDialogs", "peers" => peers))
        items = r["dialogs"]
      end
      known = entity_map(r)
      items.each { |d| yield Draft.new(self, known[Client.peer_id(d["peer"])], d["draft"]) }
      nil
    end

    # The drafts as a TotalList, or the one Draft when one chat was given.
    def get_drafts(entity = nil)
      list = TotalList.new
      iter_drafts(entity) { |d| list << d }
      return list if entity.nil? || entity.is_a?(Array)

      list[0]
    end

    # Moves chats to a folder (1 is the archive, 0 the main list): one folder for all of them, or a list
    # of one per chat. With unpack:, deletes that folder via folders.deleteFolder.
    def edit_folder(entity = nil, folder = nil, unpack: nil)
      raise ArgumentError, "You can only set either entities or unpack, not both" if entity.nil? == unpack.nil?
      return call(TL.make("folders.deleteFolder", "folder_id" => unpack)) unless unpack.nil?

      entities = entity.is_a?(Array) ? entity.map { |e| get_input_entity(e) } : [get_input_entity(entity)]
      raise ArgumentError, "You must specify a folder" if folder.nil?

      folders = folder.is_a?(Array) ? folder : Array.new(entities.size, folder)
      raise ArgumentError, "Number of folders does not match number of entities" if folders.size != entities.size

      peers = []
      entities.each_with_index { |e, i| peers << TL.make("inputFolderPeer", "peer" => e, "folder_id" => folders[i]) }
      call(TL.make("folders.editPeerFolders", "folder_peers" => peers))
    end

    # Leaves a channel or group and deletes the dialog, as Telethon's delete_dialog: a channel is left,
    # a basic group left (unless deactivated), and then, for a user account, the history is deleted
    # (for everyone with revoke). Answers the leave's Updates, or nil.
    def delete_dialog(entity, revoke: false)
      deactivated = entity.is_a?(TL::Object) && entity.is?("chat") && entity["deactivated"] ? true : false
      peer = get_input_entity(entity)
      type = Client.entity_type(peer)
      return call(TL.make("channels.leaveChannel", "channel" => input_channel(peer))) if type == :channel

      result = nil
      if type == :chat && !deactivated
        begin
          result = call(TL.make("messages.deleteChatUser", "chat_id" => peer["chat_id"], "user_id" => TL.make("inputUserSelf"),
                                                           "revoke_history" => revoke))
        rescue RPCError => e
          raise unless e.name == "PEER_ID_INVALID"
        end
      end
      call(TL.make("messages.deleteHistory", "peer" => peer, "max_id" => 0, "revoke" => revoke)) unless is_bot
      result
    end

    # A Conversation in a chat: what is sent there and the answers to it. With a block, it is opened,
    # given to the block, and closed after; without, open and close it yourself.
    #
    #   client.conversation("@SomeBot") do |conv|
    #     conv.send_message("/start")
    #     puts conv.get_response.raw_text
    #   end
    def conversation(entity, timeout: 60, total_timeout: nil, max_messages: 100, exclusive: true,
                     replies_are_responses: true)
      conv = Conversation.new(self, entity, timeout: timeout, total_timeout: total_timeout, max_messages: max_messages,
                                            exclusive: exclusive, replies_are_responses: replies_are_responses)
      return conv unless block_given?

      conv.open
      begin
        yield conv
      ensure
        conv.close
      end
    end

    # The open conversations, by marked chat id.
    attr_reader :conversations
  end
end
