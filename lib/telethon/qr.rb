# frozen_string_literal: true

module Telethon
  # A QR code encoder for the login URL (`tg login --qr`): byte mode, error correction level M,
  # versions 1 to 15, as Python's qrcode makes by default. Written out because a native build can use
  # no gem; test/telethon_parity_test.rb checks it against qrcode itself.
  class QR
    # Per version at level M: [ec codewords per block, [[blocks, data codewords], ...]].
    BLOCKS = [
      nil,
      [10, [[1, 16]]], [16, [[1, 28]]], [26, [[1, 44]]], [18, [[2, 32]]], [24, [[2, 43]]],
      [16, [[4, 27]]], [18, [[4, 31]]], [22, [[2, 38], [2, 39]]], [22, [[3, 36], [2, 37]]],
      [26, [[4, 43], [1, 44]]], [30, [[1, 50], [4, 51]]], [22, [[6, 36], [2, 37]]],
      [22, [[8, 37], [1, 38]]], [24, [[4, 40], [5, 41]]], [24, [[5, 41], [5, 42]]]
    ].freeze
    ALIGNMENT = [
      nil, [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46],
      [6, 28, 50], [6, 30, 54], [6, 32, 58], [6, 34, 62], [6, 26, 46, 66], [6, 26, 48, 70]
    ].freeze
    REMAINDER = [0, 0, 7, 7, 7, 7, 7, 0, 0, 0, 0, 0, 0, 0, 3, 3].freeze
    LEVEL_M = 0 # the two format bits of level M

    attr_reader :version, :mask, :size

    # mask: nil picks the one with the lowest penalty, as the spec (and qrcode) do.
    def initialize(text, mask: nil)
      data = text.b
      @version = (1..15).find { |v| capacity(v) >= data.bytesize }
      raise ArgumentError, "#{data.bytesize} bytes do not fit a version 15 QR code" unless @version

      @size = (@version * 4) + 17
      bits = codewords(data)
      if mask
        @mask = mask
        @modules = build(bits, mask)
      else
        best = nil
        (0..7).each do |m|
          grid = build(bits, m)
          score = penalty(grid)
          next if best && score >= best[0]

          best = [score, m, grid]
        end
        @mask = best[1]
        @modules = best[2]
      end
    end

    def dark?(row, col)
      @modules[row][col] == 1
    end

    def rows
      @modules
    end

    # Two module rows per text line, as qrcode's print_ascii(invert=True) draws them for a dark terminal.
    def to_terminal(border: 1)
      # invert: light modules are drawn, dark ones left blank (a no-break space, as qrcode draws them)
      chars = ["█", "▄", "▀", " "]
      lines = []
      r = -border
      while r < @size + border
        line = +""
        (-border...(@size + border)).each do |c|
          line << chars[module_at(r, c, border) + (module_at(r + 1, c, border) << 1)]
        end
        lines << line
        r += 2
      end
      "#{lines.join("\n")}\n"
    end

    private

    def module_at(row, col, border)
      return 1 if border.positive? && [row, col].max >= @size + border
      return 0 if row.negative? || col.negative? || row >= @size || col >= @size

      @modules[row][col]
    end

    def data_codewords(version)
      BLOCKS[version][1].sum { |count, size| count * size }
    end

    def capacity(version)
      data_codewords(version) - (version < 10 ? 2 : 3)
    end

    # The data and error-correction codewords, interleaved, as a bit array.
    def codewords(data)
      bits = []
      push = lambda do |value, length|
        (length - 1).downto(0) { |i| bits << ((value >> i) & 1) }
      end
      push.call(4, 4) # byte mode
      push.call(data.bytesize, @version < 10 ? 8 : 16)
      data.each_byte { |b| push.call(b, 8) }
      total = data_codewords(@version) * 8
      [4, total - bits.size].min.times { bits << 0 }
      bits << 0 until (bits.size % 8).zero?
      pad = [0xec, 0x11]
      i = 0
      while bits.size < total
        push.call(pad[i % 2], 8)
        i += 1
      end
      bytes = []
      bits.each_slice(8) { |slice| bytes << slice.reduce(0) { |acc, bit| (acc << 1) | bit } }

      ec_size, groups = BLOCKS[@version]
      blocks = []
      offset = 0
      groups.each do |count, size|
        count.times do
          blocks << bytes[offset, size]
          offset += size
        end
      end
      ecs = blocks.map { |block| reed_solomon(block, ec_size) }
      out = []
      blocks.map(&:size).max.times { |k| blocks.each { |block| out << block[k] if k < block.size } }
      ec_size.times { |k| ecs.each { |ec| out << ec[k] } }
      result = []
      out.each { |b| 7.downto(0) { |j| result << ((b >> j) & 1) } }
      REMAINDER[@version].times { result << 0 }
      result
    end

    def gf_tables
      @gf_tables ||= begin
        exp = Array.new(512, 0)
        log = Array.new(256, 0)
        x = 1
        255.times do |i|
          exp[i] = x
          log[x] = i
          x <<= 1
          x ^= 0x11d if x > 255
        end
        (255...512).each { |i| exp[i] = exp[i - 255] }
        [exp, log]
      end
    end

    def gf_mul(a, b)
      return 0 if a.zero? || b.zero?

      exp, log = gf_tables
      exp[log[a] + log[b]]
    end

    def reed_solomon(data, ec_size)
      exp, = gf_tables
      gen = [1]
      ec_size.times do |i|
        next_gen = Array.new(gen.size + 1, 0)
        gen.each_with_index do |g, j|
          next_gen[j] ^= g
          next_gen[j + 1] ^= gf_mul(g, exp[i])
        end
        gen = next_gen
      end
      rem = data + Array.new(ec_size, 0)
      data.size.times do |i|
        factor = rem[i]
        next if factor.zero?

        gen.each_with_index { |g, j| rem[i + j] ^= gf_mul(g, factor) }
      end
      rem[data.size, ec_size]
    end

    def build(bits, mask)
      n = @size
      grid = Array.new(n) { Array.new(n, 0) }
      reserved = Array.new(n) { Array.new(n, false) }
      set = lambda do |r, c, v|
        grid[r][c] = v
        reserved[r][c] = true
      end

      [[0, 0], [0, n - 7], [n - 7, 0]].each do |r0, c0|
        (-1..7).each do |dr|
          (-1..7).each do |dc|
            r = r0 + dr
            c = c0 + dc
            next if r.negative? || c.negative? || r >= n || c >= n

            on = (0..6).cover?(dr) && (0..6).cover?(dc) &&
                 (dr.zero? || dr == 6 || dc.zero? || dc == 6 || ((2..4).cover?(dr) && (2..4).cover?(dc)))
            set.call(r, c, on ? 1 : 0)
          end
        end
      end
      (8...(n - 8)).each do |i|
        set.call(6, i, i.even? ? 1 : 0)
        set.call(i, 6, i.even? ? 1 : 0)
      end
      centers = ALIGNMENT[@version]
      centers.each do |r|
        centers.each do |c|
          next if reserved[r][c]

          (-2..2).each do |dr|
            (-2..2).each do |dc|
              set.call(r + dr, c + dc, [dr.abs, dc.abs].max != 1 ? 1 : 0)
            end
          end
        end
      end
      # Format and version areas, filled in last.
      (0..8).each do |i|
        reserved[8][i] = true
        reserved[i][8] = true
      end
      (0..7).each do |i|
        reserved[8][n - 1 - i] = true
        reserved[n - 1 - i][8] = true
      end
      if @version >= 7
        6.times do |i|
          3.times do |j|
            reserved[i][n - 11 + j] = true
            reserved[n - 11 + j][i] = true
          end
        end
      end

      k = 0
      col = n - 1
      upward = true
      while col.positive?
        col -= 1 if col == 6
        n.times do |step|
          row = upward ? n - 1 - step : step
          2.times do |side|
            c = col - side
            next if reserved[row][c]

            bit = k < bits.size ? bits[k] : 0
            k += 1
            bit ^= 1 if masked?(mask, row, c)
            grid[row][c] = bit
          end
        end
        upward = !upward
        col -= 2
      end

      place_format(grid, mask)
      place_version(grid) if @version >= 7
      grid
    end

    def masked?(mask, r, c)
      case mask
      when 0 then ((r + c) % 2).zero?
      when 1 then (r % 2).zero?
      when 2 then (c % 3).zero?
      when 3 then ((r + c) % 3).zero?
      when 4 then (((r / 2) + (c / 3)) % 2).zero?
      when 5 then (((r * c) % 2) + ((r * c) % 3)).zero?
      when 6 then ((((r * c) % 2) + ((r * c) % 3)) % 2).zero?
      else ((((r + c) % 2) + ((r * c) % 3)) % 2).zero?
      end
    end

    def bch(value, generator, degree)
      v = value << degree
      top = generator.bit_length - 1
      (value.bit_length + degree - 1).downto(top) do |i|
        v ^= generator << (i - top) if v[i] == 1
      end
      (value << degree) | v
    end

    def place_format(grid, mask)
      n = @size
      format = bch((LEVEL_M << 3) | mask, 0x537, 10) ^ 0x5412
      15.times do |i|
        bit = (format >> i) & 1
        # Around the top-left finder.
        if i < 6
          grid[i][8] = bit
        elsif i < 8
          grid[i + 1][8] = bit
        else
          grid[n - 15 + i][8] = bit
        end
        # Split between the top-right and bottom-left finders.
        if i < 8
          grid[8][n - 1 - i] = bit
        elsif i < 9
          grid[8][15 - i] = bit
        else
          grid[8][15 - i - 1] = bit
        end
      end
      grid[n - 8][8] = 1 # the dark module
    end

    def place_version(grid)
      n = @size
      info = bch(@version, 0x1f25, 12)
      18.times do |i|
        bit = (info >> i) & 1
        grid[i / 3][(i % 3) + n - 11] = bit
        grid[(i % 3) + n - 11][i / 3] = bit
      end
    end

    # The spec's four penalty rules.
    def penalty(grid)
      n = @size
      score = 0
      [false, true].each do |transpose|
        n.times do |a|
          run = 1
          (1...n).each do |b|
            prev = transpose ? grid[b - 1][a] : grid[a][b - 1]
            cur = transpose ? grid[b][a] : grid[a][b]
            if cur == prev
              run += 1
            else
              score += run - 2 if run >= 5
              run = 1
            end
          end
          score += run - 2 if run >= 5
        end
      end
      (n - 1).times do |r|
        (n - 1).times do |c|
          v = grid[r][c]
          score += 3 if v == grid[r][c + 1] && v == grid[r + 1][c] && v == grid[r + 1][c + 1]
        end
      end
      patterns = [[1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0], [0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1]]
      n.times do |a|
        (0..(n - 11)).each do |b|
          row = Array.new(11) { |i| grid[a][b + i] }
          col = Array.new(11) { |i| grid[b + i][a] }
          score += 40 if patterns.include?(row)
          score += 40 if patterns.include?(col)
        end
      end
      dark = grid.sum { |row| row.count(1) }
      percent = dark * 100 / (n * n)
      score += ((percent - 50).abs / 5) * 10
      score
    end
  end
end
