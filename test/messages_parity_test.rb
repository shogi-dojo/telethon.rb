# iter_messages and get_messages against Telethon's: test/fixtures/telethon_messages.rb holds the
# scripted answers, exact wire requests Telethon sent, and outputs for every option combination.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require_relative "fixtures/telethon_messages"
require "tmpdir"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
MF = TelethonMessages

def mf_unhex(text) = TL.decode([text].pack("H*"))

class MessagesParitySender
  attr_reader :log

  def initialize(answers)
    @answers = answers
    @log = []
  end

  def call(request)
    @log << TL.encode(request).unpack1("H*")
    raise Telethon::Error, "no answer left for #{request.name}" if @answers.empty?

    answer = @answers.shift
    if answer.is_a?(Array) && answer[0] == "error"
      raise Telethon::RPCError.from_rpc(answer[1], answer[2], request.name)
    end

    mf_unhex(answer)
  end

  def transport = self
  def close; end
end

MF_GROUP = TL.make("inputPeerChannel", "channel_id" => 600, "access_hash" => 88)
MF_ALICE = TL.make("inputPeerUser", "user_id" => 11, "access_hash" => 5)
MF_BOB = TL.make("inputPeerUser", "user_id" => 12, "access_hash" => 6)
MF_DATE = 1_795_953_600

def mf_collect(client, &block)
  items = []
  total = block.call(items)
  tot_s = total.nil? ? "None" : total.to_s
  parts = items.map { |m| m.nil? ? "None" : "msg:#{m.id}:#{m.raw_text}" }
  "iter:#{tot_s}:#{parts.join(',')}"
end

def mf_describe(result)
  return "None" if result.nil?
  return "msg:#{result.id}:#{result.raw_text}" if result.is_a?(Telethon::Message)

  items = result.map { |m| m.nil? ? "None" : "msg:#{m.id}:#{m.raw_text}" }
  tot = result.is_a?(Telethon::TotalList) && !result.total.nil? ? result.total.to_s : "None"
  "list:#{tot}:#{items.join(',')}"
end

def mf_run(name, client)
  case name
  when "history paged"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 102) { |m| out << m } }
  when "history limit 0"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 0) { |m| out << m } }
  when "history offset_date"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 2, offset_date: MF_DATE) { |m| out << m } }
  when "history min_id max_id"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, max_id: 20, min_id: 17) { |m| out << m } }
  when "history empty range"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, max_id: 10, min_id: 9) { |m| out << m } }
  when "history add_offset"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 2, offset_id: 50, add_offset: 5) { |m| out << m } }
  when "history reverse paged"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 102, reverse: true) { |m| out << m } }
  when "history reverse limit 2"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 2, reverse: true, offset_id: 10) { |m| out << m } }
  when "history reverse min_id max_id"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, reverse: true, min_id: 5, max_id: 8) { |m| out << m } }
  when "search text paged"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, search: "dojo", offset_date: MF_DATE, limit: 101) { |m| out << m } }
  when "search filter photos"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 2, filter: "photos") { |m| out << m } }
  when "search filter offset_date"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 2, filter: "InputMessagesFilterPhotos", offset_date: MF_DATE) { |m| out << m } }
  when "search from_user group"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, limit: 2, from_user: MF_ALICE) { |m| out << m } }
  when "search from_user pm"
    mf_collect(client) { |out| client.iter_messages(MF_ALICE, limit: 3, from_user: MF_BOB) { |m| out << m } }
  when "search global paged"
    mf_collect(client) { |out| client.iter_messages(nil, search: "hi", limit: 101) { |m| out << m } }
  when "search global from_user"
    mf_collect(client) { |out| client.iter_messages(nil, from_user: MF_ALICE, limit: 2) { |m| out << m } }
  when "replies"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, reply_to: 77, limit: 2) { |m| out << m } }
  when "scheduled"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, scheduled: true) { |m| out << m } }
  when "ids channel"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, ids: [10, 11, 12]) { |m| out << m } }
  when "ids channel empty error"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, ids: [99, 100]) { |m| out << m } }
  when "ids user peer filter"
    mf_collect(client) { |out| client.iter_messages(MF_ALICE, ids: [10, 11]) { |m| out << m } }
  when "ids reverse"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, ids: [10, 11], reverse: true) { |m| out << m } }
  when "ids single"
    mf_collect(client) { |out| client.iter_messages(MF_GROUP, ids: 10) { |m| out << m } }
  when "get_messages default limit 1"
    mf_describe(client.get_messages(MF_GROUP))
  when "get_messages limit 0 total"
    mf_describe(client.get_messages(MF_GROUP, 0, filter: "photos"))
  when "get_messages single id"
    mf_describe(client.get_messages(MF_GROUP, ids: 10))
  when "get_messages single id missing"
    mf_describe(client.get_messages(MF_GROUP, ids: 99))
  when "get_messages ids list"
    mf_describe(client.get_messages(MF_GROUP, ids: [10, 11]))
  when "get_messages min_id max_id range"
    mf_describe(client.get_messages(MF_GROUP, min_id: 5, max_id: 8))
  else
    raise "unknown case #{name}"
  end
end

MF::CASES.each do |name, answers, expected_reqs, expected_out|
  A.test("messages call like Telethon's: #{name}") do
    dir = Dir.mktmpdir
    session = Telethon::Session.new(File.join(dir, "s"))
    session.user_id = MF::SELF_ID
    client = Telethon::Client.new(session, api_id: 1, api_hash: "1", auto_reconnect: false)
    client.iter_sleep = ->(_s) {}
    sender = MessagesParitySender.new(answers.dup)
    client.use_sender(sender)
    got = mf_run(name, client)
    A.assert_equal expected_reqs, sender.log
    A.assert_equal expected_out, got
  end
end
