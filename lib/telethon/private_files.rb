# frozen_string_literal: true

module Telethon
  # Files only their owner may read, created that way so that no content is ever written world-readable.
  module PrivateFiles
    module_function

    # Missing directories above it are made owner-only too (an account's TG_HOME/accounts/NAME).
    def directory(path)
      unless Dir.exist?(path)
        parents(path)
        Dir.mkdir(path, 0o700)
      end
      File.chmod(0o700, path)
      path
    end

    # Writes through a temporary file and a rename, so a crash leaves the old file whole.
    def write(path, content)
      temporary = "#{path}.tmp"
      File.open(temporary, File::WRONLY | File::CREAT | File::TRUNC, 0o600) do |file|
        file.chmod(0o600)
        file.write(content)
      end
      File.rename(temporary, path)
      path
    end

    # Writes what the block gives the file through a temporary file, renamed into place at the end and
    # removed if the block fails. Missing directories above it are made owner-only.
    def stream(path)
      parents(path)
      temporary = "#{path}.tmp"
      begin
        File.open(temporary, File::WRONLY | File::CREAT | File::TRUNC, 0o600) do |file|
          file.chmod(0o600)
          yield file
        end
        File.rename(temporary, path)
      ensure
        File.delete(temporary) if File.exist?(temporary)
      end
      path
    end

    def parents(path)
      dir = File.dirname(path)
      return if dir == path || Dir.exist?(dir)

      parents(dir)
      Dir.mkdir(dir, 0o700)
    end
  end
end
