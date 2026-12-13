# frozen_string_literal: true

module Telethon
  module CLI
    # A pipe whose first bytes were already read: readpartial gives those, then the rest of the pipe.
    class PipeInput
      def initialize(head, io)
        @head = head
        @pos = 0
        @io = io
      end

      def readpartial(count)
        if @pos < @head.bytesize
          part = @head.byteslice(@pos, count) || "".b
          @pos += part.bytesize
          return part
        end
        @io.readpartial(count)
      end
    end

    module WritingCommands
      private

      def delete(args)
        rest, opts = parse_for("delete", args)
        options = { yes: opts["--yes"] }
        ids = rest[1..].map { |v| Args.integer(v, "message id") }
        with_client do |client|
          chat = client.get_entity(rest[0])
          found = client.get_messages(chat, ids).compact
          fail!("None of those messages exist.") if found.empty?
          unless opts["--json"]
            found.each do |message|
              text = message.raw_text.to_s
              preview = (text.empty? ? "<media>" : text).tr("\n", " ")[0, 80]
              @out.puts "#{message.id}\t#{name_of(message.sender)}\t#{preview}"
            end
          end
          unless options[:yes]
            fail!("Refusing to delete without a terminal to confirm in; pass --yes to skip the prompt.") unless tty?
            answer = ask("Delete these #{found.size} messages for everyone? Type yes: ")
            fail!("Nothing deleted.") unless answer == "yes"
          end
          deleted_ids = found.map(&:id)
          client.delete_messages(chat, deleted_ids, revoke: true)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "deleted" => deleted_ids, "count" => deleted_ids.size)
          else
            @out.puts "Deleted #{found.size} messages."
          end
        end
      end

      def send_command(args)
        rest, opts = parse_for("send", args)
        topic = opts["--topic"] && Args.integer(opts["--topic"], "--topic")
        schedule = opts["--at"] && Args.parse_time(opts["--at"], "--at")
        files = opts["--file"] || []
        inputs = files.map do |path|
          if path == "-"
            @input
          else
            fail!("no such file: #{path}") unless File.file?(path)
            path
          end
        end
        parse_mode = Args.parse_mode(opts["--parse-mode"])
        voice_note = opts["--voice"] ? true : false
        video_note = opts["--video-note"] ? true : false
        # Files go as documents unless --media, as tg send always did: scripts rely on the file arriving intact.
        force_document = !(opts["--media"] || voice_note || video_note)
        with_client do |client|
          chat = client.get_entity(rest[0])
          sent = deliver(client, chat, rest[1], inputs, topic: topic, schedule: schedule, parse_mode: parse_mode,
                                                        album: opts["--album"] ? true : false, voice_note: voice_note,
                                                        video_note: video_note, force_document: force_document,
                                                        progress: inputs.any?)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "ids" => sent.map { |m| m&.id },
                                    "messages" => sent.compact.map { |m| message_summary(m) })
          else
            @out.puts "Sent message #{sent.map { |m| m&.id }.join(', ')}."
          end
        end
      end

      # Sends one message per JSON line of FILE (or stdin) over a single connection:
      #   {"chat": "@channel", "text": "...", "files": ["a.jpg"], "media": true, "parse_mode": "html"}
      # chat is a string (numeric ids too); files, media and parse_mode are optional. A line that
      # cannot be sent is reported and the batch goes on; the exit status is 1 if any line failed.
      def send_batch(args)
        rest, opts = parse_for("send-batch", args)
        default_mode = Args.parse_mode(opts["--parse-mode"])
        pause = opts["--pause"] ? Args.seconds(opts["--pause"], "--pause") : 1.0
        lines = batch_lines(rest[0])
        json = opts["--json"] ? true : false
        failed = 0
        attempted = 0
        with_client do |client|
          chats = {}
          lines.each_with_index do |line, index|
            next if line.strip.empty?

            sleep(pause) if attempted.positive? && pause.positive?
            attempted += 1
            ids, error = batch_send_line(client, chats, line, default_mode)
            failed += 1 if error
            report_batch_line(index + 1, ids, error, json)
          end
        end
        fail!("#{failed} of #{attempted} messages failed") if failed.positive?
      end

      def batch_lines(path)
        if path.nil? || path == "-"
          lines = []
          while (line = @input.gets)
            lines << line
          end
          return lines
        end
        fail!("no such file: #{path}") unless File.file?(path)
        File.read(path, encoding: "UTF-8").lines
      end

      # [ids, nil] once the line is sent, or [nil, error message].
      def batch_send_line(client, chats, line, default_mode)
        spec = JSON.parse(line)
        return [nil, "each line must be a JSON object"] unless spec.is_a?(Hash)

        chat_name = spec["chat"]
        return [nil, "\"chat\" must be a non-empty string"] unless chat_name.is_a?(String) && !chat_name.empty?

        text = spec["text"] || ""
        return [nil, "\"text\" must be a string"] unless text.is_a?(String)

        files = spec["files"] || []
        return [nil, "\"files\" must be a list of paths"] unless files.is_a?(Array) && files.all? { |f| f.is_a?(String) }

        missing = files.find { |f| !File.file?(f) }
        return [nil, "no such file: #{missing}"] if missing
        return [nil, "nothing to send: no text and no files"] if text.empty? && files.empty?

        mode = default_mode
        if spec.key?("parse_mode")
          return [nil, "\"parse_mode\" must be a string"] unless spec["parse_mode"].is_a?(String)

          mode = Args.parse_mode(spec["parse_mode"])
        end
        chats[chat_name] ||= client.get_entity(chat_name)
        sent = deliver(client, chats[chat_name], text, files, parse_mode: mode, force_document: spec["media"] != true)
        [sent.map { |m| m&.id }, nil]
      rescue JSON::ParserError => e
        [nil, "not JSON: #{e.message.lines.first.to_s.strip}"]
      rescue UsageError => e
        [nil, e.message]
      rescue RPCError => e
        [nil, "Telegram refused: #{e.message}"]
      rescue Error => e
        raise if e.is_a?(TransportError) # the connection is gone: the rest of the batch cannot go either

        [nil, e.message]
      rescue ArgumentError => e
        [nil, e.message]
      end

      def report_batch_line(number, ids, error, json)
        if json
          result = error ? { "line" => number, "ok" => false, "error" => error } : { "line" => number, "ok" => true, "ids" => ids }
          @out.puts JSON.generate(result)
        elsif error
          @out.puts "line #{number}: failed: #{error}"
        else
          @out.puts "line #{number}: sent message #{ids.join(', ')}"
        end
        @out.flush
      end

      # Sends text to chat, or inputs (paths or an IO) with text as their caption: answers the sent
      # messages, several for an album. progress shows the upload on a terminal's stderr.
      def deliver(client, chat, text, inputs, topic: nil, schedule: nil, parse_mode: "markdown", album: false,
                  voice_note: false, video_note: false, force_document: true, progress: false)
        return [client.send_message(chat, text, reply_to: topic, schedule: schedule, parse_mode: parse_mode)] if inputs.empty?

        show_progress = progress && @err.respond_to?(:tty?) && @err.tty?
        err = @err
        cb = if show_progress
               lambda do |done, total|
                 err.print(total ? "\rUploading #{done}/#{total} bytes" : "\rUploading #{done} bytes")
                 err.flush
               end
             end
        prepared = inputs.map { |item| item.is_a?(String) || Client.io_left(item) ? item : upload_pipe(client, item, cb) }
        payload = (album || prepared.size > 1) ? prepared : prepared[0]
        sent = client.send_file(chat, payload, caption: text, reply_to: topic, schedule: schedule,
                                               parse_mode: parse_mode, voice_note: voice_note, video_note: video_note,
                                               force_document: force_document, progress_callback: cb)
        @err.puts if show_progress
        sent.is_a?(Array) ? sent : [sent]
      end

      # Uploads a pipe of unknown size. Up to Client::BIG_FILE bytes are read first: a pipe that ends
      # there goes up as a small file of that size, as files under 10 MB must (saveFilePart); a longer
      # one is streamed through saveBigFilePart, so it never sits in memory or on disk whole.
      def upload_pipe(client, io, cb)
        head = +"".b
        ended = false
        while head.bytesize < Client::BIG_FILE
          begin
            head << io.readpartial(Client::BIG_FILE - head.bytesize)
          rescue EOFError
            ended = true
            break
          end
        end
        input = PipeInput.new(head, io)
        return client.upload_file(input, file_size: head.bytesize, progress_callback: cb) if ended

        client.upload_file(input, streamed: true, progress_callback: cb)
      end

      def reply_command(args)
        rest, opts = parse_for("reply", args)
        id = Args.positive_int(rest[1], "message id")
        parse_mode = Args.parse_mode(opts["--parse-mode"])
        with_client do |client|
          chat = client.get_entity(rest[0])
          sent = client.send_message(chat, rest[2..].join(" "), reply_to: id, parse_mode: parse_mode)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "id" => sent&.id, "message" => sent && message_summary(sent))
          else
            @out.puts "Sent message #{sent&.id}."
          end
        end
      end

      def pin_command(args)
        rest, opts = parse_for("pin", args)
        id = Args.positive_int(rest[1], "message id")
        with_client do |client|
          chat = client.get_entity(rest[0])
          client.pin_message(chat, id, notify: opts["--notify"] ? true : false,
                                       pm_oneside: opts["--pm-oneside"] ? true : false)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "id" => id)
          else
            @out.puts "Pinned message #{id}."
          end
        end
      end

      def unpin_command(args)
        rest, opts = parse_for("unpin", args)
        id = rest[1] ? Args.positive_int(rest[1], "message id") : nil
        with_client do |client|
          chat = client.get_entity(rest[0])
          client.unpin_message(chat, id, notify: opts["--notify"] ? true : false)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "id" => id)
          else
            @out.puts id ? "Unpinned message #{id}." : "Unpinned all messages."
          end
        end
      end

      def mark_read_command(args)
        rest, opts = parse_for("mark-read", args)
        max_id = rest[1] ? Args.integer(rest[1], "max id") : 0
        with_client do |client|
          chat = client.get_entity(rest[0])
          client.send_read_acknowledge(chat, max_id: max_id,
                                             clear_mentions: opts["--clear-mentions"] ? true : false,
                                             clear_reactions: opts["--clear-reactions"] ? true : false)
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "max_id" => max_id)
          else
            @out.puts "Marked read."
          end
        end
      end

      def react_command(args)
        rest, opts = parse_for("react", args)
        id = Args.positive_int(rest[1], "message id")
        emoji = rest[2]
        reaction = emoji && !emoji.empty? ? [TL.make("reactionEmoji", "emoticon" => emoji)] : []
        with_client do |client|
          peer = client.get_input_entity(rest[0])
          client.call(TL.make("messages.sendReaction", "peer" => peer, "msg_id" => id,
                                                       "big" => opts["--big"] ? true : nil,
                                                       "reaction" => reaction))
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "id" => id, "reaction" => emoji)
          else
            @out.puts emoji ? "Reacted with #{emoji}." : "Cleared reaction."
          end
        end
      end

      def draft_command(args)
        rest, opts = parse_for("draft", args)
        raise UsageError, "--clear and --send cannot go together" if opts["--clear"] && opts["--send"]

        reply_to = opts["--reply-to"] ? Args.positive_int(opts["--reply-to"], "--reply-to") : :keep
        with_client do |client|
          if rest.empty?
            drafts = client.get_drafts
            if opts["--json"]
              @out.puts JSON.pretty_generate(drafts.map { |d| draft_summary(d) })
            else
              drafts.each { |d| @out.puts "#{d.entity && Client.peer_id(d.entity)}\t#{d.raw_text.tr("\n", ' ')}" }
            end
            return
          end

          chat = client.get_entity(rest[0])
          d = client.get_drafts(chat)
          if opts["--clear"]
            d.delete
            if opts["--json"]
              @out.puts JSON.generate("ok" => true, "cleared" => true)
            else
              @out.puts "Draft cleared."
            end
          elsif opts["--send"]
            fail!("No draft to send.") if d.empty?
            sent = d.send_draft
            if opts["--json"]
              @out.puts JSON.generate("ok" => true, "id" => sent&.id, "message" => sent && message_summary(sent))
            else
              @out.puts "Sent draft as message #{sent&.id}."
            end
          elsif rest.size >= 2
            text = rest[1..].join(" ")
            d.set_message(text, reply_to: reply_to)
            if opts["--json"]
              @out.puts JSON.generate(draft_summary(d).merge("ok" => true))
            else
              @out.puts "Draft saved."
            end
          elsif opts["--json"]
            @out.puts JSON.pretty_generate(draft_summary(d))
          else
            @out.puts d.raw_text
          end
        end
      end

      def draft_summary(d)
        { "chat_id" => d.entity && Client.peer_id(d.entity), "text" => d.raw_text,
          "reply_to_msg_id" => d.reply_to_msg_id, "date" => d.date && CLI.iso_date(d.date) }
      end

      def typing_command(args)
        rest, opts = parse_for("typing", args)
        kind = opts["--action"] || "typing"
        seconds = opts["--seconds"] ? Args.integer(opts["--seconds"], "--seconds") : 0
        raise UsageError, "--seconds must be >= 0" if seconds.negative?

        action_obj = begin
                       ChatAction.named(kind)
                     rescue ArgumentError => e
                       raise UsageError, e.message
                     end
        with_client do |client|
          chat = client.get_entity(rest[0])
          if action_obj.is?("sendMessageCancelAction") || seconds.zero?
            client.call(TL.make("messages.setTyping", "peer" => client.get_input_entity(chat), "action" => action_obj))
          else
            client.action(chat, action_obj) { sleep(seconds) }
          end
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "action" => kind)
          else
            @out.puts "Sent action #{kind}."
          end
        end
      end

      def edit(args)
        rest, opts = parse_for("edit", args)
        id = Args.positive_int(rest[1], "message id")
        replace_old = opts["--replace"]
        replace_new = opts["--with"]
        entities_json = opts["--entities"]
        keep_formatting = opts["--keep-formatting"] ? true : false
        replace_all = opts["--all"] ? true : false
        link_preview = !opts["--no-preview"]

        if replace_old
          usage_error("edit", "--replace cannot be empty") if replace_old.empty?
          usage_error("edit", "--replace requires --with") if replace_new.nil?
          usage_error("edit", "cannot pass TEXT with --replace") if rest.size > 2
          usage_error("edit", "--replace cannot be used with --entities") if entities_json
        else
          usage_error("edit", "--with requires --replace") unless replace_new.nil?
          usage_error("edit", "--all requires --replace") if replace_all
          usage_error("edit", "missing TEXT") if rest.size < 3
        end
        if entities_json
          usage_error("edit", "--entities cannot be used with --parse-mode") if opts["--parse-mode"]
          usage_error("edit", "--entities cannot be used with --keep-formatting") if keep_formatting
          RichText.parse_entities_json(entities_json)
        end
        parse_mode = Args.parse_mode(opts["--parse-mode"])

        with_client do |client|
          chat = client.get_entity(rest[0])
          edited = if entities_json
                     entities = RichText.coerce_entities(entities_json, client)
                     client.edit_message(chat, id, rest[2], formatting_entities: entities, link_preview: link_preview)
                   elsif replace_old
                     edit_replace(client, chat, id, replace_old, replace_new, parse_mode, replace_all, link_preview)
                   elsif keep_formatting
                     edit_keep_formatting(client, chat, id, rest[2], parse_mode, link_preview)
                   else
                     client.edit_message(chat, id, rest[2], parse_mode: parse_mode, link_preview: link_preview)
                   end
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "id" => edited ? edited.id : id,
                                    "message" => edited && message_summary(edited))
          else
            @out.puts "Edited message #{edited ? edited.id : id}."
          end
        end
      end

      def fetch_message_for_edit(client, chat, id)
        existing = client.get_messages(chat, [id])[0]
        fail!("Message #{id} not found.") unless existing
        fail!("Message #{id} cannot be edited.") if existing.service?
        existing
      end

      def edit_replace(client, chat, id, needle, replacement, parse_mode, replace_all, link_preview)
        existing = fetch_message_for_edit(client, chat, id)
        rep_text, rep_entities = if replacement.strip.empty?
                                   [replacement, []]
                                 else
                                   client.parse_message_text(replacement, parse_mode)
                                 end
        new_text, new_entities = begin
                                   RichText.replace(existing.raw_text || "", existing.entities, needle,
                                                    rep_text || "", rep_entities, all: replace_all)
                                 rescue ArgumentError => e
                                   fail!(e.message)
                                 end
        new_entities = RichText.resolve_mention_entities(new_entities, client)
        client.edit_message(chat, id, new_text, formatting_entities: new_entities, link_preview: link_preview)
      end

      def edit_keep_formatting(client, chat, id, text, parse_mode, link_preview)
        existing = fetch_message_for_edit(client, chat, id)
        parsed_text, parsed_entities = client.parse_message_text(text, parse_mode)
        merged = RichText.preserve_entities(existing.raw_text || "", existing.entities,
                                            parsed_text || "", parsed_entities)
        merged = RichText.resolve_mention_entities(merged, client)
        client.edit_message(chat, id, parsed_text, formatting_entities: merged, link_preview: link_preview)
      end

      def forward(args)
        rest, opts = parse_for("forward", args)
        options = { from: opts["--from"] || "me", delete_source: opts["--delete-source"] }
        ids = message_ids(rest[1..])
        with_client do |client|
          source = client.get_entity(options[:from])
          target = client.get_entity(rest[0])
          sent = client.forward_messages(target, ids, source, drop_author: true)
          if options[:delete_source]
            client.delete_messages(source, ids)
          end
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "ids" => sent.map { |m| m&.id },
                                    "deleted_source" => options[:delete_source] ? ids : [])
          else
            @out.puts "Forwarded as message #{sent.map { |m| m&.id }.join(', ')}."
            @out.puts "Deleted #{ids.size} source messages." if options[:delete_source]
          end
        end
      end
    end
  end
end
