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
          found.each do |message|
            text = message.raw_text.to_s
            preview = (text.empty? ? "<media>" : text).tr("\n", " ")[0, 80]
            @out.puts "#{message.id}\t#{name_of(message.sender)}\t#{preview}"
          end
          unless options[:yes]
            fail!("Refusing to delete without a terminal to confirm in; pass --yes to skip the prompt.") unless tty?
            answer = ask("Delete these #{found.size} messages for everyone? Type yes: ")
            fail!("Nothing deleted.") unless answer == "yes"
          end
          client.delete_messages(chat, found.map(&:id), revoke: true)
          @out.puts "Deleted #{found.size} messages."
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
            @out.puts "Sent message #{client.send_message(chat, rest[1], reply_to: options[:topic])&.id}."
          else
            # One file goes as one message, several as albums, as Telethon sends a file and a list.
            sent = client.send_file(chat, files.size == 1 ? files[0] : files, caption: rest[1],
                                          reply_to: options[:topic], force_document: true)
            sent = [sent] unless sent.is_a?(Array)
            @out.puts "Sent message #{sent.map { |m| m&.id }.join(', ')}."
          end
        end
      end

      def edit(args)
        rest, = parse_for("edit", args)
        id = Args.positive_int(rest[1], "message id")
        with_client do |client|
          edited = client.edit_message(client.get_entity(rest[0]), id, rest[2])
          @out.puts "Edited message #{edited ? edited.id : id}."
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
          @out.puts "Forwarded as message #{sent.map { |m| m&.id }.join(', ')}."
          if options[:delete_source]
            client.delete_messages(source, ids)
            @out.puts "Deleted #{ids.size} source messages."
          end
        end
      end
    end
  end
end
