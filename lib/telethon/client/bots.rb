# frozen_string_literal: true

module Telethon
  class Client
    # Telethon's client.inline_query: queries a bot inline (messages.getInlineBotResults) and
    # answers an InlineResults list of InlineResult objects.
    def inline_query(bot, query, entity: nil, offset: nil, geo_point: nil)
      bot_user = Client.input_user(get_input_entity(bot))
      peer = entity ? get_input_entity(entity) : TL.make("inputPeerEmpty")
      result = call(TL.make("messages.getInlineBotResults",
                            "bot" => bot_user, "peer" => peer, "query" => query,
                            "offset" => offset || "", "geo_point" => geo_point))
      InlineResults.new(self, result, entity: entity ? peer : nil)
    end

    # Sends a chosen inline bot result (messages.sendInlineBotResult), called by InlineResult#click.
    def send_inline_bot_result(peer, query_id, result_id, reply_to: nil, silent: false,
                               clear_draft: false, hide_via: false, background: nil)
      fields = { "peer" => peer, "query_id" => query_id, "id" => result_id, "random_id" => random_id,
                 "silent" => silent ? true : false, "background" => background,
                 "clear_draft" => clear_draft ? true : false, "hide_via" => hide_via ? true : false }
      fields["reply_to"] = TL.make("inputReplyToMessage", "reply_to_msg_id" => reply_to) if reply_to
      req = TL.make("messages.sendInlineBotResult", fields)
      response_message(req, call(req), peer)
    end
  end
end
