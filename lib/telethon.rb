# frozen_string_literal: true

# telethon.rb: a Ruby port of Telethon (https://codeberg.org/Lonami/Telethon).
#
# Every file is named here, literally: a Spinel build resolves requires when it compiles, so a glob or a
# computed path would build a binary missing the file.
require_relative "telethon/version"
require_relative "telethon/errors"
require_relative "telethon/crypto/native"
require_relative "telethon/crypto/hashes"
require_relative "telethon/crypto/aes"
require_relative "telethon/crypto/num"
require_relative "telethon/crypto/rsa"
require_relative "telethon/crypto/srp"
require_relative "telethon/tl/binary"
require_relative "telethon/tl/object"
require_relative "telethon/tl/schema"
require_relative "telethon/tl/schema_data"
require_relative "telethon/tl/codec"
require_relative "telethon/network/transport"
require_relative "telethon/network/auth_key"
require_relative "telethon/network/authenticator"
require_relative "telethon/network/state"
require_relative "telethon/network/sender"
require_relative "telethon/private_files"
require_relative "telethon/session"
require_relative "telethon/client"
require_relative "telethon/client/auth"
require_relative "telethon/client/entities"
require_relative "telethon/client/messages"
require_relative "telethon/client/files"
require_relative "telethon/qr"
require_relative "telethon/cli"
