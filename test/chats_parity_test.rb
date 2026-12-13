# The dialog and chat methods against Telethon's: test/fixtures/telethon_chats.rb holds, for each case,
# the answers Telegram gave (scripted in tools/oracle/telethon_chats.py, `rake oracle`), the requests
# Telethon sent for them, and what it answered. The port gets the same answers and must send the same
# requests and answer the same.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require_relative "fixtures/telethon_chats"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
CHF = TelethonChats

def ch_unhex(text) = TL.decode([text].pack("H*"))
def ch_hex(object) = TL.encode(object).unpack1("H*")

# How Python prints a value with %s and repr.
def ch_py(value)
  case value
  when nil then "None"
  when true then "True"
  when false then "False"
  when String then "'#{value.gsub('\\', '\\\\\\\\').gsub("'", "\\\\'").gsub("\n", '\\n')}'"
  else value.to_s
  end
end

def ch_class(name)
  last = name.split(".")[-1]
  last[0].upcase + last[1..]
end

def ch_entity(name) = ch_unhex(CHF::ENTITIES[name])

# Telegram, as the oracle scripted it: each request takes the next answer.
class ChatsSender
  attr_reader :log

  def initialize(answers, log, tag)
    @answers = answers
    @log = log
    @tag = tag
  end

  def call(request)
    @log << "#{@tag} #{TL.encode(request).unpack1('H*')}"
    raise Telethon::Error, "no answer left for #{request.name}" if @answers.empty?

    answer = @answers.shift
    return answer if answer == true || answer == false

    if answer.is_a?(Array)
      raise Telethon::RPCError.new(answer[1], answer[2], request.name) if answer[0] == "error"

      return answer[1..].map { |h| ch_unhex(h) }
    end
    ch_unhex(answer)
  end

  def transport
    self
  end

  def close; end
end

CH_PEERS = {
  "chan" => TL.make("inputPeerChannel", "channel_id" => 500, "access_hash" => 77),
  "group" => TL.make("inputPeerChannel", "channel_id" => 600, "access_hash" => 88),
  "basic" => TL.make("inputPeerChat", "chat_id" => 42),
  "alice" => TL.make("inputPeerUser", "user_id" => 11, "access_hash" => 5),
  "bob" => TL.make("inputPeerUser", "user_id" => 12, "access_hash" => 6)
}.freeze
CH_DATE = 1_795_953_600

def ch_run(name, client)
  p = CH_PEERS
  case name
  when "dialogs all" then client.get_dialogs
  when "dialogs limit 2" then client.get_dialogs(limit: 2)
  when "dialogs total" then client.get_dialogs(limit: 0)
  when "dialogs paged" then client.get_dialogs
  when "dialogs paged limit" then client.get_dialogs(limit: 101)
  when "dialogs archived"
    client.get_dialogs(archived: true, ignore_pinned: true, ignore_migrated: true, offset_date: CH_DATE - 86_400)
  when "dialogs folder" then client.get_dialogs(folder: 0, offset_id: 5, offset_peer: p["alice"])
  when "drafts all" then client.get_drafts
  when "drafts one" then client.get_drafts(p["alice"])
  when "drafts list" then client.get_drafts([p["alice"], p["group"]])
  when "edit folder" then client.edit_folder([p["alice"], p["group"]], 1)
  when "edit folder each" then client.edit_folder([p["alice"], p["group"]], [0, 1])
  when "edit folder one" then client.edit_folder(p["chan"], 0)
  when "edit folder unpack" then client.edit_folder(unpack: 1)
  when "delete channel" then client.delete_dialog(p["group"])
  when "delete chat" then client.delete_dialog(p["basic"], revoke: true)
  when "delete chat gone" then client.delete_dialog(p["basic"])
  when "delete deactivated" then client.delete_dialog(ch_entity("old"))
  when "delete user" then client.delete_dialog(p["bob"], revoke: true)
  when "participants channel" then client.get_participants(p["group"])
  when "participants search" then client.get_participants(p["group"], search: "ali")
  when "participants admins" then client.get_participants(p["group"], filter: "channelParticipantsAdmins")
  when "participants kicked search"
    client.get_participants(p["group"], search: "bo", filter: "channelParticipantsKicked")
  when "participants limit" then client.get_participants(p["group"], limit: 2)
  when "participants total" then client.get_participants(p["group"], limit: 0)
  when "participants chat", "participants chat forbidden" then client.get_participants(p["basic"])
  when "participants chat search" then client.get_participants(p["basic"], search: "BO")
  when "participants user" then client.get_participants(p["bob"])
  when "admin log" then client.get_admin_log(p["group"])
  when "admin log filtered"
    client.get_admin_log(p["group"], limit: 2, search: "x", admins: p["alice"], join: true, ban: true, restrict: true,
                                     max_id: 100, min_id: 1)
  when "admin log paged" then client.get_admin_log(p["group"], limit: 101)
  when "photos user" then client.get_profile_photos(p["alice"])
  when "photos user slice" then client.get_profile_photos(p["alice"], offset: 1, max_id: 9)
  when "photos user total" then client.get_profile_photos(p["alice"], limit: 0)
  when "photos channel" then client.get_profile_photos(p["group"])
  when "photos chat" then client.get_profile_photos(p["basic"])
  when "action cancel" then client.action(p["group"], "cancel")
  when "action typing"
    # The block's value is the answer; Telethon's `async with` has none.
    client.action(p["group"], "typing", delay: 100) { sleep(0.05) }
    nil
  when "edit admin megagroup" then client.edit_admin(p["group"], p["bob"], post_messages: true, ban_users: true)
  when "edit admin megagroup cached" then client.edit_admin(p["group"], p["bob"], edit_messages: true, is_admin: true)
  when "edit admin channel"
    client.edit_admin(p["chan"], p["alice"], is_admin: true, title: "Ed", post_messages: true, add_admins: false)
  when "edit admin chat" then client.edit_admin(p["basic"], p["bob"], ban_users: true, is_admin: true)
  when "edit admin chat demote" then client.edit_admin(p["basic"], p["bob"], is_admin: false)
  when "edit permissions default" then client.edit_permissions(p["group"], send_messages: false, send_gifs: false)
  when "edit permissions user"
    client.edit_permissions(p["group"], p["bob"], CH_DATE, send_media: false, embed_link_previews: false)
  when "kick chat" then client.kick_participant(p["basic"], p["bob"])
  when "kick channel" then client.kick_participant(p["group"], p["bob"])
  when "kick self" then client.kick_participant(p["group"], "me")
  when "permissions channel" then client.get_permissions(p["group"], p["bob"])
  when "permissions chat" then client.get_permissions(p["basic"], p["alice"])
  when "permissions chat self" then client.get_permissions(p["basic"], "me")
  when "permissions default" then client.get_permissions(p["group"])
  when "permissions default chat" then client.get_permissions(p["basic"])
  when "permissions user" then client.get_permissions(p["bob"])
  when "stats message" then client.get_stats(p["chan"], 6)
  when "stats migrate" then client.get_stats(p["chan"])
  when "stats megagroup" then client.get_stats(p["group"])
  when "stats megagroup migrate" then client.get_stats(p["group"], 7)
  else raise "unknown case #{name}"
  end
