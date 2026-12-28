# frozen_string_literal: true

module Telethon
  module CLI
    # A wrong command line: exit status 2, as argparse gives.
    class UsageError < StandardError
    end

    # The command line of one command. spec names each option and what it takes: :flag (nothing),
    # :value (one value) or :list (one value, repeatable). Anything else is positional, negative numbers
    # included, since chat ids are negative (Spinel's optparse also does not compile into this program).
    module Args
      module_function

      def parse(args, usage, positional, spec)
        options = {}
        rest = []
        i = 0
        while i < args.size
          arg = args[i]
          if arg == "--"
            rest.concat(args[(i + 1)..])
            break
          end
          if arg.start_with?("--")
            name, inline = arg.split("=", 2)
            kind = spec[name]
            raise UsageError, "unrecognized option #{name}\nusage: tg #{usage}" unless kind

            if kind == :flag
              raise UsageError, "#{name} takes no value\nusage: tg #{usage}" if inline

              options[name] = true
            else
              value = inline
              if value.nil?
                i += 1
                raise UsageError, "#{name} needs a value\nusage: tg #{usage}" if i >= args.size

                value = args[i]
              end
              options[name] = if kind == :list
                                (options[name] || []) + [value]
                              else
                                value
                              end
            end
          else
            rest << arg
          end
          i += 1
        end
        raise UsageError, "missing #{positional[rest.size..].join(" ")}\nusage: tg #{usage}" if rest.size < positional.size

        [rest, options]
      end

      PARSE_MODES = %w[markdown html plain].freeze
      FORMAT_MODES = %w[plain html markdown].freeze

      # --parse-mode VALUE as the client's parse_mode: "markdown" (tg's default) or "html", and nil for
      # plain text, which is sent exactly as written.
      def parse_mode(value)
        return "markdown" if value.nil?

        mode = value.downcase
        raise UsageError, "--parse-mode must be markdown, html or plain: #{value}" unless PARSE_MODES.include?(mode)

        mode == "plain" ? nil : mode
      end

      # --format VALUE for reading messages: "plain" (default), "html", or "markdown".
      def format_mode(value)
        return "plain" if value.nil?

        mode = value.downcase
        raise UsageError, "--format must be plain, html or markdown: #{value}" unless FORMAT_MODES.include?(mode)

        mode
      end

      def seconds(value, what = "seconds")
        number = Float(value, exception: false)
        raise UsageError, "#{what} must be a number of seconds, zero or more: #{value}" if number.nil? || number.negative?

        number
      end

      def positive_int(value, what = "value")
        number = integer(value, what)
        raise UsageError, "#{what} must be a positive integer: #{value}" unless number.positive?

        number
      end

      def integer(value, what = "value")
        raise UsageError, "#{what} must be an integer: #{value}" unless value.to_s.match?(/\A-?\d+\z/)

        value.to_i
      end

      # Parses a Unix timestamp, relative offset (+30s, +10m, +2h, +1d), or ISO-8601 date/time.
      def parse_time(value, what = "time")
        raw = value.to_s.strip
        return raw.to_i if raw.match?(/\A\d+\z/)

        if (m = raw.match(/\A\+(\d+)([smhd])\z/i))
          mult = case m[2].downcase
                 when "s" then 1
                 when "m" then 60
                 when "h" then 3600
                 else 86_400
                 end
          return Time.now.to_i + (m[1].to_i * mult)
        end

        if (m = raw.match(/\A(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?(Z|[+-]\d{2}:?\d{2})?\z/))
          offset = 0
          tz = m[7]
          if tz && tz != "Z"
            sign = tz.start_with?("-") ? -1 : 1
            digits = tz[1..].delete(":")
            offset = sign * ((digits[0, 2].to_i * 3600) + (digits[2, 2].to_i * 60))
          end
          begin
            return Time.utc(m[1].to_i, m[2].to_i, m[3].to_i, m[4].to_i, m[5].to_i, m[6].to_i).to_i - offset
          rescue ArgumentError
            # fall through to UsageError
          end
        end

        raise UsageError, "invalid #{what}: #{value} (use ISO-8601, Unix timestamp, or +10m/+2h/+1d)"
      end
    end
  end
end
