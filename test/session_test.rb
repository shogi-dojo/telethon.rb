# Sessions on disk, and the import from a Telethon .session, against a throwaway SQLite file made with
# Telethon's own schema (needs the sqlite3 command, as the import does).
require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"
require "tmpdir"
require "open3"

A = Telethon::Assertions unless defined?(A)

TELETHON_SCHEMA = <<~SQL
  CREATE TABLE version (version integer primary key);
  CREATE TABLE sessions (dc_id integer primary key, server_address text, port integer, auth_key blob,
                         takeout_id integer, tmp_auth_key blob);
  CREATE TABLE entities (id integer primary key, hash integer not null, username text, phone integer,
                         name text, date integer);
  INSERT INTO version VALUES (8);
  INSERT INTO sessions VALUES (4, '149.154.167.91', 443, X'#{'ab' * 256}', NULL, NULL);
  INSERT INTO entities VALUES (5708114400, -42, 'Japan_Dojo_Sensei', NULL, 'Sensei', 0);
  INSERT INTO entities VALUES (-1001874396477, 9223372036854775807, NULL, NULL, 'Japan Dojo
  (two lines)', 0);
SQL

A.test("a Telethon session imports, with its entities") do
  Dir.mktmpdir do |dir|
    file = File.join(dir, "manager.session")
    _out, err, status = Open3.capture3("sqlite3", file, stdin_data: TELETHON_SCHEMA)
    A.assert status.success?, err
    home = File.join(dir, "home")
    session = Telethon::Session.new(home)
    A.assert_equal 2, Telethon::SessionImport.run(file, session)

    again = Telethon::Session.new(home)
    A.assert_equal 4, again.dc_id
    A.assert_equal "149.154.167.91", again.address
    A.assert_equal ("\xab" * 256).b, again.auth_key
    A.assert_equal [-42, "Japan_Dojo_Sensei", "Sensei"], again.entity(5_708_114_400)
    A.assert_equal 9_223_372_036_854_775_807, again.entity(-1_001_874_396_477)[0]
    A.assert_equal "Japan Dojo\n(two lines)", again.entity(-1_001_874_396_477)[2]
    A.assert_equal 5_708_114_400, again.find_username("japan_dojo_sensei")[0]
    A.assert_equal "700", (File.stat(home).mode & 0o777).to_s(8)
    A.assert_equal "600", (File.stat(again.session_path).mode & 0o777).to_s(8)
    A.assert_equal "600", (File.stat(again.entities_path).mode & 0o777).to_s(8)
    puts "imported"
  end
end

A.test("a new session starts at DC 2 with no key, and switching DC drops the key") do
  Dir.mktmpdir do |dir|
    session = Telethon::Session.new(File.join(dir, "s"))
    A.assert !session.exists?
    A.assert_equal 2, session.dc_id
    A.assert session.auth_key.nil?
    session.auth_key = ("k" * 256).b
    session.set_dc(4, "149.154.167.91", 443)
    A.assert session.auth_key.nil?
  end
end

A.test("a session that is not a Telethon one is refused") do
  error = nil
  begin
    Telethon::SessionImport.run("/nonexistent.session", Telethon::Session.new(Dir.tmpdir + "/never"))
  rescue Telethon::SessionImport::Error => e
    error = e
  end
  A.assert !error.nil?
end

A.test("the login code delivery, in words") do
  sent = Telethon::TL.make("auth.sentCode", "type" => Telethon::TL.make("auth.sentCodeTypeApp", "length" => 5))
  A.assert Telethon::Client.code_delivery(sent).include?("Telegram")
end

A.test("QR login URLs are base64url without padding, as Telethon makes them") do
  A.assert_equal "tg://login?token=-_8", Telethon::Client.login_url("\xfb\xff".b)
  A.assert_equal "tg://login?token=AQID", Telethon::Client.login_url("\x01\x02\x03".b)
end

A.test("MemorySession stores state without touching disk, and Client.new accepts session object, path, or nil") do
  mem = Telethon::MemorySession.new
  A.assert_equal 2, mem.dc_id
  A.assert !mem.exists?
  mem.auth_key = ("m" * 256).b
  A.assert mem.exists?
  mem.remember(101, 555, "Alice", "Alice Smith")
  A.assert mem.entities_changed?
  mem.save
  mem.save_entities
  A.assert !mem.entities_changed?
  A.assert_equal [555, "Alice", "Alice Smith"], mem.entity(101)
  A.assert_equal 101, mem.find_username("alice")[0]
  mem.delete
  A.assert !mem.exists?
  A.assert mem.entity(101).nil?

  c_nil = Telethon::Client.new(nil, api_id: 1, api_hash: "h")
  A.assert c_nil.session.is_a?(Telethon::MemorySession)
  A.assert !c_nil.session.is_a?(Telethon::Session)

  Dir.mktmpdir do |dir|
    path = File.join(dir, "by_path")
    c_path = Telethon::Client.new(path, api_id: 1, api_hash: "h")
    A.assert c_path.session.is_a?(Telethon::Session)
    A.assert_equal path, c_path.session.directory
  end
end

A.test("StringSession handles empty sessions, validation errors, and IPv6 compression edge cases") do
  empty = Telethon::StringSession.new
  A.assert_equal "", empty.save
  A.assert_equal "", Telethon::StringSession.save(Telethon::MemorySession.new)

  %w[2abc 1short 1!!!].each do |bad|
    raised = false
    begin
      Telethon::StringSession.new(bad)
    rescue ArgumentError
      raised = true
    end
    A.assert raised, "expected ArgumentError for #{bad.inspect}"
  end

  ["::", "::1", "fe80::", "2001:db8:0:1::1", "2001:db8:0:1:1:1:1:1"].each do |addr|
    packed = Telethon::Network::Proxy.pack_ipv6(addr)
    A.assert_equal addr, Telethon::Network::Proxy.unpack_ipv6(packed)
  end

  Dir.mktmpdir do |dir|
    disk = Telethon::Session.new(File.join(dir, "disk"))
    disk.set_dc(1, "149.154.175.53", 443)
    disk.auth_key = ("x" * 256).b
    str = Telethon::StringSession.save(disk)
    restored = Telethon::StringSession.new(str)
    A.assert_equal 1, restored.dc_id
    A.assert_equal "149.154.175.53", restored.address
    A.assert_equal 443, restored.port
    A.assert_equal disk.auth_key, restored.auth_key
  end
end

A.test("SessionExport writes an owner-only Telethon SQLite .session that imports back cleanly") do
  Dir.mktmpdir do |dir|
    src = Telethon::Session.new(File.join(dir, "src"))
    src.set_dc(4, "149.154.167.91", 443)
    src.auth_key = ("\xcd" * 256).b
    src.remember(42, -99, "o_user", "O'Brien\n(Line 2)")
    src.remember(-1_001_874_396_477, 123_456_789, nil, "Привіт")
    src.save

    sqlite_file = File.join(dir, "exported.session")
    A.assert_equal 2, Telethon::SessionExport.run(src, sqlite_file)
    A.assert_equal "600", (File.stat(sqlite_file).mode & 0o777).to_s(8)

    dst = Telethon::Session.new(File.join(dir, "dst"))
    A.assert_equal 2, Telethon::SessionImport.run(sqlite_file, dst)
    A.assert_equal 4, dst.dc_id
    A.assert_equal "149.154.167.91", dst.address
    A.assert_equal ("\xcd" * 256).b, dst.auth_key
    A.assert_equal [-99, "o_user", "O'Brien\n(Line 2)"], dst.entity(42)
    A.assert_equal [123_456_789, nil, "Привіт"], dst.entity(-1_001_874_396_477)

    # Refuses overwrite
    failed = false
    begin
      Telethon::SessionExport.run(src, sqlite_file)
    rescue Telethon::SessionExport::Error
      failed = true
    end
    A.assert failed, "expected SessionExport::Error on existing file"
  end
end
