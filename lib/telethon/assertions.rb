# frozen_string_literal: true

module Telethon
  # A dependency-free test helper. Each test runs as its file loads and raises on its first failed
  # assertion, so a non-zero exit fails both `spin test` and plain ruby. It lives in the package rather
  # than in test/, because spin treats every test/*.rb as a program of its own.
  module Assertions
    class Failure < StandardError
    end

    module_function

    def test(name)
      yield
      puts "ok - #{name}"
    rescue StandardError => e
      raise Failure, "#{name}: #{e.class}: #{e.message}"
    end

    def assert(value, message = "expected a truthy value")
      raise Failure, message unless value
    end

    def assert_equal(expected, actual)
      return if expected == actual

      raise Failure, "expected #{expected.inspect}, got #{actual.inspect}"
    end
  end
end
