# frozen_string_literal: true

module Telethon
  module TL
    # One parameter of a constructor, parsed from e.g. "reply_to:flags.3?MessageReplyHeader".
    class Param
      attr_reader :name, :type, :flag_field, :flag_bit

      def initialize(name, type, flag_field, flag_bit)
        @name = name
        @type = type
        @flag_field = flag_field
        @flag_bit = flag_bit
      end

      def flags?
        @type == "#"
      end

      def optional?
        @flag_bit >= 0
      end
    end

    # A constructor or a function of the schema.
    class Constructor
      attr_reader :id, :name, :params, :result, :function

      def initialize(id, name, params, result, function)
        @id = id
        @name = name
        @params = params
        @result = result
        @function = function
      end
    end

    # The parsed schema: data/mtproto.tl and data/api.tl, embedded in schema_data.rb so that a native
    # build needs no file at run time.
    class Schema
      attr_reader :layer

      def initialize(text, layer)
        @layer = layer
        @by_name = {}
        @by_id = {}
        @functions_by_id = {}
        function = false
        text.each_line do |raw|
          line = raw.strip
          next if line.empty? || line.start_with?("//")

          if line == "---functions---"
            function = true
            next
          end
          if line == "---types---"
            function = false
            next
          end
          ctor = parse(line, function)
          next unless ctor

          @by_name[ctor.name] = ctor
          if function
            @functions_by_id[ctor.id] = ctor
          else
            @by_id[ctor.id] = ctor
          end
        end
      end

      def size
        @by_name.size
      end

      def named(name)
        @by_name[name]
      end

      def with_id(id)
        @by_id[id]
      end

      def function_with_id(id)
        @functions_by_id[id]
      end

      private

      def parse(line, function)
        line = line.sub(/;\z/, "").strip
        head, result = line.split(" = ", 2)
        return nil unless result

        words = head.split(" ")
        first = words.shift
        hash = first.index("#")
        return nil unless hash

        name = first[0, hash]
        id = first[(hash + 1)..].to_i(16)
        params = []
        words.each do |word|
          next if word.start_with?("{") # {X:Type}

          colon = word.index(":")
          next unless colon

          pname = word[0, colon]
          type = word[(colon + 1)..]
          flag_field = ""
          flag_bit = -1
          q = type.index("?")
          if q
            cond = type[0, q]
            type = type[(q + 1)..]
            dot = cond.index(".")
            flag_field = cond[0, dot]
            flag_bit = cond[(dot + 1)..].to_i
          end
          params << Param.new(pname, type, flag_field, flag_bit)
        end
        Constructor.new(id, name, params, result.strip, function)
      end
    end
  end
end
