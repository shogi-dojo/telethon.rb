# frozen_string_literal: true

module Telethon
  # Telethon's _updates package: knowing which updates were seen, finding gaps in them, and asking for
  # the difference when one is found (https://core.telegram.org/api/updates).
  module Updates
    # Telegram sends seq 0 when "it doesn't matter", so 0 means unknown here too.
    NO_SEQ = 0
    BOT_CHANNEL_DIFF_LIMIT = 100_000
    USER_CHANNEL_DIFF_LIMIT = 100
    # > It may be useful to wait up to 0.5 seconds
    POSSIBLE_GAP_TIMEOUT = 0.5
    # Without any update for this long, an entry fetches its difference (the docs say 15 minutes).
    NO_UPDATES_TIMEOUT = 15 * 60

    # Entries of the message box. Telethon keys them with two sentinel objects and channel ids; these
    # are negative so every key is an Integer (channel ids are positive).
    ACCOUNT = -1 # the account-wide pts: private chats and basic groups
    SECRET = -2  # the account-wide qts: secret chats

    # Raised by process_updates when the updates cannot be applied: the difference must be fetched.
    class GapError < StandardError
    end

    # Seconds on a clock that only moves forward; tests replace it.
    class Clock
      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end

    # Telethon's PtsInfo.from_update: [pts, pts_count, entry] of an update, or nil for one that may be
    # applied in any order.
    def self.pts_info(update)
      pts = update["pts"]
      if pts && pts != 0
        count = update["pts_count"] || 0
        message = update["message"]
        peer = message.is_a?(TL::Object) ? message["peer_id"] : nil
        entry = if peer.is_a?(TL::Object) && peer["channel_id"]
                  peer["channel_id"]
                elsif update["channel_id"] && update["channel_id"] != 0
                  update["channel_id"]
                else
                  ACCOUNT
                end
        return [pts, count, entry]
      end
      qts = update["qts"]
      return [qts, 1, SECRET] if qts && qts != 0

      nil
    end

    # Where an update would start in its sequence, to sort a batch (Telethon's _sort_gaps).
    def self.gap_key(update)
      info = pts_info(update)
      info ? info[0] - info[1] : 0
    end

    # A stable sort of [update, self_outgoing] pairs by gap_key, as Python's sorted() is stable.
    def self.sort_pairs(pairs)
      keyed = []
      pairs.each_with_index { |pair, i| keyed << [gap_key(pair[0]), i, pair] }
      keyed.sort! { |a, b| a[0] == b[0] ? a[1] <=> b[1] : a[0] <=> b[0] }
      keyed.map { |k| k[2] }
    end

    # The local pts of an entry, and when to fetch its difference if no update comes before then.
    class State
      attr_accessor :pts, :deadline

      def initialize(pts, deadline)
        @pts = pts
        @deadline = deadline
      end
    end

    # Updates past a gap, held for a moment in case the missing ones arrive (pairs [update, self_outgoing]).
    class PossibleGap
      attr_accessor :deadline, :updates

      def initialize(deadline, updates)
        @deadline = deadline
        @updates = updates
      end
    end

    # Telethon's MessageBox. An update is either applied, skipped as already seen, or held as a possible
    # gap; a gap that does not close within half a second, or an entry silent for 15 minutes, gets its
    # difference fetched (get_difference, get_channel_difference), and the entry's socket updates are
    # ignored meanwhile, since the difference carries them.
    class MessageBox
      attr_reader :map, :possible_gaps, :getting_diff_for, :next_deadline
      attr_accessor :date, :seq
      attr_writer :clock

      def initialize(clock = Clock.new)
        @clock = clock
        @map = {}
        @date = 1 # Telethon: the epoch plus a second
        @seq = NO_SEQ
        @next_deadline = nil
        @possible_gaps = {}
        @getting_diff_for = {} # a set: entry => true, in insertion order
      end

      def now
        @clock.now
      end

      def next_updates_deadline
        now + NO_UPDATES_TIMEOUT
      end

      # A previously saved state: account pts/qts/date/seq and {channel_id => pts}.
      def load(pts, qts, date, seq, channels)
        deadline = next_updates_deadline
        @map = {}
        @map[ACCOUNT] = State.new(pts, deadline) if pts != NO_SEQ
        @map[SECRET] = State.new(qts, deadline) if qts != NO_SEQ
        channels.each { |id, channel_pts| @map[id] = State.new(channel_pts, deadline) }
        @date = date
        @seq = seq
        @next_deadline = ACCOUNT
      end

      # [{"pts", "qts", "date", "seq"}, {channel_id => pts}], to save.
      def session_state
        account = { "pts" => @map[ACCOUNT] ? @map[ACCOUNT].pts : NO_SEQ,
                    "qts" => @map[SECRET] ? @map[SECRET].pts : NO_SEQ, "date" => @date, "seq" => @seq }
        channels = {}
        @map.each { |id, state| channels[id] = state.pts if id.positive? }
        [account, channels]
      end

      def empty?
        !@map.key?(ACCOUNT)
      end

      # The next instant receiving updates should time out at. Entries past their deadline are marked
      # as needing their difference; while any is, this answers now.
      def check_deadlines
        current = now
        return current unless @getting_diff_for.empty?

        deadline = next_updates_deadline
        if !@possible_gaps.empty?
          @possible_gaps.each_value { |gap| deadline = gap.deadline if gap.deadline < deadline }
        elsif @next_deadline && @map.key?(@next_deadline)
          entry_deadline = @map[@next_deadline].deadline
          deadline = entry_deadline if entry_deadline < deadline
        end

        if current >= deadline
          @possible_gaps.each { |entry, gap| @getting_diff_for[entry] = true if current >= gap.deadline }
          @map.each { |entry, state| @getting_diff_for[entry] = true if current >= state.deadline }
          @getting_diff_for.each_key { |entry| @possible_gaps.delete(entry) }
        end
        deadline
      end

      # Resets the no-updates deadline of entries (an array), keeping next_deadline the closest one.
      def reset_deadlines(entries, deadline)
        return if entries.empty?

        last = nil
        entries.each do |entry|
          raise Error, "reset_deadlines on entry #{entry}, which has no state" unless @map.key?(entry)

          @map[entry].deadline = deadline
          last = entry
        end

        if entries.include?(@next_deadline)
          closest = nil
          @map.each { |entry, state| closest = entry if closest.nil? || state.deadline < @map[closest].deadline }
          @next_deadline = closest
        elsif @next_deadline && @map.key?(@next_deadline) && deadline < @map[@next_deadline].deadline
          @next_deadline = last
        end
      end

      def reset_channel_deadline(channel_id, timeout)
        timeout = NO_UPDATES_TIMEOUT if timeout.nil? || timeout.zero?
        reset_deadlines([channel_id], now + timeout)
      end

      # The state from updates.getState or a difference (an updates.state). Right after login, so that
      # older updates are not fetched.
      def set_state(state, reset: true)
        deadline = next_updates_deadline
        if state["pts"] != NO_SEQ || !reset
          @map[ACCOUNT] = State.new(state["pts"], deadline)
        else
          @map.delete(ACCOUNT)
        end
        # Telegram uses the qts for bots, but may reset it back to 0 while applying a difference
        # (Telethon issue #3873): at login 0 means unknown, while applying a difference it means 0.
        if state["qts"] != NO_SEQ || !reset
          @map[SECRET] = State.new(state["qts"], deadline)
        else
          @map.delete(SECRET)
        end
        @date = state["date"]
        @seq = state["seq"]
      end

      # A channel's pts, as getting dialogs learns it, only if none is known yet.
      def try_set_channel_state(id, pts)
        @map[id] = State.new(pts, next_updates_deadline) unless @map.key?(id)
      end

      # Starts getting the difference for an entry, if it has a known state to start from.
      def try_begin_get_diff(entry)
        unless @map.key?(entry)
          raise Error, "a possible gap for entry #{entry}, which has no state" if @possible_gaps.key?(entry)

          return
        end
        @getting_diff_for[entry] = true
        @possible_gaps.delete(entry)
      end

      def end_get_diff(entry)
        raise Error, "end_get_diff on entry #{entry}, which was not getting its difference" unless @getting_diff_for.key?(entry)

        @getting_diff_for.delete(entry)
        reset_deadlines([entry], next_updates_deadline)
      end

      # Applies an Updates value the socket or a request gave. Appends to result the updates to
      # dispatch (not those of a request this client made: self_outgoing) and answers [users, chats].
      # Raises GapError when the difference must be fetched first.
      def process_updates(updates, self_outgoing, result)
        date = updates["date"]
        seq = updates["seq"]
        seq_start = updates["seq_start"]
        users = updates["users"] || []
        chats = updates["chats"] || []

        if date.nil?
          # updatesTooLong is the only one without a date; it is a gap.
          try_begin_get_diff(ACCOUNT)
          raise GapError, "updatesTooLong"
        end
        seq ||= NO_SEQ
        seq_start ||= seq

        list = updates["updates"]
        if list.nil? || list.empty?
          # updateShort is the only one that cannot be dispatched itself and has no updates field.
          list = [updates.is?("updateShort") ? updates["update"] : updates]
        end

        # > For all the other [not updates or updatesCombined] Updates type constructors there is no
        # > need to check seq or change a local state.
        if seq_start != NO_SEQ
          return [users, chats] if @seq + 1 > seq_start # already handled

          if @seq + 1 < seq_start
            try_begin_get_diff(ACCOUNT)
            raise GapError, "seq gap"
          end
        end

        applied = []
        reset = {}
        # Telegram can send updates out of order (readChannelInbox before newChannelMessage with the same
        # pts), so they are sorted first.
        Updates.sort_pairs(list.map { |u| [u, self_outgoing] }).each do |pair|
          update = apply_pts_info(pair[0], pair[1], reset)
          applied << [update, pair[1]] if update
        end
        reset_deadlines(reset.keys, next_updates_deadline)

        unless @possible_gaps.empty?
          # See whether the updates held in gaps can be applied now. One that cannot goes back to the
          # end of its gap, so a full pass keeps the order.
          @possible_gaps.keys.each do |key|
            gap = @possible_gaps[key]
            gap.updates = Updates.sort_pairs(gap.updates)
            gap.updates.size.times do
              pair = gap.updates.shift
              update = apply_pts_info(pair[0], pair[1], nil)
              applied << [update, pair[1]] if update
            end
          end
          @possible_gaps.delete_if { |_, gap| gap.updates.empty? }
        end

        applied.each { |pair| result << pair[0] unless pair[1] }

        if !applied.empty? && @possible_gaps.empty?
          # > If the updates were applied, local Updates state must be updated with seq (unless it's 0)
          # > and date from the constructor.
          @date = date if date != 0
          @seq = seq if seq != NO_SEQ
        end
        [users, chats]
      end

      # Answers the update if its pts follows the local one. Else holds it as a possible gap (unless it
      # was seen already, or its difference is being fetched) and answers nil. reset collects the entries
      # whose no-updates deadline restarts. (Telethon passes it an empty set and tests its truthiness, so
      # its deadlines never reset; this does what it means to.)
      def apply_pts_info(update, self_outgoing, reset)
        if update.is?("updateChannelTooLong")
          try_begin_get_diff(update["channel_id"])
          return nil
        end

        info = Updates.pts_info(update)
        return update unless info # no pts: applies in any order

        pts, count, entry = info
        reset[entry] = true if reset
        return nil if @getting_diff_for.key?(entry)

        if @map.key?(entry)
          local = @map[entry].pts
          return nil if local + count > pts # already handled

          if local + count < pts
            @possible_gaps[entry] ||= PossibleGap.new(now + POSSIBLE_GAP_TIMEOUT, [])
            @possible_gaps[entry].updates << [update, self_outgoing]
            return nil
          end
        end

        if @map.key?(entry)
          @map[entry].pts = pts
        else
          # A channel may start with readChannelInbox (pts 1, count 0) and then newChannelMessage
          # (pts 2, count 1): a count of 0 starts one lower, so the message is not taken as seen.
          start = pts - (count.zero? ? 1 : 0)
          @map[entry] = State.new(start.zero? ? 1 : start, next_updates_deadline)
        end
        update
      end

      # The updates.getDifference to make for the account, if any.
      def get_difference
        [ACCOUNT, SECRET].each do |entry|
          next unless @getting_diff_for.key?(entry)
          raise Error, "getting the difference of entry #{entry}, which has no state" unless @map.key?(entry)

          return TL.make("updates.getDifference", "pts" => @map[ACCOUNT].pts, "date" => @date,
                                                  "qts" => @map[SECRET] ? @map[SECRET].pts : NO_SEQ)
        end
        nil
      end

      # Applies an updates.Difference. Answers [updates, users, chats].
      def apply_difference(diff)
        finish = false
        result = [[], [], []]
        case diff.name
        when "updates.differenceEmpty"
          finish = true
          @date = diff["date"]
          @seq = diff["seq"]
        when "updates.difference"
          finish = true
          result = apply_difference_type(diff)
        when "updates.differenceSlice"
          result = apply_difference_type(diff)
        when "updates.differenceTooLong"
          finish = true
          @map[ACCOUNT].pts = diff["pts"] # its deadline resets as the difference ends
        end
        end_difference if finish
        result
      end

      def apply_difference_type(diff)
        set_state(diff["intermediate_state"] || diff["state"], reset: false)
        updates = difference_updates(diff["other_updates"], [ACCOUNT, SECRET])
        diff["new_messages"].each do |m|
          updates << TL.make("updateNewMessage", "message" => m, "pts" => NO_SEQ, "pts_count" => NO_SEQ)
        end
        diff["new_encrypted_messages"].each do |m|
          updates << TL.make("updateNewEncryptedMessage", "message" => m, "qts" => NO_SEQ)
        end
        [updates, diff["users"], diff["chats"]]
      end

      # The other_updates of a difference. Telethon runs them through process_updates after moving to the
      # difference's state, while the entry is still getting its difference, so every one with a pts reads
      # as handled or as being fetched and is dropped: an edit, deletion or read that only a difference
      # brings (every catch_up) never reaches a handler. Those of the entries the difference is for are
      # past the old local pts by definition, so they are given back; any other (a channel's, in the
      # account's difference) goes through as if from the socket.
      def difference_updates(list, entries)
        result = []
        Updates.sort_pairs(list.map { |u| [u, false] }).each do |pair|
          update = pair[0]
          if update.is?("updateChannelTooLong")
            try_begin_get_diff(update["channel_id"])
            next
          end
          info = Updates.pts_info(update)
          if info.nil? || entries.include?(info[2])
            result << update
          else
            applied = apply_pts_info(update, false, nil)
            result << applied if applied
          end
        end
        result
      end

      def end_difference
        account = @getting_diff_for.key?(ACCOUNT)
        secret = @getting_diff_for.key?(SECRET)
        raise Error, "ending a difference while neither account nor secret is getting one" unless account || secret

        end_get_diff(ACCOUNT) if account
        end_get_diff(SECRET) if secret
      end

      # The channel to get the difference of next, or nil.
      def channel_needing_difference
        @getting_diff_for.each_key { |entry| return entry if entry.positive? }
        nil
      end

      # The updates.getChannelDifference for a channel, given its access hash.
      def get_channel_difference(channel_id, access_hash, bot)
        state = @map[channel_id]
        raise Error, "getting the difference of channel #{channel_id}, which has no state" unless state

        TL.make("updates.getChannelDifference",
                "force" => false, "channel" => TL.make("inputChannel", "channel_id" => channel_id, "access_hash" => access_hash),
                "filter" => TL.make("channelMessagesFilterEmpty"), "pts" => state.pts,
                "limit" => bot ? BOT_CHANNEL_DIFF_LIMIT : USER_CHANNEL_DIFF_LIMIT)
      end

      # A channel whose access hash is unknown cannot get its difference: forget its pts, so the next
      # update sets it again instead of asking for the hash over and over.
      def forget_channel(channel_id)
        end_get_diff(channel_id)
        @map.delete(channel_id)
      end

      # Applies an updates.ChannelDifference. Answers [updates, users, chats].
      def apply_channel_difference(channel_id, diff)
        @possible_gaps.delete(channel_id)
        case diff.name
        when "updates.channelDifferenceEmpty"
          end_get_diff(channel_id)
          @map[channel_id].pts = diff["pts"]
          [[], [], []]
        when "updates.channelDifferenceTooLong"
          pts = diff["dialog"]["pts"]
          @map[channel_id].pts = pts if pts
          reset_channel_deadline(channel_id, diff["timeout"])
          # Its "latest messages" would be a partial answer to what was asked; nothing is given instead.
          [[], [], []]
        else
          end_get_diff(channel_id) if diff["final"]
          @map[channel_id].pts = diff["pts"]
          updates = difference_updates(diff["other_updates"], [channel_id])
          diff["new_messages"].each do |m|
            updates << TL.make("updateNewChannelMessage", "message" => m, "pts" => NO_SEQ, "pts_count" => NO_SEQ)
          end
          reset_channel_deadline(channel_id, nil)
          [updates, diff["users"], diff["chats"]]
        end
      end

      # Ends a channel's difference early: :temporary (server trouble: retry later, pts unchanged) or
      # :banned (the account can no longer read it: forget it).
      def end_channel_difference(channel_id, reason)
        @possible_gaps.delete(channel_id)
        end_get_diff(channel_id)
        @map.delete(channel_id) if reason == :banned
      end
    end
  end
end
