# frozen_string_literal: true

module Telethon
  module CLI
    module ReadingCommands
      private

      def chats_command(args)
        _rest, opts = parse_for("chats", args)
        raise UsageError, "--archived and --folder cannot go together" if opts["--archived"] && opts["--folder"]

        limit = opts["--limit"] && Args.positive_int(opts["--limit"], "--limit")
        folder = opts["--folder"] && Args.integer(opts["--folder"], "--folder")
        archived = opts["--archived"] ? true : nil
        with_client do |client|
          dialogs = []
          client.iter_dialogs(limit: limit, folder: folder, archived: archived) { |d| dialogs << d }
          if opts["--json"]
            @out.puts JSON.pretty_generate(dialogs.map { |d| dialog_summary(d) })
          else
            dialogs.each do |d|
              @out.puts "#{d.id}\t#{entity_kind(d.entity)}\t#{d.name}\t#{d.unread_count}"
            end
          end
        end
      end

      def info_command(args)
        rest, opts = parse_for("info", args)
        with_client do |client|
          entity = client.get_entity(rest[0])
          summary = entity_summary(entity)
          if opts["--json"]
            @out.puts JSON.pretty_generate(summary)
          else
            @out.puts "id: #{summary['id']}"
            @out.puts "kind: #{summary['kind']}"
            @out.puts "name: #{summary['name']}" if summary["name"] && !summary["name"].empty?
            @out.puts "username: @#{summary['username']}" if summary["username"]
            @out.puts "bot: true" if summary["bot"]
            @out.puts "forum: true" if summary["forum"]
          end
        end
      end

      def listen_command(args)
        rest, opts = parse_for("listen", args)
        json = opts["--json"] ? true : false
        format = Args.format_mode(opts["--format"])
        with_client do |client|
          chats = rest.empty? ? nil : rest.map { |ref| client.get_entity(ref) }
          out = @out
          client.on(Events::NewMessage.new(chats: chats)) do |event|
            emit_listen_message("new", event.message, json, out, format)
          end
          client.on(Events::MessageEdited.new(chats: chats)) do |event|
            emit_listen_message("edit", event.message, json, out, format)
          end
          client.on(Events::MessageDeleted.new(chats: chats)) do |event|
            if json
              out.puts JSON.generate("event" => "delete", "chat_id" => event.chat_id, "deleted_ids" => event.deleted_ids)
            else
              out.puts "delete\t#{event.chat_id}\t#{event.deleted_ids.join(',')}"
            end
            out.flush
          end
          client.run_until_disconnected
        end
      end

      def emit_listen_message(kind, msg, json, out, format = "plain")
        if json
          payload = { "event" => kind }.merge(message_summary(msg))
          out.puts JSON.generate(payload)
        else
          out.puts "#{kind}\t#{msg.chat_id}\t#{format_message_line(msg, format: format)}"
        end
        out.flush
      end

      def topics(args)
        rest, opts = parse_for("topics", args)
        with_client do |client|
          chat = client.get_entity(rest[0])
          list = client.forum_topics(chat)
          if opts["--json"]
            @out.puts JSON.pretty_generate(list.map { |t| { "id" => t["id"], "title" => t["title"] } })
          else
            list.each { |topic| @out.puts "#{topic['id']}\t#{topic['title']}" }
          end
        end
      end

      def read_command(args)
        rest, opts = parse_for("read", args)
        format = Args.format_mode(opts["--format"])
        raw_ids = opts["--id"]
        if raw_ids
          raise UsageError, "--id cannot be used with --limit or --topic" if opts["--limit"] || opts["--topic"]

          ids = message_ids(raw_ids)
        else
          limit = Args.positive_int(opts["--limit"] || "20", "--limit")
          topic = opts["--topic"] && Args.integer(opts["--topic"], "--topic")
        end
        with_client do |client|
          chat = client.get_entity(rest[0])
          messages = []
          if raw_ids
            client.get_messages(chat, ids).each { |m| messages << m if m && !m.service? }
          else
            client.iter_messages(chat, limit: limit, reply_to: topic) { |m| messages << m unless m.service? }
            messages.reverse!
          end
          if opts["--json"]
            @out.puts JSON.pretty_generate(messages.map { |m| message_summary(m) })
          else
            messages.each { |m| @out.puts format_message_line(m, format: format) }
          end
        end
      end

      def search_command(args)
        rest, opts = parse_for("search", args)
        usage_error("search", "missing QUERY") if rest.empty? && opts["--filter"].nil? && opts["--from"].nil?
        limit = Args.positive_int(opts["--limit"] || "20", "--limit")
        format = Args.format_mode(opts["--format"])
        chat_ref, query = if rest.size >= 2
                            [rest[0], rest[1..].join(" ")]
                          else
                            [nil, rest[0]]
                          end
        with_client do |client|
          chat = chat_ref ? client.get_entity(chat_ref) : nil
          from_user = opts["--from"] ? client.get_entity(opts["--from"]) : nil
          messages = []
          client.iter_messages(chat, limit: limit, search: query, filter: opts["--filter"],
                                     from_user: from_user) { |m| messages << m unless m.service? }
          if opts["--json"]
            @out.puts JSON.pretty_generate(messages.map { |m| message_summary(m) })
          else
            messages.each { |m| @out.puts format_message_line(m, format: format) }
          end
        end
      end

      def export(args)
        rest, opts = parse_for("export", args)
        raise UsageError, "--limit and --all cannot go together" if opts["--limit"] && opts["--all"]

        options = { topic: opts["--topic"] && Args.integer(opts["--topic"], "--topic"),
                    limit: opts["--all"] ? nil : Args.positive_int(opts["--limit"] || "100", "--limit"),
                    before: opts["--before"] ? Args.positive_int(opts["--before"], "--before") : 0,
                    out: opts["--out"] }
        with_client do |client|
          chat = client.get_entity(rest[0])
          messages = []
          last_id = nil
          fetched = 0
          client.iter_messages(chat, limit: options[:limit], reply_to: options[:topic], offset_id: options[:before]) do |m|
            sender = m.sender
            last_id = m.id
            fetched += 1
            @err.puts "Read #{fetched} messages, oldest id so far: #{last_id}" if (fetched % 1000).zero?
            next if m.service? # joins, pins, topic edits

            topic = CLI.message_topic(chat, m.raw, options[:topic])
            raw = m.raw_text || ""
            messages << {
              "id" => m.id, "date" => CLI.iso_date(m.date), "from_id" => m.sender_id,
              "from_username" => sender && sender["username"], "from_name" => name_of(sender),
              "text" => raw, "html" => RichText.format(raw, m.entities, "html"),
              "entities" => RichText.serialize_entities(m.entities),
              "media" => !m.media.nil?, "file_name" => m.file_name,
              "topic_id" => topic, "link" => CLI.link_for(chat, topic, m.id)
            }
          end
          export = { "chat_id" => Client.peer_id(chat), "chat_title" => chat["title"], "topic_id" => options[:topic],
                     "messages" => messages, "next_before" => last_id, "fetched" => fetched,
                     "complete" => options[:limit].nil? || fetched < options[:limit] }
          payload = JSON.pretty_generate(export)
          if options[:out]
            PrivateFiles.write(options[:out], payload)
            @err.puts "#{messages.size} messages -> #{options[:out]}"
          else
            @out.puts payload
          end
        end
      end

      def download(args)
        rest, opts = parse_for("download", args)
        options = { out: opts["--out"] || "." }
        ids = message_ids(rest[1..])
        saved = []
        with_client do |client|
          chat = client.get_entity(rest[0])
          target = private_target(options[:out])
          found = client.get_messages(chat, ids)
          ids.each_with_index do |id, i|
            message = found[i]
            unless message && message.media
              @err.puts "#{id}\t#{message ? 'no media' : 'no such message'}"
              next
            end
            path = client.download_media(message.raw, target)
            unless path
              @err.puts "#{id}\tno media"
              next
            end
            saved << { "id" => id, "path" => path }
            @out.puts "#{id}\t#{path}" unless opts["--json"]
          end
        end
        fail!("Nothing downloaded.") if saved.empty?
        @out.puts JSON.pretty_generate(saved) if opts["--json"]
      end
    end
  end
end
