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

    # Yields the chat's messages newest first, as Messages (with their senders and chats): history,
    # or one forum topic's with reply_to. limit nil means all of them.
    def iter_messages(entity, limit: nil, reply_to: nil, offset_id: 0)
      peer = input_peer_for(entity)
      left = limit
      offset = offset_id
      loop do
        chunk = left ? [left, MAX_CHUNK].min : MAX_CHUNK
        request = if reply_to
                    TL.make("messages.getReplies", "peer" => peer, "msg_id" => reply_to, "offset_id" => offset,
                                                   "offset_date" => 0, "add_offset" => 0, "limit" => chunk,
                                                   "max_id" => 0, "min_id" => 0, "hash" => 0)
                  else
                    TL.make("messages.getHistory", "peer" => peer, "offset_id" => offset, "offset_date" => 0,
                                                   "add_offset" => 0, "limit" => chunk, "max_id" => 0, "min_id" => 0,
                                                   "hash" => 0)
                  end
        page = call(request)
        known = entity_map(page)
        messages = page["messages"]
        last = nil
        messages.each do |raw|
          next if raw.is?("messageEmpty")

          yield Message.new(raw, self, known, peer)
          last = raw
          if left
            left -= 1
            return if left.zero?
          end
        end
        # As Telethon: a non-slice answer is everything; an empty one, or one reaching id <= limit, the end.
        break if page.is?("messages.messages") || messages.empty? || messages[0]["id"] <= chunk || last.nil?

        offset = last["id"]
      end
    end

    # The Messages with these ids, in the order asked, nil for those that do not exist.
    def get_messages(entity, ids)
      peer = input_peer_for(entity)
      inputs = ids.map { |id| TL.make("inputMessageID", "id" => id) }
      page = if channel?(peer)
               call(TL.make("channels.getMessages", "channel" => input_channel(peer), "id" => inputs))
             else
               call(TL.make("messages.getMessages", "id" => inputs))
             end
      known = entity_map(page)
      by_id = {}
      page["messages"].each { |m| by_id[m["id"]] = m unless m.is?("messageEmpty") }
      ids.map do |id|
        raw = by_id[id]
        raw && Message.new(raw, self, known, peer)
      end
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
    def send_message(entity, text, reply_to: nil, parse_mode: :default, formatting_entities: nil, link_preview: true,
                     silent: nil, clear_draft: false, noforwards: false)
      peer = input_peer_for(entity)
      message, entities = formatting_entities ? [text, formatting_entities] : parse_message_text(text, parse_mode)
      raise ArgumentError, "The message cannot be empty unless a file is provided" if message.nil? || message.empty?

      fields = { "peer" => peer, "message" => message, "random_id" => random_id, "entities" => entities,
                 "no_webpage" => !link_preview, "clear_draft" => clear_draft, "noforwards" => noforwards,
                 "silent" => silent ? true : false }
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

    # Replaces a message's text (in parse_mode, as send_message). Answers the edited Message.
    def edit_message(entity, id, text, parse_mode: :default, formatting_entities: nil, link_preview: true)
      peer = input_peer_for(entity)
      message, entities = formatting_entities ? [text, formatting_entities] : parse_message_text(text, parse_mode)
      request = TL.make("messages.editMessage", "peer" => peer, "id" => id, "message" => message,
                                                "no_webpage" => !link_preview, "entities" => entities)
      response_message(request, call(request), peer)
    end

    # Forwards without the "Forwarded from" header when drop_author. Answers the new Messages, in order
    # (nil for any Telegram did not forward).
    def forward_messages(to_entity, ids, from_entity, drop_author: false, silent: nil)
      peer = input_peer_for(to_entity)
      request = TL.make("messages.forwardMessages", "from_peer" => input_peer_for(from_entity), "id" => ids,
                                                    "to_peer" => peer, "random_id" => Array.new(ids.size) { random_long },
                                                    "drop_author" => drop_author ? true : nil, "silent" => silent ? true : nil)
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
