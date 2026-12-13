# frozen_string_literal: true

module Telethon
  # Telethon's tl/custom/button.py: factory methods for inline and reply-keyboard buttons, and
  # Client#build_reply_markup to turn rows of them into ReplyInlineMarkup or ReplyKeyboardMarkup.
  class Button
    REPLY_MARKUPS = %w[replyKeyboardHide replyKeyboardForceReply replyKeyboardMarkup replyInlineMarkup].freeze
    STYLES = %w[primary danger success].freeze

    attr_reader :button, :resize, :single_use, :selective, :persistent, :placeholder

    def initialize(button, resize: nil, single_use: nil, selective: nil, persistent: nil, placeholder: nil)
      @button = button
      @resize = resize
      @single_use = single_use
      @selective = selective
      @persistent = persistent
      @placeholder = placeholder
    end

    def self.style_of(style = nil, icon = nil)
      fields = { "icon" => icon }
      unless style.nil?
        key = style.is_a?(String) ? style.downcase : nil
        unless key && STYLES.include?(key)
          raise ArgumentError, "Invalid style #{style.inspect}; must be 'primary', 'danger', 'success', or nil"
        end

        fields["bg_#{key}"] = true
      end
      TL.make("keyboardButtonStyle", fields)
    end

    def self.inline?(button)
      button.is_a?(TL::Object) && button.is?("keyboardInlineButton")
    end

    def self.inline(text, data = nil, style: nil, icon: nil)
      bytes = if data.nil? || (data.respond_to?(:empty?) && data.empty?)
                text.to_s.b
              else
                data.to_s.b
              end
      raise ArgumentError, "Too many bytes for the data" if bytes.bytesize > 64

      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => TL.make("inlineButtonTypeCallback", "data" => bytes),
              "style" => style_of(style, icon))
    end

    def self.resolve_input_user(user, label = "user")
      return user if user.is_a?(TL::Object) && user.name.start_with?("inputUser")
      if user.is_a?(TL::Object) && user.is?("user")
        return user["self"] ? TL.make("inputUserSelf") : TL.make("inputUser", "user_id" => user["id"], "access_hash" => user["access_hash"])
      end
      return Client.input_user(user) if user.is_a?(TL::Object)

      raise ArgumentError, "#{label} must be an input user or peer"
    end

    def self.switch_inline(text, query = "", same_peer: false, style: nil, icon: nil, peer_types: nil)
      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => TL.make("inlineButtonTypeSwitchInline", "query" => query,
                                                                "same_peer" => same_peer ? true : false,
                                                                "peer_types" => peer_types),
              "style" => style_of(style, icon))
    end

    def self.url(text, url = nil, style: nil, icon: nil)
      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => TL.make("inlineButtonTypeUrl", "url" => url || text),
              "style" => style_of(style, icon))
    end

    def self.auth(text, url = nil, style: nil, icon: nil, bot: nil, write_access: false, fwd_text: nil)
      input_bot = bot.nil? ? TL.make("inputUserSelf") : resolve_input_user(bot, "bot")
      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => TL.make("inputInlineButtonTypeUrlAuth",
                                "url" => url || text, "bot" => input_bot,
                                "request_write_access" => write_access ? true : false,
                                "fwd_text" => fwd_text),
              "style" => style_of(style, icon))
    end

    def self.copy(text, copy_text = nil, style: nil, icon: nil)
      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => TL.make("inlineButtonTypeCopy", "copy_text" => copy_text || text),
              "style" => style_of(style, icon))
    end

    def self.user_profile(text, user, style: nil, icon: nil)
      button_type = if user.is_a?(Integer)
                      TL.make("inlineButtonTypeUserProfile", "user_id" => user)
                    else
                      TL.make("inputInlineButtonTypeUserProfile", "user_id" => resolve_input_user(user, "user"))
                    end
      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => button_type,
              "style" => style_of(style, icon))
    end

    def self.web_view(text, url = nil, style: nil, icon: nil)
      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => TL.make("inlineButtonTypeWebView", "url" => url || text),
              "style" => style_of(style, icon))
    end

    def self.buy(text, style: nil, icon: nil)
      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => TL.make("inlineButtonTypeBuy"),
              "style" => style_of(style, icon))
    end

    def self.game(text, style: nil, icon: nil)
      TL.make("keyboardInlineButton",
              "text" => text,
              "type" => TL.make("inlineButtonTypeGame"),
              "style" => style_of(style, icon))
    end

    def self.text(text, resize: nil, single_use: nil, selective: nil, persistent: nil, placeholder: nil,
                  style: nil, icon: nil)
      new(TL.make("keyboardButton", "text" => text, "type" => TL.make("buttonTypeDefault"),
                                    "style" => style_of(style, icon)),
          resize: resize, single_use: single_use, selective: selective,
          persistent: persistent, placeholder: placeholder)
    end

    def self.request_location(text, style: nil, icon: nil, resize: nil, single_use: nil, selective: nil,
                              persistent: nil, placeholder: nil)
      new(TL.make("keyboardButton", "text" => text, "type" => TL.make("buttonTypeRequestGeoLocation"),
                                    "style" => style_of(style, icon)),
          resize: resize, single_use: single_use, selective: selective,
          persistent: persistent, placeholder: placeholder)
    end

    def self.request_peer(text, peer_type, button_id, max_quantity = 1, style: nil, icon: nil,
                          name_requested: nil, username_requested: nil, photo_requested: nil,
                          resize: nil, single_use: nil, selective: nil, persistent: nil, placeholder: nil)
      new(TL.make("keyboardButton",
                  "text" => text,
                  "type" => TL.make("inputButtonTypeRequestPeer",
                                    "button_id" => button_id,
                                    "peer_type" => peer_type,
                                    "max_quantity" => max_quantity,
                                    "name_requested" => name_requested,
                                    "username_requested" => username_requested,
                                    "photo_requested" => photo_requested),
                  "style" => style_of(style, icon)),
          resize: resize, single_use: single_use, selective: selective,
          persistent: persistent, placeholder: placeholder)
    end

    def self.request_phone(text, style: nil, icon: nil, resize: nil, single_use: nil, selective: nil,
                           persistent: nil, placeholder: nil)
      new(TL.make("keyboardButton", "text" => text, "type" => TL.make("buttonTypeRequestPhone"),
                                    "style" => style_of(style, icon)),
          resize: resize, single_use: single_use, selective: selective,
          persistent: persistent, placeholder: placeholder)
    end

    def self.request_poll(text, style: nil, icon: nil, force_quiz: false, resize: nil, single_use: nil,
                          selective: nil, persistent: nil, placeholder: nil)
      new(TL.make("keyboardButton", "text" => text,
                                    "type" => TL.make("buttonTypeRequestPoll", "quiz" => force_quiz ? true : false),
                                    "style" => style_of(style, icon)),
          resize: resize, single_use: single_use, selective: selective,
          persistent: persistent, placeholder: placeholder)
    end

    def self.simple_web_view(text, url = nil, style: nil, icon: nil, resize: nil, single_use: nil,
                             selective: nil, persistent: nil, placeholder: nil)
      new(TL.make("keyboardButton", "text" => text,
                                    "type" => TL.make("buttonTypeSimpleWebView", "url" => url || text),
                                    "style" => style_of(style, icon)),
          resize: resize, single_use: single_use, selective: selective,
          persistent: persistent, placeholder: placeholder)
    end

    def self.clear(selective: nil)
      TL.make("replyKeyboardHide", "selective" => selective)
    end

    def self.force_reply(single_use: nil, selective: nil, placeholder: nil)
      TL.make("replyKeyboardForceReply", "single_use" => single_use, "selective" => selective,
                                         "placeholder" => placeholder)
    end
  end

  class Client
    # Telethon's build_reply_markup: turns a Button, row, or grid of buttons into a ReplyMarkup.
    def self.build_reply_markup(buttons)
      return nil if buttons.nil?
      return buttons if buttons.is_a?(TL::Object) && Button::REPLY_MARKUPS.include?(buttons.name)

      grid = if !buttons.is_a?(Array)
               [[buttons]]
             elsif buttons.empty? || !buttons[0].is_a?(Array)
               [buttons]
             else
               buttons
             end

      is_inline = false
      is_normal = false
      resize = nil
      single_use = nil
      selective = nil
      persistent = nil
      placeholder = nil

      rows = []
      grid.each do |row|
        current = []
        row.each do |btn|
          if btn.is_a?(Button)
            resize = btn.resize unless btn.resize.nil?
            single_use = btn.single_use unless btn.single_use.nil?
            selective = btn.selective unless btn.selective.nil?
            persistent = btn.persistent unless btn.persistent.nil?
            placeholder = btn.placeholder unless btn.placeholder.nil?
            btn = btn.button
          elsif defined?(MessageButton) && btn.is_a?(MessageButton)
            btn = btn.button
          end

          inline = Button.inline?(btn)
          is_inline ||= inline
          is_normal ||= !inline

          if btn.is_a?(TL::Object) && (btn.is?("keyboardButton") || btn.is?("keyboardInlineButton"))
            current << btn
          end
        end

        next if current.empty?

        rows << if is_inline
                  TL.make("keyboardInlineButtonRow", "buttons" => current)
                else
                  TL.make("keyboardButtonRow", "buttons" => current)
                end
      end

      raise ArgumentError, "You cannot mix inline with normal buttons" if is_inline && is_normal

      return TL.make("replyInlineMarkup", "rows" => rows) if is_inline

      TL.make("replyKeyboardMarkup", "rows" => rows, "resize" => resize, "single_use" => single_use,
                                     "selective" => selective, "persistent" => persistent,
                                     "placeholder" => placeholder)
    end

    def build_reply_markup(buttons)
      Client.build_reply_markup(buttons)
    end
  end
end
