# frozen_string_literal: true

module Telethon
  class Client
    MAX_CHUNK = 100
    MENTION_URL = %r{\A(?:@|\+|tg://user\?id=(\d+))}

    # Telethon's message.sender_id: from_id, else the chat itself for channel posts and for incoming
    # messages in a private chat (which no longer carry from_id).
    def self.sender_id(message)
      return peer_id(message["from_id"]) if message["from_id"]

      peer = message["peer_id"]
      return nil unless peer
      return peer_id(peer) if message["post"] || (!message["out"] && peer.is?("peerUser"))

      nil
    end

    # Telethon's message.file.name: a document's file name attribute, nil for anything else.
    def self.file_name(message)
      Message.new(message).file_name
    end

    # ---- parse modes (Telethon's client/messageparse.py) ----

    # "markdown" (the default, as in Telethon), "html", or nil for plain text.
    def parse_mode
      @parse_mode
    end

    def parse_mode=(mode)
      @parse_mode = Client.parse_mode_name(mode)
    end

    # Telethon's sanitize_parse_mode: "md"/"markdown", "htm"/"html", or nil/"" for none.
    def self.parse_mode_name(mode)
      return nil if mode.nil? || mode == false || mode.to_s.empty?

      case mode.to_s.downcase
      when "md", "markdown" then "markdown"
      when "htm", "html" then "html"
      else raise ArgumentError, "Unknown parse mode #{mode}"
      end
    end

    # [text, entities] for a message in parse_mode (:default for the client's). Mentions written as
    # links (tg://user?id=N, @username) become inputMessageEntityMentionName, or are dropped when the
    # user cannot be found.
    def parse_message_text(message, parse_mode = :default)
      mode = parse_mode == :default ? @parse_mode : Client.parse_mode_name(parse_mode)
      return [message, []] if mode.nil?

      text, entities = mode == "html" ? HTML.parse(message) : Markdown.parse(message)
      raise ArgumentError, "Failed to parse message" if message && !message.empty? && (text.nil? || text.empty?) && entities.empty?

      i = entities.size - 1
      while i >= 0
        e = entities[i]
        if e["length"].zero?
          entities.delete_at(i)
        elsif e.is?("messageEntityTextUrl")
          m = MENTION_URL.match(e["url"])
          if m
            user = m[1] ? m[1].to_i : e["url"]
            entities.delete_at(i) unless replace_with_mention(entities, i, user)
          end
        elsif e.is?("messageEntityMentionName") || e.is?("inputMessageEntityMentionName")
          entities.delete_at(i) unless replace_with_mention(entities, i, e["user_id"])
        end
        i -= 1
      end
      [text, entities]
    end

    # The text with its entities in the client's parse mode (Message#text).
    def unparse_message_text(text, entities)
      case @parse_mode
      when "markdown" then Markdown.unparse(text, entities)
      when "html" then HTML.unparse(text, entities)
      else text
      end
    end

    # ---- reading ----

    MESSAGE_FILTERS = {
      "empty" => "inputMessagesFilterEmpty",
      "photos" => "inputMessagesFilterPhotos",
      "photo" => "inputMessagesFilterPhotos",
      "video" => "inputMessagesFilterVideo",
      "videos" => "inputMessagesFilterVideo",
      "photo_video" => "inputMessagesFilterPhotoVideo",
      "document" => "inputMessagesFilterDocument",
      "documents" => "inputMessagesFilterDocument",
      "file" => "inputMessagesFilterDocument",
      "files" => "inputMessagesFilterDocument",
      "url" => "inputMessagesFilterUrl",
      "urls" => "inputMessagesFilterUrl",
      "gif" => "inputMessagesFilterGif",
      "gifs" => "inputMessagesFilterGif",
      "voice" => "inputMessagesFilterVoice",
      "music" => "inputMessagesFilterMusic",
      "audio" => "inputMessagesFilterMusic",
      "chat_photos" => "inputMessagesFilterChatPhotos",
      "phone_calls" => "inputMessagesFilterPhoneCalls",
      "round_voice" => "inputMessagesFilterRoundVoice",
      "round_video" => "inputMessagesFilterRoundVideo",
      "my_mentions" => "inputMessagesFilterMyMentions",
      "mentions" => "inputMessagesFilterMyMentions",
      "geo" => "inputMessagesFilterGeo",
      "contacts" => "inputMessagesFilterContacts",
      "pinned" => "inputMessagesFilterPinned"
    }.freeze

    def self.messages_filter(filter)
      return TL.make("inputMessagesFilterEmpty") if filter.nil?
      return filter if filter.is_a?(TL::Object)

      raw = filter.to_s
      mapped = MESSAGE_FILTERS[raw.downcase]
      return TL.make(mapped) if mapped

      camel = raw.empty? ? raw : raw[0].downcase + raw[1..]
      return TL.make(camel) if TL.schema.named(camel)

      raise ArgumentError, "Unknown messages filter #{filter.inspect}"
    end

    # Yields messages matching the given options (Telethon's _MessagesIter and _IDsIter).
    # Answers the total message count reported by Telegram (or ids.size for ids mode).
    def iter_messages(entity, limit: nil, offset_date: nil, offset_id: 0, max_id: 0, min_id: 0,
                      add_offset: 0, search: nil, filter: nil, from_user: nil, wait_time: nil,
                      ids: nil, reverse: false, reply_to: nil, scheduled: false, &block)
      unless ids.nil?
        return iter_messages_by_ids(entity, ids, reverse: reverse, wait_time: wait_time, &block)
      end

      peer = entity ? get_input_entity(entity) : nil
      raise ArgumentError, "Cannot reverse global search" if peer.nil? && reverse

      offset_date = offset_date.to_i if offset_date.is_a?(Time)
      offset_date ||= 0
      offset_id ||= 0
      max_id ||= 0
      min_id ||= 0
      add_offset ||= 0

      if reverse
        offset_id = [offset_id, min_id].max
        return nil if offset_id != 0 && max_id != 0 && (max_id - offset_id <= 1)

        max_bound = max_id.zero? ? nil : max_id
      else
        offset_id = [offset_id, max_id].max
        return nil if offset_id != 0 && min_id != 0 && (offset_id - min_id <= 1)

        max_bound = max_id
      end

      if reverse
        if offset_id != 0
          offset_id += 1
        elsif offset_date.zero?
          offset_id = 1
        end
      end

      from_peer = nil
      from_id = nil
      if from_user
        from_peer = get_input_entity(from_user)
        if from_peer.is?("inputPeerSelf")
          get_me if @session.user_id.nil?
          from_id = @session.user_id
        else
          from_id = Client.peer_id(from_peer)
        end
      end

      peer = TL.make("inputPeerEmpty") if peer.nil? && from_peer
      msg_filter = Client.messages_filter(filter)
      has_filter = !msg_filter.is?("inputMessagesFilterEmpty")

      request = if peer.nil?
                  TL.make("messages.searchGlobal", "q" => search || "", "filter" => msg_filter,
                                                   "min_date" => 0, "max_date" => offset_date,
                                                   "offset_rate" => 0, "offset_peer" => TL.make("inputPeerEmpty"),
                                                   "offset_id" => offset_id, "limit" => 1)
                elsif scheduled
                  TL.make("messages.getScheduledHistory", "peer" => peer, "hash" => 0)
                elsif !reply_to.nil?
                  msg_id = reply_to.is_a?(Message) ? reply_to.id : reply_to
                  TL.make("messages.getReplies", "peer" => peer, "msg_id" => msg_id, "offset_id" => offset_id,
                                                 "offset_date" => offset_date, "add_offset" => add_offset,
                                                 "limit" => 1, "max_id" => 0, "min_id" => 0, "hash" => 0)
                elsif !search.nil? || has_filter || !from_peer.nil?
                  if !peer.is?("inputPeerEmpty") && Client.entity_type(peer) == :user
                    from_peer = nil
                  else
                    from_id = nil
                  end
                  req = TL.make("messages.search", "peer" => peer, "q" => search || "", "filter" => msg_filter,
                                                   "min_date" => 0, "max_date" => offset_date,
                                                   "offset_id" => offset_id, "add_offset" => add_offset,
                                                   "limit" => 0, "max_id" => 0, "min_id" => 0, "hash" => 0,
                                                   "from_id" => from_peer)
                  if has_filter && !offset_date.zero? && search.nil? && offset_id.zero?
                    iter_messages(peer, limit: 1, offset_date: offset_date) { |m| req["offset_id"] = m.id + 1 }
                  end
                  req
                else
                  TL.make("messages.getHistory", "peer" => peer, "limit" => 1, "offset_date" => offset_date,
                                                 "offset_id" => offset_id, "min_id" => 0, "max_id" => 0,
                                                 "add_offset" => add_offset, "hash" => 0)
                end

      if !limit.nil? && limit <= 0
        res = call(request)
        return res.is?("messages.messagesNotModified") ? res["count"] : (res["count"] || res["messages"].size)
      end

      left = limit
      wait = wait_time.nil? ? ((left.nil? || left > 3000) ? 1 : 0) : wait_time
      request["add_offset"] = request["add_offset"] - MAX_CHUNK if reverse && request.key?("add_offset")

      last_id = reverse ? 0 : nil
      total = nil
      chunk_index = 0
      loop do
        if chunk_index.positive? && wait && wait.positive?
          sleep_fn = @iter_sleep
          sleep_fn.call(wait)
        end
        chunk_index += 1

        if request.key?("limit")
          chunk = left.nil? || left > MAX_CHUNK ? MAX_CHUNK : left
          request["limit"] = chunk
          if reverse && chunk != MAX_CHUNK && request.key?("add_offset")
            request["add_offset"] = add_offset - chunk
          end
        end

        page = call(TL.make(request.name, request.fields.dup))
        total = page["count"] || page["messages"].size
        known = entity_map(page)
        raw_list = reverse ? page["messages"].reverse : page["messages"]
        buffer = []
        out_of_range = false
        raw_list.each do |raw|
          next if raw.is?("messageEmpty")
          next if from_id && Client.sender_id(raw) != from_id

          if peer
            if reverse
              if raw["id"] <= last_id || (max_bound && raw["id"] >= max_bound)
                out_of_range = true
                break
              end
            elsif (last_id && raw["id"] >= last_id) || raw["id"] <= min_id
              out_of_range = true
              break
            end
          end

          last_id = raw["id"]
          buffer << Message.new(raw, self, known, peer)
        end

        buffer.each do |msg|
          yield msg if block
          next if left.nil?

          left -= 1
          return total if left.zero?
        end

        break if out_of_range
        break if page.is?("messages.messages") || !request.key?("limit")
        break if page["messages"].empty? || (!reverse && page["messages"][0]["id"] <= request["limit"])
        break if buffer.empty?

        last_msg = buffer[-1]
        request["offset_id"] = reverse ? last_msg.id + 1 : last_msg.id
        if request.is?("messages.search")
          request["max_date"] = 0
        elsif request.is?("messages.searchGlobal")
          request["offset_peer"] = last_msg.input_chat || TL.make("inputPeerEmpty")
          request["offset_rate"] = page["next_rate"] || 0
        else
          request["offset_date"] = last_msg.date
        end
      end
      total
    end

    def iter_messages_by_ids(entity, ids, reverse: false, wait_time: nil)
      id_list = ids.is_a?(Array) ? ids.dup : [ids]
      id_list = id_list.reverse if reverse
      total = id_list.size
      peer = entity ? get_input_entity(entity) : nil
      ty = peer ? Client.entity_type(peer) : nil
      wait = wait_time.nil? ? (total > 300 ? 10 : 0) : wait_time
      offset = 0
      chunk_index = 0
      while offset < id_list.size
        if chunk_index.positive? && wait && wait.positive?
          sleep_fn = @iter_sleep
          sleep_fn.call(wait)
        end
        chunk_index += 1
        slice = id_list[offset, MAX_CHUNK]
        offset += MAX_CHUNK
        inputs = slice.map { |id| id.is_a?(TL::Object) ? id : TL.make("inputMessageID", "id" => id) }
        from_peer = nil
        page = if ty == :channel
                 begin
                   call(TL.make("channels.getMessages", "channel" => input_channel(peer), "id" => inputs))
                 rescue MessageIdsEmptyError
                   TL.make("messages.messagesNotModified", "count" => slice.size)
                 end
               else
                 from_peer = peer_of(peer) if peer
                 call(TL.make("messages.getMessages", "id" => inputs))
               end
        if page.is?("messages.messagesNotModified")
          slice.size.times { yield nil if block_given? }
          next
        end
        known = entity_map(page)
        page["messages"].each do |raw|
          if raw.is?("messageEmpty") || (from_peer && raw["peer_id"] != from_peer)
            yield nil if block_given?
          else
            yield Message.new(raw, self, known, peer) if block_given?
          end
        end
      end
      total
    end
    private :iter_messages_by_ids

    # Telethon's get_messages: answers one Message (or nil) for a single ids:, else a TotalList.
    # Without ids:, takes iter_messages' options and defaults limit to 1 (or nil when both min_id and
    # max_id are set). Keeps positional `get_messages(entity, [id, ...])` working for existing callers.
    def get_messages(entity, positional = :unset, limit: :unset, offset_date: nil, offset_id: 0,
                     max_id: 0, min_id: 0, add_offset: 0, search: nil, filter: nil, from_user: nil,
                     wait_time: nil, ids: nil, reverse: false, reply_to: nil, scheduled: false)
      if positional != :unset
        if positional.is_a?(Array) && ids.nil?
          ids = positional
        elsif limit == :unset
          limit = positional
        end
      end
      if limit == :unset
        limit = !min_id.zero? && !max_id.zero? ? nil : 1
      end

      if !ids.nil? && !ids.is_a?(Array)
        found = nil
        iter_messages(entity, limit: limit, offset_date: offset_date, offset_id: offset_id,
                              max_id: max_id, min_id: min_id, add_offset: add_offset, search: search,
                              filter: filter, from_user: from_user, wait_time: wait_time, ids: ids,
                              reverse: reverse, reply_to: reply_to, scheduled: scheduled) do |m|
          found = m
          break
        end
        return found
      end

      list = TotalList.new
      list.total = iter_messages(entity, limit: limit, offset_date: offset_date, offset_id: offset_id,
                                         max_id: max_id, min_id: min_id, add_offset: add_offset, search: search,
                                         filter: filter, from_user: from_user, wait_time: wait_time, ids: ids,
                                         reverse: reverse, reply_to: reply_to, scheduled: scheduled) { |m| list << m }
      list
    end

    def forum_topics(entity, limit: 100)
      call(TL.make("messages.getForumTopics", "peer" => input_peer_for(entity), "offset_date" => 0, "offset_id" => 0,
                                              "offset_topic" => 0, "limit" => limit))["topics"]
    end

    # ---- writing ----

    # Deletes for everyone (revoke), as Telethon's delete_messages does by default.
    def delete_messages(entity, ids, revoke: true)
      peer = input_peer_for(entity)
      if channel?(peer)
        call(TL.make("channels.deleteMessages", "channel" => input_channel(peer), "id" => ids))
      else
        call(TL.make("messages.deleteMessages", "id" => ids, "revoke" => revoke))
      end
    end

    # Sends text, formatted in parse_mode (:default for the client's, markdown unless changed), or
    # with formatting_entities as they are. reply_to is a message id, or a forum topic's. Answers the
    # sent Message.
    def send_message(entity, text = "", reply_to: nil, attributes: nil, parse_mode: :default,
                     formatting_entities: nil, link_preview: true, file: nil, thumb: nil, force_document: false,
                     clear_draft: false, buttons: nil, silent: nil, background: nil, supports_streaming: false,
                     schedule: nil, schedule_repeat_period: nil, comment_to: nil, nosound_video: nil,
                     send_as: nil, message_effect_id: nil, noforwards: false, update_stickersets_order: false,
                     invert_media: false, allow_paid_floodskip: false, quick_reply_shortcut: nil,
                     allow_paid_stars: nil, suggested_post: nil)
      if file
        return send_file(entity, file, caption: text, force_document: force_document, clear_draft: clear_draft,
                                       reply_to: reply_to, attributes: attributes, thumb: thumb,
                                       parse_mode: parse_mode, formatting_entities: formatting_entities,
                                       buttons: buttons, silent: silent, background: background,
                                       supports_streaming: supports_streaming, schedule: schedule,
                                       nosound_video: nosound_video, send_as: send_as,
                                       message_effect_id: message_effect_id, comment_to: comment_to)
      end

      peer = input_peer_for(entity)
      reply_to = reply_to.id if reply_to.is_a?(Message)
      if comment_to
        peer, reply_to = get_comment_data(peer, comment_to)
      end
      message, entities = formatting_entities ? [text, formatting_entities] : parse_message_text(text, parse_mode)
      raise ArgumentError, "The message cannot be empty unless a file is provided" if message.nil? || message.empty?

      schedule = schedule.to_i if schedule.is_a?(Time)
      sender = send_as && get_input_entity(send_as)
      fields = { "peer" => peer, "message" => message, "random_id" => random_id, "entities" => entities,
                 "no_webpage" => !link_preview, "clear_draft" => clear_draft, "noforwards" => noforwards,
                 "silent" => silent ? true : false, "background" => background ? true : false,
                 "update_stickersets_order" => update_stickersets_order ? true : false,
                 "invert_media" => invert_media ? true : false,
                 "allow_paid_floodskip" => allow_paid_floodskip ? true : false,
                 "reply_markup" => build_reply_markup(buttons), "schedule_date" => schedule,
                 "schedule_repeat_period" => schedule_repeat_period, "send_as" => sender,
                 "quick_reply_shortcut" => quick_reply_shortcut, "effect" => message_effect_id,
                 "allow_paid_stars" => allow_paid_stars, "suggested_post" => suggested_post }
      fields["reply_to"] = TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_to) if reply_to
      request = TL.make("messages.sendMessage", fields)
      result = call(request)
      if result.is?("updateShortSentMessage")
        raw = TL.make("message", "id" => result["id"], "peer_id" => peer_of(peer), "message" => message,
                                 "date" => result["date"], "out" => result["out"], "media" => result["media"],
                                 "entities" => result["entities"], "ttl_period" => result["ttl_period"],
                                 "reply_to" => request["reply_to"])
        return Message.new(raw, self, {}, peer)
      end
      response_message(request, result, peer)
    end

    # Replaces a message's text or media (in parse_mode, as send_message). Answers the edited Message.
    def edit_message(entity, id, text = nil, parse_mode: :default, attributes: nil, formatting_entities: nil,
                     link_preview: true, file: nil, thumb: nil, force_document: false, buttons: nil,
                     supports_streaming: false, schedule: nil)
      peer = input_peer_for(entity)
      id = id.id if id.is_a?(Message)
      message, entities = if text.nil?
                            [nil, nil]
                          elsif formatting_entities
                            [text, formatting_entities]
                          else
                            parse_message_text(text, parse_mode)
                          end
      media = if file
                file_to_media(file, force_document, nil, nil, attributes, thumb, false, false,
                              supports_streaming, nil, nil, nil)
              end
      schedule = schedule.to_i if schedule.is_a?(Time)
      request = TL.make("messages.editMessage", "peer" => peer, "id" => id, "message" => message,
                                                "media" => media, "no_webpage" => !link_preview,
                                                "entities" => entities, "reply_markup" => build_reply_markup(buttons),
                                                "schedule_date" => schedule)
      response_message(request, call(request), peer)
    end

    # Forwards without the "Forwarded from" header when drop_author. Answers the new Messages, in order
    # (nil for any Telegram did not forward).
    def forward_messages(to_entity, ids, from_entity, silent: nil, background: nil, with_my_score: nil,
                         drop_author: false, drop_media_captions: false, noforwards: false,
                         allow_paid_floodskip: false, top_msg_id: nil, reply_to: nil, as_album: nil,
                         schedule: nil, schedule_repeat_period: nil, send_as: nil, quick_reply_shortcut: nil,
                         message_effect_id: nil, video_timestamp: nil, allow_paid_stars: nil, suggested_post: nil)
      _ = as_album
      peer = input_peer_for(to_entity)
      schedule = schedule.to_i if schedule.is_a?(Time)
      sender = send_as && get_input_entity(send_as)
      reply_id = reply_to.is_a?(Message) ? reply_to.id : reply_to
      fields = { "from_peer" => input_peer_for(from_entity), "id" => ids, "to_peer" => peer,
                 "random_id" => Array.new(ids.size) { random_long },
                 "drop_author" => drop_author ? true : nil, "silent" => silent ? true : nil,
                 "background" => background ? true : nil, "with_my_score" => with_my_score ? true : nil,
                 "drop_media_captions" => drop_media_captions ? true : nil,
                 "noforwards" => noforwards ? true : nil,
                 "allow_paid_floodskip" => allow_paid_floodskip ? true : nil,
                 "top_msg_id" => top_msg_id, "schedule_date" => schedule,
                 "schedule_repeat_period" => schedule_repeat_period, "send_as" => sender,
                 "quick_reply_shortcut" => quick_reply_shortcut, "effect" => message_effect_id,
                 "video_timestamp" => video_timestamp, "allow_paid_stars" => allow_paid_stars,
                 "suggested_post" => suggested_post }
      fields["reply_to"] = TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_id) if reply_id
      request = TL.make("messages.forwardMessages", fields)
      response_messages(request, call(request), peer)
    end

    # Marks the chat read up to max_id (0: everything), and its mentions too with clear_mentions.
    # Answers what Telegram did: true for a channel, else its messages.affectedMessages.
    def send_read_acknowledge(entity, max_id: 0, clear_mentions: false, clear_reactions: false)
      peer = input_peer_for(entity)
      call(TL.make("messages.readMentions", "peer" => peer)) if clear_mentions
      call(TL.make("messages.readReactions", "peer" => peer)) if clear_reactions
      if channel?(peer)
        call(TL.make("channels.readHistory", "channel" => input_channel(peer), "max_id" => max_id))
      else
        call(TL.make("messages.readHistory", "peer" => peer, "max_id" => max_id))
      end
    end

    # Pins a message (silently unless notify); answers the service message that announces it, if any.
    def pin_message(entity, id, notify: false, pm_oneside: false)
      pin(entity, id, false, notify, pm_oneside)
    end

    # Unpins a message, or every message with no id.
    def unpin_message(entity, id = nil, notify: false)
      pin(entity, id, true, notify, false)
      nil
    end

    private

    def get_comment_data(peer, comment_to)
      msg_id = comment_to.is_a?(Message) ? comment_to.id : comment_to
      res = call(TL.make("messages.getDiscussionMessage", "peer" => peer, "msg_id" => msg_id))
      msg = res["messages"][0]
      discussion = res["chats"].find { |c| Client.peer_id(c) == Client.peer_id(msg["peer_id"]) }
      [discussion ? get_input_entity(discussion) : peer, msg["id"]]
    end

    def pin(entity, id, unpin, notify, pm_oneside)
      peer = input_peer_for(entity)
      if id.nil? || id <= 0
        call(TL.make("messages.unpinAllMessages", "peer" => peer))
        return nil
      end
      request = TL.make("messages.updatePinnedMessage", "peer" => peer, "id" => id, "silent" => !notify,
                                                        "unpin" => unpin, "pm_oneside" => pm_oneside)
      result = call(request)
      return nil if unpin || updates_of(result).empty?

      response_message(request, result, peer)
    end

    # Telethon's _replace_with_mention: the entity at i as a mention of user, if the user is found.
    def replace_with_mention(entities, i, user)
      peer = get_input_entity(user)
      input_user = case peer.name
                   when "inputPeerSelf" then TL.make("inputUserSelf")
                   when "inputPeerUser" then TL.make("inputUser", "user_id" => peer["user_id"], "access_hash" => peer["access_hash"])
                   end
      return false unless input_user

      entities[i] = TL.make("inputMessageEntityMentionName", "offset" => entities[i]["offset"],
                                                             "length" => entities[i]["length"], "user_id" => input_user)
      true
    rescue Error
      false
    end

    public

    # utils.get_peer of an input peer: the peerUser, peerChat or peerChannel it names.
    def get_peer(input)
      peer_of(input)
    end

    private

    # utils.get_peer of an input peer.
    def peer_of(input)
      case input.name
      when "inputPeerSelf" then TL.make("peerUser", "user_id" => @session.user_id)
      when "inputPeerUser" then TL.make("peerUser", "user_id" => input["user_id"])
      when "inputPeerChat" then TL.make("peerChat", "chat_id" => input["chat_id"])
      else TL.make("peerChannel", "channel_id" => input["channel_id"])
      end
    end

    def entity_map(page)
      map = {}
      (page["users"] || []).each { |u| map[Client.peer_id(u)] = u }
      (page["chats"] || []).each { |c| map[Client.peer_id(c)] = c }
      map
    end

    def updates_of(result)
      return [] unless result.is_a?(TL::Object)

      case result.name
      when "updates", "updatesCombined" then result["updates"]
      when "updateShort" then [result["update"]]
      else []
      end
    end

    # Telethon's _get_response_message for a request that sends or edits one message: the Message
    # the answer carries for it, or nil.
    def response_message(request, result, input_chat)
      found = response_parts(request, result, input_chat)
      return found[2] if found[2]

      random_id = request["random_id"]
      return nil unless random_id.is_a?(Integer)

      id = found[0][random_id]
      id && found[1][id]
    end

    # The same for a request that sends several (random_id a list): the Messages in its order.
    def response_messages(request, result, input_chat)
      found = response_parts(request, result, input_chat)
      return [found[2]] if found[2]

      request["random_id"].map do |rnd|
        id = found[0][rnd]
        id && found[1][id]
      end
    end

    # [random_id => message id, message id => Message, the Message to answer at once or nil].
    def response_parts(request, result, input_chat)
      random_to_id = {}
      id_to_message = {}
      return [random_to_id, id_to_message, nil] unless result.is_a?(TL::Object)

      known = result.is?("updateShort") ? {} : entity_map(result)
      # An album request carries its random ids in its media; Telethon passes it those ids as a list.
      # No request (kick_participant): the first new message, as Telethon answers.
      has_random = request && ((request.key?("random_id") && !request["random_id"].nil?) ||
                               request.is?("messages.sendMultiMedia"))
      channel_request = request && request["peer"] && request["peer"].is?("inputPeerChannel")
      updates_of(result).each do |update|
        case update.name
        when "updateMessageID" then random_to_id[update["random_id"]] = update["id"]
        when "updateNewMessage", "updateNewChannelMessage"
          message = Message.new(update["message"], self, known, input_chat)
          return [random_to_id, id_to_message, message] unless has_random

          id_to_message[message.id] = message
        when "updateEditMessage"
          next if request.nil? || channel_request

          message = Message.new(update["message"], self, known, input_chat)
          if has_random
            id_to_message[message.id] = message
          elsif request["id"] == message.id
            return [random_to_id, id_to_message, message]
          end
        when "updateEditChannelMessage"
          next unless request && request["peer"] && peer_of(request["peer"]) == update["message"]["peer_id"]
          next unless request["id"] == update["message"]["id"]

          return [random_to_id, id_to_message, Message.new(update["message"], self, known, input_chat)]
        when "updateNewScheduledMessage"
          message = Message.new(update["message"], self, known, input_chat)
          id_to_message[message.id] = message
        end
      end
      [random_to_id, id_to_message, nil]
    end

    # Random bytes from the random source (tests replace it with a fixed stream), else secure ones.
    def random_bytes(count)
      source = @random_source
      source ? source.call(count) : Crypto.random_bytes(count)
    end

    # helpers.generate_random_long, which file ids and forwards take: little-endian.
    def random_long
      random_bytes(8).unpack1("q<")
    end

    # What a TL request draws for its own random_id when it is not given one: big-endian.
    def random_id
      random_bytes(8).unpack1("q>")
    end
  end
end
