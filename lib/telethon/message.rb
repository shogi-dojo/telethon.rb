# frozen_string_literal: true

module Telethon
  # A message with the client that got it, after Telethon's custom.Message: the raw TL message in raw,
  # the common fields by name, and the actions on it (respond, reply, edit, delete, forward_to). For
  # now this is the part events need; the rest of Telethon's Message comes with the rich objects.
  class Message
    attr_reader :raw, :client, :entities

    def initialize(raw, client = nil, entities = {})
      @raw = raw
      @client = client
      @entities = entities
    end

    # Telethon's _finish_init: the client, and the users and chats that came with the message.
    def attach(client, entities)
      @client = client
      @entities = entities
      self
    end

    def id
      @raw["id"]
    end

    def chat_id
      Client.peer_id(@raw["peer_id"])
    end

    def sender_id
      Client.sender_id(@raw)
    end

    # The text, or the caption of media. Telethon's raw_text; text would add the parse mode's markup.
    def text
      @raw["message"] || ""
    end

    def raw_text
      text
    end

    def date
      @raw["date"]
    end

    def edit_date
      @raw["edit_date"]
    end

    def out?
      @raw["out"] == true
    end

    def mentioned?
      @raw["mentioned"] == true
    end

    def post?
      @raw["post"] == true
    end

    def service?
      @raw.is?("messageService")
    end

    def action
      @raw["action"]
    end

    def media
      @raw["media"]
    end

    def fwd_from
      @raw["fwd_from"]
    end

    def grouped_id
      @raw["grouped_id"]
    end

    def reply_to_msg_id
      reply = @raw["reply_to"]
      reply && reply.is?("messageReplyHeader") ? reply["reply_to_msg_id"] : nil
    end

    def reply?
      !reply_to_msg_id.nil?
    end

    def file_name
      Client.file_name(@raw)
    end

    # The sender and chat that came with the message, or nil (get_sender and get_chat fetch them).
    def sender
      id = sender_id
      id && @entities[id]
    end

    def chat
      @entities[chat_id]
    end

    def get_sender
      sender || (sender_id && @client.get_entity(sender_id))
    end

    def get_chat
      chat || @client.get_entity(chat_id)
    end

    # Sends text to the same chat; answers the new message's id.
    def respond(text)
      @client.send_message(chat_id, text)
    end

    # Sends text as a reply to this message; answers the new message's id.
    def reply(text)
      @client.send_message(chat_id, text, reply_to: id)
    end

    def edit(text)
      @client.edit_message(chat_id, id, text)
    end

    def delete(revoke: true)
      @client.delete_messages(chat_id, [id], revoke: revoke)
    end

    # Forwards to another chat; answers the new message's id.
    def forward_to(target, drop_author: false)
      @client.forward_messages(target, [id], chat_id, drop_author: drop_author)[0]
    end

    # The message this one replies to, or nil.
    def get_reply_message
      wanted = reply_to_msg_id
      return nil unless wanted

      found = @client.get_messages(chat_id, [wanted])[0]
      found && Message.new(found[0], @client, @entities)
    end

    def to_s
      "#<Telethon::Message #{chat_id}/#{id} #{text.inspect}>"
    end

    def inspect
      to_s
    end
  end
end
