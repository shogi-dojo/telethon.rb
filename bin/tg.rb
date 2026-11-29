# The Spinel entry point: `rake build` compiles this into build/bin/tg. The gem's binstub is exe/tg.
require_relative "../lib/telethon"

exit Telethon::CLI.run(ARGV)
