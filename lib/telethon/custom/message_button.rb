# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/messagebutton.py: one button on a received Message, able to inspect its text,
  # data, url, or inline_query and emulate clicking it.
  class MessageButton
    attr_reader :button, :client

    def initialize(client, original, chat, bot, msg_id)
      @client = client
      @button = original
      @chat = chat
      @bot = bot
      @msg_id = msg_id
    end

    def text
      @button["text"]
    end

    def data
      type = @button["type"]
      type && type.is?("inlineButtonTypeCallback") ? type["data"] : nil
    end

    def inline_query
      type = @button["type"]
      type && type.is?("inlineButtonTypeSwitchInline") ? type["query"] : nil
    end

    def url
      type = @button["type"]
      type && type.is?("inlineButtonTypeUrl") ? type["url"] : nil
    end

    def click(share_phone: nil, share_geo: nil, password: nil, open_url: nil)
      _ = open_url
      type = @button["type"]
      return nil unless type

      case type.name
      when "buttonTypeDefault"
        @client.send_message(@chat, @button["text"], parse_mode: nil)
      when "inlineButtonTypeCallback"
        srp = password.nil? ? nil : @client.compute_password_check(password)
        req = TL.make("messages.getBotCallbackAnswer",
                      "peer" => @chat, "msg_id" => @msg_id, "data" => type["data"], "password" => srp)
        begin
          @client.call(req)
        rescue RPCError => e
          return nil if e.name == "BOT_RESPONSE_TIMEOUT"

          raise
        end
      when "inlineButtonTypeSwitchInline"
        @client.call(TL.make("messages.startBot",
                             "bot" => @bot, "peer" => @chat,
                             "random_id" => Crypto.random_bytes(8).unpack1("q>"),
                             "start_param" => type["query"]))
      when "inlineButtonTypeUrl"
        type["url"]
      when "inlineButtonTypeGame"
        req = TL.make("messages.getBotCallbackAnswer", "peer" => @chat, "msg_id" => @msg_id, "game" => true)
        begin
          @client.call(req)
        rescue RPCError => e
          return nil if e.name == "BOT_RESPONSE_TIMEOUT"

          raise
        end
      when "buttonTypeRequestPhone"
        raise ArgumentError, "cannot click on phone buttons unless share_phone=true" unless share_phone

        media = if share_phone == true || share_phone.is_a?(String)
                  me = @client.get_me
                  TL.make("inputMediaContact",
                          "phone_number" => share_phone == true ? (me["phone"] || "") : share_phone,
                          "first_name" => me["first_name"] || "",
                          "last_name" => me["last_name"] || "",
                          "vcard" => "")
                else
                  share_phone
                end
        @client.send_file(@chat, media)
      when "buttonTypeRequestGeoLocation"
        raise ArgumentError, "cannot click on geo buttons unless share_geo=[longitude, latitude]" unless share_geo

        media = if share_geo.is_a?(Array)
                  TL.make("inputMediaGeoPoint",
                          "geo_point" => TL.make("inputGeoPoint", "lat" => share_geo[1], "long" => share_geo[0]))
                else
                  share_geo
                end
        @client.send_file(@chat, media)
      end
    end
  end
end
