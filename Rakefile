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

namespace :bench do
  # Peak RSS of `cmd` in bytes, read from /usr/bin/time (-l on macOS answers bytes, -v on Linux kbytes).
  def peak_rss(cmd)
    require "open3"
    flag = RUBY_PLATFORM.include?("darwin") ? "-l" : "-v"
    out, err, status = Open3.capture3("/usr/bin/time", flag, *cmd)
    abort "#{cmd.join(' ')} failed:\n#{out}#{err}" unless status.success?
    puts out
    if (m = err.match(/(\d+)\s+maximum resident set size/))
      m[1].to_i
    elsif (m = err.match(/Maximum resident set size \(kbytes\): (\d+)/))
      m[1].to_i * 1024
    else
      abort "no peak RSS in /usr/bin/time's output:\n#{err}"
    end
  end

  desc "Peak RSS of a big upload (path and IO) and download, native (MB=2048) and CRuby (CRUBY_MB=64); " \
       "fails over CEILING_MB (192)"
  task :memory do
    native_mb = ENV.fetch("MB", "2048")
    cruby_mb = ENV.fetch("CRUBY_MB", "64")
    ceiling = ENV.fetch("CEILING_MB", "192").to_i
    rm_f "build/bin/membench"
    sh "#{SPIN} build membench"
    over = []
    [["native", "build/bin/membench", native_mb], ["CRuby", "#{RbConfig.ruby} bin/membench.rb", cruby_mb]].each do |runtime, exe, mb|
      %w[path io download].each do |mode|
        rss = peak_rss(exe.split + [mode, mb]) / (1024 * 1024)
        puts format("  %-6s %-8s %5s MB file: peak RSS %4d MB", runtime, mode, mb, rss)
        over << "#{runtime} #{mode}: #{rss} MB" if rss > ceiling
      end
    end
    abort "over the #{ceiling} MB ceiling: #{over.join(', ')}" unless over.empty?
  end
end

desc "Compile static tg binaries for Linux (ARCH=amd64|arm64, default both) into build/linux-$ARCH/tg (needs spin and podman)"
task :build_linux do
  ENV.fetch("ARCH", "amd64 arm64").split.each { |arch| sh "tools/build_linux.sh #{arch}" }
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
