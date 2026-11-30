# frozen_string_literal: true

module Telethon
  module Events
    # Telethon's events.ChatAction: someone joined, left, was added or kicked; a chat was created,
    # renamed or got a new photo; a message was pinned or unpinned; a game score changed.
    class ChatAction < Builder
      def kind
        "ChatAction"
      end

      def build(update, _self_id)
        case update.name
        when "updatePinnedChannelMessages"
          return nil if update["pinned"]

          ChatAction::Event.new(TL.make("peerChannel", "channel_id" => update["channel_id"]),
                                pin_ids: update["messages"], pin: update["pinned"])
        when "updatePinnedMessages"
          return nil if update["pinned"]

          ChatAction::Event.new(update["peer"], pin_ids: update["messages"], pin: update["pinned"])
        when "updateChatParticipantAdd"
          ChatAction::Event.new(ChatAction.chat(update), added_by: update["inviter_id"] || true, users: update["user_id"])
        when "updateChatParticipantDelete"
          ChatAction::Event.new(ChatAction.chat(update), kicked_by: true, users: update["user_id"])
        when "updateNewMessage", "updateNewChannelMessage"
          message = update["message"]
          message.is?("messageService") ? ChatAction.from_service(message) : nil
        when "updateChannelParticipant"
          joined = !update["new_participant"].nil?
          return nil if joined == !update["prev_participant"].nil?

          ChatAction::Event.new(TL.make("peerChannel", "channel_id" => update["channel_id"]), users: update["user_id"],
                                added_by: joined ? update["actor_id"] : nil,
                                kicked_by: joined ? nil : update["actor_id"])
        end
      end

      def self.chat(update)
        TL.make("peerChat", "chat_id" => update["chat_id"])
      end

      def self.from_service(message)
        action = message["action"]
        from = message["from_id"]
        case action.name
        when "messageActionChatJoinedByLink"
          ChatAction::Event.new(message, added_by: true, users: from)
        when "messageActionChatAddUser"
          added_by = [Client.sender_id(message)] == action["users"] ? true : from
          ChatAction::Event.new(message, added_by: added_by, users: action["users"])
        when "messageActionChatDeleteUser"
          ChatAction::Event.new(message, kicked_by: from ? Client.peer_id(from) : true, users: action["user_id"])
        when "messageActionChatCreate"
          ChatAction::Event.new(message, users: action["users"], created: true, new_title: action["title"])
        when "messageActionChannelCreate"
          ChatAction::Event.new(message, created: true, users: from, new_title: action["title"])
        when "messageActionChatEditTitle"
          ChatAction::Event.new(message, users: from, new_title: action["title"])
        when "messageActionChatEditPhoto"
          ChatAction::Event.new(message, users: from, new_photo: action["photo"])
        when "messageActionChatDeletePhoto"
          ChatAction::Event.new(message, users: from, new_photo: true)
        when "messageActionPinMessage"
          reply = message["reply_to"]
          return nil unless reply

          ChatAction::Event.new(message, pin_ids: [reply["reply_to_msg_id"]])
        when "messageActionGameScore"
          ChatAction::Event.new(message, new_score: action["score"])
        end
      end

      class Event < Common
        attr_reader :action_message, :new_title, :new_score, :photo

        def initialize(where, new_photo: nil, added_by: nil, kicked_by: nil, created: nil, users: nil, new_title: nil,
                       pin_ids: nil, pin: nil, new_score: nil)
          if where.is?("messageService")
            @action_message = Message.new(where)
            where = where["peer_id"]
          else
            @action_message = nil
          end
          super(where, pin_ids ? pin_ids[0] : nil)
          @new_pin = !pin_ids.nil?
          @pin_ids = pin_ids
          @pinned_messages = nil
          @new_photo = !new_photo.nil?
          @photo = new_photo.is_a?(TL::Object) && new_photo.is?("photo") ? new_photo : nil
          @added_by = nil
          @kicked_by = nil
          @user_added = @user_joined = @user_left = @user_kicked = false
          if added_by == true
            @user_joined = true
          elsif added_by
            @user_added = true
            @added_by = added_by
          end
          if kicked_by == true || (!users.nil? && kicked_by == users)
            @user_left = true
          elsif kicked_by
            @user_kicked = true
            @kicked_by = kicked_by
          end
          @created = created ? true : false
          @user_ids = if users.is_a?(Array)
                        users.map { |u| Events.peer_id_of(u) }
                      elsif users
                        [Events.peer_id_of(users)]
                      else
                        []
                      end
          @new_title = new_title
          @new_score = new_score
          @unpin = !pin # as Telethon: true for any event but a pin
        end

        def kind
          "ChatAction"
        end

        def attach(client, update, entities)
          super
          @action_message&.attach(client, entities)
          self
        end

        def new_pin? = @new_pin
        def new_photo? = @new_photo
        def user_added? = @user_added
        def user_joined? = @user_joined
        def user_left? = @user_left
        def user_kicked? = @user_kicked
        def created? = @created
        def unpin? = @unpin

        def user_ids
          @user_ids.dup
        end

        def user_id
          @user_ids.empty? ? nil : @user_ids[0]
        end

        # The users the update came with, of those the action is about.
        def users
          found = []
          @user_ids.each { |id| found << @entities[id] if @entities.key?(id) }
          found
        end

        def user
          users[0]
        end

        # Who added or kicked the users: the user if the update came with them, else their id or peer.
        def added_by
          entity_for(@added_by)
        end

        def kicked_by
          entity_for(@kicked_by)
        end

        def input_users
          found = []
          @user_ids.each do |id|
            peer = @client.input_peer(id)
            found << peer if peer
          end
          found
        end

        def reply(text)
          return respond(text) unless @action_message

          @client.send_message(chat_id, text, reply_to: @action_message.id)
        end

        def delete(revoke: true)
          return nil unless @action_message

          @client.delete_messages(chat_id, [@action_message.id], revoke: revoke)
        end

        def pin_ids
          @pin_ids
        end

        def get_pinned_messages
          return [] unless @pin_ids

          @pinned_messages ||= @client.get_messages(chat_id, @pin_ids).compact.map { |pair| Message.new(pair[0], @client, @entities) }
        end

        def get_pinned_message
          get_pinned_messages[0]
        end

        private

        def entity_for(value)
          return value if value.nil? || (value.is_a?(TL::Object) && value.name.start_with?("user"))

          @entities[Events.peer_id_of(value)] || value
        end
      end
    end
  end
end
