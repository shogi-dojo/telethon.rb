# frozen_string_literal: true

require "bundler/gem_tasks"

SPIN = ENV.fetch("SPIN", "spin")

desc "Run every test under CRuby"
task :test do
  ruby "bin/test.rb"
end

desc "The parity gate: compile each test with Spinel and diff it against CRuby"
task :spin_test do
  sh "#{SPIN} test"
end

desc "Compile the native tg binary into build/bin/tg"
task :build_native do
  # spin only rebuilds when files in the package change, and a bare `spin build` also emits bin/test,
  # which shadows the shell builtin: so remove the old binaries and build by name.
  rm_f %w[build/bin/tg build/bin/test]
  sh "#{SPIN} build tg"
end

desc "Compile tg for Linux x86_64 in a debian:trixie container into build/linux-amd64/tg (needs spin and podman)"
task :build_linux do
  sh "tools/build_linux.sh"
end

# The Telethon commit data/api.tl was copied from; the oracle runs that exact Telethon.
TELETHON_COMMIT = "6eee46295bc3de278277fdbfdd6ed73bfccfb0ce"

desc "Regenerate test/fixtures/telethon_{fixtures,updates,objects,chats}.rb by running Telethon itself (needs uv)"
task :oracle do
  sh "uv run --no-project --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "--with qrcode==8.2 python -I tools/oracle/telethon_fixtures.py #{TELETHON_COMMIT}"
  sh "uv run --no-project --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/telethon_updates.py #{TELETHON_COMMIT}"
  # lib/telethon/mime.rb copies Python 3.15's mimetypes table with Telethon's own types added.
  sh "uv run --no-project --python 3.15 --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/mime_table.py #{TELETHON_COMMIT}"
  sh "uv run --no-project --python 3.15 --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/telethon_objects.py #{TELETHON_COMMIT}"
  sh "uv run --no-project --python 3.15 --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/telethon_chats.py #{TELETHON_COMMIT}"
  sh "uv run --no-project --python 3.15 --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/telethon_files.py #{TELETHON_COMMIT}"
end

namespace :tl do
  desc "Regenerate lib/telethon/tl/schema_data.rb from data/*.tl"
  task :generate do
    ruby "tools/generate_tl.rb"
  end
end

task default: :test
