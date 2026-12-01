# frozen_string_literal: true

module Telethon
  module CLI
    # Builds any TL layer function call from JSON arguments (resolving peer strings and decoding base64 bytes)
    # and converts TL responses back into plain JSON-compatible Ruby values.
    module Call
      BASE64_RE = %r{\A[A-Za-z0-9+/=_-]*\z}

      module_function

      def build_request(method_name, json_text, client)
        ctor = TL.schema.named(method_name)
        unless ctor && ctor.function
          raise UsageError, "unknown TL method #{method_name.inspect} in layer #{TL::LAYER}"
        end

        raw = parse_json_object(json_text)
        build_object(ctor, raw, client)
      end

      def parse_json_object(json_text)
        text = json_text.nil? || json_text.empty? ? "{}" : json_text
        parsed = begin
                   JSON.parse(text)
                 rescue JSON::ParserError => e
                   raise UsageError, "invalid JSON arguments: #{e.message}"
                 end
        raise UsageError, "JSON arguments must be an object ({...})" unless parsed.is_a?(Hash)

        parsed
      end

      def build_object(ctor, hash, client)
        param_map = {}
        ctor.params.each { |p| param_map[p.name] = p unless p.flags? }

        hash.each_key do |key|
          raise UsageError, "unknown field #{key.inspect} for #{ctor.name}" unless param_map.key?(key)
        end

        fields = {}
        ctor.params.each do |param|
          next if param.flags?

          where = "#{ctor.name}.#{param.name}"
          if hash.key?(param.name) && !hash[param.name].nil?
            fields[param.name] = coerce(param.type, hash[param.name], where, client)
          elsif !param.optional? && param.type != "true"
            fields[param.name] = default_value(param, where, client)
          end
        end
        TL.make(ctor.name, fields)
      end

      def default_value(param, where, client)
        case param.type
        when "int" then 0
        when "long" then param.name == "random_id" ? client.random_id : 0
        when "double" then 0.0
        when "Bool" then false
        when "string" then ""
        when "bytes" then "".b
        else
          if param.type.start_with?("Vector<") || param.type.start_with?("vector<")
            []
          else
            raise UsageError, "missing required field #{where} (#{param.type})"
          end
        end
      end

      def coerce(type, value, where, client)
        case type
        when "int", "long"
          raise UsageError, "#{where} must be an integer" unless value.is_a?(Integer)

          value
        when "double"
          raise UsageError, "#{where} must be a number" unless value.is_a?(Integer) || value.is_a?(Float)

          value.to_f
        when "Bool", "true"
          value ? true : false
        when "string"
          value.to_s
        when "bytes", "int128", "int256"
          bytes = decode_base64(value, where)
          if type == "int128" && bytes.bytesize != 16
            raise UsageError, "#{where} must decode to 16 bytes"
          elsif type == "int256" && bytes.bytesize != 32
            raise UsageError, "#{where} must decode to 32 bytes"
          end
          bytes
        when "InputPeer"
          return client.get_input_entity(value) if value.is_a?(String) || value.is_a?(Integer)

          coerce_object(value, type, where, client)
        when "InputChannel"
          if value.is_a?(String) || value.is_a?(Integer)
            peer = client.get_input_entity(value)
            unless Client.entity_type(peer) == :channel
              raise UsageError, "#{where}: #{value.inspect} is not a channel"
            end
            return TL.make("inputChannel", "channel_id" => peer["channel_id"], "access_hash" => peer["access_hash"])
          end
          coerce_object(value, type, where, client)
        when "InputUser"
          if value.is_a?(String) || value.is_a?(Integer)
            peer = client.get_input_entity(value)
            begin
              return Client.input_user(peer)
            rescue Error => e
              raise UsageError, "#{where}: #{e.message}"
            end
          end
          coerce_object(value, type, where, client)
        else
          if type.start_with?("Vector<") || type.start_with?("vector<")
            raise UsageError, "#{where} must be a JSON array" unless value.is_a?(Array)

            inner = type[7, type.size - 8]
            value.map { |item| coerce(inner, item, where, client) }
          else
            coerce_object(value, type, where, client)
          end
        end
      end

      def coerce_object(value, expected_type, where, client)
        if value.is_a?(String)
          ctor = TL.schema.named(value)
          raise UsageError, "#{where}: unknown TL constructor #{value.inspect}" unless ctor && !ctor.function

          return build_object(ctor, {}, client)
        end
        raise UsageError, "#{where} must be a JSON object with \"_\" constructor name" unless value.is_a?(Hash)

        name = value["_"] || (TL.bare?(expected_type) ? expected_type : nil)
        raise UsageError, "#{where} is missing \"_\" constructor name" unless name.is_a?(String)

        ctor = TL.schema.named(name)
        raise UsageError, "#{where}: unknown TL constructor #{name.inspect}" unless ctor

        fields = {}
        value.each { |k, v| fields[k] = v unless k == "_" }
        build_object(ctor, fields, client)
      end

      def decode_base64(value, where)
        raise UsageError, "#{where} must be a base64 string" unless value.is_a?(String)

        cleaned = value.delete(" \t\r\n")
        raise UsageError, "#{where} is not valid base64" unless cleaned.match?(BASE64_RE)

        std = cleaned.tr("-_", "+/")
        pad = (4 - (std.bytesize % 4)) % 4
        std = "#{std}#{'=' * pad}" if pad.positive?
        std.unpack1("m0")
      end

      def to_json_value(value)
        case value
        when TL::Object
          out = { "_" => value.name }
          value.fields.each { |k, v| out[k] = to_json_value(v) }
          out
        when Array
          value.map { |v| to_json_value(v) }
        when String
          if value.encoding == Encoding::BINARY || !value.valid_encoding?
            [value].pack("m0")
          else
            value
          end
        else
          value
        end
      end
    end
  end
end
