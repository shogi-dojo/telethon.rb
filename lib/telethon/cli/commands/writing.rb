# frozen_string_literal: true

module Telethon
  module CLI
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
        options = { topic: opts["--topic"] && Args.integer(opts["--topic"], "--topic") }
        files = opts["--file"] || []
        files.each { |path| fail!("no such file: #{path}") unless File.file?(path) }
        with_client do |client|
          chat = client.get_entity(rest[0])
          if files.empty?
            sent = client.send_message(chat, rest[1], reply_to: options[:topic])
            if opts["--json"]
              @out.puts JSON.generate("ok" => true, "ids" => [sent&.id],
                                      "messages" => sent ? [message_summary(sent)] : [])
            else
              @out.puts "Sent message #{sent&.id}."
            end
          else
            # One file goes as one message, several as albums, as Telethon sends a file and a list.
            sent = client.send_file(chat, files.size == 1 ? files[0] : files, caption: rest[1],
                                          reply_to: options[:topic], force_document: true)
            sent = [sent] unless sent.is_a?(Array)
            if opts["--json"]
              @out.puts JSON.generate("ok" => true, "ids" => sent.map { |m| m&.id },
                                      "messages" => sent.compact.map { |m| message_summary(m) })
            else
              @out.puts "Sent message #{sent.map { |m| m&.id }.join(', ')}."
            end
          end
        end
      end

      def edit(args)
        rest, opts = parse_for("edit", args)
        id = Args.positive_int(rest[1], "message id")
        with_client do |client|
          edited = client.edit_message(client.get_entity(rest[0]), id, rest[2])
          if opts["--json"]
            @out.puts JSON.generate("ok" => true, "id" => edited ? edited.id : id,
                                    "message" => edited && message_summary(edited))
          else
            @out.puts "Edited message #{edited ? edited.id : id}."
          end
        end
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
