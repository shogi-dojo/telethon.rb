# frozen_string_literal: true

module Telethon
  # Files only their owner may read, created that way so that no content is ever written world-readable.
  module PrivateFiles
    module_function

    def directory(path)
      Dir.mkdir(path, 0o700) unless Dir.exist?(path)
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
  end
end
