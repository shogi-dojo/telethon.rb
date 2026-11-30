# frozen_string_literal: true

module Telethon
  module Events
    # Telethon's events.UserUpdate: someone came online or went offline, or is typing, recording or
    # uploading something.
    class UserUpdate < Builder
      def kind
        "UserUpdate"
      end

      def build(update, _self_id)
        case update.name
        when "updateUserStatus"
          UserUpdate::Event.new(TL.make("peerUser", "user_id" => update["user_id"]), status: update["status"])
        when "updateChannelUserTyping"
          UserUpdate::Event.new(update["from_id"], chat_peer: TL.make("peerChannel", "channel_id" => update["channel_id"]),
                                                   typing: update["action"])
        when "updateChatUserTyping"
          UserUpdate::Event.new(update["from_id"], chat_peer: TL.make("peerChat", "chat_id" => update["chat_id"]),
                                                   typing: update["action"])
        when "updateUserTyping"
          UserUpdate::Event.new(update["user_id"], typing: update["action"])
        end
      end

      class Event < Common
        UPLOADING = %w[sendMessageChooseContactAction sendMessageChooseStickerAction sendMessageUploadAudioAction
                       sendMessageUploadDocumentAction sendMessageUploadPhotoAction sendMessageUploadRoundAction
                       sendMessageUploadVideoAction].freeze
        RECORDING = %w[sendMessageRecordAudioAction sendMessageRecordRoundAction sendMessageRecordVideoAction].freeze
        DAY = 24 * 60 * 60

        attr_reader :status, :action, :sender_id

        def initialize(peer, status: nil, chat_peer: nil, typing: nil)
          super(chat_peer || peer)
          @sender_id = Events.peer_id_of(peer)
          @status = status
          @action = typing
        end

        def kind
          "UserUpdate"
        end

        def user_id
          @sender_id
        end

        def user
          @entities[@sender_id]
        end

        def sender
          user
        end

        def get_user
          user || @client.get_entity(@sender_id)
        end

        def input_user
          @client.input_peer(@sender_id)
        end

        # What the user is doing: nil when the update was about the status, not an action.
        def typing? = action_is(%w[sendMessageTypingAction])
        def uploading? = action_is(UPLOADING)
        def recording? = action_is(RECORDING)
        def playing? = action_is(%w[sendMessageGamePlayAction])
        def cancel? = action_is(%w[sendMessageCancelAction])
        def geo? = action_is(%w[sendMessageGeoLocationAction])
        def audio? = action_is(%w[sendMessageRecordAudioAction sendMessageUploadAudioAction])
        def round? = action_is(%w[sendMessageRecordRoundAction sendMessageUploadRoundAction])
        def video? = action_is(%w[sendMessageRecordVideoAction sendMessageUploadVideoAction])
        def contact? = action_is(%w[sendMessageChooseContactAction])
        def document? = action_is(%w[sendMessageUploadDocumentAction])
        def sticker? = action_is(%w[sendMessageChooseStickerAction])
        def photo? = action_is(%w[sendMessageUploadPhotoAction])

        # When an offline user was last seen (Unix time), or nil.
        def last_seen
          return nil if @status.nil?

          @status.is?("userStatusOffline") ? @status["was_online"] : nil
        end

        # Until when an online user counts as online (Unix time), or nil.
        def until
          return nil if @status.nil?

          @status.is?("userStatusOnline") ? @status["expires"] : nil
        end

        # How recently the user was seen: nil when the update was about an action, not the status.
        def online? = seen_within(0)
        def recently? = seen_within(DAY)
        def within_weeks? = seen_within(7 * DAY)
        def within_months? = seen_within(30 * DAY)

        private

        def action_is(names)
          return nil if @action.nil?

          names.include?(@action.name)
        end

        def seen_within(seconds)
          return nil if @status.nil?

          last_seen_delta <= seconds
        end

        def last_seen_delta
          case @status.name
          when "userStatusOffline" then Time.now.to_i - @status["was_online"]
          when "userStatusOnline" then 0
          when "userStatusRecently" then DAY
          when "userStatusLastWeek" then 7 * DAY
          when "userStatusLastMonth" then 30 * DAY
          else 365 * DAY
          end
        end
      end
    end
  end
end
