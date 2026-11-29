# frozen_string_literal: true

# telethon.rb: a Ruby port of Telethon (https://codeberg.org/Lonami/Telethon).
#
# Every file is named here, literally: a Spinel build resolves requires when it compiles, so a glob or a
# computed path would build a binary missing the file.
require_relative "telethon/version"
require_relative "telethon/crypto/native"
require_relative "telethon/crypto/hashes"
require_relative "telethon/crypto/aes"
require_relative "telethon/crypto/num"
require_relative "telethon/crypto/rsa"
require_relative "telethon/crypto/srp"
require_relative "telethon/cli"
