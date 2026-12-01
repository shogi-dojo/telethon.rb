# frozen_string_literal: true

module Telethon
  class Client
    MAX_PARTICIPANTS_CHUNK = 200
    MAX_ADMIN_LOG_CHUNK = 100
    MAX_PROFILE_PHOTO_CHUNK = 100
    # The participant filters that take a search text.
    QUERY_FILTERS = %w[channelParticipantsBanned channelParticipantsKicked channelParticipantsSearch
                       channelParticipantsContacts].freeze
    ADMIN_PERMISSIONS = %w[change_info post_messages edit_messages delete_messages ban_users invite_users pin_messages
                           add_admins anonymous manage_call].freeze

    # ---- participants ----

    # Yields the users of a group or channel, each with its participant entry in user.participant,
    # as Telethon's iter_participants. search filters by name and username; filter is a
    # channelParticipants* value or its name ("channelParticipantsAdmins"). In a private chat it is
    # the other user. Answers how many there are in all.
    def iter_participants(entity, limit: nil, search: "", filter: nil, aggressive: false)
      _ = aggressive
      filter = participants_filter(filter)
      peer = get_input_entity(entity)
      type = Client.entity_type(peer)
      search_text = search.to_s
      folded = search_text.downcase(:fold)
      matching = !search_text.empty? && (!filter.nil? || type != :channel)
      left = limit.nil? ? nil : [limit, 0].max

      if type == :chat
        full = call(TL.make("messages.getFullChat", "chat_id" => peer["chat_id"]))
        participants = full["full_chat"]["participants"]
        return 0 unless participants.is?("chatParticipants")

        users = {}
        full["users"].each { |u| users[u["id"]] = u }
        participants["participants"].each do |participant|
          next if participant.is?("channelParticipantLeft")

          user = users[participant.is?("channelParticipantBanned") ? participant["peer"]["user_id"] : participant["user_id"]]
          next if matching && !Client.matches_search?(user, folded)
          break if left&.zero?

          user.participant = participant
          yield user
          left -= 1 if left
        end
        return participants["participants"].size
      end

      unless type == :channel
        return 1 if left&.zero?

        user = get_entity(peer)
        if !matching || Client.matches_search?(user, folded)
          user.participant = nil
          yield user
        end
        return 1
      end

      channel = input_channel(peer)
      if left&.zero?
        return call(TL.make("channels.getFullChannel", "channel" => channel))["full_chat"]["participants_count"]
      end

      request = TL.make("channels.getParticipants", "channel" => channel,
                                                    "filter" => filter || TL.make("channelParticipantsSearch", "q" => search_text),
                                                    "offset" => 0, "limit" => MAX_PARTICIPANTS_CHUNK, "hash" => 0)
      seen = {}
      total = nil
      loop do
        if limit
          room = limit - request["offset"]
          request["limit"] = room < MAX_PARTICIPANTS_CHUNK ? room : MAX_PARTICIPANTS_CHUNK
          break if request["offset"] > limit
        else
          request["limit"] = MAX_PARTICIPANTS_CHUNK
        end
        if total.nil?
          f = request["filter"]
          unless f.is?("channelParticipantsRecent") || (f.is?("channelParticipantsSearch") && f["q"].to_s.empty?)
            total = call(TL.make("channels.getParticipants", "channel" => channel, "filter" => TL.make("channelParticipantsRecent"),
                                                             "offset" => 0, "limit" => 1, "hash" => 0))["count"]
          end
        end
        answer = call(request)
        total = answer["count"] if total.nil?
        break if answer["users"].empty?

        request["offset"] += answer["participants"].size
        users = {}
        answer["users"].each { |u| users[u["id"]] = u }
        buffer = []
        answer["participants"].each do |participant|
          next if participant.is?("channelParticipantLeft")

          if participant.is?("channelParticipantBanned")
            next unless participant["peer"].is?("peerUser")

            user_id = participant["peer"]["user_id"]
          else
            user_id = participant["user_id"]
          end
          user = users[user_id]
          next if (matching && !Client.matches_search?(user, folded)) || seen.key?(user["id"])

          seen[user_id] = true
          user.participant = participant
          buffer << user
        end
        break if buffer.empty?

        buffer.each do |user|
          yield user
          next if left.nil?

          left -= 1
          return total if left.zero?
        end
      end
      total
    end

    def get_participants(entity, limit: nil, search: "", filter: nil, aggressive: false)
      list = TotalList.new
      list.total = iter_participants(entity, limit: limit, search: search, filter: filter, aggressive: aggressive) { |u| list << u }
      list
    end

    # Telethon's search match: the display name or the username contains the text, case folded.
    def self.matches_search?(user, folded)
      return true if Custom.display_name(user).downcase(:fold).include?(folded)

      (user["username"] || "").downcase(:fold).include?(folded)
    end

    # ---- admin log ----

    # Yields a channel's admin log as AdminLogEvents, newest first. The flags (join: true, ban: true...)
    # keep only those kinds; admins keeps those by these users. Answers nil.
    def iter_admin_log(entity, limit: nil, max_id: 0, min_id: 0, search: nil, admins: nil, join: nil, leave: nil,
                       invite: nil, restrict: nil, unrestrict: nil, ban: nil, unban: nil, promote: nil, demote: nil,
                       info: nil, settings: nil, pinned: nil, edit: nil, delete: nil, group_call: nil)
      wanted = [join, leave, invite, restrict, unrestrict, ban, unban, promote, demote, info, settings, pinned, edit, delete,
                group_call]
      events_filter = nil
      if wanted.any? { |w| w }
        events_filter = TL.make("channelAdminLogEventsFilter",
                                "join" => join == true, "leave" => leave == true, "invite" => invite == true,
                                "ban" => restrict == true, "unban" => unrestrict == true, "kick" => ban == true,
                                "unkick" => unban == true, "promote" => promote == true, "demote" => demote == true,
                                "info" => info == true, "settings" => settings == true, "pinned" => pinned == true,
                                "edit" => edit == true, "delete" => delete == true, "group_call" => group_call == true)
      end
      peer = get_input_entity(entity)
      admin_list = []
      if admins
        (admins.is_a?(Array) ? admins : [admins]).each { |a| admin_list << Client.input_user(get_input_entity(a)) }
      end
      request = TL.make("channels.getAdminLog", "channel" => input_channel(peer), "q" => search || "", "min_id" => min_id,
                                                "max_id" => max_id, "limit" => 0, "events_filter" => events_filter,
                                                "admins" => admin_list.empty? ? nil : admin_list)
      left = limit.nil? ? nil : [limit, 0].max
      return nil if left&.zero?

      loop do
        request["limit"] = left.nil? || left > MAX_ADMIN_LOG_CHUNK ? MAX_ADMIN_LOG_CHUNK : left
        r = call(request)
        known = entity_map(r)
        lowest = nil
        r["events"].each { |e| lowest = e["id"] if lowest.nil? || e["id"] < lowest }
        request["max_id"] = lowest || 0
        r["events"].each do |ev|
          yield AdminLogEvent.new(self, ev, known, peer)
          next if left.nil?

          left -= 1
          return nil if left.zero?
        end
        break if r["events"].size < request["limit"] || r["events"].empty?
      end
      nil
    end

    def get_admin_log(entity, limit: nil, max_id: 0, min_id: 0, search: nil, admins: nil, join: nil, leave: nil,
                      invite: nil, restrict: nil, unrestrict: nil, ban: nil, unban: nil, promote: nil, demote: nil,
                      info: nil, settings: nil, pinned: nil, edit: nil, delete: nil, group_call: nil)
      list = TotalList.new
      iter_admin_log(entity, limit: limit, max_id: max_id, min_id: min_id, search: search, admins: admins, join: join,
                             leave: leave, invite: invite, restrict: restrict, unrestrict: unrestrict, ban: ban,
                             unban: unban, promote: promote, demote: demote, info: info, settings: settings,
                             pinned: pinned, edit: edit, delete: delete, group_call: group_call) { |e| list << e }
      list
    end

    # ---- profile photos ----

    # Yields the profile photos of a user, or the photos a group or channel has had, newest first, as
    # TL photo values. Answers how many there are in all, when Telegram says.
    def iter_profile_photos(entity, limit: nil, offset: 0, max_id: 0)
      peer = get_input_entity(entity)
      request = if Client.entity_type(peer) == :user
                  TL.make("photos.getUserPhotos", "user_id" => Client.input_user(peer), "offset" => offset,
                                                  "max_id" => max_id, "limit" => 1)
                else
                  TL.make("messages.search", "peer" => peer, "q" => "", "filter" => TL.make("inputMessagesFilterChatPhotos"),
                                             "min_date" => 0, "max_date" => 0, "offset_id" => 0, "add_offset" => offset,
                                             "limit" => 1, "max_id" => max_id, "min_id" => 0, "hash" => 0)
                end
      left = limit.nil? ? nil : [limit, 0].max
      if left&.zero?
        result = call(request)
        return result["photos"].size if result.is?("photos.photos")
        return result["messages"].size if result.is?("messages.messages")

        return result["count"]
      end

      total = nil
      loop do
        request["limit"] = left.nil? || left > MAX_PROFILE_PHOTO_CHUNK ? MAX_PROFILE_PHOTO_CHUNK : left
        result = call(request)
        buffer = []
        last_chunk = false
        case result.name
        when "photos.photos"
          buffer = result["photos"]
          total = buffer.size
          last_chunk = true
        when "messages.messages"
          result["messages"].each { |x| buffer << x["action"]["photo"] if Client.chat_photo_action?(x) }
          total = buffer.size
          last_chunk = true
        when "photos.photosSlice"
          buffer = result["photos"]
          total = result["count"]
          if buffer.size < request["limit"]
            last_chunk = true
          else
            request["offset"] += buffer.size
          end
        else
          total = result["count"]
          seen_id = nil
          if result.is?("messages.channelMessages")
            full = call(TL.make("channels.getFullChannel", "channel" => input_channel(request["peer"])))
            photo = full["full_chat"]["chat_photo"]
            if photo&.is?("photo")
              buffer << photo
              seen_id = photo["id"]
            end
          end
          result["messages"].each do |x|
            buffer << x["action"]["photo"] if Client.chat_photo_action?(x) && x["action"]["photo"]["id"] != seen_id
          end
          if result["messages"].size < request["limit"]
            last_chunk = true
          elsif !result["messages"].empty?
            request["add_offset"] = 0
            request["offset_id"] = result["messages"][-1]["id"]
          end
        end
        break if buffer.empty?

        buffer.each do |photo|
          yield photo
          next if left.nil?

          left -= 1
          return total if left.zero?
        end
        break if last_chunk
      end
      total
    end

    def get_profile_photos(entity, limit: nil, offset: 0, max_id: 0)
      list = TotalList.new
      list.total = iter_profile_photos(entity, limit: limit, offset: offset, max_id: max_id) { |p| list << p }
      list
    end

    def self.chat_photo_action?(message)
      action = message["action"]
      action ? action.is?("messageActionChatEditPhoto") : false
    end

    # ---- chat actions ----

    # Shows "typing" (or another action) in a chat. With a block it is shown, repeated every delay
    # seconds, while the block runs, and cancelled after unless auto_cancel is false; without one,
    # call start and stop on the ChatAction it answers. "cancel" stops it at once and answers the
    # call's result. action is a name ("typing", "photo", "record-voice"...) or a sendMessage*Action.
    def action(entity, action, delay: 4, auto_cancel: true)
      action = ChatAction.named(action) if action.is_a?(String)
      unless action.is_a?(TL::Object) && TL.schema.named(action.name).result == "SendMessageAction"
        raise ArgumentError, "Cannot use #{action.inspect} as action"
      end
      if action.is?("sendMessageCancelAction")
        return call(TL.make("messages.setTyping", "peer" => get_input_entity(entity), "action" => action))
      end

      chat_action = ChatAction.new(self, entity, action, delay, auto_cancel)
      return chat_action unless block_given?

      chat_action.start_action
      begin
        yield chat_action
      ensure
        chat_action.stop
      end
    end

    # ---- admin rights ----

    # Makes user an admin of a group or channel, or changes what the admin may do. In a channel or
    # megagroup each right left nil follows is_admin; in a basic group a user is an admin or not.
    def edit_admin(entity, user, change_info: nil, post_messages: nil, edit_messages: nil, delete_messages: nil,
                   ban_users: nil, invite_users: nil, pin_messages: nil, add_admins: nil, manage_call: nil,
                   anonymous: nil, is_admin: nil, title: nil)
      peer = get_input_entity(entity)
      user = get_input_entity(user)
      type = Client.entity_type(peer)
      if type == :channel
        if post_messages || edit_messages
          channel_id = peer["channel_id"]
          @megagroup_cache[channel_id] = get_entity(peer)["megagroup"] ? true : false unless @megagroup_cache.key?(channel_id)
          if @megagroup_cache[channel_id]
            post_messages = nil
            edit_messages = nil
          end
        end
        given = { "change_info" => change_info, "post_messages" => post_messages, "edit_messages" => edit_messages,
                  "delete_messages" => delete_messages, "ban_users" => ban_users, "invite_users" => invite_users,
                  "pin_messages" => pin_messages, "add_admins" => add_admins, "anonymous" => anonymous,
                  "manage_call" => manage_call }
        rights = {}
        ADMIN_PERMISSIONS.each do |name|
          value = given[name].nil? ? is_admin : given[name]
          rights[name] = value ? true : false
        end
        return call(TL.make("channels.editAdmin", "channel" => input_channel(peer), "user_id" => Client.input_user(user),
                                                  "admin_rights" => TL.make("chatAdminRights", rights), "rank" => title || ""))
      end
      raise ArgumentError, "You can only edit permissions in groups and channels" unless type == :chat

      if is_admin.nil?
        is_admin = [change_info, post_messages, edit_messages, delete_messages, ban_users, invite_users, pin_messages,
                    add_admins, anonymous, manage_call].any? { |v| v }
      end
      call(TL.make("messages.editChatAdmin", "chat_id" => peer["chat_id"], "user_id" => Client.input_user(user),
                                             "is_admin" => is_admin ? true : false))
    end

    # Restricts a user in a channel or megagroup (or, with no user, everyone's default rights):
    # each right false takes it away, until until_date (a Time or Unix time; nil is forever).
    def edit_permissions(entity, user = nil, until_date = nil, view_messages: true, send_messages: true,
                         send_media: true, send_stickers: true, send_gifs: true, send_games: true, send_inline: true,
                         embed_link_previews: true, send_polls: true, change_info: true, invite_users: true,
                         pin_messages: true)
      peer = get_input_entity(entity)
      raise ArgumentError, "You must pass either a channel or a supergroup" unless Client.entity_type(peer) == :channel

      until_date = until_date.to_i if until_date.is_a?(Time)
      rights = TL.make("chatBannedRights", "until_date" => until_date || 0, "view_messages" => !view_messages,
                                           "send_messages" => !send_messages, "send_media" => !send_media,
                                           "send_stickers" => !send_stickers, "send_gifs" => !send_gifs,
                                           "send_games" => !send_games, "send_inline" => !send_inline,
                                           "embed_links" => !embed_link_previews, "send_polls" => !send_polls,
                                           "change_info" => !change_info, "invite_users" => !invite_users,
                                           "pin_messages" => !pin_messages)
      if user.nil?
        return call(TL.make("messages.editChatDefaultBannedRights", "peer" => peer, "banned_rights" => rights))
      end

      call(TL.make("channels.editBanned", "channel" => input_channel(peer), "participant" => get_input_entity(user),
                                          "banned_rights" => rights))
    end

    # Removes a user from a group or channel without banning them (in a channel: banned, then let back
    # in half a second later), or leaves it when user is "me". Answers the service message, or nil.
    def kick_participant(entity, user)
      peer = get_input_entity(entity)
      user = get_input_entity(user)
      case Client.entity_type(peer)
      when :chat
        resp = call(TL.make("messages.deleteChatUser", "chat_id" => peer["chat_id"], "user_id" => Client.input_user(user)))
      when :channel
        if user.is?("inputPeerSelf")
          resp = call(TL.make("channels.leaveChannel", "channel" => input_channel(peer)))
        else
          resp = call(TL.make("channels.editBanned", "channel" => input_channel(peer), "participant" => user,
                                                     "banned_rights" => TL.make("chatBannedRights", "until_date" => 0,
                                                                                                    "view_messages" => true)))
          @kick_sleep.call(0.5)
          call(TL.make("channels.editBanned", "channel" => input_channel(peer), "participant" => user,
                                              "banned_rights" => TL.make("chatBannedRights", "until_date" => 0)))
        end
      else
        raise ArgumentError, "You must pass either a channel or a chat"
      end
      # Telethon gives _get_response_message no request: the first new message the answer has.
      found = response_parts(nil, resp, peer)
      found[2]
    end

    # How a pause between a kick's two calls is taken (tests replace it).
    attr_writer :kick_sleep

    # What user may do in a group or channel, as a ParticipantPermissions. With no user, the chat's
    # default banned rights (a chatBannedRights), or nil for a private chat.
    def get_permissions(entity, user = nil)
      entity = get_entity(entity)
      if user.nil?
        case entity.name
        when "channel", "community"
          full = call(TL.make("channels.getFullChannel", "channel" => input_channel(Custom.input_peer_of(self, entity))))
        when "chat"
          full = call(TL.make("messages.getFullChat", "chat_id" => entity["id"]))
        else
          return nil
        end
        return full["chats"][0]["default_banned_rights"]
      end

      peer = get_input_entity(entity)
      user = get_input_entity(user)
      case Client.entity_type(peer)
      when :channel
        participant = call(TL.make("channels.getParticipant", "channel" => input_channel(peer), "participant" => user))
        ParticipantPermissions.new(participant["participant"], false)
      when :chat
        chat = call(TL.make("messages.getFullChat", "chat_id" => peer["chat_id"]))
        user_id = user.is?("inputPeerSelf") ? @session.user_id : user["user_id"]
        chat["full_chat"]["participants"]["participants"].each do |participant|
          return ParticipantPermissions.new(participant, true) if participant["user_id"] == user_id
        end
        raise RPCError.from_rpc(400, "USER_NOT_PARTICIPANT", "messages.getFullChat")
      else
        raise ArgumentError, "You must pass either a channel or a chat"
      end
    end

    # A channel's statistics (stats.broadcastStats, or stats.megagroupStats for a megagroup), or a
    # message's (stats.messageStats), asked on the data center that keeps them.
    def get_stats(entity, message = nil)
      peer = get_input_entity(entity)
      raise TypeError, "You must pass a channel entity" unless Client.entity_type(peer) == :channel

      channel = input_channel(peer)
      message = message.id if message.is_a?(Message)
      request = if message.nil?
                  TL.make("stats.getBroadcastStats", "channel" => channel)
                else
                  TL.make("stats.getMessageStats", "channel" => channel, "msg_id" => message)
                end
      begin
        return call(request)
      rescue RPCError => e
        raise unless e.name == "STATS_MIGRATE" || (message.nil? && e.name == "BROADCAST_REQUIRED")

        dc = e.value
        if e.name == "BROADCAST_REQUIRED"
          request = TL.make("stats.getMegagroupStats", "channel" => channel)
          begin
            return call(request)
          rescue RPCError => e2
            raise unless e2.name == "STATS_MIGRATE"

            dc = e2.value
          end
        end
      end
      call_on(dc, request)
    end

    private

    # A participants filter from its TL value or name; nil for none.
    def participants_filter(filter)
      return filter if filter.nil? || filter.is_a?(TL::Object)

      name = filter.to_s
      QUERY_FILTERS.include?(name) ? TL.make(name, "q" => "") : TL.make(name)
    end
  end

  # Telethon's _ChatAction: shows an action in a chat, repeated every delay seconds from a thread of
  # its own, until stopped.
  class ChatAction
    NAMES = { "typing" => "sendMessageTypingAction", "contact" => "sendMessageChooseContactAction",
              "game" => "sendMessageGamePlayAction", "location" => "sendMessageGeoLocationAction",
              "sticker" => "sendMessageChooseStickerAction", "record-audio" => "sendMessageRecordAudioAction",
              "record-voice" => "sendMessageRecordAudioAction", "record-round" => "sendMessageRecordRoundAction",
              "record-video" => "sendMessageRecordVideoAction", "audio" => "sendMessageUploadAudioAction",
              "voice" => "sendMessageUploadAudioAction", "song" => "sendMessageUploadAudioAction",
              "round" => "sendMessageUploadRoundAction", "video" => "sendMessageUploadVideoAction",
              "photo" => "sendMessageUploadPhotoAction", "document" => "sendMessageUploadDocumentAction",
              "file" => "sendMessageUploadDocumentAction", "cancel" => "sendMessageCancelAction" }.freeze
    # The upload actions, which carry a progress (Telethon starts them at 1).
    UPLOADS = %w[sendMessageUploadAudioAction sendMessageUploadRoundAction sendMessageUploadVideoAction
                 sendMessageUploadPhotoAction sendMessageUploadDocumentAction].freeze

    def self.named(name)
      found = NAMES[name.downcase]
      raise ArgumentError, "No such action \"#{name}\"" unless found

      UPLOADS.include?(found) ? TL.make(found, "progress" => 1) : TL.make(found)
    end

    attr_reader :action

    def initialize(client, chat, action, delay, auto_cancel)
      @client = client
      @chat = chat
      @action = action
      @delay = delay
      @auto_cancel = auto_cancel
      @running = false
      @thread = nil
      @lock = Mutex.new
    end

    def start_action
      @chat = @client.get_input_entity(@chat)
      @running = true
      @thread = Thread.new { repeat }
      self
    end

    def stop
      return unless @thread

      @lock.lock
      @running = false
      @lock.unlock
      thread = @thread
      @thread = nil
      thread.join
      return unless @auto_cancel

      @client.call(TL.make("messages.setTyping", "peer" => @chat, "action" => TL.make("sendMessageCancelAction")))
    end

    # For an upload action: how far it is, as Telethon's progress callback (100 * round(current / total)).
    def progress(current, total)
      return unless @action.key?("progress")

      @action["progress"] = 100 * (current.to_f / total).round(half: :even)
    end

    private

    def running?
      @lock.lock
      running = @running
      @lock.unlock
      running
    end

    def repeat
      while running?
        begin
          @client.call(TL.make("messages.setTyping", "peer" => @chat, "action" => @action))
        rescue TransportError, IOError, SystemCallError
          return
        end
        waited = 0.0
        while waited < @delay && running?
          sleep(0.05)
          waited += 0.05
        end
      end
    end
  end
end
