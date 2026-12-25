# Developing telethon.rb

The library is plain Ruby that runs two ways: under CRuby as a gem, and as a native binary compiled
by [Spinel](https://github.com/matz/spinel). Most of the rules below exist because of the second.
They follow `tools/jd/DEVELOPING.md` in japan_dojo_games, which learned them first.

## The loop

```sh
ruby bin/test.rb          # every test, CRuby, well under a second
spin test                 # the gate: each test compiled, its output diffed against CRuby
rake build_native         # build/bin/tg
rake build_linux          # build/linux-{amd64,arm64}/tg: spin pack here, compiled static (musl) in Alpine
rake dist                 # all three binaries, packaged into build/dist with SHA256SUMS
rake test_install         # install.sh against build/dist, here and in Ubuntu 22.04 (needs podman)
rake bench:memory         # peak RSS of a 2 GB upload and download, native and CRuby
```

`rake bench:memory` fails when a transfer goes over `CEILING_MB` (192). Run it after touching uploads,
downloads, the sender or the transport: a part must never be kept once it is sent or written. Each
part is copied a few times on its way (TL, gzip, AES, framing), and neither GC counts those strings
soon enough on its own, so the transfer loops collect every 32 MB (`Client::COLLECT_EVERY`).

A green CRuby run says nothing about the binary. Run `spin test` before you push.

Tests are plain programs that print and raise (`Telethon::Assertions`). There are no `.expected`
snapshots on purpose: without one, `spin test` runs the same file under `ruby` and compares, so every
line a test prints is a parity check. Print what the native code computes.

## Releasing

Bump `lib/telethon/version.rb`, `spin.toml` and `CHANGELOG.md` in a PR. Once it is merged, run
`rake dist test_install`, push the tag `vX.Y.Z`, and create its GitHub release with the files in
`build/dist`. The tag starts `.github/workflows/release.yml`, which pushes the gem to RubyGems.

## Rules for Spinel

- **Require every file literally.** `lib/telethon.rb` lists them all; `bin/test.rb` lists every test,
  and `test/meta_test.rb` checks that list against the directory.
- **No metaprogramming with computed names**: no `eval`, `method_missing`, `define_method` or `send`
  over a runtime name. This is why TL objects are data (see below) rather than generated classes.
- **`rescue Literal => e`** when you read `e`; Spinel types the value from the class written there.
- **Integers are 64-bit.** `spin` has no way to pass `--int-overflow=promote`, so never make an Integer
  past 2**63. Big numbers (DH, RSA, SRP) are big-endian byte strings in `Telethon::Num`, which runs on
  `native/bignum.c` under Spinel and on Integer under CRuby.
- **Never `String#reverse` or `Integer#chr` on binary data.** Under Spinel both treat bytes past 127 as
  UTF-8, `.b` or not: `reverse` keeps multi-byte sequences in order and gives the wrong bytes. Go through
  `unpack("C*")` / `pack("C*")`.
- **No enumerator chains or symbol procs over bytes** (`each_byte.all?(&:zero?)`, `unpack(...).each_with_index.sum`).
  They compile, and then fail at run time once the program grows (`undefined method '[]' for Array`).
  Write the loop.
- **Never `attr_reader :message`** on a class whose objects are read through a value of unknown class (an
  event, which any builder may have built). Spinel types that call as an exception message, a C string,
  and the build fails or the program gets a String. Write `def message` instead. The same for `.call`
  on a variable that may hold a Proc or something else: keep a Proc in a variable of its own.
- **Never call `read(n)` on an object of unknown class.** Spinel dispatches it to `IO::Buffer#read` too,
  which answers an Integer, and the C does not compile. Uploads and socket streams read through `readpartial`
  (File, StringIO and sockets have it) and paths through `File.binread(path, size, offset)`.
- **Never override `self.new` calling `super` on an `Exception` subclass.** Spinel refuses `super` inside
  `self.new` of an exception class; use a factory method (`RPCError.from_rpc`) with literal subclass `new`
  calls instead.
- **Narrow Proc ivars cleanly.** Assign optional Proc attributes with a ternary (`p.is_a?(Proc) ? p : nil`)
  and invoke directly inside `if @proc` (`@proc.call(...)`) so Spinel never sees `.call` on `NilClass`.
- **Native code goes behind `RUBY_ENGINE == "spinel"`.** Spinel drops the branch that the condition
  rules out before it analyses anything, so `require "openssl"` and the `ffi_func` module never meet
  the wrong runtime. Spinel's openssl package has AES-GCM only and links libssl, so AES-IGE/CTR and
  SHA-512 are in `native/` instead.

## Why TL is data and not classes

A class per constructor would be about 2,000 classes at layer 237. Spinel's compile time grows
faster than linearly with that: 200 such classes took 11 s, 500 took 48 s, 2,000 ran four minutes and
failed. So the schema is embedded as data and one `TL::Object` holds a constructor's name and fields.

## Updating the layer

Copy `telethon_generator/data/api.tl` from Telethon's v1 branch into `data/`, then `rake tl:generate`.

## Checked against Telethon

User-facing differences and deliberate departures from Python Telethon are summarized in
[docs/telethon-differences.md](docs/telethon-differences.md). The details below explain how each
oracle checks them.

`test/telethon_parity_test.rb` compares the port with Telethon itself. `rake oracle` runs Telethon (the
exact commit `data/api.tl` came from, pinned in the Rakefile, through `uv`) on fixed inputs: TL
encodings of every request the client sends, a decoded message, the auth-key derivations, RSA,
MTProto 2.0 encryption and the SRP 2FA check. Its randomness is replaced by a fixed stream, and the
bytes it drew go into `test/fixtures/telethon_fixtures.rb` so the Ruby side can use the same ones.
The tests themselves need no Python. Rerun `rake oracle` after updating the layer, and add a case to
both files when the client starts sending something new.

`test/updates_parity_test.rb` does the same for updates. `tools/oracle/telethon_updates.py` runs
scenarios through Telethon's own `MessageBox` (states, gaps, differences, for the account and channels)
and gives fixed updates to its event builders. It writes one trace line per step, and the Ruby test
replays the same operations and must print the same lines. The port departs from Telethon three times, on
purpose, in ways these scenarios do not reach:

- **Deadlines reset on every update.** Telethon passes an empty set to `apply_pts_info` and tests its
  truthiness, so its no-updates deadlines never reset, and each entry fetches its difference every
  15 minutes.
- **A channel's deletions move the channel's pts.** Telethon turns any `messages.affectedMessages`
  into an account-wide update, including that of `channels.deleteMessages`.
- **A difference's other updates reach the handlers.** Telethon runs `other_updates` through
  `process_updates` after moving to the difference's state, while the entry is still marked as getting
  its difference, so every one with a pts is dropped: an edit, a deletion or a read that only a
  difference brings (every `catch_up`) never reaches a handler. An empty list also comes back as the
  empty `Updates` container itself, which the parity test strikes from Telethon's lines.
  `test/updates_test.rb` covers the fix.

`test/objects_parity_test.rb` does it for the parse modes and the custom objects.
`tools/oracle/telethon_objects.py` gives Telethon's markdown and HTML parsers a corpus both ways,
TL messages and dialogs to its custom `Message`, `File`, `Forward`, `Dialog` and `Draft`, and runs
`send_message`, `edit_message`, `forward_messages`, the pins and `send_read_acknowledge` with its
`_call` replaced, recording each request and the random ids it drew. The port departs from it here:

- **A `<pre>` unparses without a stray `{}`.** Telethon's HTML closes it with
  `"{}\n    </code>\n</pre>"`, a format string it never formats.
- **A mention's user is an `inputUser`.** For `[name](tg://user?id=N)` Telethon puts the
  `inputPeerUser` it looked up where the schema asks for an `InputUser`.
- **This account is `inputPeerSelf`.** Telethon takes a message's input sender and chat from its
  entity cache first, which holds the account as an `inputPeerUser` with its hash.
- **HTML character references:** the numeric ones and `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;` and
  `&nbsp;`, not the whole HTML5 table Python's `html.unescape` knows. A reference to a character
  outside the BMP counts as two UTF-16 units, as Telegram counts it; Telethon counts one.
- **`File` is `Telethon::FileInfo`**, so that it does not hide Ruby's `File` inside the gem, and
  `Draft#send` is `send_draft`, as `send` is Ruby's. `FileInfo#id` encodes the Bot API file id.
- **Parse modes are names** (`"markdown"`, `"html"` or `nil`), not objects with `parse` and `unparse`.
- **`get_me` stores the account's id in the session.** An imported Telethon session has none, and
  without it messages to Saved Messages were not outgoing and events could not tell incoming from
  outgoing. It also stores whether the account is a bot, which `is_bot` reads.

`test/chats_parity_test.rb` does it for the dialog and chat methods. `tools/oracle/telethon_chats.py`
scripts Telegram's answers to each case once, in Python; Telethon gets them through its replaced
`_call` (which still resolves the request, as the real one does), and the port gets the same bytes in
the same order. Both must send the same requests, to the same data centers, and answer the same.
`test/chats_test.rb` covers what the oracle cannot run, and the port departs from Telethon here:

- **A basic group's admin without `is_admin`** follows the rights given (any of them true makes an
  admin). Telethon's `edit_admin` means to, but reads `locals()` inside a generator, which raises
  `KeyError` on Python 3.13 and later; the oracle passes `is_admin` for that reason.