end

ADMIN_LOG_FLAGS = %w[changed_about changed_title changed_username changed_photo changed_sticker_set changed_message
                     deleted_message changed_admin changed_restrictions changed_invites changed_location joined
                     joined_invite left changed_hide_history changed_signatures changed_pin
                     changed_default_banned_rights stopped_poll started_group_call discarded_group_call user_muted
                     user_unmutted changed_call_settings changed_history_ttl deleted_exported_invite
                     edited_exported_invite revoked_exported_invite joined_by_invite changed_user_volume].freeze

def ch_flag(event, name)
  case name
  when "changed_about" then event.changed_about?
  when "changed_title" then event.changed_title?
  when "changed_username" then event.changed_username?
  when "changed_photo" then event.changed_photo?
  when "changed_sticker_set" then event.changed_sticker_set?
  when "changed_message" then event.changed_message?
  when "deleted_message" then event.deleted_message?
  when "changed_admin" then event.changed_admin?
  when "changed_restrictions" then event.changed_restrictions?
  when "changed_invites" then event.changed_invites?
  when "changed_location" then event.changed_location?
  when "joined" then event.joined?
  when "joined_invite" then event.joined_invite?
  when "left" then event.left?
  when "changed_hide_history" then event.changed_hide_history?
  when "changed_signatures" then event.changed_signatures?
  when "changed_pin" then event.changed_pin?
  when "changed_default_banned_rights" then event.changed_default_banned_rights?
  when "stopped_poll" then event.stopped_poll?
  when "started_group_call" then event.started_group_call?
  when "discarded_group_call" then event.discarded_group_call?
  when "user_muted" then event.user_muted?
  when "user_unmutted" then event.user_unmuted?
  when "changed_call_settings" then event.changed_call_settings?
  when "changed_history_ttl" then event.changed_history_ttl?
  when "deleted_exported_invite" then event.deleted_exported_invite?
  when "edited_exported_invite" then event.edited_exported_invite?
  when "revoked_exported_invite" then event.revoked_exported_invite?
  when "joined_by_invite" then event.joined_by_invite?
  when "changed_user_volume" then event.changed_user_volume?
  end
end

PERMISSION_NAMES = %w[is_admin is_creator has_default_permissions is_banned has_left add_admins ban_users pin_messages
                      invite_users delete_messages edit_messages post_messages change_info anonymous manage_call].freeze

