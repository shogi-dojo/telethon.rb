# frozen_string_literal: true

module Telethon
  # The tg command. Answers an exit status.
  module CLI
    module_function

    def run(argv)
      if argv.first == "--version" || argv.first == "-v"
        puts "tg #{VERSION} (telethon.rb, a port of #{UPSTREAM})"
        return 0
      end
      warn "usage: tg --version"
      2
    end
  end
end
