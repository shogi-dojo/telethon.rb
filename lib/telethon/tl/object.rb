# frozen_string_literal: true

module Telethon
  module TL
    # One TL value: a constructor or function name from the schema (e.g. "message",
    # "messages.getHistory") and its fields by their schema names. Absent optional fields are nil; flag
    # fields of type `true` are true or false. Telethon generates a class per constructor; this port
    # keeps them as data, which is what lets a Spinel build compile the whole schema (DEVELOPING.md).
    class Object
      attr_reader :name, :fields
      # What get_participants puts on each user it answers, as Telethon sets user.participant: the
      # channelParticipant* or chatParticipant* entry, or nil. Not part of the TL value.
      attr_accessor :participant

      def initialize(name, fields = {})
        @name = name
        @fields = fields
        @participant = nil
      end

      def [](key)
        @fields[key]
      end

      def []=(key, value)
        @fields[key] = value
      end

      def key?(key)
        @fields.key?(key)
      end

      def is?(name)
        @name == name
      end

      def ==(other)
        other.is_a?(Object) && other.name == name && other.fields == fields
      end

      def to_s
        inspect
      end

      def inspect
        parts = @fields.map { |k, v| "#{k}=#{v.inspect}" }
        "#<#{@name} #{parts.join(' ')}>"
      end
    end
  end
end
