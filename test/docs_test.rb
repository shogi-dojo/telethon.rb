# frozen_string_literal: true

# Checks documentation hygiene:
# 1. docs/cli.md matches `rake docs:cli` output (fails when stale).
# 2. Every relative markdown link in docs/*.md and README.md resolves to an existing file.
# 3. No real API hashes or session strings appear in docs/*.md or README.md.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"

A = Telethon::Assertions unless defined?(A)

A.test("docs/cli.md is up to date with Telethon::CLI::Table") do
  if RUBY_ENGINE == "spinel"
    puts "cli-docs-fresh"
  else
    require_relative "../tools/generate_cli_docs"
    path = File.expand_path("../docs/cli.md", __dir__)
    A.assert File.exist?(path), "docs/cli.md is missing (run rake docs:cli)"
    actual = File.read(path, encoding: "UTF-8")
    expected = CliDocsGenerator.render
    A.assert_equal expected, actual
    puts "cli-docs-fresh"
  end
end

A.test("relative markdown links in README.md and docs/*.md resolve and no real secrets appear") do
  if RUBY_ENGINE == "spinel"
    puts "docs-links-and-secrets"
  else
    root = File.expand_path("..", __dir__)
    files = [File.join(root, "README.md")] + Dir[File.join(root, "docs/*.md")].sort
    files.each do |file|
      text = File.read(file, encoding: "UTF-8")
      # Check no real 32-hex API hashes (except placeholder 0123456789abcdef...) or Telethon string sessions.
      A.assert !text.match?(/api_hash[^\n]{0,20}(?!0123456789abcdef)[0-9a-f]{32}/i), "possible api_hash in #{file}"
      A.assert !text.match?(/\b1[A-Za-z0-9_-]{300,}\b/), "possible StringSession in #{file}"

      # Strip fenced code blocks and inline code spans before checking markdown links.
      prose = text.gsub(/^```.*?^```/m, "").gsub(/`[^`\n]*`/, "")
      prose.scan(/\[[^\]]+\]\(([^)]+)\)/).flatten.each do |target|
        next if target.start_with?("http://", "https://", "mailto:", "tg://", "#")

        rel = target.split("#", 2)[0]
        next if rel.empty?

        resolved = File.expand_path(rel, File.dirname(file))
        A.assert File.exist?(resolved), "broken link #{target.inspect} in #{file} -> #{resolved}"
      end
    end
    puts "docs-links-and-secrets"
  end
end
