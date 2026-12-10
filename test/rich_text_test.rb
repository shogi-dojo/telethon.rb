# frozen_string_literal: true

require_relative "../lib/telethon"
require_relative "../lib/telethon/assertions"

A = Telethon::Assertions unless defined?(A)
TL = Telethon::TL unless defined?(TL)
RT = Telethon::CLI::RichText unless defined?(RT)

module RichTextTestHelper
  module_function

  def ent(name, offset, length, extra = {})
    TL.make(name, { "offset" => offset, "length" => length }.merge(extra))
  end

  def summary(entities)
    entities.map do |e|
      extra = e["url"] || e["language"] || e["user_id"]
      extra ? [e.name, e["offset"], e["length"], extra] : [e.name, e["offset"], e["length"]]
    end
  end
end

RTH = RichTextTestHelper

A.test("RichText.format renders plain, html, and markdown and handles empty text") do
  text = "Hello world link"
  entities = [
    RTH.ent("messageEntityUnderline", 0, 5),
    RTH.ent("messageEntityBold", 6, 5),
    RTH.ent("messageEntityTextUrl", 12, 4, "url" => "https://example.com")
  ]
  A.assert_equal "Hello world link", RT.format(text, entities, "plain")
  A.assert_equal "<u>Hello</u> <strong>world</strong> <a href=\"https://example.com\">link</a>",
                 RT.format(text, entities, "html")
  A.assert_equal "Hello **world** [link](https://example.com)",
                 RT.format(text, entities, "markdown")
  A.assert_equal "", RT.format("", entities, "html")
  A.assert_equal "", RT.format(nil, entities, "markdown")
end

A.test("RichText.serialize_entities and parse_entities_json round-trip TL entities") do
  entities = [
    RTH.ent("messageEntityUnderline", 0, 5),
    RTH.ent("messageEntityTextUrl", 6, 4, "url" => "https://example.com")
  ]
  serialized = RT.serialize_entities(entities)
  A.assert_equal [
    { "_" => "messageEntityUnderline", "offset" => 0, "length" => 5 },
    { "_" => "messageEntityTextUrl", "offset" => 6, "length" => 4, "url" => "https://example.com" }
  ], serialized
  A.assert_equal [], RT.serialize_entities(nil)
  A.assert_equal serialized, RT.parse_entities_json(JSON.generate(serialized))

  bad_json = begin
               RT.parse_entities_json("{nope")
               nil
             rescue Telethon::CLI::UsageError => e
               e.message
             end
  A.assert bad_json && bad_json.include?("invalid --entities JSON"), bad_json

  not_array = begin
                RT.parse_entities_json("{}")
                nil
              rescue Telethon::CLI::UsageError => e
                e.message
              end
  A.assert not_array && not_array.include?("JSON array"), not_array
end

A.test("RichText.replace shifts surrounding entities, keeps style on exact match, and replaces links") do
  # Real-world case: underlined heading stays untouched while a recording line becomes a clickable date.
  text = "Записи попередніх занять\n21.11 - запис\n28.11 - запис"
  entities = [
    RTH.ent("messageEntityUnderline", 0, 24),
    RTH.ent("messageEntityTextUrl", 33, 5, "url" => "https://drive.google.com/1"),
    RTH.ent("messageEntityTextUrl", 47, 5, "url" => "https://drive.google.com/2")
  ]

  rep_text, rep_ents = Telethon::HTML.parse('<a href="https://drive.google.com/1">21.11</a>')
  new_text, new_ents = RT.replace(text, entities, "21.11 - запис", rep_text, rep_ents)
  A.assert_equal "Записи попередніх занять\n21.11\n28.11 - запис", new_text
  A.assert_equal [
    ["messageEntityUnderline", 0, 24],
    ["messageEntityTextUrl", 25, 5, "https://drive.google.com/1"],
    ["messageEntityTextUrl", 39, 5, "https://drive.google.com/2"]
  ], RTH.summary(new_ents)

  # Style entity wrapping an exact replacement is preserved; replacement with all: true updates every match.
  styled_text = "foo and foo"
  styled_ents = [RTH.ent("messageEntityBold", 0, 3), RTH.ent("messageEntityItalic", 8, 3)]
  replaced_all, replaced_ents = RT.replace(styled_text, styled_ents, "foo", "longer", [], all: true)
  A.assert_equal "longer and longer", replaced_all
  A.assert_equal [
    ["messageEntityBold", 0, 6],
    ["messageEntityItalic", 11, 6]
  ], RTH.summary(replaced_ents)

  # Replacing a substring inside a styled phrase expands/shrinks the style entity.
  typo_text, typo_ents = RT.replace("Hello wrld!", [RTH.ent("messageEntityBold", 0, 11)], "wrld", "world")
  A.assert_equal "Hello world!", typo_text
  A.assert_equal [["messageEntityBold", 0, 12]], RTH.summary(typo_ents)

  # Missing needle raises ArgumentError.
  err = begin
          RT.replace("hello", [], "missing", "x")
          nil
        rescue ArgumentError => e
          e.message
        end
  A.assert err && err.include?("text not found"), err
