# Developing telethon.rb

The library is plain Ruby that runs two ways: under CRuby as a gem, and as a native binary compiled
by [Spinel](https://github.com/matz/spinel). Most of the rules below exist because of the second.
They follow `tools/jd/DEVELOPING.md` in japan_dojo_games, which learned them first.

## The loop

```sh
ruby bin/test.rb          # every test, CRuby, well under a second
spin test                 # the gate: each test compiled, its output diffed against CRuby
rake build_native         # build/bin/tg
```

A green CRuby run says nothing about the binary. Run `spin test` before you push.

Tests are plain programs that print and raise (`Telethon::Assertions`). There are no `.expected`
snapshots on purpose: without one, `spin test` runs the same file under `ruby` and compares, so every
line a test prints is a parity check. Print what the native code computes.

## Rules for Spinel

- **Require every file literally.** `lib/telethon.rb` lists them all; `bin/test.rb` lists every test,
  and `test/meta_test.rb` checks that list against the directory.
- **No metaprogramming with computed names**: no `eval`, `method_missing`, `define_method` or `send`
  over a runtime name. This is why TL objects are data (see below) rather than generated classes.
- **`rescue Literal => e`** when you read `e`; Spinel types the value from the class written there.
- **Integers are 64-bit.** `spin` has no way to pass `--int-overflow=promote`, so never make an Integer
  past 2**63. Big numbers (DH, RSA, SRP) are big-endian byte strings in `Telethon::Num`, which runs on
  `native/bignum.c` under Spinel and on Integer under CRuby.
- **No enumerator chains or symbol procs over bytes** (`each_byte.all?(&:zero?)`, `unpack(...).each_with_index.sum`).
  They compile, and then fail at run time once the program grows (`undefined method '[]' for Array`).
  Write the loop.
- **Native code goes behind `RUBY_ENGINE == "spinel"`.** Spinel drops the branch that the condition
  rules out before it analyses anything, so `require "openssl"` and the `ffi_func` module never meet
  the wrong runtime. Spinel's openssl package has AES-GCM only and links libssl, so AES-IGE/CTR and
  SHA-512 are in `native/` instead.

## Why TL is data and not classes

A class per constructor would be about 2,000 classes at layer 234. Spinel's compile time grows
faster than linearly with that: 200 such classes took 11 s, 500 took 48 s, 2,000 ran four minutes and
failed. So the schema is embedded as data and one `TL::Object` holds a constructor's name and fields.

## Updating the layer

Copy `telethon_generator/data/api.tl` from Telethon's v1 branch into `data/`, then `rake tl:generate`.
