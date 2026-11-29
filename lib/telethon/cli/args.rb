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
              if kind == :list
                options[name] = (options[name] || []) + [value]
              else
                options[name] = value
              end
            end
          else
            rest << arg
          end
          i += 1
        end
        if rest.size < positional.size
          raise UsageError, "missing #{positional[rest.size..].join(' ')}\nusage: tg #{usage}"
        end

        [rest, options]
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
    end
  end
end
