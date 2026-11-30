# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/adminlogevent.py: one entry of a channel's admin log (Client#iter_admin_log).
  # old and new are the value before and after the change the action made; the predicates say which
  # change it was. Messages in it are Messages.
  class AdminLogEvent
    PREFIX = "channelAdminLogEventAction"
    # The actions whose old is prev_value and new new_value.
    VALUE_CHANGES = %w[ChangeAbout ChangeTitle ChangeUsername ChangeLocation ChangeHistoryTTL].freeze
    TOGGLES = %w[ToggleInvites TogglePreHistoryHidden ToggleSignatures].freeze

    attr_reader :original, :entities, :user, :input_user

    def initialize(client, original, entities, input_chat = nil)
      @original = original
      @entities = entities
      @user = entities[original["user_id"]]
      @input_user = @user && Custom.input_peer_of(client, @user)
      @messages = {}
      action = original["action"]
      # Telethon gives an edited or deleted message the client and the log's users and chats.
      %w[prev_message new_message message].each do |field|
        raw = action[field]
        next unless raw

        attached = %w[EditMessage DeleteMessage].include?(kind)
        @messages[field] = attached ? Message.new(raw, client, entities, input_chat) : Message.new(raw)
      end
    end

    def id
      @original["id"]
    end

    def date
      @original["date"]
    end

    def user_id
      @original["user_id"]
    end

    def action
      @original["action"]
    end

    # The action's name without its prefix: "ChangeTitle", "ParticipantJoin"...
    def kind
      action.name.delete_prefix(PREFIX)
    end

    # The value before the change, or nil when the action has none.
    def old
      a = action
      k = kind
      return a["prev_value"] if VALUE_CHANGES.include?(k)
      return !a["new_value"] if TOGGLES.include?(k)

      case k
      when "ChangePhoto" then a["prev_photo"]
      when "ChangeStickerSet" then a["prev_stickerset"]
      when "EditMessage" then @messages["prev_message"]
      when "ParticipantToggleAdmin", "ParticipantToggleBan" then a["prev_participant"]
      when "DeleteMessage" then @messages["message"]
      when "DefaultBannedRights" then a["prev_banned_rights"]
      when "DiscardGroupCall" then a["call"]
      when "ExportedInviteDelete", "ExportedInviteRevoke", "ParticipantJoinByInvite" then a["invite"]
      when "ExportedInviteEdit" then a["prev_invite"]
      end
    end

    # The value after the change, or nil when the action has none.
    def new
      a = action
      k = kind
      return a["new_value"] if VALUE_CHANGES.include?(k) || TOGGLES.include?(k)

      case k
      when "ChangePhoto" then a["new_photo"]
      when "ChangeStickerSet" then a["new_stickerset"]
      when "EditMessage" then @messages["new_message"]
      when "ParticipantToggleAdmin", "ParticipantToggleBan" then a["new_participant"]
      when "ParticipantInvite", "ParticipantVolume", "ParticipantMute", "ParticipantUnmute" then a["participant"]
      when "DefaultBannedRights" then a["new_banned_rights"]
      when "StopPoll" then @messages["message"]
      when "StartGroupCall" then a["call"]
      when "ToggleGroupCallSetting" then a["join_muted"]
      when "ExportedInviteEdit" then a["new_invite"]
      end
    end

    def changed_about? = kind == "ChangeAbout"
    def changed_title? = kind == "ChangeTitle"
    def changed_username? = kind == "ChangeUsername"
    def changed_photo? = kind == "ChangePhoto"
    def changed_sticker_set? = kind == "ChangeStickerSet"
    def changed_message? = kind == "EditMessage"
    def deleted_message? = kind == "DeleteMessage"
    def changed_admin? = kind == "ParticipantToggleAdmin"
    def changed_restrictions? = kind == "ParticipantToggleBan"
    def changed_invites? = kind == "ToggleInvites"
    def changed_location? = kind == "ChangeLocation"
    def joined? = kind == "ParticipantJoin"
    def joined_invite? = kind == "ParticipantInvite"
    def left? = kind == "ParticipantLeave"
    def changed_hide_history? = kind == "TogglePreHistoryHidden"
    def changed_signatures? = kind == "ToggleSignatures"
    def changed_pin? = kind == "UpdatePinned"
    def changed_default_banned_rights? = kind == "DefaultBannedRights"
    def stopped_poll? = kind == "StopPoll"
    def started_group_call? = kind == "StartGroupCall"
    def discarded_group_call? = kind == "DiscardGroupCall"
    def user_muted? = kind == "ParticipantMute"
    # Telethon spells it user_unmutted.
    def user_unmuted? = kind == "ParticipantUnmute"
    def changed_call_settings? = kind == "ToggleGroupCallSetting"
    def changed_history_ttl? = kind == "ChangeHistoryTTL"
    def deleted_exported_invite? = kind == "ExportedInviteDelete"
    def edited_exported_invite? = kind == "ExportedInviteEdit"
    def revoked_exported_invite? = kind == "ExportedInviteRevoke"
    def joined_by_invite? = kind == "ParticipantJoinByInvite"
    def changed_user_volume? = kind == "ParticipantVolume"

    def to_s
      "#<Telethon::AdminLogEvent #{id} #{kind}>"
    end

    def inspect
      to_s
    end
  end
end
