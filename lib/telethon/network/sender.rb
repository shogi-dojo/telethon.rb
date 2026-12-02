# frozen_string_literal: true

require "zlib"

module Telethon
  module Network
    # Sends requests over one encrypted connection and waits for their results. Telethon's sender is
    # asynchronous; a CLI calls one request at a time, so this one is synchronous: it sends, then reads
    # until the answer to that message comes, handling everything else the server says on the way
    # (salts, clock, acks, containers, updates).
    class Sender
      INIT_LAYER = "invokeWithLayer"
      MAX_RESENDS = 5
      # How long Telegram may hold an http_wait open, in ms, before answering with nothing.
      HTTP_MAX_WAIT = 25_000

      attr_reader :state, :transport, :updates

      def initialize(transport, state)
        @transport = transport
        @state = state
        @pending_acks = []
        @updates = []
        @answers = {}
        @wrapper = nil
      end

      # Every request goes inside this one until the first succeeds (invokeWithLayer(initConnection)).
      def wrap_first(&block)
        @wrapper = block
      end

      # Calls a TL function and answers its result, or raises RPCError.
      def call(request)
        body = TL.encode(request)
        inner = request
        inner = inner["query"] while inner.is_a?(TL::Object) && inner.is?("invokeWithTakeout")
        if @wrapper
          body = @wrapper.call(body)
          result = send_and_wait(body, inner.name)
          @wrapper = nil
          return result
        end
        send_and_wait(body, inner.name)
      end

      # Reads what the server sends for up to timeout seconds (updates, for QR login). Answers the
      # updates gathered so far, and clears them.
      def poll(timeout)
        deadline = Time.now.to_f + timeout
        while Time.now.to_f < deadline
          poll_http if http_transport?
          break unless @transport.ready?([deadline - Time.now.to_f, 0.05].max)

          receive_one
        end
        flush_acks
        taken = @updates
        @updates = []
        taken
      end

      # The updates read while waiting for answers, cleared.
      def take_updates
        taken = @updates
        @updates = []
        taken
      end

      private

      def send_and_wait(body, function_name)
        resends = 0
        loop do
          flush_acks
          msg_id = @state.next_msg_id
          @transport.send_packet(@state.encrypt(msg_id, @state.next_seq_no(true), gzip_if_smaller(body)))
          @answers.delete(msg_id)
          receive_one until @answers.key?(msg_id)
          answer = @answers.delete(msg_id)
          return read_answer(answer, function_name) unless answer.is_a?(Symbol)

          resends += 1
          raise TransportError, "gave up on #{function_name} after #{resends} resends" if resends > MAX_RESENDS
        end
      end

      def read_answer(answer, function_name)
        data = answer
        if data.byteslice(0, 4).unpack1("L<") == TL::GZIP_PACKED
          data = Zlib.gunzip(TL::Reader.new(data.byteslice(4, data.bytesize - 4)).tl_bytes)
        end
        reader = TL::Reader.new(data)
        if data.byteslice(0, 4).unpack1("L<") == 0x2144ca19 # rpc_error
          reader.uint
          code = reader.int
          raise RPCError.from_rpc(code, reader.tl_string, function_name)
        end
        TL.read_result(reader, function_name)
      rescue Zlib::Error => e
        raise TransportError, "bad gzip in the answer to #{function_name}: #{e.message}"
      end

      def receive_one
        poll_http if http_transport?
        packet = @transport.recv_packet
        return if packet.empty? # an HTTP answer with nothing pending

        msg_id, seq_no, body = @state.decrypt(packet)
        handle(msg_id, seq_no, body)
      end

      # Telegram's HTTP transport only answers requests: when every POST has been answered and the
      # result is still to come, ask for it with http_wait (Telegram holds the answer up to max_wait ms).
      def http_transport?
        transport = @transport
        transport.respond_to?(:http?) && transport.http?
      end

      def poll_http
        return if @transport.outstanding.positive?

        wait = TL.encode(TL.make("http_wait", "max_delay" => 0, "wait_after" => 0, "max_wait" => HTTP_MAX_WAIT))
        @transport.send_packet(@state.encrypt(@state.next_msg_id, @state.next_seq_no(false), wait))
      end

      def handle(msg_id, seq_no, body)
        @pending_acks << msg_id if seq_no.odd?
        handle_body(msg_id, body)
      end

      def handle_body(msg_id, body)
        reader = TL::Reader.new(body)
        id = reader.uint
        case id
        when TL::MSG_CONTAINER
          reader.int.times do
            inner_id = reader.long
            inner_seq = reader.int
            length = reader.int
            handle(inner_id, inner_seq, reader.bytes(length))
          end
        when TL::RPC_RESULT
          req_msg_id = reader.long
          @answers[req_msg_id] = reader.rest
        when TL::GZIP_PACKED
          handle_body(msg_id, Zlib.gunzip(reader.tl_bytes))
        else
          handle_service(msg_id, TL.read_with_id(reader, id))
        end
      end

      def handle_service(msg_id, object)
        return @updates << object unless object.is_a?(TL::Object)

        case object.name
        when "bad_server_salt"
          @state.salt = object["new_server_salt"]
          @answers[object["bad_msg_id"]] = :resend
        when "bad_msg_notification"
          code = object["error_code"]
          if [16, 17].include?(code)
            @state.update_time_offset(msg_id)
          elsif [32, 33].include?(code)
            @state.reset
          else
            raise SecurityError, "bad_msg_notification #{code}"
          end
          @answers[object["bad_msg_id"]] = :resend
        when "new_session_created"
          @state.salt = object["server_salt"]
        when "pong"
          # A ping is answered with a bare pong rather than an rpc_result; its msg_id names the ping.
          @answers[object["msg_id"]] = TL.encode(object)
        when "msgs_ack", "msg_detailed_info", "msg_new_detailed_info", "future_salts"
          nil
        else
          @updates << object
        end
      end

      def flush_acks
        return if @pending_acks.empty?

        ack = TL.encode(TL.make("msgs_ack", "msg_ids" => @pending_acks))
        @pending_acks = []
        @transport.send_packet(@state.encrypt(@state.next_msg_id, @state.next_seq_no(false), ack))
      end

      def gzip_if_smaller(body)
        return body if body.bytesize < 512

        packed = TL::Writer.new.uint(TL::GZIP_PACKED).tl_bytes(Zlib.gzip(body)).to_s
        packed.bytesize < body.bytesize ? packed : body
      end
    end
  end
end
