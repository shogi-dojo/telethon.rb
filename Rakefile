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

# The release archives: each holds tg and LICENSE; SHA256SUMS lists them. install.sh reads both.
DIST_TARGETS = { "macos-arm64" => "build/bin/tg", "linux-amd64" => "build/linux-amd64/tg",
                 "linux-arm64" => "build/linux-arm64/tg" }.freeze

desc "Build tg for every target, then package build/dist (archives and SHA256SUMS)"
task dist: %i[build_native build_linux] do
  Rake::Task["dist:package"].invoke
end

namespace :dist do
  desc "Package the tg binaries already built into build/dist, without building them"
  task :package do
    require "digest"
    require_relative "lib/telethon/version"
    missing = DIST_TARGETS.reject { |_, bin| File.exist?(bin) }
    abort "not built: #{missing.values.join(', ')} (run rake dist)" unless missing.empty?

    rm_rf "build/dist"
    mkdir_p "build/dist"
    sums = DIST_TARGETS.map do |target, bin|
      dir = "build/dist/tg-#{target}"
      mkdir_p dir
      cp bin, "#{dir}/tg"
      chmod 0o755, "#{dir}/tg"
      cp "LICENSE", dir
      archive = "tg-#{target}.tar.gz"
      # COPYFILE_DISABLE keeps macOS's tar from adding ._ metadata files, and --no-xattrs its pax headers
      # for extended attributes (com.apple.provenance), which GNU tar warns about on every extract.
      sh({ "COPYFILE_DISABLE" => "1" }, "tar", "--no-xattrs", "-czf", "build/dist/#{archive}", "-C", dir, "tg",
         "LICENSE")
      rm_rf dir
      "#{Digest::SHA256.file("build/dist/#{archive}").hexdigest}  #{archive}\n"
    end
    File.write("build/dist/SHA256SUMS", sums.join)
    puts "build/dist: tg #{Telethon::VERSION} for #{DIST_TARGETS.keys.join(', ')}"
  end
end

desc "Check install.sh against build/dist as a local mirror: here, with a bad checksum, and in Ubuntu 22.04 " \
     "on amd64 and arm64 (needs podman; LINUX=0 skips the containers)"
task :test_install do
  require "tmpdir"
  require "open3"
  sh "shellcheck install.sh" if system("command -v shellcheck >/dev/null 2>&1")
  Rake::Task["dist:package"].invoke unless File.exist?("build/dist/SHA256SUMS")
  mirror = File.expand_path("build/dist")
  Dir.mktmpdir do |tmp|
    env = { "TG_BASE_URL" => "file://#{mirror}", "TG_INSTALL_DIR" => "#{tmp}/bin" }
    sh env, "sh install.sh"
    version, = Open3.capture2("#{tmp}/bin/tg", "--version")
    abort "the installed tg answered #{version.inspect}" unless version.start_with?("tg ")
    puts "ok - installs from a mirror: #{version}"

    bad = "#{tmp}/bad"
    cp_r mirror, bad
    File.write("#{bad}/SHA256SUMS", File.read("#{bad}/SHA256SUMS").gsub(/^\h/) { |digit| digit == "0" ? "1" : "0" })
    _, err, status = Open3.capture3(env.merge("TG_BASE_URL" => "file://#{bad}", "TG_INSTALL_DIR" => "#{tmp}/bad-bin"),
                                    "sh install.sh")
    abort "a bad checksum was accepted" if status.success? || File.exist?("#{tmp}/bad-bin/tg")
    abort "no checksum message: #{err}" unless err.include?("checksum mismatch")
    puts "ok - refuses an archive whose checksum does not match"
  end
  next if ENV["LINUX"] == "0"

  %w[arm64 amd64].each do |arch|
    script = "apt-get update -qq >/dev/null && apt-get install -y -qq curl >/dev/null && " \
             "TG_BASE_URL=file:///dist sh /install.sh && ~/.local/bin/tg --version"
    sh "podman", "run", "--rm", "--platform", "linux/#{arch}", "-v", "#{mirror}:/dist:ro",
       "-v", "#{File.expand_path('install.sh')}:/install.sh:ro", "docker.io/library/ubuntu:22.04", "sh", "-c", script
    puts "ok - installs on Ubuntu 22.04 #{arch}"
  end
end

# The Telethon commit data/api.tl was copied from; the oracle runs that exact Telethon.
TELETHON_COMMIT = "6eee46295bc3de278277fdbfdd6ed73bfccfb0ce"

desc "Regenerate test/fixtures/telethon_{fixtures,updates,objects,chats}.rb by running Telethon itself (needs uv)"
task :oracle do
  sh "uv run --no-project --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "--with qrcode==8.2 python -I tools/oracle/telethon_fixtures.py #{TELETHON_COMMIT}"
  sh "uv run --no-project --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/error_table.py #{TELETHON_COMMIT}"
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
  sh "uv run --no-project --python 3.15 --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/telethon_messages.py #{TELETHON_COMMIT}"
  sh "uv run --no-project --python 3.15 --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/telethon_bots.py #{TELETHON_COMMIT}"
  sh "uv run --no-project --python 3.15 --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/telethon_network.py #{TELETHON_COMMIT}"
  sh "uv run --no-project --python 3.15 --with \"telethon @ git+https://codeberg.org/Lonami/Telethon@#{TELETHON_COMMIT}\" " \
     "python -I tools/oracle/telethon_api.py #{TELETHON_COMMIT}"
end

desc "Compare test/fixtures/telethon_api.rb with telethon.rb and print the coverage table"
task :parity do
  ruby "tools/parity.rb"
end

namespace :tl do
  desc "Regenerate lib/telethon/tl/schema_data.rb from data/*.tl"
  task :generate do
    ruby "tools/generate_tl.rb"
  end
end

namespace :docs do
  desc "Regenerate docs/cli.md from lib/telethon/cli/table.rb"
  task :cli do
    ruby "tools/generate_cli_docs.rb"
  end
end

task default: :test
