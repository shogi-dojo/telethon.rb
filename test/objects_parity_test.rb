# The parse modes and custom objects against Telethon's: test/fixtures/telethon_objects.rb holds what
# Telethon's markdown and HTML parsers, custom Message, File, Forward, Dialog and Draft, and client
# methods made of fixed inputs (tools/oracle/telethon_objects.py, `rake oracle`). The port must agree.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require_relative "fixtures/telethon_objects"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
O = TelethonObjects

def ob_unhex(text) = TL.decode([text].pack("H*"))
def ob_hex(object) = TL.encode(object).unpack1("H*")

# How Python prints a value with %s and repr: the oracle's py().
def pyv(value)
  case value
  when nil then "None"
  when true then "True"
  when false then "False"
  when String then "'#{value.gsub('\\', '\\\\\\\\').gsub("'", "\\\\'").gsub("\n", '\\n')}'"
  when Array then "[#{value.map { |v| pyv(v) }.join(', ')}]"
  else value.to_s
  end
end

# Telethon's class name for a constructor: messageEntityBold -> MessageEntityBold.
def ob_class(name) = name[0].upcase + name[1..]

# ---- parse modes ----

O::MARKDOWN.each do |input, text, hexes|
  A.test("markdown like Telethon's: #{pyv(input)}") do
    got_text, got = Telethon::Markdown.parse(input)
    A.assert_equal text, got_text
    A.assert_equal hexes, got.map { |e| ob_hex(e) }
  end
end

O::HTML.each do |input, text, hexes|
  A.test("html like Telethon's: #{pyv(input)}") do
    got_text, got = Telethon::HTML.parse(input)
    A.assert_equal text, got_text
    A.assert_equal hexes, got.map { |e| ob_hex(e) }
  end
end

# Telethon closes a <pre> with "{}\n    </code>\n</pre>", a format string it never formats; the port
# leaves the "{}" out (DEVELOPING.md).
def html_as_port_gives(want)
  want.gsub("{}\n    </code>\n</pre>", "\n    </code>\n</pre>")
end

O::UNPARSE.each do |name, text, hexes, markdown, html|
  A.test("unparse like Telethon's: #{name}") do
    entities = hexes.map { |h| ob_unhex(h) }
    A.assert_equal markdown, Telethon::Markdown.unparse(text, entities)
    A.assert_equal html_as_port_gives(html), Telethon::HTML.unparse(text, entities)
  end
end

# ---- messages and dialogs ----

def ob_client
  session = Telethon::Session.new(File.join(Dir.mktmpdir, "s"))
  session.user_id = O::SELF_ID
  Telethon::Client.new(session, api_id: 1, api_hash: "h")
end

def ob_known
  map = {}
  (O::USERS + O::CHATS).each do |h|
    entity = ob_unhex(h)
    map[Telethon::Client.peer_id(entity)] = entity
  end
  map
end

def pid(entity)
  entity.nil? ? nil : Telethon::Client.peer_id(entity)
end

KINDS = %w[photo document web_preview audio voice video video_note gif sticker contact game geo invoice poll venue
           dice].freeze

def kinds_of(m)
  KINDS.select do |k|
    case k
    when "photo" then m.photo
    when "document" then m.document
    when "web_preview" then m.web_preview
    when "audio" then m.audio
    when "voice" then m.voice
    when "video" then m.video
    when "video_note" then m.video_note
    when "gif" then m.gif
    when "sticker" then m.sticker
    when "contact" then m.contact
    when "game" then m.game
    when "geo" then m.geo
    when "invoice" then m.invoice
    when "poll" then m.poll
    when "venue" then m.venue
    when "dice" then m.dice
    end
  end
end

def describe_message(m)
  file = m.file
  files = if file.nil?
            "none"
          else
            "name=#{pyv(file.name)} ext=#{pyv(file.ext)} mime=#{pyv(file.mime_type)} size=#{pyv(file.size)} " \
              "w=#{pyv(file.width)} h=#{pyv(file.height)} dur=#{pyv(file.duration)} title=#{pyv(file.title)} " \
              "perf=#{pyv(file.performer)} emoji=#{pyv(file.emoji)}"
          end
  fwd = m.forward
  fwds = if fwd.nil?
           "none"
         else
           "sender=#{pyv(fwd.sender_id)} chat=#{pyv(fwd.chat_id)} from_name=#{pyv(fwd.from_name)} " \
             "post=#{pyv(fwd.channel_post)} author=#{pyv(fwd.post_author)}"
         end
  actions = m.action_entities && m.action_entities.map { |e| pid(e) }
  texts = m.get_entities_text.map { |e, s| [ob_class(e.name), s] }
  [
    "id=#{m.id} chat=#{pyv(m.chat_id)} sender=#{pyv(m.sender_id)} out=#{pyv(m.out?)} private=#{pyv(m.private?)} " \
      "group=#{pyv(m.group?)} channel=#{pyv(m.channel?)}",
    "text=#{pyv(m.text)} raw=#{pyv(m.raw_text)} reply=#{pyv(m.reply?)} reply_to=#{pyv(m.reply_to_msg_id)}",
    "sender=#{pyv(pid(m.sender))} chat=#{pyv(pid(m.chat))} via=#{pyv(pid(m.via_bot))} " \
      "reply_chat=#{pyv(pid(m.reply_to_chat))} reply_sender=#{pyv(pid(m.reply_to_sender))} " \
      "linked=#{pyv(pid(m.linked_chat))} actions=#{pyv(actions)}",
    "kinds=#{kinds_of(m).join(',')}",
    "file #{files}",
    "forward #{fwds}",
    "to_id=#{ob_hex(m.to_id)} input_sender=#{m.input_sender ? ob_hex(m.input_sender) : 'None'} " \
      "input_chat=#{m.input_chat ? ob_hex(m.input_chat) : 'None'}",
    "entities_text=#{pyv(texts)}"
  ]
