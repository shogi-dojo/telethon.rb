# frozen_string_literal: true

module Telethon
  module CLI
    module ChatsCommands
      INVITE_LINK = %r{\A(?:https?://)?t\.me/(?:\+|joinchat/)([A-Za-z0-9_-]+)\z}

      private

      def members_command(args)
        rest, opts = parse_for("members", args)
        limit = opts["--limit"] && Args.positive_int(opts["--limit"], "--limit")
        filter = opts["--admins"] ? "channelParticipantsAdmins" : nil
        with_client do |client|
          chat = client.get_entity(rest[0])
          users = []
          client.iter_participants(chat, limit: limit, search: opts["--search"] || "", filter: filter) { |u| users << u }
          if opts["--json"]
            items = users.map do |u|
              entity_summary(u).merge("role" => u.participant && u.participant.name)
            end
            @out.puts JSON.pretty_generate(items)
          else
            users.each do |u|
              handle = u["username"] ? "@#{u['username']}" : "-"
              @out.puts "#{u['id']}\t#{handle}\t#{name_of(u)}"
            end
          end
        end
      end

      def admin_command(args)
        rest, opts = parse_for("admin", args)
        revoke = opts["--revoke"] ? true : false
        right_flags = %w[--change-info --post-messages --edit-messages --delete-messages --ban-users
                         --invite-users --pin-messages --add-admins --manage-call --anonymous]
        explicit = right_flags.any? { |f| opts[f] }
        is_admin = revoke ? false : !explicit
        with_client do |client|
          client.edit_admin(
            rest[0], rest[1],
            change_info: opts["--change-info"], post_messages: opts["--post-messages"],
            edit_messages: opts["--edit-messages"], delete_messages: opts["--delete-messages"],
            ban_users: opts["--ban-users"], invite_users: opts["--invite-users"],
            pin_messages: opts["--pin-messages"], add_admins: opts["--add-admins"],
            manage_call: opts["--manage-call"], anonymous: opts["--anonymous"],
            is_admin: is_admin, title: opts["--title"]
          )
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "admin" => !revoke)
          else
            @out.puts revoke ? "Revoked admin rights." : "Updated admin rights."
          end
        end
      end

      def ban_command(args)
        rest, opts = parse_for("ban", args)
        until_date = opts["--until"] && Args.parse_time(opts["--until"], "--until")
        with_client do |client|
          client.edit_permissions(rest[0], rest[1], until_date, view_messages: false)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "until_date" => until_date)
          else
            @out.puts "Banned user."
          end
        end
      end

      def kick_command(args)
        rest, opts = parse_for("kick", args)
        with_client do |client|
          client.kick_participant(rest[0], rest[1])
          if opts["--json"]
            @out.puts JSON.generate("ok" => true)
          else
            @out.puts "Kicked user."
          end
        end
      end

      def unban_command(args)
        rest, opts = parse_for("unban", args)
        with_client do |client|
          client.edit_permissions(rest[0], rest[1], view_messages: true)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true)
          else
            @out.puts "Unbanned user."
          end
        end
      end

      def permissions_command(args)
        rest, opts = parse_for("permissions", args)
        user_ref = rest[1]
        with_client do |client|
          perms = client.get_permissions(rest[0], user_ref)
          if perms.is_a?(ParticipantPermissions)
            data = {
              "admin" => perms.admin?, "creator" => perms.creator?, "banned" => perms.banned?,
              "left" => perms.has_left?, "default_permissions" => perms.has_default_permissions?,
              "add_admins" => perms.add_admins?, "ban_users" => perms.ban_users?,
              "pin_messages" => perms.pin_messages?, "invite_users" => perms.invite_users?,
              "delete_messages" => perms.delete_messages?, "edit_messages" => perms.edit_messages?,
              "post_messages" => perms.post_messages?, "change_info" => perms.change_info?,
              "anonymous" => perms.anonymous?, "manage_call" => perms.manage_call?
            }
            if opts["--json"]
              @out.puts JSON.pretty_generate(data)
            else
              data.each { |k, v| @out.puts "#{k}: #{v}" }
            end
          elsif perms.is_a?(TL::Object)
            data = tl_to_json(perms)
            if opts["--json"]
              @out.puts JSON.pretty_generate(data)
            else
              perms.fields.each { |k, v| @out.puts "#{k}: #{v}" }
            end
          elsif opts["--json"]
            @out.puts JSON.generate(nil)
          else
            @out.puts "none"
          end
        end
      end

      def admin_log_command(args)
        rest, opts = parse_for("admin-log", args)
        limit = Args.positive_int(opts["--limit"] || "20", "--limit")
        with_client do |client|
          events = []
          client.iter_admin_log(rest[0], limit: limit, search: opts["--search"]) { |ev| events << ev }
          if opts["--json"]
            items = events.map do |ev|
              { "id" => ev.id, "date" => CLI.iso_date(ev.date), "user_id" => ev.user_id,
                "action" => ev.action && ev.action.name }
            end
            @out.puts JSON.pretty_generate(items)
          else
            events.each do |ev|
              @out.puts "#{ev.id}\t#{CLI.iso_date(ev.date)}\t#{ev.user_id}\t#{ev.action && ev.action.name}"
            end
          end
        end
      end

      def stats_command(args)
        rest, opts = parse_for("stats", args)
        msg_id = rest[1] ? Args.positive_int(rest[1], "message id") : nil
        with_client do |client|
          res = client.get_stats(rest[0], msg_id)
          if opts["--json"]
            @out.puts JSON.pretty_generate(tl_to_json(res))
          else
            @out.puts "type: #{res.name}"
            res.fields.each do |k, v|
              if v.is_a?(TL::Object) && v.is?("statsAbsValueAndPrev")
                @out.puts "#{k}: #{v['current']} (prev: #{v['previous']})"
              elsif v.is_a?(Integer) || v.is_a?(Float) || v.is_a?(String)
                @out.puts "#{k}: #{v}"
              end
            end
          end
        end
      end

      def join_command(args)
        rest, opts = parse_for("join", args)
        target = rest[0]
        with_client do |client|
          if (m = target.match(INVITE_LINK))
            client.call(TL.make("messages.importChatInvite", "hash" => m[1]))
          else
            peer = client.get_input_entity(target)
            fail!("#{target} is not a channel or supergroup.") unless Client.entity_type(peer) == :channel
            channel = TL.make("inputChannel", "channel_id" => peer["channel_id"], "access_hash" => peer["access_hash"])
            client.call(TL.make("channels.joinChannel", "channel" => channel))
          end
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "target" => target)
          else
            @out.puts "Joined #{target}."
          end
        end
      end

      def leave_command(args)
        rest, opts = parse_for("leave", args)
        target = rest[0]
        with_client do |client|
          peer = client.get_input_entity(target)
          case Client.entity_type(peer)
          when :channel
            channel = TL.make("inputChannel", "channel_id" => peer["channel_id"], "access_hash" => peer["access_hash"])
            client.call(TL.make("channels.leaveChannel", "channel" => channel))
          when :chat
            client.call(TL.make("messages.deleteChatUser", "chat_id" => peer["chat_id"],
                                                           "user_id" => TL.make("inputUserSelf")))
          else
            fail!("Cannot leave a private chat; use `tg delete-chat` instead.")
          end
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "chat" => target)
          else
            @out.puts "Left #{target}."
          end
        end
      end

      def archive_command(args)
        rest, opts = parse_for("archive", args)
        with_client do |client|
          client.edit_folder(rest, 1)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "folder" => 1, "count" => rest.size)
          else
            @out.puts "Archived #{rest.size} chat(s)."
          end
        end
      end

      def unarchive_command(args)
        rest, opts = parse_for("unarchive", args)
        with_client do |client|
          client.edit_folder(rest, 0)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "folder" => 0, "count" => rest.size)
          else
            @out.puts "Unarchived #{rest.size} chat(s)."
          end
        end
      end

      def delete_chat_command(args)
        rest, opts = parse_for("delete-chat", args)
        target = rest[0]
        revoke = opts["--revoke"] ? true : false
        unless opts["--yes"]
          fail!("Refusing to delete chat without a terminal to confirm in; pass --yes to skip the prompt.") unless tty?
          answer = ask("Delete chat #{target}? Type yes: ")
          fail!("Nothing deleted.") unless answer == "yes"
        end
        with_client do |client|
          client.delete_dialog(target, revoke: revoke)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "chat" => target, "revoke" => revoke)
          else
            @out.puts "Deleted chat #{target}."
          end
        end
      end

      def profile_photos_command(args)
        rest, opts = parse_for("profile-photos", args)
        limit = opts["--limit"] && Args.positive_int(opts["--limit"], "--limit")
        out_dir = opts["--out"]
        with_client do |client|
          target = out_dir ? private_target(out_dir) : nil
          items = []
          client.iter_profile_photos(rest[0], limit: limit) do |photo|
            path = target ? client.download_media(photo, target) : nil
            items << { "id" => photo["id"], "date" => photo["date"] && CLI.iso_date(photo["date"]), "path" => path }
          end
          if opts["--json"]
            @out.puts JSON.pretty_generate(items)
          else
            items.each do |item|
              line = "#{item['id']}\t#{item['date']}"
              line = "#{line}\t#{item['path']}" if item["path"]
              @out.puts line
            end
          end
        end
      end
    end
  end
end
