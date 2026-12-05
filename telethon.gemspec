# frozen_string_literal: true

require_relative "lib/telethon/version"

Gem::Specification.new do |spec|
  spec.name          = "telethon"
  spec.version       = Telethon::VERSION
  spec.authors       = ["shogi-dojo"]
  spec.email         = ["play@shogi-dojo.com"]

  spec.summary       = "A Ruby port of Telethon: a Telegram MTProto client for user accounts, with a tg CLI"
  spec.description   = "Pure-Ruby MTProto 2.0 client ported from Telethon (Python). Logs in as a user " \
                       "(code, 2FA, QR) and reads, exports, sends, edits, forwards, deletes and downloads " \
                       "messages. Zero runtime dependencies; also compiles to a native binary with Spinel."
  spec.homepage      = "https://github.com/shogi-dojo/telethon.rb"
  spec.license       = "MIT"
  spec.required_ruby_version = ">= 4.0.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/shogi-dojo/telethon.rb/tree/main"
  spec.metadata["bug_tracker_uri"] = "https://github.com/shogi-dojo/telethon.rb/issues"
  spec.metadata["changelog_uri"] = "https://github.com/shogi-dojo/telethon.rb/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"
  spec.metadata["spinel_verified"] = "2026.11.29"
  spec.metadata["spinel_ci_uri"] = "https://github.com/shogi-dojo/telethon.rb/actions/workflows/spinel.yml"

  spec.files = Dir.chdir(__dir__) do
    Dir["{lib,exe,data}/**/*", "LICENSE", "README.md", "CHANGELOG.md", "telethon.gemspec"]
  end
  spec.bindir        = "exe"
  spec.executables   = ["tg"]
  spec.require_paths = ["lib"]

  spec.add_development_dependency "rake", "~> 13.0"
end