end

# Telethon takes a message's input sender and chat from its entity cache first, which holds this
# account as an inputPeerUser with its hash; the port uses inputPeerSelf for it, which Telegram takes
# alike.
SELF_AS_USER = ob_hex(TL.make("inputPeerUser", "user_id" => O::SELF_ID, "access_hash" => 8))

def message_as_port_gives(line)
  line.gsub(SELF_AS_USER, ob_hex(TL.make("inputPeerSelf")))
end

O::MESSAGES.each do |name, hexed, want|
  A.test("message like Telethon's: #{name}") do
    m = Telethon::Message.new(ob_unhex(hexed), ob_client, ob_known)
    got = describe_message(m)
    want.each_with_index { |line, i| A.assert_equal message_as_port_gives(line), got[i] }
    A.assert_equal want.size, got.size
  end
end

O::DIALOGS.each do |name, hexed, message_hex, want|
  A.test("dialog like Telethon's: #{name}") do
    client = ob_client
    known = ob_known
    message = message_hex && Telethon::Message.new(ob_unhex(message_hex), client, known)
    d = Telethon::Dialog.new(client, ob_unhex(hexed), known, message)
    line = "id=#{pyv(d.id)} name=#{pyv(d.name)} pinned=#{pyv(d.pinned)} folder=#{pyv(d.folder_id)} " \
           "archived=#{pyv(d.archived)} date=#{pyv(d.date)} unread=#{pyv(d.unread_count)}/" \
           "#{pyv(d.unread_mentions_count)}/#{pyv(d.unread_reactions_count)} user=#{pyv(d.user?)} " \
           "group=#{pyv(d.group?)} channel=#{pyv(d.channel?)} input=#{ob_hex(d.input_entity)}"
    draft = d.draft
    draft_line = "draft text=#{pyv(draft.text)} raw=#{pyv(draft.raw_text)} date=#{pyv(draft.date)} " \
                 "preview=#{pyv(draft.link_preview)} reply_to=#{pyv(draft.reply_to_msg_id)} empty=#{pyv(draft.empty?)}"
    A.assert_equal want[0], line
    A.assert_equal want[1], draft_line
  end
end

# ---- client calls ----

# A sender that answers as the oracle's answer_for does, and records the requests.
class ObjectsSender
  attr_reader :requests

  def initialize
    @requests = []
  end

  def make(name, fields = {}) = TL.make(name, fields)

  def call(request)
    @requests << request
    answer_for(request)
  end

  def transport
    self
  end

  def close; end

  def date
    1_795_953_600
  end

  def answer_for(request)
    case request.name
    when "messages.sendMessage", "messages.forwardMessages", "messages.sendMedia"
      if request.name == "messages.sendMessage" && request["peer"].is?("inputPeerUser")
        return make("updateShortSentMessage", "id" => 2000, "pts" => 1, "pts_count" => 1, "date" => date, "out" => true,
                                              "entities" => request["entities"])
      end
      rnds = request["random_id"].is_a?(Array) ? request["random_id"] : [request["random_id"]]
      to = request.name == "messages.forwardMessages" ? request["to_peer"] : request["peer"]
      peer = make("peerChannel", "channel_id" => to["channel_id"])
      updates = []
      rnds.each_with_index do |rnd, i|
        id = 1000 + i
        updates << make("updateMessageID", "id" => id, "random_id" => rnd)
        text = request["message"]
        text = "fwd #{i}" if text.nil? || text.empty?
        updates << make("updateNewChannelMessage",
                        "message" => make("message", "id" => id, "peer_id" => peer, "date" => date, "message" => text,
                                                     "out" => true, "entities" => request["entities"],
                                                     "from_id" => make("peerUser", "user_id" => O::SELF_ID)),
                        "pts" => 10 + i, "pts_count" => 1)
      end
      make("updates", "updates" => updates, "users" => [ob_unhex(O::USERS[3])], "chats" => [ob_unhex(O::CHATS[1])],
                      "date" => date, "seq" => 0)
    when "messages.editMessage"
      edited = make("message", "id" => request["id"], "peer_id" => make("peerChannel", "channel_id" => request["peer"]["channel_id"]),
                               "date" => date, "message" => request["message"], "out" => true,
                               "entities" => request["entities"], "edit_date" => date)
      make("updates", "updates" => [make("updateEditChannelMessage", "message" => edited, "pts" => 20, "pts_count" => 1)],
                      "users" => [], "chats" => [ob_unhex(O::CHATS[1])], "date" => date, "seq" => 0)
    when "messages.updatePinnedMessage"
      return make("updates", "updates" => [], "users" => [], "chats" => [], "date" => date, "seq" => 0) if request["unpin"]

      service = make("messageService", "id" => 3000, "peer_id" => make("peerChannel", "channel_id" => request["peer"]["channel_id"]),
                                       "date" => date, "out" => true, "from_id" => make("peerUser", "user_id" => O::SELF_ID),
                                       "action" => make("messageActionPinMessage"),
                                       "reply_to" => make("messageReplyHeader", "reply_to_msg_id" => request["id"]))
      make("updates", "updates" => [make("updateNewChannelMessage", "message" => service, "pts" => 30, "pts_count" => 1)],
                      "users" => [], "chats" => [ob_unhex(O::CHATS[1])], "date" => date, "seq" => 0)
    when "messages.unpinAllMessages", "messages.readMentions"
      make("messages.affectedHistory", "pts" => 40, "pts_count" => 1, "offset" => 0)
    when "channels.readHistory" then true
    when "messages.readHistory" then make("messages.affectedMessages", "pts" => 41, "pts_count" => 1)
    else raise Telethon::Error, request.name
    end
  end