- **A basic group's participants stop at `limit`.** Telethon's iterator yields them all.
- **`wait_read` resolves once the read mark reaches the message.** Telethon resolves it when the
  message is at or above the mark, which is backwards.
- **A conversation's timed-out wait is forgotten.** Telethon leaves its cancelled future pending, and the
  next message would set a result on it.
- **`kick_participant` answers `nil`** when the answer has no new message; Telethon answers an empty
  dict.
- **Conversations wait by running the update loop** (`step_updates`) in the calling thread, where
  Telethon awaits a future that its background loop fills. Use them from the thread that runs updates,
  or with none running.
- **`client.action` with a block** answers the block's value, and repeats the action from a thread
  of its own. The client takes a lock around each call and each read of the connection, so that thread
  and the program take turns; the update loop reads in half-second slices to let a call in.
- **Ruby names**: the boolean properties end in `?` (`ParticipantPermissions#admin?`,
  `AdminLogEvent#changed_title?`, `user_unmuted?` for Telethon's `user_unmutted`); a participants
  filter may be given by name (`"channelParticipantsAdmins"`); `get_*` answer a `Telethon::TotalList`
  and `iter_*` answer the total.
- **A message no client was given has no `text`**, as in Telethon (`raw_text` still has it); the port
  used to answer the raw text.

`test/files_parity_test.rb` does it for the file methods. `tools/oracle/telethon_files.py` describes
each case as data (the method, its arguments, the answers), so that Telethon and the port run the very
same call; each case runs in a fresh directory, and the files written (path and sha256), the progress
reported and the requests sent must match. Random ids come from a fixed stream on both sides
(`os.urandom` there, `client.random_source=` here), drawn in the same order: a file id
little-endian (`random_long`), a request's own `random_id` big-endian (`random_id`), as Telethon draws
them. Python's mimetypes tables, with the types Telethon adds, are generated into `lib/telethon/mime.rb`.
The port departs from Telethon here:

- **Downloads are written owner-only**, through a temporary file renamed into place, so a failed
  download leaves nothing behind (Telethon leaves the file it opened, empty or partial); the
  directories made for a path are owner-only too.
- **A name of `.` or `..` counts as no name** when downloading into a directory, so a file is never
  written outside it. Telethon joins it to the directory.
- **An empty file downloads as nothing.** Telethon divides by the chunk count and raises
  `ZeroDivisionError`.
- **CDN downloads work.** Telethon asks the CDN with the account's own auth key and decrypts with IGE.
  The port makes an auth key on the CDN with the CDN's RSA keys (`help.getCdnConfig`), decrypts with
  AES-256-CTR at the part's offset and checks every part against the file's sha256 hashes, as
  https://core.telegram.org/cdn specifies. The key fingerprints and CTR are checked against Telethon's
  `rsa` module and pyaes, and the flow against a scripted CDN in `test/files_test.rb`; no CDN redirect
  has been seen live (Telegram uses them for popular files in large channels).
- **No image resizing, metadata or web documents.** Telethon resizes large images with Pillow and
  reads durations and dimensions with hachoir when they are installed; the oracle runs without them,
  as the port does. `download_media` of a web document (from inline bots) raises, as Telethon does
  without aiohttp. Bot API file ids are resolved via `Utils.resolve_bot_file_id` and accepted by `send_file`.
- **IO objects upload a part at a time**, through `readpartial` (see the Spinel rules), as paths do;
  Telethon reads a stream it cannot seek in whole. An IO that does not know its size (a pipe) is
  spooled to an owner-only temporary file unless `streamed: true` is passed (which streams as
  `inputFileBig` with `file_total_parts: -1` until the final part, as `tg send --file -` does for pipes).
- **Python's `TypeError` and `ValueError` are `ArgumentError`s**, and the `RuntimeError` of a refused
  part a `Telethon::Error`.

## More that Spinel does differently

- **`optparse` does not compile into this program** (a C type error inside Spinel's optparse.rb), so
  `lib/telethon/cli/args.rb` parses the command line. It also takes negative numbers as positionals,
  which chat ids need and OptionParser would read as flags.
- **No `define_singleton_method`**, even in tests: write a small class instead.
- **Read text files with `encoding: "UTF-8"`.** Under a C or empty locale CRuby reads them as US-ASCII,
  and JSON.parse then fails on the first non-ASCII name.
