# frozen_string_literal: true

# The C in native/, bound for the Spinel build. CRuby never loads this module's functions: every caller
# checks RUBY_ENGINE first, and Spinel drops the branch that rules it out before analysis.
if RUBY_ENGINE == "spinel"
  module TelethonNative
    ffi_func :tn_aes_ige, %i[ptr ptr long ptr ptr long], :long
    ffi_func :tn_aes_ctr, %i[ptr ptr long ptr ptr], :long
    ffi_func :tn_aes_block, %i[ptr ptr ptr], :long
    ffi_func :tn_sha512, %i[ptr ptr long], :long
    ffi_func :tn_pbkdf2_sha512, %i[ptr long ptr long ptr long long], :long
    ffi_func :tn_bn_mod, %i[ptr ptr long ptr long], :long
    ffi_func :tn_bn_mul, %i[ptr ptr long ptr long], :long
    ffi_func :tn_bn_add, %i[ptr ptr long ptr long], :long
    ffi_func :tn_bn_sub, %i[ptr ptr ptr long], :long
    ffi_func :tn_bn_modpow, %i[ptr ptr long ptr long ptr long], :long
    ffi_func :tn_pq_factor, %i[long], :long
  end
end

module Telethon
  module Crypto
    # Byte strings in and out of IO::Buffers, which is how the Spinel build hands memory to C.
    module Buffers
      module_function

      def of(bytes)
        buffer = IO::Buffer.new(bytes.bytesize.positive? ? bytes.bytesize : 1)
        buffer.set_string(bytes) if bytes.bytesize.positive?
        buffer
      end

      def blank(size)
        IO::Buffer.new(size.positive? ? size : 1)
      end

      def read(buffer, size)
        return "".b if size.zero?

        buffer.get_string(0, size).b
      end
    end
  end
end
