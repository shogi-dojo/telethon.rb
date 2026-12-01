# frozen_string_literal: true

# Compares test/fixtures/telethon_api.rb (Telethon's public surface) with telethon.rb and prints
# a coverage table: present, renamed, missing, and not applicable. Runs under CRuby (`rake parity`).
require_relative "../lib/telethon"
require_relative "../test/fixtures/telethon_api"

CLIENT_RENAMED = {
  "is_connected" => "connected?",
  "is_user_authorized" => "authorized?",
  "send_code_request" => "send_code",
  "get_peer_id" => "Client.peer_id"
}.freeze

CLIENT_NA = {
  "loop" => "Python asyncio event loop",
  "disconnected" => "Python asyncio Future"
}.freeze

CUSTOM_RENAMED_CLASS = {
  "File" => "FileInfo",
  "QRLogin" => "Client::QRLogin"
}.freeze

CUSTOM_NA_CLASS = {
  "InputSizedFile" => "TL objects are plain data (TL::Object), not generated subclasses"
}.freeze

CUSTOM_RENAMED_MEMBER = {
  "Draft" => { "send" => "send_draft", "is_empty" => "empty?" },
  "Dialog" => { "is_user" => "user?", "is_group" => "group?", "is_channel" => "channel?" },
  "Message" => {
    "is_private" => "private?", "is_group" => "group?", "is_channel" => "channel?",
    "is_reply" => "reply?", "out" => "out?", "mentioned" => "mentioned?",
    "media_unread" => "media_unread?", "silent" => "silent?", "post" => "post?", "pinned" => "pinned?"
  },
  "ParticipantPermissions" => {
    "is_admin" => "admin?", "is_creator" => "creator?", "has_default_permissions" => "default_permissions?",
    "has_left" => "left?", "is_banned" => "banned?"
  },
  "AdminLogEvent" => {
    "changed_about" => "changed_about?", "changed_admin" => "changed_admin?",
    "changed_call_settings" => "changed_call_settings?", "changed_default_banned_rights" => "changed_default_banned_rights?",
    "changed_hide_history" => "changed_hide_history?", "changed_invite_link" => "changed_invite_link?",
    "changed_location" => "changed_location?", "changed_message" => "changed_message?",
    "changed_photo" => "changed_photo?", "changed_pinned_message" => "changed_pinned_message?",
    "changed_restrictions" => "changed_restrictions?", "changed_signatures" => "changed_signatures?",
    "changed_stickers" => "changed_stickers?", "changed_title" => "changed_title?",
    "changed_username" => "changed_username?", "deleted_message" => "deleted_message?",
    "discarded_group_call" => "discarded_group_call?", "joined" => "joined?",
    "joined_by_invite" => "joined_by_invite?", "joined_invite" => "joined_invite?",
    "left" => "left?", "started_group_call" => "started_group_call?",
    "stopped_poll" => "stopped_poll?", "user_muted" => "user_muted?",
    "user_unmutted" => "user_unmuted?"
  },
  "InlineResults" => { "results_valid" => "results_valid?" }
}.freeze

def lookup_const(path)
  cur = Telethon
  path.split("::").each do |part|
    return nil unless cur.const_defined?(part, false)

    cur = cur.const_get(part, false)
  end
  cur
end

def ruby_params(klass, method_name)
  m = if method_name.include?(".")
        cls_name, meth = method_name.split(".", 2)
        lookup_const(cls_name)&.method(meth)
      elsif klass.public_instance_methods(true).include?(method_name.to_sym)
        klass.instance_method(method_name.to_sym)
      elsif klass.respond_to?(method_name.to_sym)
        klass.method(method_name.to_sym)
      end
  return [] unless m

  m.parameters.map { |_, n| n.to_s }
end

def has_member?(klass, name)
  return true if klass.public_instance_methods(true).include?(name.to_sym) ||
                 klass.methods(false).include?(name.to_sym) ||
                 klass.public_instance_methods(true).include?(:"#{name}?")

  if name.start_with?("is_")
    q = :"#{name.delete_prefix('is_')}?"
    return true if klass.public_instance_methods(true).include?(q)
  end
  false
end

# ---- 1. Client ----
client_present = []
client_renamed = []
client_missing = []
client_na = []
client_kw_gaps = {}