end

A.test("RichText.replace handles UTF-16 surrogate pairs (emoji) accurately") do
  # "🎉 " is 3 UTF-16 units (2 for 🎉 + 1 for space).
  text = "🎉 old <u>"
  entities = [RTH.ent("messageEntityUnderline", 7, 3)]
  new_text, new_ents = RT.replace(text, entities, "old", "new🎉text")
  A.assert_equal "🎉 new🎉text <u>", new_text
  # "🎉 new🎉text " = 2 + 1 + 3 + 2 + 4 + 1 = 13 UTF-16 units.
  A.assert_equal [["messageEntityUnderline", 13, 3]], RTH.summary(new_ents)
end

A.test("RichText.preserve_entities keeps underline and links on unchanged spans across full edits") do
  old_text = "Посилання на заняття https://meet.google.com/qft-mtrb-mhd\n\nЗаписи попередніх занять\n21.11 - запис\n28.11 - запис"
  old_ents = [
    RTH.ent("messageEntityUrl", 21, 36),
    RTH.ent("messageEntityUnderline", 59, 24),
    RTH.ent("messageEntityTextUrl", 92, 5, "url" => "https://drive.google.com/1"),
    RTH.ent("messageEntityTextUrl", 106, 5, "url" => "https://drive.google.com/2")
  ]
  new_html = "Посилання на заняття https://meet.google.com/qft-mtrb-mhd\n\nЗаписи попередніх занять\n" \
             "<a href=\"https://drive.google.com/1\">21.11</a>\n" \
             "<a href=\"https://drive.google.com/2\">28.11</a>"
  new_text, new_ents = Telethon::HTML.parse(new_html)
  merged = RT.preserve_entities(old_text, old_ents, new_text, new_ents)

  A.assert_equal [
    ["messageEntityUrl", 21, 36],
    ["messageEntityUnderline", 59, 24],
    ["messageEntityTextUrl", 84, 5, "https://drive.google.com/1"],
    ["messageEntityTextUrl", 90, 5, "https://drive.google.com/2"]
  ], RTH.summary(merged)
end

A.test("RichText.preserve_entities shifts formatting across inserted/deleted lines and deduplicates") do
  old_text = "Title\nFooter"
  old_ents = [
    RTH.ent("messageEntityUnderline", 0, 5),
    RTH.ent("messageEntityBold", 6, 6)
  ]
  # Insert a middle line and also pass explicit <u>Title</u> to verify deduplication.
  new_text, new_ents = Telethon::HTML.parse("<u>Title</u>\nMiddle\nFooter")
  merged = RT.preserve_entities(old_text, old_ents, new_text, new_ents)
  A.assert_equal [
    ["messageEntityUnderline", 0, 5],
    ["messageEntityBold", 13, 6]
  ], RTH.summary(merged)

  # Inserting a new line after a formatted heading does not bleed the heading style into the new line.
  h_text = "Heading"
  h_ents = [RTH.ent("messageEntityUnderline", 0, 7)]
  h_merged = RT.preserve_entities(h_text, h_ents, "Heading\nBody", [])
  A.assert_equal [["messageEntityUnderline", 0, 7]], RTH.summary(h_merged)

  # Fixing a typo inside a bold line keeps bold expanded to cover the corrected word.
  t_merged = RT.preserve_entities("Hello wrld", [RTH.ent("messageEntityBold", 0, 10)], "Hello world", [])
  A.assert_equal [["messageEntityBold", 0, 11]], RTH.summary(t_merged)

  # Swapping emojis that share a UTF-16 high surrogate (😀 U+1F600 -> 😁 U+1F601) never splits the surrogate pair.
  e_merged = RT.preserve_entities("😀 hi", [RTH.ent("messageEntityBold", 0, 2), RTH.ent("messageEntityUnderline", 3, 2)],
                                  "😁 hi", [])
  A.assert_equal [
    ["messageEntityBold", 0, 2],
    ["messageEntityUnderline", 3, 2]
  ], RTH.summary(e_merged)
end
