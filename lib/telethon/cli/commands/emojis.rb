# frozen_string_literal: true

module Telethon
  module CLI
    module EmojisCommands
      DEFAULT_EMOJI_SEARCH_LIMIT = 20

      private

      def emoji_command(args)
        rest, opts = parse_for("emoji", args)
        action = rest[0]
        case action
        when "sets" then emoji_sets_command(rest, opts)
        when "list" then emoji_list_command(rest, opts)
        when "search" then emoji_search_command(rest, opts)
        else raise UsageError, "emoji takes sets, list PACK, or search EMOJI"
        end
      end

      def emoji_sets_command(rest, opts)
        raise UsageError, "emoji sets takes no extra arguments" if rest.size > 1

        with_client do |client|
          sets = client.get_emoji_sets
          rows = sets.map { |set| emoji_set_summary(set) }
          if opts["--json"]
            @out.puts JSON.pretty_generate(rows)
          else
            rows.each do |row|
              @out.puts "#{row["short_name"]}\t#{row["count"]}\t#{row["title"]}\t#{row["id"]}:#{row["access_hash"]}"
            end
          end
        end
      end

      def emoji_list_command(rest, opts)
        pack = rest[1]
        raise UsageError, "emoji list requires PACK (short name or id:access_hash)" if pack.nil? || pack.empty?

        limit = opts["--limit"] && Args.positive_int(opts["--limit"], "--limit")
        with_client do |client|
          result = client.get_emoji_set(pack)
          docs = filter_emoji_docs(result["documents"] || [], opts["--filter"], limit)
          rows = build_emoji_rows(client, docs, opts["--download"])
          if opts["--json"]
            @out.puts JSON.pretty_generate("set" => emoji_set_summary(result["set"]), "emojis" => rows)
          else
            print_emoji_rows(rows)
          end
        end
      end

      def emoji_search_command(rest, opts)
        emoticon = rest[1]
        raise UsageError, "emoji search requires EMOJI" if emoticon.nil? || emoticon.empty?

        limit = opts["--limit"] ? Args.positive_int(opts["--limit"], "--limit") : DEFAULT_EMOJI_SEARCH_LIMIT
        download_dir = opts["--download"]

        with_client do |client|
          ids = client.search_custom_emoji(emoticon)
          ids = ids[0, limit] if limit && ids.size > limit
          docs = client.get_custom_emoji_documents(ids)
          rows = build_emoji_rows(client, docs, download_dir)
          if opts["--json"]
            @out.puts JSON.pretty_generate(rows)
          else
            print_emoji_rows(rows)
          end
        end
      end

      def emoji_set_summary(set)
        return {} unless set.is_a?(TL::Object)

        {
          "id" => set["id"],
          "access_hash" => set["access_hash"],
          "short_name" => set["short_name"],
          "title" => set["title"],
          "count" => set["count"]
        }
      end

      def filter_emoji_docs(docs, filter, limit)
        normalized = filter ? Utils.normalize_emoji(filter) : nil
        matched = []
        docs.each do |doc|
          if normalized && !normalized.empty?
            alt = Utils.normalize_emoji(Utils.custom_emoji_alt(doc))
            next unless alt == normalized
          end
          matched << doc
          break if limit && matched.size >= limit
        end
        matched
      end

      def build_emoji_rows(client, docs, download_dir)
        PrivateFiles.directory(download_dir) if download_dir
        docs.map do |doc|
          alt = Utils.custom_emoji_alt(doc)
          id = doc["id"]
          mime = doc["mime_type"] || ""
          path = download_dir ? download_emoji_doc(client, doc, download_dir) : nil
          row = {
            "id" => id,
            "alt" => alt,
            "mime_type" => mime,
            "size" => doc["size"],
            "tag" => Utils.custom_emoji_tag(id, alt)
          }
          row["path"] = path if download_dir
          row
        end
      end

      def download_emoji_doc(client, doc, dir)
        ext = emoji_file_extension(doc)
        target = File.join(dir, "#{doc["id"]}#{ext}")
        client.download_media(doc, target) || target
      end

      def emoji_file_extension(doc)
        return ".tgs" if doc["mime_type"] == "application/x-tgsticker"

        ext = Client.media_extension(doc)
        ext.empty? ? ".bin" : ext
      end

      def print_emoji_rows(rows)
        rows.each do |row|
          cols = [row["id"], row["alt"], row["mime_type"], row["tag"]]
          cols << row["path"] if row["path"]
          @out.puts cols.join("\t")
        end
      end
    end
  end
end