TelethonAPI::CLIENT.each do |name, params|
  if CLIENT_NA.key?(name)
    client_na << [name, CLIENT_NA[name]]
    next
  end
  mapped = CLIENT_RENAMED[name]
  target = mapped || name
  exists = if target.include?(".")
             cls_name, meth = target.split(".", 2)
             lookup_const(cls_name)&.respond_to?(meth.to_sym)
           else
             Telethon::Client.public_instance_methods(true).include?(target.to_sym)
           end
  if exists
    if mapped
      client_renamed << [name, mapped]
    else
      client_present << name
    end
    got = ruby_params(Telethon::Client, target)
    missing_kw = params.reject { |p| got.include?(p) }
    client_kw_gaps[name] = missing_kw unless missing_kw.empty?
  else
    client_missing << name
  end
end

# ---- 2. Events ----
events_present = []
events_missing = []
TelethonAPI::EVENTS.each_key do |name|
  if Telethon::Events.const_defined?(name, false)
    events_present << name
  else
    events_missing << name
  end
end

# ---- 3. Custom objects ----
custom_present = 0
custom_renamed = 0
custom_missing = []
custom_na = []
custom_total = 0

TelethonAPI::CUSTOM.each do |cname, members|
  if CUSTOM_NA_CLASS.key?(cname)
    custom_na << [cname, CUSTOM_NA_CLASS[cname]]
    next
  end
  custom_total += 1
  rb_name = CUSTOM_RENAMED_CLASS[cname] || cname
  klass = lookup_const(rb_name)
  unless klass
    custom_missing << [cname, members]
    next
  end
  if CUSTOM_RENAMED_CLASS.key?(cname)
    custom_renamed += 1
  else
    custom_present += 1
  end
  renames = CUSTOM_RENAMED_MEMBER[cname] || {}
  miss = members.reject do |m|
    alt = renames[m]
    has_member?(klass, m) || (alt && has_member?(klass, alt))
  end
  custom_missing << [cname, miss] unless miss.empty?
end

applicable_client = TelethonAPI::CLIENT.size - client_na.size
covered_client = client_present.size + client_renamed.size
applicable_events = TelethonAPI::EVENTS.size
covered_events = events_present.size
covered_custom = custom_present + custom_renamed

total_applicable = applicable_client + applicable_events + custom_total
total_covered = covered_client + covered_events + covered_custom
pct = total_applicable.zero? ? 100.0 : (100.0 * total_covered / total_applicable)

puts "Telethon API Parity (vs #{TelethonAPI::COMMIT[0, 10]}, layer #{TelethonAPI::LAYER})"
puts "=" * 68
puts format("%-18s %4d / %-4d (%5.1f%%)  [present: %d, renamed: %d, missing: %d, N/A: %d]",
            "Client methods", covered_client, applicable_client,
            100.0 * covered_client / applicable_client,
            client_present.size, client_renamed.size, client_missing.size, client_na.size)
puts format("%-18s %4d / %-4d (%5.1f%%)  [present: %d, missing: %d]",
            "Events", covered_events, applicable_events,
            100.0 * covered_events / applicable_events,
            events_present.size, events_missing.size)
puts format("%-18s %4d / %-4d (%5.1f%%)  [present: %d, renamed: %d, missing: %d, N/A: %d]",
            "Custom classes", covered_custom, custom_total,
            100.0 * covered_custom / custom_total,
            custom_present, custom_renamed, custom_total - covered_custom, custom_na.size)
puts "-" * 68
puts format("%-18s %4d / %-4d (%5.1f%%)", "Overall", total_covered, total_applicable, pct)

puts "\nClient missing (#{client_missing.size}): #{client_missing.empty? ? 'none' : client_missing.join(', ')}"
puts "Client renamed (#{client_renamed.size}): #{client_renamed.map { |a, b| "#{a}->#{b}" }.join(', ')}"
puts "Client N/A (#{client_na.size}): #{client_na.map { |a, r| "#{a} (#{r})" }.join(', ')}"
puts "Events missing (#{events_missing.size}): #{events_missing.empty? ? 'none' : events_missing.join(', ')}"

missing_classes = custom_missing.select { |c, _| lookup_const(CUSTOM_RENAMED_CLASS[c] || c).nil? }.map(&:first)
puts "Custom classes missing (#{missing_classes.size}): #{missing_classes.empty? ? 'none' : missing_classes.join(', ')}"
puts "Custom N/A (#{custom_na.size}): #{custom_na.map { |c, r| "#{c} (#{r})" }.join(', ')}"

member_gaps = custom_missing.reject { |c, _| missing_classes.include?(c) }
unless member_gaps.empty?
  puts "\nCustom member gaps:"
  member_gaps.each { |c, ms| puts "  #{c}: #{ms.join(', ')}" }
end

unless client_kw_gaps.empty?
  puts "\nClient parameter differences (present methods):"
  client_kw_gaps.each { |m, ks| puts "  #{m}: #{ks.join(', ')}" }
end
