# telethon.rb

A Ruby port of [Telethon](https://codeberg.org/Lonami/Telethon), the Python MTProto client by
Lonami, with a `tg` command line. It logs in as a Telegram **user account** (not a bot), so it can
read chat history and delete messages of any age, which the Bot API can't.

It is a port of the parts of Telethon a user-account CLI needs, not all of it. The original, and its
full documentation, is at <https://codeberg.org/Lonami/Telethon> (docs: <https://docs.telethon.dev>).

- Pure Ruby, zero runtime dependencies (the standard library's `openssl`, `socket`, `zlib`, `json`).
- Also compiles to a standalone native binary with [Spinel](https://github.com/matz/spinel), matz's
  Ruby AOT compiler. The binary links nothing but the system C library.
- API layer 234, the schema of Telethon v1.46.

Status: in development. See [CHANGELOG.md](CHANGELOG.md) for what works so far.

## Install

```sh
gem install telethon
```

Or build the native binary from a checkout (needs Spinel, see [DEVELOPING.md](DEVELOPING.md)):

```sh
rake build_native     # -> build/bin/tg
```

## License

MIT, like Telethon. See [LICENSE](LICENSE), which carries Telethon's copyright notice as well as this
project's, because this is a derived work. `data/api.tl` and `data/mtproto.tl` are Telethon's.
