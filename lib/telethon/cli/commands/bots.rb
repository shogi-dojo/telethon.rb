# frozen_string_literal: true

module Telethon
  module CLI
    module BotsCommands
      private

      def inline_command(args)
        rest, opts = parse_for("inline", args)
        bot_ref = rest[0]
        query = rest[1..].join(" ")
        pick = opts["--pick"] && Args.integer(opts["--pick"], "--pick")
        raise UsageError, "--pick must be >= 0" if pick && pick.negative?

        with_client do |client|
          target = opts["--to"] ? client.get_entity(opts["--to"]) : nil
          results = client.inline_query(bot_ref, query, entity: target)
          if pick
            chosen = results[pick]
            fail!("No inline result at index #{pick} (#{results.size} available).") unless chosen
            dest = target || client.get_entity("me")
            sent = chosen.click(dest)
            if opts["--json"]
              @out.puts JSON.generate("id" => sent&.id, "query_id" => results.query_id, "result_id" => chosen.result["id"])
            else
              @out.puts "Sent message #{sent&.id}."
            end
          elsif opts["--json"]
            items = []
            results.each_with_index do |r, i|
              items << { "index" => i, "id" => r.result["id"], "type" => r.type,
                         "title" => r.title, "description" => r.description, "url" => r.url }
            end
            @out.puts JSON.pretty_generate(items)
          else
            results.each_with_index do |r, i|
              @out.puts "#{i}\t#{r.type}\t#{r.title}\t#{r.description}".rstrip
            end
          end
        end
      end

      def click_command(args)
        rest, opts = parse_for("click", args)
        msg_id = Args.positive_int(rest[1], "message id")
        button_spec = rest[2..].join(" ")
        with_client do |client|
          chat = client.get_entity(rest[0])
          msg = client.get_messages(chat, ids: msg_id)
          fail!("Message #{msg_id} not found.") unless msg
          fail!("Message #{msg_id} has no buttons.") if msg.button_count.zero?

          begin
            result = if button_spec.match?(/\A\d+\z/)
                       msg.click(button_spec.to_i)
                     else
                       buttons = msg.get_buttons || []
                       found = buttons.flatten.any? { |b| b.text == button_spec }
                       fail!("No button with text #{button_spec.inspect}.") unless found
                       msg.click(text: button_spec)
                     end
          rescue IndexError => e
            fail!(e.message)
          end

          if opts["--json"]
            payload = if result.is_a?(TL::Object)
                        { "ok" => true, "message" => result["message"], "url" => result["url"],
                          "alert" => result["alert"] ? true : false }
                      elsif result.is_a?(Message)
                        { "ok" => true, "sent_id" => result.id }
                      elsif result.is_a?(String)
                        { "ok" => true, "url" => result }
                      else
                        { "ok" => true }
                      end
            @out.puts JSON.generate(payload)
          elsif result.is_a?(TL::Object)
            @out.puts result["message"] || result["url"] || "Clicked."
          elsif result.is_a?(Message)
            @out.puts "Sent message #{result.id}."
          elsif result.is_a?(String)
            @out.puts result
          else
            @out.puts "Clicked."
          end
        end
      end
    end
  end
end