def ch_permission(perm, name)
  case name
  when "is_admin" then perm.admin?
  when "is_creator" then perm.creator?
  when "has_default_permissions" then perm.has_default_permissions?
  when "is_banned" then perm.banned?
  when "has_left" then perm.has_left?
  when "add_admins" then perm.add_admins?
  when "ban_users" then perm.ban_users?
  when "pin_messages" then perm.pin_messages?
  when "invite_users" then perm.invite_users?
  when "delete_messages" then perm.delete_messages?
  when "edit_messages" then perm.edit_messages?
  when "post_messages" then perm.post_messages?
  when "change_info" then perm.change_info?
  when "anonymous" then perm.anonymous?
  when "manage_call" then perm.manage_call?
  end
end

def ch_describe(value)
  case value
  when nil, true, false, Integer, String then [ch_py(value)]
  when Telethon::Dialog
    d = value
    ["dialog id=#{ch_py(d.id)} name=#{ch_py(d.name)} pinned=#{ch_py(d.pinned)} folder=#{ch_py(d.folder_id)} " \
     "archived=#{ch_py(d.archived)} date=#{ch_py(d.date)} unread=#{ch_py(d.unread_count)} " \
     "message=#{ch_py(d.message&.id)} input=#{ch_hex(d.input_entity)} draft=#{ch_py(d.draft.text)}"]
  when Telethon::Draft
    d = value
    ["draft entity=#{ch_py(d.entity && Telethon::Client.peer_id(d.entity))} text=#{ch_py(d.text)} " \
     "raw=#{ch_py(d.raw_text)} date=#{ch_py(d.date)} preview=#{ch_py(d.link_preview)} " \
     "reply_to=#{ch_py(d.reply_to_msg_id)} empty=#{ch_py(d.empty?)}"]
  when Telethon::AdminLogEvent
    e = value
    flags = ADMIN_LOG_FLAGS.select { |n| ch_flag(e, n) }
    ["event id=#{e.id} date=#{ch_py(e.date)} user=#{ch_py(e.user_id)} input_user=#{ch_hex(e.input_user)} " \
     "flags=#{flags.join(',')}",
     "old=#{ch_describe(e.old).join(' ')}", "new=#{ch_describe(e.new).join(' ')}"]
  when Telethon::Message
    ["message id=#{value.id} chat=#{ch_py(value.chat_id)} sender=#{ch_py(value.sender_id)} " \
     "text=#{ch_py(value.text)} out=#{ch_py(value.out?)}"]
  when Telethon::ParticipantPermissions
    ["permissions #{PERMISSION_NAMES.map { |n| "#{n}=#{ch_py(ch_permission(value, n))}" }.join(' ')}"]
  when Telethon::TotalList
    value.flat_map { |v| ch_describe(v) } + ["total=#{ch_py(value.total)}"]
  when Array then value.flat_map { |v| ch_describe(v) }
  when TL::Object
    if value.is?("user")
      participant = value.participant
      ["user id=#{value['id']} participant=#{participant.nil? ? 'None' : ch_hex(participant)}"]
    else
      ["#{ch_class(value.name)} #{ch_hex(value)}"]
    end
  else raise "cannot describe #{value.class}"
  end
end

# Where the port answers apart from Telethon (DEVELOPING.md): kick_participant answers nil when the
# answer has no new message, where Telethon answers an empty dict.
def ch_as_port_gives(lines)
  lines.map { |line| line == "dict 0" ? "None" : line }
end

CHF::CALLS.each do |name, answers, requests, want|
  A.test("chat call like Telethon's: #{name}") do
    session = Telethon::Session.new(File.join(Dir.mktmpdir, "s"))
    session.user_id = CHF::SELF_ID
    session.bot = false
    client = Telethon::Client.new(session, api_id: 1, api_hash: "h")
    client.kick_sleep = ->(_seconds) {}
    if name == "edit admin megagroup cached"
      # Telethon's client kept the megagroup lookup of the case before; the port's does the same here.
      warm = CHF::CALLS.find { |c| c[0] == "edit admin megagroup" }[1].dup
      client.use_sender(ChatsSender.new(warm, [], "warm"))
      client.edit_admin(CH_PEERS["group"], CH_PEERS["bob"], post_messages: true)
    end
    log = []
    queue = answers.dup
    client.use_sender(ChatsSender.new(queue, log, "home"))
    client.use_sender(ChatsSender.new(queue, log, "dc4"), 4)
    got = ch_describe(ch_run(name, client))
    A.assert_equal requests, log
    A.assert_equal [], queue
    A.assert_equal ch_as_port_gives(want), got
  end
end

CHF::PERMISSIONS.each do |name, hexed, chat, want|
  A.test("participant permissions like Telethon's: #{name}") do
    A.assert_equal want, ch_describe(Telethon::ParticipantPermissions.new(ch_unhex(hexed), chat))
  end
end
