# bin/test.rb names every test file, because a compiled program cannot load what it was not compiled
# with. This keeps that list honest: `spin test` runs every file anyway, `rake test` only the listed ones.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"

A = Telethon::Assertions unless defined?(A)

A.test("bin/test.rb requires every test file") do
  if RUBY_ENGINE == "spinel"
    puts "listed"
  else
    dir = File.expand_path("..", __dir__)
    listed = File.read(File.join(dir, "bin/test.rb")).scan(%r{require_relative "\.\./test/(\w+)"}).flatten.sort
    present = Dir[File.join(dir, "test/*_test.rb")].map { |path| File.basename(path, ".rb") }.sort
    A.assert_equal present, listed
    puts "listed"
  end
end

A.test("version") do
  A.assert Telethon::VERSION.match?(/\A\d+\.\d+\.\d+\z/)
end
