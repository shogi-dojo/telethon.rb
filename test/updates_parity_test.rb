# The update handling against Telethon's: test/fixtures/telethon_updates.rb holds the trace Telethon's own
# MessageBox and event builders gave for fixed operations (tools/oracle/telethon_updates.py, `rake oracle`).
# This replays the same operations on the port and must give the same lines.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require_relative "fixtures/telethon_updates"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
U = Telethon::Updates
E = Telethon::Events

# A clock the test moves by hand, starting where the oracle's does.
class TestClock
  attr_accessor :now

  def initialize(now)
    @now = now
  end
end

def unhex(text) = TL.decode([text].pack("H*"))
def hex_of(object) = TL.encode(object).unpack1("H*")

# Telethon's class name for a constructor: updateNewMessage -> UpdateNewMessage.
def class_name(name) = name[0].upcase + name[1..]

# How Python's %s and %r print these values.
def py(value)
  case value
  when nil then "None"
  when true then "True"
  when false then "False"
  when String then "'#{value}'"
  when Array then "[#{value.map { |v| py(v) }.join(', ')}]"
  else value.to_s
  end
end

def snapshot(mb)
  entries = mb.map.keys.sort.map { |k| "#{k}:#{mb.map[k].pts}" }
  gaps = mb.possible_gaps.keys.sort.map { |k| "#{k}:#{mb.possible_gaps[k].updates.size}" }
  "map=#{entries.join(',')} date=#{mb.date} seq=#{mb.seq} gaps=#{gaps.join(',')} diff=#{mb.getting_diff_for.keys.sort.join(',')}"
end

def updates_text(updates)
  "[#{updates.map { |u| "#{class_name(u.name)}:#{hex_of(u)}" }.join(',')}]"
end

def replay(ops)
  clock = TestClock.new(1000.0)
  mb = U::MessageBox.new(clock)
  ops.map do |op|
    case op[0]
    when "load"
      mb.load(op[1], op[2], op[3], op[4], op[5])
      "load #{snapshot(mb)}"
    when "set_state"
      mb.set_state(unhex(op[1]))
      "set_state #{snapshot(mb)}"
    when "process"
      result = []
      line = begin
        users, chats = mb.process_updates(unhex(op[1]), op[2], result)
        "process #{updates_text(result)} users=#{users.size} chats=#{chats.size}"
      rescue U::GapError
        "process gap"
      end
      "#{line} #{snapshot(mb)}"
    when "tick"
      clock.now += op[1]
      "tick #{snapshot(mb)}"
    when "check_deadlines"
      mb.check_deadlines
      "check_deadlines #{snapshot(mb)}"
    when "get_difference"
      request = mb.get_difference
      "get_difference #{request ? hex_of(request) : 'none'} #{snapshot(mb)}"
    when "apply_difference"
      updates, users, chats = mb.apply_difference(unhex(op[1]))
      "apply_difference #{updates_text(updates)} users=#{users.size} chats=#{chats.size} #{snapshot(mb)}"
    when "end_difference"
      mb.end_difference
      "end_difference #{snapshot(mb)}"
    when "channel_difference"
      id = mb.channel_needing_difference
      request = nil
      if id
        if op[1].key?(id)
          request = mb.get_channel_difference(id, op[1][id], false)
        else
          mb.forget_channel(id)
        end
      end
      "channel_difference #{request ? hex_of(request) : 'none'} #{snapshot(mb)}"
    when "apply_channel_difference"
      updates, users, chats = mb.apply_channel_difference(op[1], unhex(op[2]))
      "apply_channel_difference #{updates_text(updates)} users=#{users.size} chats=#{chats.size} #{snapshot(mb)}"
    when "end_channel_difference"
      mb.end_channel_difference(op[1], op[2] == "banned" ? :banned : :temporary)
      "end_channel_difference #{snapshot(mb)}"
    else
      raise "unknown operation #{op[0]}"
    end
  end
end

# Telethon runs a difference's other_updates through process_updates, which hands an empty list back as
# the empty Updates container itself (with the difference's users and chats); the port gives back the
# updates only (DEVELOPING.md). That container, dated 0 as Telethon builds it, is struck from the lines
# of difference steps.
EMPTY_DIFFERENCE_CONTAINER = /Updates:4042ae7415c4b51c00000000[0-9a-f]*?0000000000000000(?=[,\]])/

def as_port_gives(line)
  return line unless line.start_with?("apply_difference", "apply_channel_difference")

  line.sub(EMPTY_DIFFERENCE_CONTAINER, "").sub("[,", "[")
end

TelethonUpdates::SCENARIOS.each do |scenario|
  A.test("message box like Telethon's: #{scenario[0]}") do
    got = replay(scenario[1])
    scenario[2].each_with_index { |want, i| A.assert_equal as_port_gives(want), got[i] }
    A.assert_equal scenario[2].size, got.size
  end
