# Troubleshooting

Common issues and how to fix them.

## "The session is not logged in" (exit code 3)

`tg` cannot find a valid session in `$TG_HOME` (default `~/.config/tg`), or Telegram revoked the auth key.

- Run `tg login` (or `tg login --qr`) in an interactive terminal. Over SSH, allocate a PTY with `ssh -t`.
- If you store your session in a non-default directory, make sure `TG_HOME` is exported in your shell or cron environment.
- For bots, pass `TG_BOT_TOKEN` (and `TG_API_ID` / `TG_API_HASH` if `config.json` does not exist yet) and run `tg login --bot-token`.

## `FLOOD_WAIT_N` (exit code 4)

Telegram rate-limited the request and requires waiting `N` seconds before trying again. `tg` prints:

```text
Telegram refused: wait 120 seconds (FLOOD_WAIT_120)
```

- Wait at least `N` seconds before retrying; retrying early extends the cooldown.
- For large exports, use `tg export --limit` with `--before` (or `client.takeout` in Ruby) and avoid rapid loops of writes or username lookups.
- In Ruby, rescue `Telethon::FloodWaitError` and read `e.seconds`.

## `AUTH_KEY_DUPLICATED` (exit code 4)

The same session (`session.json` or `StringSession`) is being used from two different IP addresses or processes at the same time. Telegram permanently invalidates the session when this happens.

- Never share one session file across two machines or concurrent workers.
- Create a separate session per machine (`tg login` on each host, or a separate `TG_HOME` per account/device).
- If a session is already invalidated, remove `session.json` and log in again with `tg login`.

## Connection failures and proxies (exit code 5)

`tg` prints `Connection failed: ...` when it cannot reach Telegram's data centers after automatic reconnect attempts.

- Check network reachability to Telegram on port `443`.
- If Telegram is blocked or requires a proxy on your network, set `TG_PROXY`:
  ```sh
  export TG_PROXY="socks5://127.0.0.1:1080"
  tg whoami
  ```
- Supported schemes: `socks5://[user:pass@]host:port`, `http://[user:pass@]host:port`, and `mtproxy://secret@host:port` (32-hex plain secret or 34-hex `dd`-prefixed secret; FakeTLS `ee` secrets are not supported).
- If only plain web traffic gets out, try the HTTP transport, and to tell a network problem from an
  account problem, try another transport:

  ```bash
  TG_CONNECTION=http tg whoami
  TG_CONNECTION=tcp_full tg whoami
  ```

- If `TG_PROXY` is malformed, `tg` exits with code 1 and refuses without echoing your proxy password.
- In Ruby, try switching the transport codec (for example `connection: :http` or `connection: :full`) if a firewall drops obfuscated TCP connections.

## macOS quarantine / "cannot be opened because the developer cannot be verified"

`install.sh` automatically runs `xattr -d com.apple.quarantine` on macOS. If you downloaded an archive manually in a browser and macOS blocks `tg`, clear the quarantine attribute yourself:

```sh
xattr -d com.apple.quarantine ~/.local/bin/tg
```

## Memory usage on large uploads or downloads

`telethon.rb` streams files one 512 KB chunk at a time and runs periodic garbage collection (`Client::COLLECT_EVERY = 32 MB`), keeping peak RSS well under 192 MB even for 2 GB transfers.

- When uploading from Ruby, pass a file path (`String`) or a seekable `File` / IO object rather than reading the whole file into a `String` first.
- When uploading from a pipe (such as `tg send me "log" --file -`), `telethon.rb` spools the stream to an owner-only temporary file in `Dir.tmpdir` so Telegram can be told the part count up front. Ensure your temp directory has enough free disk space for the file.

## How to report a bug

Open an issue at <https://github.com/shogi-dojo/telethon.rb/issues> and include:

1. `tg --version` (or `ruby -rtelethon -e 'puts Telethon::VERSION'`).
2. Your OS, architecture, and whether you are using the native binary or the Ruby gem.
3. The exact command or minimal Ruby script and the error output / exit code.

**Never paste `config.json`, `session.json`, a `StringSession`, an `api_hash`, a bot token, or a proxy password into an issue or chat.** Anyone with your session file owns your Telegram account.
