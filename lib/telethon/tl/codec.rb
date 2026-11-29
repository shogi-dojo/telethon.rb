# frozen_string_literal: true

require "zlib"

module Telethon
  module TL
    VECTOR_ID = 0x1cb5c415
    BOOL_TRUE = 0x997275b5
    BOOL_FALSE = 0xbc799737
    GZIP_PACKED = 0x3072cfa1
    RPC_RESULT = 0xf35c6d01
    MSG_CONTAINER = 0x73f1f8dc

    class EncodeError < StandardError
    end

    PRIMITIVES = %w[int long double int128 int256 string bytes Bool true #].freeze

    module_function

    def schema
      @schema ||= Schema.new(SCHEMA_TEXT, LAYER)
    end

    # A new object of a constructor or function, checking the name against the schema.
    def make(name, fields = {})
      raise EncodeError, "no #{name} in layer #{LAYER}" unless schema.named(name)

      Object.new(name, fields)
    end

    # The boxed bytes of a constructor or function call.
    def encode(object)
      writer = Writer.new
      write_object(writer, object, true)
      writer.to_s
    end

    def decode(data)
      read_boxed(Reader.new(data))
    end

    def write_object(writer, object, boxed)
      ctor = schema.named(object.name)
      raise EncodeError, "no #{object.name} in layer #{LAYER}" unless ctor

      writer.uint(ctor.id) if boxed
      ctor.params.each do |param|
        if param.flags?
          writer.uint(flag_value(ctor, param.name, object))
          next
        end
        value = object[param.name]
        if param.optional?
          next if value.nil? || (param.type == "true")
        elsif value.nil? && param.type != "true"
          raise EncodeError, "#{object.name}.#{param.name} is required"
        end
        next if param.type == "true"

        write_value(writer, param.type, value, "#{object.name}.#{param.name}")
      end
    end

    def flag_value(ctor, field, object)
      bits = 0
      ctor.params.each do |param|
        next unless param.flag_field == field

        value = object[param.name]
        present = param.type == "true" ? value == true : !value.nil?
        bits |= (1 << param.flag_bit) if present
      end
      bits
    end

    def write_value(writer, type, value, where)
      case type
      when "int" then writer.int(value)
      when "long" then writer.long(value)
      when "double" then writer.double(value)
      when "int128", "int256"
        size = type == "int128" ? 16 : 32
        raise EncodeError, "#{where} must be #{size} bytes" unless value.bytesize == size

        writer.raw(value)
      when "string", "bytes" then writer.tl_bytes(value)
      when "Bool" then writer.uint(value ? BOOL_TRUE : BOOL_FALSE)
      else
        if type.start_with?("Vector<") || type.start_with?("vector<")
          writer.uint(VECTOR_ID) if type.start_with?("V")
          inner = type[7, type.size - 8]
          writer.int(value.size)
          value.each { |item| write_value(writer, inner, item, where) }
        elsif raw_bytes?(value)
          writer.raw(value) # an already-encoded object, such as a query passed through invokeWithLayer
        else
          write_object(writer, value, !bare?(type))
        end
      end
    end

    def raw_bytes?(value)
      value.is_a?(String)
    end

    # A bare type is written without its constructor id: lowercase names other than the primitives.
    def bare?(type)
      dot = type.rindex(".")
      first = dot ? type[dot + 1] : type[0]
      first == first.downcase && first != "!" && !PRIMITIVES.include?(type) && type != "X"
    end

    def read_boxed(reader)
      id = reader.uint
      read_with_id(reader, id)
    end

    def read_with_id(reader, id)
      return read_boxed(Reader.new(Zlib.gunzip(reader.tl_bytes))) if id == GZIP_PACKED
      return true if id == BOOL_TRUE
      return false if id == BOOL_FALSE

      ctor = schema.with_id(id)
      raise ReadError, format("unknown constructor 0x%08x at %d", id, reader.pos - 4) unless ctor

      read_fields(reader, ctor)
    end

    def read_fields(reader, ctor)
      fields = {}
      flags = {}
      ctor.params.each do |param|
        if param.flags?
          flags[param.name] = reader.uint
          next
        end
        if param.optional?
          set = (flags.fetch(param.flag_field, 0) >> param.flag_bit).anybits?(1)
          if param.type == "true"
            fields[param.name] = set
            next
          end
          unless set
            fields[param.name] = nil
            next
          end
        end
        fields[param.name] = read_value(reader, param.type)
      end
      Object.new(ctor.name, fields)
    end

    def read_value(reader, type)
      case type
      when "int" then reader.int
      when "long" then reader.long
      when "double" then reader.double
      when "int128" then reader.bytes(16)
      when "int256" then reader.bytes(32)
      when "string" then reader.tl_string
      when "bytes" then reader.tl_bytes
      when "Bool" then reader.uint == BOOL_TRUE
      when "true" then true
      else
        if type.start_with?("Vector<") || type.start_with?("vector<")
          if type.start_with?("V")
            id = reader.uint
            raise ReadError, format("expected a vector, got 0x%08x", id) unless id == VECTOR_ID
          end
          inner = type[7, type.size - 8]
          Array.new(reader.int) { read_value(reader, inner) }
        elsif bare?(type)
          ctor = schema.named(type)
          raise ReadError, "unknown bare type #{type}" unless ctor

          read_fields(reader, ctor)
        else
          read_boxed(reader)
        end
      end
    end

    # The result of a function call, read by the function's declared result type, so that results
    # like Vector<long> (which carry no constructor ids) decode too.
    def read_result(reader, function_name)
      ctor = schema.named(function_name)
      type = ctor ? ctor.result : "Object"
      return read_boxed(reader) if type == "X" || type == "Object"

      read_value(reader, type)
    end
  end
end