end

# ---- events ----

def builders
  [
    ["NewMessage()", E::NewMessage.new],
    ["NewMessage(incoming)", E::NewMessage.new(incoming: true)],
    ["NewMessage(outgoing)", E::NewMessage.new(outgoing: true)],
    ["NewMessage(pattern)", E::NewMessage.new(pattern: "h(i|ello)")],
    ["NewMessage(forwards=False)", E::NewMessage.new(forwards: false)],
    ["NewMessage(chats=500)", E::NewMessage.new(chats: [500])],
    ["NewMessage(blacklist 11)", E::NewMessage.new(chats: [11], blacklist_chats: true)],
    ["NewMessage(from_users=11)", E::NewMessage.new(from_users: [11])],
    ["MessageEdited()", E::MessageEdited.new],
    ["MessageDeleted()", E::MessageDeleted.new],
    ["MessageRead()", E::MessageRead.new],
    ["MessageRead(inbox)", E::MessageRead.new(inbox: true)],
    ["ChatAction()", E::ChatAction.new],
    ["UserUpdate()", E::UserUpdate.new],
    ["Album()", E::Album.new]
  ]
end

def describe(label, event)
  case event.kind
  when "NewMessage", "MessageEdited"
    m = event.message
    "#{label} id=#{m.id} chat=#{event.chat_id} sender=#{py(m.sender_id)} out=#{py(m.out?)} text=#{py(m.text)} " \
      "private=#{py(event.private?)} group=#{py(event.group?)} channel=#{py(event.channel?)} " \
      "fwd=#{py(!m.fwd_from.nil?)} reply_to=#{py(m.reply_to_msg_id)}"
  when "MessageDeleted"
    "#{label} chat=#{py(event.chat_id)} ids=#{py(event.deleted_ids)} id=#{py(event.deleted_id)}"
  when "MessageRead"
    "#{label} chat=#{py(event.chat_id)} max=#{py(event.max_id)} outbox=#{py(event.outbox?)} " \
      "contents=#{py(event.contents?)} ids=#{py(event.message_ids)}"
  when "ChatAction"
    by = ->(v) { v.nil? ? nil : E.peer_id_of(v) }
    "#{label} chat=#{py(event.chat_id)} users=#{py(event.user_ids)} added=#{py(event.user_added?)} " \
      "joined=#{py(event.user_joined?)} left=#{py(event.user_left?)} kicked=#{py(event.user_kicked?)} " \
      "created=#{py(event.created?)} title=#{py(event.new_title)} pin=#{py(event.new_pin?)} " \
      "unpin=#{py(event.unpin?)} photo=#{py(event.new_photo?)} score=#{py(event.new_score)} " \
      "added_by=#{py(by.call(event.added_by))} kicked_by=#{py(by.call(event.kicked_by))} " \
      "action_msg=#{py(event.action_message ? event.action_message.id : nil)}"
  when "UserUpdate"
    "#{label} chat=#{py(event.chat_id)} user=#{py(event.user_id)} typing=#{py(event.typing?)} " \
      "uploading=#{py(event.uploading?)} recording=#{py(event.recording?)} playing=#{py(event.playing?)} " \
      "cancel=#{py(event.cancel?)} geo=#{py(event.geo?)} audio=#{py(event.audio?)} round=#{py(event.round?)} " \
      "video=#{py(event.video?)} contact=#{py(event.contact?)} document=#{py(event.document?)} " \
      "sticker=#{py(event.sticker?)} photo=#{py(event.photo?)} last_seen=#{py(event.last_seen)} " \
      "until=#{py(event.until)} online=#{py(event.online?)} recently=#{py(event.recently?)} " \
      "weeks=#{py(event.within_weeks?)} months=#{py(event.within_months?)}"
  when "Album"
    "#{label} chat=#{py(event.chat_id)} size=#{event.size} grouped=#{py(event.grouped_id)}"
  else
    "#{label} #{event.kind}"
  end
end

EVENT_CLIENT = begin
  session = Telethon::Session.new(File.join(Dir.mktmpdir, "s"))
  session.user_id = TelethonUpdates::SELF_ID
  Telethon::Client.new(session, api_id: 1, api_hash: "h")
end

TelethonUpdates::EVENTS.each do |name, hexed, want|
  A.test("events like Telethon's: #{name}") do
    update = unhex(hexed)
    got = []
    builders.each do |label, builder|
      event = builder.build(update, TelethonUpdates::SELF_ID)
      next unless event

      event.attach(EVENT_CLIENT, update, {})
      builder.resolve(EVENT_CLIENT)
      got << "#{describe(label, event)} filter=#{py(builder.filter(event))}"
    end
    want.each_with_index { |line, i| A.assert_equal line, got[i] }
    A.assert_equal want.size, got.size
  end
end
