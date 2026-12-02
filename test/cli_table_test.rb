# frozen_string_literal: true

# Verifies Telethon::CLI::Table integrity: every row dispatches in Commands#dispatch,
# every `when` in Commands#dispatch has a row in Table, and `tg --help` / `tg help COMMAND` work.
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "stringio"

A = Telethon::Assertions unless defined?(A)

A.test("CLI command table is well-formed and has unique names") do
  names = Telethon::CLI::Table.names
  A.assert !names.empty?
  A.assert_equal names.uniq, names
  Telethon::CLI::Table::COMMANDS.each do |entry|
    A.assert Telethon::CLI::Table::GROUPS.include?(entry[:group]), "bad group #{entry[:group].inspect}"
    A.assert entry[:usage].start_with?(entry[:name]), "usage #{entry[:usage]} should start with #{entry[:name]}"
    A.assert !entry[:summary].empty?, "empty summary for #{entry[:name]}"
    A.assert_equal entry[:spec].keys.sort, entry[:options].keys.sort
    if entry[:json]
      A.assert entry[:json_shape] && !entry[:json_shape].empty?, "missing json_shape for #{entry[:name]}"
    end
  end
end

A.test("CLI table matches Commands#dispatch when branches 1-to-1") do
  if RUBY_ENGINE == "spinel"
    puts "table-dispatch"
  else
    src = File.read(File.expand_path("../lib/telethon/cli/commands.rb", __dir__), encoding: "UTF-8")
    dispatch_block = src[/def dispatch\(command, args\).*?^\s*end/m]
    A.assert dispatch_block, "dispatch method not found"
    dispatched = dispatch_block.scan(/when "([^"]+)"/).flatten.sort
    table_names = Telethon::CLI::Table.names.sort
    A.assert_equal table_names, dispatched
    puts "table-dispatch"
  end
end

A.test("tg --help lists every command grouped and tg help COMMAND describes it") do
  out = StringIO.new
  err = StringIO.new
  A.assert_equal 0, Telethon::CLI.run(["--help"], out: out, err: err)
  A.assert_equal "", err.string
  help = out.string
  A.assert help.include?("Account:")
  A.assert help.include?("Reading:")
  A.assert help.include?("Writing:")
  A.assert help.include?("Bots:")
  A.assert help.include?("exit codes:")

  Telethon::CLI::Table::COMMANDS.each do |entry|
    A.assert help.include?(entry[:name]), "missing #{entry[:name]} in --help"
    c_out = StringIO.new
    c_err = StringIO.new
    A.assert_equal 0, Telethon::CLI.run(["help", entry[:name]], out: c_out, err: c_err)
    A.assert c_out.string.include?("usage: tg #{entry[:usage]}"), c_out.string
    A.assert c_out.string.include?(entry[:summary]), c_out.string

    f_out = StringIO.new
    A.assert_equal 0, Telethon::CLI.run([entry[:name], "--help"], out: f_out, err: StringIO.new)
    A.assert_equal c_out.string, f_out.string
  end

  # Unknown command to `tg help` -> exit 2
  bad_err = StringIO.new
  A.assert_equal 2, Telethon::CLI.run(%w[help nope], out: StringIO.new, err: bad_err)
  A.assert bad_err.string.include?("unknown command nope")
end

A.test("tg completion bash|zsh|fish includes every command in the table and rejects unknown shells") do
  %w[bash zsh fish].each do |shell|
    out = StringIO.new
    err = StringIO.new
    A.assert_equal 0, Telethon::CLI.run(["completion", shell], out: out, err: err)
    A.assert_equal "", err.string
    Telethon::CLI::Table.names.each do |name|
      A.assert out.string.include?(name), "missing #{name} in #{shell} completion"
    end
  end

  A.assert_equal 2, Telethon::CLI.run(%w[completion csh], out: StringIO.new, err: StringIO.new)
  A.assert_equal 2, Telethon::CLI.run(%w[completion], out: StringIO.new, err: StringIO.new)
end
