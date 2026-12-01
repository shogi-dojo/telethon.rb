# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/message.py: a message (or service message) with the client that got it and
  # the users and chats that came with it. The TL message is in raw, and each of its fields through
  # [] (message["views"]); the common ones have methods, as do the actions on it.
  class Message
    include ChatGetter
    include SenderGetter

    attr_reader :raw, :client, :known_entities, :forward, :reply_to_chat, :reply_to_sender, :action_entities,
                :via_bot, :linked_chat

    def initialize(raw, client = nil, entities = {}, input_chat = nil)
      @raw = raw
      @client = nil
      @known_entities = {}
      @chat_peer = raw["peer_id"]
      @chat = nil
      @input_chat = nil
      @broadcast = raw["post"] ? true : false
      @sender_id = Client.sender_id(raw)
      @sender = nil
      @input_sender = nil
      @out = raw["out"] ? true : false
      @text = nil
      @file = nil
      @forward = nil
      @reply_to_chat = nil
      @reply_to_sender = nil
      @action_entities = nil
      @via_bot = nil
      @linked_chat = nil
      @reply_message = nil
      @buttons = nil
      @buttons_flat = nil
      @buttons_count = nil
      attach(client, entities, input_chat) if client
    end

    # Telethon's _finish_init: the client, and the users and chats that came with the message.
    def attach(client, entities, input_chat = nil)
      @client = client
      @known_entities = entities
      # A message to oneself is outgoing unless it is a forward, as the official apps show it.
      self_id = client.session.user_id
      @out = true if self_id && @chat_peer && @chat_peer.is?("peerUser") && @chat_peer["user_id"] == self_id && !fwd_from
      @sender = @sender_id && entities[@sender_id]
      @chat = @chat_peer && entities[Client.peer_id(@chat_peer)]
      @input_sender = nil
      @input_chat = input_chat
      via = @raw["via_bot_id"]
      @via_bot = via && entities[via]
      fwd = fwd_from
      @forward = fwd ? Forward.new(client, fwd, entities) : nil
      @action_entities = Message.action_entities(action, entities)
      replies = @raw["replies"]
      @linked_chat = entities[-(Client::CHANNEL_BASE + replies["channel_id"])] if replies && replies["channel_id"]
      reply = @raw["reply_to"]
      if reply && reply.is?("messageReplyHeader")
        @reply_to_chat = entities[Client.peer_id(reply["reply_to_peer_id"])] if reply["reply_to_peer_id"]
        from = reply["reply_from"]
        @reply_to_sender = entities[Client.peer_id(from["from_id"])] if from && from["from_id"]
      end
      self
    end

    # The users or chats a service message's action names, or nil for other actions.
    def self.action_entities(action, entities)
      return nil unless action

      case action.name
      when "messageActionChatAddUser", "messageActionChatCreate" then action["users"].map { |id| entities[id] }
      when "messageActionChatDeleteUser" then [entities[action["user_id"]]]
      when "messageActionChatJoinedByLink" then [entities[action["inviter_id"]]]
      when "messageActionChatMigrateTo" then [entities[-(Client::CHANNEL_BASE + action["channel_id"])]]
      when "messageActionChannelMigrateFrom" then [entities[-action["chat_id"]]]
      end
    end

    def [](key)
      @raw[key]
    end

    def is?(name)
      @raw.is?(name)
    end

    def name
      @raw.name
    end

    def id
      @raw["id"]
    end

    def peer_id
      @raw["peer_id"]
    end

    def date
      @raw["date"]
    end

    def edit_date
      @raw["edit_date"]
    end

    # The text in the client's parse mode (markdown unless changed), nil for a service message, or
    # for a message no client was given (as Telethon's).
    def text
      @text = @client.unparse_message_text(raw_text, entities) if @text.nil? && @client
      @text
    end

    # Sets the text, parsed in the client's parse mode (the entities follow).
    def text=(value)
      @text = value
      if @client
        message, ents = @client.parse_message_text(value, :default)
        @raw["message"] = message
        @raw["entities"] = ents
      else
        @raw["message"] = value
        @raw["entities"] = []
      end
    end

    # The text without formatting (Telethon's raw_text and message), nil for a service message.
    def raw_text
      @raw["message"]
    end

    def raw_text=(value)
      @raw["message"] = value
      @raw["entities"] = []
      @text = nil
    end

    # The formatting: TL messageEntity values.
    def entities
      @raw["entities"]
    end

    def out?
      @out
    end

    def mentioned?
      @raw["mentioned"] ? true : false
    end

    def media_unread?
      @raw["media_unread"] ? true : false
    end

    def silent?
      @raw["silent"] ? true : false
    end

    def post?
      @raw["post"] ? true : false
    end

    def pinned?
      @raw["pinned"] ? true : false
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

    def views
      @raw["views"]
    end

    def reply_markup
      @raw["reply_markup"]
    end

    # Rows of MessageButton objects for replyInlineMarkup / replyKeyboardMarkup, or nil.
    def buttons
      if @buttons.nil? && reply_markup
        chat = input_chat
        return nil unless chat

        set_buttons(chat, markup_bot)
      end
      @buttons
    end

    def get_buttons
      if buttons.nil? && reply_markup
        chat = get_input_chat
        return nil unless chat

        set_buttons(chat, markup_bot)
      end
      @buttons
    end

    def button_count
      if @buttons_count.nil?
        rm = reply_markup
        if rm && (rm.is?("replyInlineMarkup") || rm.is?("replyKeyboardMarkup"))
          total = 0
          rm["rows"].each { |row| total += row["buttons"].size }
          @buttons_count = total
        else
          @buttons_count = 0
        end
      end
      @buttons_count
    end

    # Clicks a button on this message by flat index (i), grid coordinates (i, j), text:, filter:, or
    # direct callback data:. Supports share_phone:, share_geo:, password: (2FA SRP), and open_url:.
    def click(i = nil, j = nil, text: nil, filter: nil, data: nil, share_phone: nil, share_geo: nil,
              password: nil, open_url: nil)
      if !data.nil?
        chat = get_input_chat
        return nil unless chat

        srp = password.nil? ? nil : @client.compute_password_check(password)
        req = TL.make("messages.getBotCallbackAnswer",
                      "peer" => chat, "msg_id" => id, "data" => data.to_s.b, "password" => srp)
        begin
          return @client.call(req)
        rescue RPCError => e
          return nil if e.name == "BOT_RESPONSE_TIMEOUT"

          raise
        end
      end

      grid = get_buttons
      return nil if grid.nil? || grid.empty?

      chosen = if !filter.nil?
                 fn = filter
                 @buttons_flat.find { |b| fn.call(b) }
               elsif !text.nil?
                 if text.is_a?(Proc)
                   fn = text
                   @buttons_flat.find { |b| fn.call(b.text) }
                 elsif text.is_a?(Regexp)
                   re = text
                   @buttons_flat.find { |b| re.match?(b.text) }
                 else
                   @buttons_flat.find { |b| b.text == text }
                 end
               elsif !j.nil?
                 row = grid[i || 0]
                 raise IndexError, "button row #{i} out of range" unless row
                 btn = row[j]
                 raise IndexError, "button column #{j} out of range" unless btn

                 btn
               else
                 idx = i.nil? ? 0 : i
                 btn = @buttons_flat[idx]
                 raise IndexError, "button index #{idx} out of range" unless btn

                 btn
               end

      return nil unless chosen

      chosen.click(share_phone: share_phone, share_geo: share_geo, password: password, open_url: open_url)
    end

    def via_bot_id
      @raw["via_bot_id"]
    end

    def reply_to
      @raw["reply_to"]
    end

    # Replies to a message (or a story).
    def reply?
      !@raw["reply_to"].nil?
    end

    def reply_to_msg_id
      reply = @raw["reply_to"]
      reply && reply.is?("messageReplyHeader") ? reply["reply_to_msg_id"] : nil
    end

    def via_input_bot
      @via_bot && Custom.input_peer_of(@client, @via_bot)
    end

    # The peer the message was sent to: this account in a private chat it received, else the chat.
    def to_id
      return TL.make("peerUser", "user_id" => @client.session.user_id) if @client && !@out && private?

      @chat_peer
    end

    # The photo or document as a FileInfo (Telethon's message.file), nil for other media.
    def file
      if @file.nil?
        found = photo || document
        @file = FileInfo.new(found) if found
      end
      @file
    end

    # The photo of photo media, of a chat photo change, or of a link preview.
    def photo
      m = media
      if m && m.is?("messageMediaPhoto")
        p = m["photo"]
        return p && p.is?("photo") ? p : nil
      end
      a = action
      return a["photo"] if a && a.is?("messageActionChatEditPhoto")

      web = web_preview
      web && web["photo"] && web["photo"].is?("photo") ? web["photo"] : nil
    end

    def document
      m = media
      if m && m.is?("messageMediaDocument")
        d = m["document"]
        return d && d.is?("document") ? d : nil
      end
      web = web_preview
      web && web["document"] && web["document"].is?("document") ? web["document"] : nil
    end

    def web_preview
      m = media
      m && m.is?("messageMediaWebPage") && m["webpage"] && m["webpage"].is?("webPage") ? m["webpage"] : nil
    end

    def audio
      document_by_attribute("documentAttributeAudio", "voice", false)
    end

    def voice
      document_by_attribute("documentAttributeAudio", "voice", true)
    end

    def video
      document_by_attribute("documentAttributeVideo", nil, nil)
    end

    def video_note
      document_by_attribute("documentAttributeVideo", "round_message", true)
    end

    def gif
      document_by_attribute("documentAttributeAnimated", nil, nil)
    end

    def sticker
      document_by_attribute("documentAttributeSticker", nil, nil)
    end

    def contact
      media_of(%w[messageMediaContact])
    end

    def game
      m = media_of(%w[messageMediaGame])
      m && m["game"]
    end

    def geo
      m = media_of(%w[messageMediaGeo messageMediaGeoLive messageMediaVenue])
      m && m["geo"]
    end

    def invoice
      media_of(%w[messageMediaInvoice])
    end

    def poll
      media_of(%w[messageMediaPoll])
    end

    def venue
      media_of(%w[messageMediaVenue])
    end

    def dice
      media_of(%w[messageMediaDice])
    end

    # The file name of a document (Telethon's message.file.name), nil for other media.
    def file_name
      f = file
      f && f.name
    end

    # [entity, text it covers] for each formatting entity, or those of the given TL names.
    def get_entities_text(names = nil)
      ents = entities
      return [] if ents.nil? || ents.empty?

      ents = ents.select { |e| names.include?(e.name) } if names
      texts = Text.inner_text(raw_text, ents)
      out = []
      ents.each_with_index { |e, i| out << [e, texts[i]] }
      out
    end

    # The message this one replies to, or nil.
    def get_reply_message
      if @reply_message.nil? && @client
        wanted = reply_to_msg_id
        return nil unless wanted

        @reply_message = @client.get_messages(target, [wanted])[0]
      end
      @reply_message
    end

    # Sends text to the same chat; answers the new Message.
    def respond(text, parse_mode: :default, link_preview: true, silent: false, buttons: nil)
      @client.send_message(target, text, parse_mode: parse_mode, link_preview: link_preview, silent: silent,
                                         buttons: buttons)
    end

    # Sends text as a reply to this message; answers the new Message.
    def reply(text, parse_mode: :default, link_preview: true, silent: false, buttons: nil)
      @client.send_message(target, text, reply_to: id, parse_mode: parse_mode, link_preview: link_preview,
                                         silent: silent, buttons: buttons)
    end

    # Forwards to another chat; answers the new Message.
    def forward_to(destination, drop_author: false)
      @client.forward_messages(destination, [id], target, drop_author: drop_author)[0]
    end

    # Edits the text. As Telethon's Message#edit, keeps the link preview the message has unless told.
    def edit(text, parse_mode: :default, link_preview: nil, buttons: nil)
      link_preview = !web_preview.nil? if link_preview.nil?
      @client.edit_message(target, id, text, parse_mode: parse_mode, link_preview: link_preview, buttons: buttons)
    end

    def delete(revoke: true)
      @client.delete_messages(target, [id], revoke: revoke)
    end

    # Saves the message's media: Client#download_media for this message.
    def download_media(file = nil, thumb: nil, progress_callback: nil)
      @client.download_media(self, file, thumb: thumb, progress_callback: progress_callback)
    end

    # Marks the chat read up to this message.
    def mark_read
      @client.send_read_acknowledge(target, max_id: id)
    end

    def pin(notify: false, pm_oneside: false)
      @client.pin_message(target, id, notify: notify, pm_oneside: pm_oneside)
    end

    def unpin
      @client.unpin_message(target, id)
    end

    def to_s
      "#<Telethon::Message #{chat_id}/#{id} #{(raw_text || (action && action.name)).inspect}>"
    end

    def inspect
      to_s
    end

    private

    def markup_bot
      bot = via_input_bot || input_sender
      return TL.make("inputUserSelf") unless bot
      return bot if bot.name.start_with?("inputUser")

      bot.is?("inputPeerUser") ? TL.make("inputUser", "user_id" => bot["user_id"], "access_hash" => bot["access_hash"]) : TL.make("inputUserSelf")
    end

    def set_buttons(chat, bot)
      rm = reply_markup
      return unless rm && (rm.is?("replyInlineMarkup") || rm.is?("replyKeyboardMarkup"))

      @buttons = []
      @buttons_flat = []
      rm["rows"].each do |row|
        btns = row["buttons"].map { |b| MessageButton.new(@client, b, chat, bot, id) }
        @buttons << btns
        @buttons_flat.concat(btns)
      end
    end

    # The chat to act in: its marked id, which the client turns into an input peer.
    def target
      chat_id
    end

    def media_of(names)
      m = media
      m && names.include?(m.name) ? m : nil
    end

    # Telethon's _document_by_attribute: the document when its first attribute of that kind has
    # field == want (or any, with no field).
    def document_by_attribute(kind, field, want)
      doc = document
      return nil unless doc

      doc["attributes"].each do |attr|
        next unless attr.is?(kind)
        return doc if field.nil?

        return (attr[field] ? true : false) == want ? doc : nil
      end
      nil
    end
  end
end
