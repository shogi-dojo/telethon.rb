# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/participantpermissions.py: what a participant may do, from its
  # channelParticipant* or chatParticipant* entry (Client#get_permissions). In a basic group (chat)
  # an admin may do everything but add admins, which only the creator may.
  class ParticipantPermissions
    attr_reader :participant

    def initialize(participant, chat)
      @participant = participant
      @chat = chat
    end

    def chat? = @chat

    def admin? = creator? || %w[channelParticipantAdmin chatParticipantAdmin].include?(@participant.name)

    def creator? = %w[channelParticipantCreator chatParticipantCreator].include?(@participant.name)

    def has_default_permissions? = %w[channelParticipant chatParticipant channelParticipantSelf].include?(@participant.name)

    def banned? = @participant.is?("channelParticipantBanned")

    def has_left? = @participant.is?("channelParticipantLeft")

    def add_admins?
      return false unless admin?
      return creator? if @chat

      @participant["admin_rights"]["add_admins"] ? true : false
    end

    def ban_users? = admin_right("ban_users")

    def pin_messages? = admin_right("pin_messages")

    def invite_users? = admin_right("invite_users")

    def delete_messages? = admin_right("delete_messages")

    def edit_messages? = admin_right("edit_messages")

    def post_messages? = admin_right("post_messages")

    def change_info? = admin_right("change_info")

    def anonymous? = admin_right("anonymous")

    def manage_call? = admin_right("manage_call")

    def to_s = "#<Telethon::ParticipantPermissions #{@participant.name}>"

    def inspect = to_s

    private

    # Telethon's _admin_prop: false for a non-admin, true for a chat admin, else the admin right.
    def admin_right(name)
      return false unless admin?
      return true if @chat

      @participant["admin_rights"][name] ? true : false
    end
  end
end
