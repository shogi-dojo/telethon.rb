# frozen_string_literal: true

require "json"
require "open3"

module Telethon
  # An in-memory session: nothing is written to disk. Good for tests and short-lived scripts.
  # Session (on disk) and StringSession (encoded as a string) both inherit from this.
  class MemorySession
    # Production data centers, used until help.getConfig is known. Telethon starts at DC 2 too.
    PRODUCTION = { 1 => "149.154.175.53", 2 => "149.154.167.51", 3 => "149.154.175.100",
                   4 => "149.154.167.91", 5 => "91.108.56.130" }.freeze
    TEST = { 1 => "149.154.175.10", 2 => "149.154.167.40", 3 => "149.154.175.117" }.freeze

    attr_accessor :dc_id, :address, :port, :auth_key, :user_id, :test, :takeout_id
    # Whether the account is a bot: true, false, or nil until get_me has said (Telethon's self_bot).
    attr_accessor :bot
    # The update state, to catch up on what was missed: {"pts", "qts", "date", "seq"} or nil, and
    # {channel_id => pts}.
    attr_accessor :update_state, :channel_pts
    attr_reader :entities

    alias server_address address

    def initialize
      @dc_id = 2
      @address = PRODUCTION[2]
      @port = 443
      @auth_key = nil
      @user_id = nil
      @bot = nil
      @takeout_id = nil
      @test = false
      @update_state = nil
      @channel_pts = {}
      @entities = {}
      @entities_changed = false
    end

    def session_path
      nil
    end

    def exists?
      !@auth_key.nil?
    end

    def default_address(dc)
      (@test ? TEST : PRODUCTION)[dc]
    end

    def set_dc(dc, address, port)
      @dc_id = dc
      @address = address
      @port = port
      @auth_key = nil
    end

    # Remembers a user, chat or channel: id is the marked peer id (a channel's is -100…).
    def remember(id, access_hash, username, name)
      entry = [access_hash, username, name]
      return if @entities[id.to_s] == entry

      @entities[id.to_s] = entry
      @entities_changed = true
    end

    def entity(id)
      @entities[id.to_s]
    end

    def find_username(username)
      wanted = username.downcase
      @entities.each do |id, entry|
        return [id.to_i, entry] if entry[1] && entry[1].downcase == wanted
      end
      nil
    end

    def entities_changed?
      @entities_changed
    end

    def save
      nil
    end

    def save_entities
      @entities_changed = false
      nil
    end

    def delete
      @auth_key = nil
      @user_id = nil
      @bot = nil
      @takeout_id = nil
      @update_state = nil
      @channel_pts = {}
      @entities = {}
      @entities_changed = false
      true
    end
  end

  # What a logged-in client keeps between runs, in a directory only its owner can read: session.json
  # (the data center, its address, the auth key and the user id) and entities.json (the access hashes
  # of users, chats and channels seen, by Telethon's marked peer id, so that `-100…` ids resolve).
  #
  # The auth key is the whole account: anyone with session.json can read and post as it.
  class Session < MemorySession
    attr_reader :directory

    def initialize(directory)
      super()
      @directory = directory
      load
    end

    def session_path
      File.join(@directory, "session.json")
    end

    def entities_path
      File.join(@directory, "entities.json")
    end

    def exists?
      File.exist?(session_path)
    end

    def save
      PrivateFiles.directory(@directory)
      data = { "dc_id" => @dc_id, "address" => @address, "port" => @port,
               "auth_key" => @auth_key ? @auth_key.unpack1("H*") : nil, "user_id" => @user_id, "test" => @test }
      data["bot"] = @bot unless @bot.nil?
      data["takeout_id"] = @takeout_id unless @takeout_id.nil?
      if @update_state
        data["update_state"] = @update_state
        channels = {}
        @channel_pts.each { |id, pts| channels[id.to_s] = pts }
        data["channel_pts"] = channels
      end
      PrivateFiles.write(session_path, "#{JSON.pretty_generate(data)}\n")
      save_entities if @entities_changed
    end

    def save_entities
      PrivateFiles.directory(@directory)
      PrivateFiles.write(entities_path, JSON.generate(@entities))
      @entities_changed = false
    end

    def delete
      File.delete(session_path) if File.exist?(session_path)
      File.delete(entities_path) if File.exist?(entities_path)
      super
    end

    private

    def load
      if File.exist?(session_path)
        data = JSON.parse(File.read(session_path, encoding: "UTF-8"))
        @dc_id = data["dc_id"]
        @address = data["address"]
        @port = data["port"]
        key = data["auth_key"]
        @auth_key = key ? [key].pack("H*") : nil
        @user_id = data["user_id"]
        @bot = data["bot"]
        @takeout_id = data["takeout_id"]
        @test = data["test"] == true
        @update_state = data["update_state"]
        (data["channel_pts"] || {}).each { |id, pts| @channel_pts[id.to_i] = pts }
      end
      @entities = JSON.parse(File.read(entities_path, encoding: "UTF-8")) if File.exist?(entities_path)
    end
  end

  # Copies a Telethon .session (SQLite) into a Session once, so an account Telethon logged in needs no
  # new login. Reads through the sqlite3 command, which keeps libsqlite out of the native build.
  module SessionImport
    class Error < StandardError
    end

    module_function

    def run(telethon_file, session)
      raise Error, "#{telethon_file} does not exist" unless File.exist?(telethon_file)

      rows = query(telethon_file, "select dc_id, server_address, port, hex(auth_key) as auth_key from sessions")
      raise Error, "#{telethon_file} has no logged-in data center" if rows.empty? || rows[0]["auth_key"].to_s.empty?

      row = rows[0]
      session.set_dc(row["dc_id"], row["server_address"], row["port"])
      session.auth_key = [row["auth_key"]].pack("H*")
      count = 0
      query(telethon_file, "select id, hash, username, name from entities").each do |entity|
        session.remember(entity["id"], entity["hash"], blank(entity["username"]), blank(entity["name"]))
        count += 1
      end
      session.save
      session.save_entities
      count
    end

    def blank(value)
      value.nil? || value.to_s.empty? ? nil : value.to_s
    end

    def query(file, sql)
      out, err, status = Open3.capture3("sqlite3", "-readonly", "-json", file, sql)
      raise Error, "sqlite3 failed on #{file}: #{err.strip}" unless status.success?

      out.strip.empty? ? [] : JSON.parse(out)
    rescue Errno::ENOENT
      raise Error, "the sqlite3 command is needed to import a Telethon session"
    end
  end

  # Exports a Session (or MemorySession/StringSession) into a Telethon SQLite .session file
  # (schema version 8) through the sqlite3 command, keeping libsqlite out of the native build.
  module SessionExport
    class Error < StandardError
    end

    SCHEMA_SQL = <<~SQL
      CREATE TABLE version (version integer primary key);
      CREATE TABLE sessions (dc_id integer primary key, server_address text, port integer, auth_key blob,
                             takeout_id integer, tmp_auth_key blob);
      CREATE TABLE entities (id integer primary key, hash integer not null, username text, phone integer,
                             name text, date integer);
      CREATE TABLE sent_files (md5_digest blob, file_size integer, type integer, id integer, hash integer,
                               primary key(md5_digest, file_size, type));
      CREATE TABLE update_state (id integer primary key, pts integer, qts integer, date integer, seq integer);
      INSERT INTO version VALUES (8);
    SQL

    module_function

    def run(session, telethon_file)
      raise Error, "session has no auth key" unless session.auth_key
      raise Error, "#{telethon_file} exists already" if File.exist?(telethon_file)

      sql = +"BEGIN TRANSACTION;\n"
      sql << SCHEMA_SQL
      takeout = session.takeout_id ? session.takeout_id.to_i.to_s : "NULL"
      sql << "INSERT INTO sessions VALUES (#{session.dc_id.to_i}, #{sql_text(session.address)}, " \
             "#{session.port.to_i}, X'#{session.auth_key.unpack1('H*')}', #{takeout}, NULL);\n"
      count = 0
      session.entities.each do |id_str, entry|
        access_hash, username, name = entry
        sql << "INSERT INTO entities VALUES (#{id_str.to_i}, #{access_hash.to_i}, " \
               "#{sql_text(username)}, NULL, #{sql_text(name)}, 0);\n"
        count += 1
      end
      sql << "COMMIT;\n"

      PrivateFiles.parents(telethon_file)
      temporary = "#{telethon_file}.tmp"
      begin
        File.open(temporary, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.chmod(0o600) }
        _out, err, status = Open3.capture3("sqlite3", temporary, stdin_data: sql)
        raise Error, "sqlite3 failed on #{telethon_file}: #{err.strip}" unless status.success?

        File.chmod(0o600, temporary)
        File.rename(temporary, telethon_file)
      rescue Errno::ENOENT
        raise Error, "the sqlite3 command is needed to export a Telethon session"
      ensure
        File.delete(temporary) if File.exist?(temporary)
      end
      count
    end

    def sql_text(value)
      return "NULL" if value.nil?

      "CAST(X'#{value.to_s.b.unpack1('H*')}' AS TEXT)"
    end
  end
end
