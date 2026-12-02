# Getting Started

This guide takes you from a fresh install to sending and reading your first messages in under five minutes.

## 1. Get a Telegram API ID and API hash

MTProto clients authenticate as an application registered to your Telegram account:

1. Open <https://my.telegram.org> and sign in with your phone number.
2. Go to **API development tools** and create an application (the name and platform do not matter).
3. Copy your numeric **App api_id** (for example `12345`) and 32-character **App api_hash** (for example `0123456789abcdef0123456789abcdef`).

Keep your API hash private, and never commit it to git.

## 2. Log in with `tg login`

`tg login` asks for your API ID and API hash once, stores them in `~/.config/tg/config.json` (mode `0600`), and guides you through login.

### Phone number + login code

```sh
tg login
```

Enter your phone number in international format (`+15551234567`), then enter the code Telegram sends to your active Telegram app (or press Enter to resend). If two-step verification (2FA) is enabled, `tg` prompts for your password without echoing it.

### QR code (no SMS or code needed)

```sh
tg login --qr
```

Scan the terminal QR code from your phone under **Settings → Devices → Link Desktop Device**. If your account has 2FA enabled, `tg` prompts for your 2FA password after you confirm the scan.

### Bot account (`--bot-token`)

Bot tokens are read from `TG_BOT_TOKEN` or stdin — never passed as a command-line argument (so they never appear in `ps` or shell history):

```sh
export TG_API_ID=12345
export TG_API_HASH=0123456789abcdef0123456789abcdef
export TG_BOT_TOKEN="123456789:EXAMPLE_BOT_TOKEN"
tg login --bot-token
```

Or pipe the token via stdin:

```sh
printf '%s\n' "$TG_BOT_TOKEN" | tg login --bot-token
```

## 3. Where the session lives (and why it is sensitive)

By default, `tg` stores your credentials and session in `~/.config/tg`:

- `config.json` — API ID, API hash, and account username (mode `0600`)
- `session.json` — data center, MTProto auth key, and update state (mode `0600`)
- `entities.json` — cached peer access hashes (mode `0600`)

Set `TG_HOME` to keep separate accounts or isolated sessions:

```sh
TG_HOME=~/.config/tg-work tg login
TG_HOME=~/.config/tg-work tg whoami
```

> **The session is the whole account.** Anyone who can read `session.json` (or an exported `StringSession`) has full access to your Telegram account without needing your phone or 2FA password. Every file `tg` writes is owner-only (`0600` in a `0700` directory). Never paste a session file or session string into a bug report, chat, or repository.

To end a session cleanly and delete the local files, run `tg logout`.

## 4. Your first commands

Check who you are logged in as:

```sh
tg whoami
```

List your recent chats:

```sh
tg chats --limit 10
```

Send a message to Saved Messages (`me`):

```sh
tg send me "hello from tg"
```

Read your latest messages in Saved Messages:

```sh
tg read me --limit 5
```

Every command supports `--json` for scripting:

```sh
tg chats --limit 5 --json | jq '.[].name'
```

See the full [CLI Reference](cli.md) for all commands, options, and JSON output shapes.

## 5. Importing an existing Telethon session

Already using Python Telethon? You can take over an existing SQLite `.session` file without logging in again (requires `sqlite3` on `PATH`):

```sh
tg import-session /path/to/account.session
```

Or import a Telethon `StringSession` from an environment variable or stdin (never pass the string as an argument):

```sh
TG_SESSION_STRING="1..." tg import-session --string
```

To export your current `tg` session back to a Telethon-compatible `StringSession`:

```sh
tg export-session > session.txt
```

(`tg export-session` writes a security warning to stderr and prints the session string on stdout only.)

## 6. Using a proxy (`TG_PROXY`)

Set `TG_PROXY` to connect through a SOCKS5 proxy, HTTP CONNECT proxy, or MTProxy:

```sh
# SOCKS5 (with optional username and password)
export TG_PROXY="socks5://127.0.0.1:1080"
export TG_PROXY="socks5://user:pass@proxy.example.com:1080"

# HTTP CONNECT
export TG_PROXY="http://proxy.example.com:8080"

# MTProxy (32-hex plain secret or 34-hex dd-prefixed secret)
export TG_PROXY="mtproxy://0123456789abcdef0123456789abcdef@proxy.example.com:443"

tg whoami
```

In Ruby, pass `proxy:` to `Telethon::Client.new` or call `client.set_proxy(...)` — see [Library Guide](library.md#proxies-and-transports).
