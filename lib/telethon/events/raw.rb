# frozen_string_literal: true

module Telethon
  module Events
    # Telethon's events.Raw: every update as it came (a TL::Object such as updateUserStatus), or only
    # those whose constructor names are in types.
    class Raw < Builder
      attr_reader :types

      def initialize(types: nil, func: nil)
        super(func: func)
        @types = types.nil? ? nil : (types.is_a?(Array) ? types : [types])
      end

      def kind
        "Raw"
      end

      def resolve(_client)
        @resolved = true
      end

      def build(update, _self_id)
        update
      end

      def filter(update)
        return false unless @types.nil? || @types.include?(update.name)
        return true unless @func

        @func.call(update) ? true : false
      end
    end
  end
end
