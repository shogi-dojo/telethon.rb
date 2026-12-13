# frozen_string_literal: true

module Telethon
  class Error < StandardError
  end

  # The server's answer did not pass a check MTProto requires; the connection is not to be trusted.
  class SecurityError < Error
  end

  # The transport closed or answered with an error code (e.g. -404 for an unknown auth key).
  class TransportError < Error
    attr_reader :code

    def initialize(message, code = 0)
      super(message)
      @code = code
    end
  end

  # An rpc_error from Telegram, such as FLOOD_WAIT_30 or PHONE_CODE_INVALID.
  # RPCError.from_rpc(code, message, request) returns the matching typed subclass (e.g. FloodWaitError,
  # BadRequestError) while keeping RPCError#name, #value, #migrate? and #flood_wait?.
  class RPCError < Error
    attr_reader :code, :name, :value, :request, :description

    def self.parse_rpc_message(raw_message)
      upper = raw_message.to_s.upcase
      if (m = upper.match(/\AFILE_PART_(\d+)_MISSING\z/))
        ["FILE_PART_X_MISSING", m[1].to_i]
      elsif (m = upper.match(/\AINTERDC_(\d+)_CALL_ERROR\z/))
        ["INTERDC_X_CALL_ERROR", m[1].to_i]
      elsif (m = upper.match(/\AINTERDC_(\d+)_CALL_RICH_ERROR\z/))
        ["INTERDC_X_CALL_RICH_ERROR", m[1].to_i]
      elsif (m = upper.match(/\APREVIOUS_CHAT_IMPORT_ACTIVE_WAIT_(\d+)MIN\z/))
        ["PREVIOUS_CHAT_IMPORT_ACTIVE_WAIT_XMIN", m[1].to_i]
      elsif (m = upper.match(/\AFILE_REFERENCE_(\d+)_(EMPTY|EXPIRED|INVALID)\z/))
        ["FILE_REFERENCE_X_#{m[2]}", m[1].to_i]
      elsif (m = raw_message.to_s.match(/\A(.*?)_(\d+)\z/))
        [m[1], m[2].to_i]
      else
        [raw_message.to_s, 0]
      end
    end

    def self.lookup_description(name, value)
      key = name.upcase
      cap = ErrorData::CAPTURED[key]
      return cap[1].gsub("%{value}", value.to_s) if cap

      entry = ErrorData::EXACT[key]
      return entry[1] if entry

      nil
    end

    def self.from_rpc(code, raw_message, request = "")
      name, _value = parse_rpc_message(raw_message)
      key = name.upcase
      case key
      # Parameterized (regex) errors
      when "FLOOD_WAIT" then FloodWaitError.new(code, raw_message, request)
      when "FLOOD_PREMIUM_WAIT" then FloodPremiumWaitError.new(code, raw_message, request)
      when "FLOOD_TEST_PHONE_WAIT" then FloodTestPhoneWaitError.new(code, raw_message, request)
      when "SLOWMODE_WAIT" then SlowModeWaitError.new(code, raw_message, request)
      when "TAKEOUT_INIT_DELAY" then TakeoutInitDelayError.new(code, raw_message, request)
      when "2FA_CONFIRM_WAIT" then TwoFaConfirmWaitError.new(code, raw_message, request)
      when "PASSWORD_TOO_FRESH" then PasswordTooFreshError.new(code, raw_message, request)
      when "SESSION_TOO_FRESH" then SessionTooFreshError.new(code, raw_message, request)
      when "PHONE_MIGRATE" then PhoneMigrateError.new(code, raw_message, request)
      when "NETWORK_MIGRATE" then NetworkMigrateError.new(code, raw_message, request)
      when "USER_MIGRATE" then UserMigrateError.new(code, raw_message, request)
      when "FILE_MIGRATE" then FileMigrateError.new(code, raw_message, request)
      when "STATS_MIGRATE" then StatsMigrateError.new(code, raw_message, request)
      when "EMAIL_UNCONFIRMED" then EmailUnconfirmedError.new(code, raw_message, request)
      when "FILE_PART_X_MISSING" then FilePartMissingError.new(code, raw_message, request)
      when "INTERDC_X_CALL_ERROR" then InterdcCallErrorError.new(code, raw_message, request)
      when "INTERDC_X_CALL_RICH_ERROR" then InterdcCallRichErrorError.new(code, raw_message, request)
      when "PREVIOUS_CHAT_IMPORT_ACTIVE_WAIT_XMIN" then PreviousChatImportActiveWaitMinError.new(code, raw_message, request)
      # Common exact errors
      when "SESSION_PASSWORD_NEEDED" then SessionPasswordNeededError.new(code, raw_message, request)
      when "PASSWORD_HASH_INVALID" then PasswordHashInvalidError.new(code, raw_message, request)
      when "PHONE_CODE_INVALID" then PhoneCodeInvalidError.new(code, raw_message, request)
      when "PHONE_CODE_EXPIRED" then PhoneCodeExpiredError.new(code, raw_message, request)
      when "PHONE_CODE_EMPTY" then PhoneCodeEmptyError.new(code, raw_message, request)
      when "PHONE_CODE_HASH_EMPTY" then PhoneCodeHashEmptyError.new(code, raw_message, request)
      when "PHONE_NUMBER_INVALID" then PhoneNumberInvalidError.new(code, raw_message, request)
      when "PHONE_NUMBER_UNOCCUPIED" then PhoneNumberUnoccupiedError.new(code, raw_message, request)
      when "PHONE_NUMBER_BANNED" then PhoneNumberBannedError.new(code, raw_message, request)
      when "AUTH_KEY_UNREGISTERED" then AuthKeyUnregisteredError.new(code, raw_message, request)
      when "AUTH_KEY_DUPLICATED" then AuthKeyDuplicatedError.new(code, raw_message, request)
      when "AUTH_RESTART" then AuthRestartError.new(code, raw_message, request)
      when "SESSION_REVOKED" then SessionRevokedError.new(code, raw_message, request)
      when "SESSION_EXPIRED" then SessionExpiredError.new(code, raw_message, request)
      when "CHANNEL_PRIVATE" then ChannelPrivateError.new(code, raw_message, request)
      when "CHANNEL_INVALID" then ChannelInvalidError.new(code, raw_message, request)
      when "CHAT_ADMIN_REQUIRED" then ChatAdminRequiredError.new(code, raw_message, request)
      when "CHAT_WRITE_FORBIDDEN" then ChatWriteForbiddenError.new(code, raw_message, request)
      when "USER_NOT_PARTICIPANT" then UserNotParticipantError.new(code, raw_message, request)
      when "USER_PRIVACY_RESTRICTED" then UserPrivacyRestrictedError.new(code, raw_message, request)
      when "USER_BLOCKED" then UserBlockedError.new(code, raw_message, request)
      when "USER_DEACTIVATED" then UserDeactivatedError.new(code, raw_message, request)
      when "USER_DEACTIVATED_BAN" then UserDeactivatedBanError.new(code, raw_message, request)
      when "USERNAME_NOT_OCCUPIED" then UsernameNotOccupiedError.new(code, raw_message, request)
      when "USERNAME_INVALID" then UsernameInvalidError.new(code, raw_message, request)
      when "PEER_ID_INVALID" then PeerIdInvalidError.new(code, raw_message, request)
      when "MESSAGE_NOT_MODIFIED" then MessageNotModifiedError.new(code, raw_message, request)
      when "MESSAGE_ID_INVALID" then MessageIdInvalidError.new(code, raw_message, request)
      when "MESSAGE_IDS_EMPTY" then MessageIdsEmptyError.new(code, raw_message, request)
      when "MESSAGE_DELETE_FORBIDDEN" then MessageDeleteForbiddenError.new(code, raw_message, request)
      when "MESSAGE_TOO_LONG" then MessageTooLongError.new(code, raw_message, request)
      when "FILE_REFERENCE_EXPIRED" then FileReferenceExpiredError.new(code, raw_message, request)
      when "BOT_METHOD_INVALID" then BotMethodInvalidError.new(code, raw_message, request)
      when "BROADCAST_REQUIRED" then BroadcastRequiredError.new(code, raw_message, request)
      when "RPC_CALL_FAIL" then RpcCallFailError.new(code, raw_message, request)
      when "PHOTO_INVALID_DIMENSIONS" then PhotoInvalidDimensionsError.new(code, raw_message, request)
      when "CODE_INVALID" then CodeInvalidError.new(code, raw_message, request)
      else
        known = ErrorData::EXACT[key] || ErrorData::CAPTURED[key]
        eff_code = known ? known[0] : code.abs
        case eff_code
        when 303 then InvalidDCError.new(code, raw_message, request)
        when 400 then BadRequestError.new(code, raw_message, request)
        when 401 then UnauthorizedError.new(code, raw_message, request)
        when 403 then ForbiddenError.new(code, raw_message, request)
        when 404 then NotFoundError.new(code, raw_message, request)
        when 406 then AuthKeyError.new(code, raw_message, request)
        when 420 then FloodError.new(code, raw_message, request)
        when 500 then ServerError.new(code, raw_message, request)
        when 503 then TimedOutError.new(code, raw_message, request)
        else new(code, raw_message, request)
        end
      end
    end

    def initialize(code, raw_message, request = "")
      @code = code
      @request = request
      @raw_message = raw_message.to_s
      @name, @value = RPCError.parse_rpc_message(@raw_message)
      @description = RPCError.lookup_description(@name, @value)
      text = @description ? "#{@raw_message} (#{code}): #{@description}" : "#{@raw_message} (#{code})"
      text = "#{text} in #{request}" unless request.to_s.empty?
      super(text)
    end

    def message_text
      @raw_message
    end

    def migrate?
      @code == 303 && @name.end_with?("_MIGRATE")
    end

    def flood_wait?
      @name == "FLOOD_WAIT" || @name == "FLOOD_PREMIUM_WAIT"
    end
  end

  # ---- Base RPC error classes by code (Telethon's errors/rpcbaseerrors.py) ----

  class InvalidDCError < RPCError
  end

  class BadRequestError < RPCError
  end

  class UnauthorizedError < RPCError
  end

  class ForbiddenError < RPCError
  end

  class NotFoundError < RPCError
  end

  class AuthKeyError < RPCError
  end

  class FloodError < RPCError
  end

  class ServerError < RPCError
  end

  class TimedOutError < RPCError
  end

  BotTimeout = TimedOutError

  # ---- Parameterized (captured) RPC errors ----

  class FloodWaitError < FloodError
    def seconds
      @value
    end
  end

  class FloodPremiumWaitError < FloodError
    def seconds
      @value
    end
  end

  class FloodTestPhoneWaitError < FloodError
    def seconds
      @value
    end
  end

  class SlowModeWaitError < FloodError
    def seconds
      @value
    end
  end

  class TakeoutInitDelayError < FloodError
    def seconds
      @value
    end
  end

  class TwoFaConfirmWaitError < FloodError
    def seconds
      @value
    end
  end

  class PasswordTooFreshError < BadRequestError
    def seconds
      @value
    end
  end

  class SessionTooFreshError < BadRequestError
    def seconds
      @value
    end
  end

  class PhoneMigrateError < InvalidDCError
    def new_dc
      @value
    end
  end

  class NetworkMigrateError < InvalidDCError
    def new_dc
      @value
    end
  end

  class UserMigrateError < InvalidDCError
    def new_dc
      @value
    end
  end

  class FileMigrateError < InvalidDCError
    def new_dc
      @value
    end
  end

  class StatsMigrateError < InvalidDCError
    def dc
      @value
    end
  end

  class EmailUnconfirmedError < BadRequestError
    def code_length
      @value
    end
  end

  class FilePartMissingError < BadRequestError
    def which
      @value
    end
  end

  class InterdcCallErrorError < ServerError
    def dc
      @value
    end
  end

  class InterdcCallRichErrorError < ServerError
    def dc
      @value
    end
  end

  class PreviousChatImportActiveWaitMinError < AuthKeyError
    def minutes
      @value
    end
  end

  # ---- Common specific RPC errors ----

  class SessionPasswordNeededError < UnauthorizedError
  end

  class PasswordHashInvalidError < BadRequestError
  end

  class PhoneCodeInvalidError < BadRequestError
  end

  class PhoneCodeExpiredError < BadRequestError
  end

  class PhoneCodeEmptyError < BadRequestError
  end

  class PhoneCodeHashEmptyError < BadRequestError
  end

  class PhoneNumberInvalidError < BadRequestError
  end

  class PhoneNumberUnoccupiedError < BadRequestError
  end

  class PhoneNumberBannedError < BadRequestError
  end

  class AuthKeyUnregisteredError < UnauthorizedError
  end

  class AuthKeyDuplicatedError < AuthKeyError
  end

  class AuthRestartError < ServerError
  end

  class SessionRevokedError < UnauthorizedError
  end

  class SessionExpiredError < UnauthorizedError
  end

  class ChannelPrivateError < BadRequestError
  end

  class ChannelInvalidError < BadRequestError
  end

  class ChatAdminRequiredError < BadRequestError
  end

  class ChatWriteForbiddenError < BadRequestError
  end

  class UserNotParticipantError < BadRequestError
  end

  class UserPrivacyRestrictedError < ForbiddenError
  end

  class UserBlockedError < BadRequestError
  end

  class UserDeactivatedError < UnauthorizedError
  end

  class UserDeactivatedBanError < UnauthorizedError
  end

  class UsernameNotOccupiedError < BadRequestError
  end

  class UsernameInvalidError < BadRequestError
  end

  class PeerIdInvalidError < BadRequestError
  end

  class MessageNotModifiedError < BadRequestError
  end

  class MessageIdInvalidError < BadRequestError
  end

  class MessageIdsEmptyError < BadRequestError
  end

  class MessageDeleteForbiddenError < ForbiddenError
  end

  class MessageTooLongError < BadRequestError
  end

  class FileReferenceExpiredError < BadRequestError
  end

  class BotMethodInvalidError < BadRequestError
  end

  class BroadcastRequiredError < BadRequestError
  end

  class RpcCallFailError < ServerError
  end

  class PhotoInvalidDimensionsError < BadRequestError
  end

  class CodeInvalidError < BadRequestError
  end

  # A Conversation's wait ran past its timeout (Telethon raises asyncio.TimeoutError).
  class TimeoutError < Error
  end

  # A Conversation's wait was cancelled, or the conversation used after it was (asyncio.CancelledError).
  class CancelledError < Error
  end

  # An exclusive Conversation was opened in a chat that has one open already.
  class AlreadyInConversationError < Error
  end
end
