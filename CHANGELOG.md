# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- MTProto crypto: AES-256-IGE and CTR, SHA-512 and PBKDF2-HMAC-SHA512, big-integer math on byte
  strings, Pollard-Brent pq factorization, Telegram's RSA keys and the SRP 2FA check. CRuby uses
  openssl and Integer; the Spinel build uses the C in `native/`, checked byte for byte against them.