end

def describe_result(value)
  return [pyv(value)] if value.nil? || value == true || value == false
  return value.flat_map { |v| describe_result(v) } if value.is_a?(Array)
  return [ob_class(value.name.split(".")[-1])] if value.is_a?(TL::Object)

  describe_message(value)[0, 2]
end

GROUP_PEER = TL.make("inputPeerChannel", "channel_id" => 600, "access_hash" => 88)
BOB_PEER = TL.make("inputPeerUser", "user_id" => 12, "access_hash" => 6)

def run_call(name, client)
  case name
  when "send markdown" then client.send_message(GROUP_PEER, "**hi** __there__ [x](https://e.x)")
  when "send mention" then client.send_message(GROUP_PEER, "hey [Alice](tg://user?id=11) and [nobody](tg://user?id=77)")
  when "send html"
    client.send_message(GROUP_PEER, "<b>hi</b> <code>x</code>", parse_mode: "html", link_preview: false, silent: true,
                                                                reply_to: 5)
  when "send plain" then client.send_message(GROUP_PEER, "**raw**", parse_mode: nil)
  when "send entities"
    client.send_message(GROUP_PEER, "given", formatting_entities: [TL.make("messageEntityItalic", "offset" => 0, "length" => 5)])
  when "send private" then client.send_message(BOB_PEER, "dm **b**")
  when "edit" then client.edit_message(GROUP_PEER, 10, "__new__ text")
  when "edit html" then client.edit_message(GROUP_PEER, 10, "<i>new</i>", parse_mode: "html", link_preview: false)
  when "forward" then client.forward_messages(GROUP_PEER, [10, 11], TL.make("inputPeerSelf"))
  when "pin" then client.pin_message(GROUP_PEER, 10)
  when "pin notify" then client.pin_message(GROUP_PEER, 10, notify: true)
  when "unpin" then client.unpin_message(GROUP_PEER, 10)
  when "unpin all" then client.unpin_message(GROUP_PEER)
  when "read channel" then client.send_read_acknowledge(GROUP_PEER, max_id: 10)
  when "read user" then client.send_read_acknowledge(BOB_PEER, max_id: 10, clear_mentions: true)
  else raise "unknown call #{name}"
  end
end

# The port's request as Telethon writes it, to compare bytes: with the random ids Telethon drew, and a
# mention's user as the inputPeerUser Telethon puts there where
# the schema asks for, and the port sends, an inputUser (DEVELOPING.md).
def in_telethon_form(request, drawn)
  fields = request.fields.dup
  if request.key?("random_id")
    fields["random_id"] = request["random_id"].is_a?(Array) ? drawn : drawn[0]
  end
  if request["entities"]
    fields["entities"] = request["entities"].map do |e|
      user = e["user_id"]
      next e unless e.is?("inputMessageEntityMentionName") && user.is?("inputUser")

      TL.make(e.name, "offset" => e["offset"], "length" => e["length"],
                      "user_id" => TL.make("inputPeerUser", "user_id" => user["user_id"], "access_hash" => user["access_hash"]))
    end
  end
  TL.make(request.name, fields)
end

O::CALLS.each do |name, requests, drawn, want|
  A.test("client call like Telethon's: #{name}") do
    client = ob_client
    client.session.remember(11, 5, "alice", "Alice K")
    client.session.remember(12, 6, nil, "Bob")
    sender = ObjectsSender.new
    client.use_sender(sender)
    result = run_call(name, client)
    A.assert_equal requests.size, sender.requests.size
    requests.each_with_index do |hexed, i|
      A.assert_equal hexed, ob_hex(in_telethon_form(sender.requests[i], drawn[i]))
    end
    got = describe_result(result)
    want.each_with_index { |line, i| A.assert_equal line, got[i] }
    A.assert_equal want.size, got.size
  end
end
