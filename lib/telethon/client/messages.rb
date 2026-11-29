# frozen_string_literal: true

module Telethon
  class Client
    MAX_CHUNK = 100

    # Telethon's message.sender_id: from_id, else the chat itself for channel posts and for incoming
    # messages in a private chat (which no longer carry from_id).
    def self.sender_id(message)
      return peer_id(message["from_id"]) if message["from_id"]

      peer = message["peer_id"]
      return peer_id(peer) if message["post"] || (!message["out"] && peer.is?("peerUser"))

      nil
    end

    # Telethon's message.file.name: a document's file name attribute, nil for anything else.
    def self.file_name(message)
      media = message["media"]
      return nil unless media && media.is?("messageMediaDocument") && media["document"]&.is?("document")

      attribute = media["document"]["attributes"].find { |a| a.is?("documentAttributeFilename") }
      attribute && attribute["file_name"]
    end

    # Yields the chat's messages newest first, with each one's sender (a user or chat, or nil):
    # history, or one forum topic's with reply_to. limit nil means all of them.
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
        senders = entity_map(page)
        messages = page["messages"]
        last = nil
        messages.each do |message|
          next if message.is?("messageEmpty")

          sender = senders[Client.sender_id(message)]
          yield message, sender
          last = message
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

    # The messages with these ids, in the order asked, nil for those that do not exist; with senders.
    def get_messages(entity, ids)
      peer = input_peer_for(entity)
      inputs = ids.map { |id| TL.make("inputMessageID", "id" => id) }
      page = if channel?(peer)
               call(TL.make("channels.getMessages", "channel" => input_channel(peer), "id" => inputs))
             else
               call(TL.make("messages.getMessages", "id" => inputs))
             end
      senders = entity_map(page)
      by_id = {}
      page["messages"].each { |m| by_id[m["id"]] = m unless m.is?("messageEmpty") }
      ids.map do |id|
        message = by_id[id]
        message && [message, senders[Client.sender_id(message)]]
      end
    end

    def forum_topics(entity, limit: 100)
      call(TL.make("messages.getForumTopics", "peer" => input_peer_for(entity), "offset_date" => 0, "offset_id" => 0,
                                              "offset_topic" => 0, "limit" => limit))["topics"]
    end

    # Deletes for everyone (revoke), as Telethon's delete_messages does by default.
    def delete_messages(entity, ids, revoke: true)
      peer = input_peer_for(entity)
      if channel?(peer)
        call(TL.make("channels.deleteMessages", "channel" => input_channel(peer), "id" => ids))
      else
        call(TL.make("messages.deleteMessages", "id" => ids, "revoke" => revoke))
      end
    end

    # Answers the sent message's id. reply_to is a message id, or a forum topic's.
    def send_message(entity, text, reply_to: nil)
      peer = input_peer_for(entity)
      random_id = random_long
      fields = { "peer" => peer, "message" => text, "random_id" => random_id }
      fields["reply_to"] = TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_to) if reply_to
      result = call(TL.make("messages.sendMessage", fields))
      return result["id"] if result.is?("updateShortSentMessage")

      sent_ids(result, [random_id])[0]
    end

    def edit_message(entity, id, text)
      result = call(TL.make("messages.editMessage", "peer" => input_peer_for(entity), "id" => id, "message" => text))
      edited = updates_of(result).find { |u| u.name.start_with?("updateEdit") && u["message"]["id"] == id }
      edited ? edited["message"]["id"] : id
    end

    # Forwards without the "Forwarded from" header when drop_author. Answers the new ids, in order.
    def forward_messages(to_entity, ids, from_entity, drop_author: false)
      random_ids = Array.new(ids.size) { random_long }
      result = call(TL.make("messages.forwardMessages", "from_peer" => input_peer_for(from_entity), "id" => ids,
                                                        "to_peer" => input_peer_for(to_entity), "random_id" => random_ids,
                                                        "drop_author" => drop_author))
      sent_ids(result, random_ids)
    end

    private

    def entity_map(page)
      map = {}
      (page["users"] || []).each { |u| map[Client.peer_id(u)] = u }
      (page["chats"] || []).each { |c| map[Client.peer_id(c)] = c }
      map
    end

    def updates_of(result)
      case result.name
      when "updates", "updatesCombined" then result["updates"]
      when "updateShort" then [result["update"]]
      else []
      end
    end

    # The message ids an Updates answer gave each random_id (updateMessageID), in the order of random_ids.
    def sent_ids(result, random_ids)
      by_random = {}
      updates_of(result).each { |u| by_random[u["random_id"]] = u["id"] if u.is?("updateMessageID") }
      random_ids.map { |r| by_random[r] }
    end

    def random_long
      Crypto.random_bytes(8).unpack1("q<")
    end
  end
end
