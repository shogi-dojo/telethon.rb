# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/draft.py: the draft of a dialog. text is the draft in markdown, raw_text
  # without it.
  class Draft
    attr_reader :entity, :text, :raw_text, :date, :link_preview, :reply_to_msg_id

    def initialize(client, entity, draft)
      @client = client
      @entity = entity
      @peer_id = entity && Client.peer_id(entity)
      @input_entity = entity && Custom.input_peer_of(client, entity)
      draft = nil unless draft && draft.is?("draftMessage")
      message = draft ? draft["message"] : ""
      @text = Markdown.unparse(message, draft && draft["entities"])
      @raw_text = message
      @date = draft && draft["date"]
      @link_preview = !(draft && draft["no_webpage"])
      reply = draft && draft["reply_to"]
      @reply_to_msg_id = reply && reply.is?("inputReplyToMessage") ? reply["reply_to_msg_id"] : nil
    end

    def input_entity
      @input_entity ||= @peer_id && @client.input_peer(@peer_id)
    end

    def get_entity
      @entity ||= @peer_id && @client.get_entity(@peer_id)
    end

    def get_input_entity
      input_entity
    end

    def empty?
      @text.nil? || @text.empty?
    end

    # Saves the draft (messages.saveDraft): the text in the client's parse mode unless parse_mode says
    # otherwise, replying to reply_to (nil for none, :keep for the draft's).
    def set_message(text = nil, reply_to: :keep, parse_mode: :default, link_preview: nil)
      text = @text if text.nil?
      reply_to = @reply_to_msg_id if reply_to == :keep
      link_preview = @link_preview if link_preview.nil?
      raw_text, entities = @client.parse_message_text(text, parse_mode)
      fields = { "peer" => input_entity, "message" => raw_text, "no_webpage" => !link_preview, "entities" => entities }
      fields["reply_to"] = TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_to) if reply_to
      result = @client.call(TL.make("messages.saveDraft", fields))
      if result
        @text = text
        @raw_text = raw_text
        @link_preview = link_preview
        @reply_to_msg_id = reply_to
        @date = Time.now.to_i
      end
      result
    end

    # Sends the draft as a message, clearing it unless clear is false.
    def send_draft(clear: true, parse_mode: :default)
      @client.send_message(input_entity, @text, reply_to: @reply_to_msg_id, link_preview: @link_preview,
                                                parse_mode: parse_mode, clear_draft: clear)
    end

    def delete
      set_message("")
    end

    def to_s
      "#<Telethon::Draft #{@peer_id.inspect} #{@text.inspect}>"
    end

    def inspect
      to_s
    end
  end

  # Telethon's tl/custom/dialog.py: a chat in the dialog list, with its entity, last message, unread
  # counts and draft.
  class Dialog
    attr_reader :dialog, :pinned, :folder_id, :archived, :message, :date, :entity, :input_entity, :id, :name,
                :unread_count, :unread_mentions_count, :unread_reactions_count, :unread_poll_votes_count, :draft

    def initialize(client, dialog, entities, message)
      @client = client
      @dialog = dialog
      @pinned = dialog["pinned"] ? true : false
      @folder_id = dialog["folder_id"]
      @archived = !@folder_id.nil?
      @message = message
      @date = message && message.date
      @entity = entities[Client.peer_id(dialog["peer"])]
      @input_entity = Custom.input_peer_of(client, @entity)
      @id = Client.peer_id(@entity)
      @name = Custom.display_name(@entity)
      @unread_count = dialog["unread_count"]
      @unread_mentions_count = dialog["unread_mentions_count"]
      @unread_reactions_count = dialog["unread_reactions_count"]
      @unread_poll_votes_count = dialog["unread_poll_votes_count"]
      @draft = Draft.new(client, @entity, dialog["draft"])
    end

    def title
      @name
    end

    def user?
      @entity.is?("user")
    end

    def group?
      %w[chat chatForbidden].include?(@entity.name) || (@entity.is?("channel") && @entity["megagroup"] ? true : false)
    end

    def channel?
      @entity.is?("channel")
    end

    # A community (layer 234), which Telethon's Dialog calls is_community.
    def community?
      @entity.is?("community")
    end

    def send_message(text, reply_to: nil, parse_mode: :default, link_preview: true, silent: false)
      @client.send_message(@input_entity, text, reply_to: reply_to, parse_mode: parse_mode, link_preview: link_preview,
                                                silent: silent)
    end

    # Moves the dialog to a folder: 1 is the archive, 0 takes it out.
    def archive(folder = 1)
      @client.call(TL.make("folders.editPeerFolders",
                           "folder_peers" => [TL.make("inputFolderPeer", "peer" => @input_entity, "folder_id" => folder)]))
    end

    # Leaves a channel or group and deletes the dialog.
    def delete(revoke: false)
      @client.delete_dialog(@input_entity, revoke: revoke)
    end

    def to_s
      "#<Telethon::Dialog #{@id} #{@name.inspect}>"
    end

    def inspect
      to_s
    end
  end
end
