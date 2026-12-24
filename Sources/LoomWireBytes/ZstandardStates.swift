struct ZstandardStates {
    struct Step {
        private let fields: UInt64

        init(base: UInt32, extraBits: UInt8, next: Int = 0, nextBits: Int = 0) {
            fields = UInt64(base) | UInt64(next) << 32 | UInt64(nextBits) << 48 | UInt64(extraBits) << 56
        }

        var base: Int { Int(truncatingIfNeeded: fields & 0xFFFF_FFFF) }
        var next: Int { Int(truncatingIfNeeded: fields >> 32 & 0xFFFF) }
        var nextBits: Int { Int(truncatingIfNeeded: fields >> 48 & 0xFF) }
        var extraBits: Int { Int(truncatingIfNeeded: fields >> 56) }
    }

    let log: Int
    let steps: [Step]

    private init(_ codes: ZstandardCodes, only symbol: Int) {
        log = 0
        steps = [Step(base: codes.bases[symbol], extraBits: codes.extraBits[symbol])]
    }

    init(_ codes: ZstandardCodes, _ shares: [Int], log: Int) {
        let size = 1 << log
        var symbols = [Int](repeating: 0, count: size)
        var top = size - 1
        for (symbol, share) in shares.enumerated() where share < 0 {
            symbols[top] = symbol
            top -= 1
        }
        let stride = size >> 1 + size >> 3 + 3
        var cell = 0
        for (symbol, share) in shares.enumerated() where share > 0 {
            for _ in 0..<share {
                symbols[cell] = symbol
                repeat { cell = (cell + stride) & (size - 1) } while cell > top
            }
        }
        var visits = shares.map(abs)
        self.log = log
        steps = symbols.map { symbol in
            let visit = visits[symbol]
            visits[symbol] += 1
            let bits = log - (Int.bitWidth - 1 - visit.leadingZeroBitCount)
            return Step(base: codes.bases[symbol], extraBits: codes.extraBits[symbol], next: visit << bits - size, nextBits: bits)
        }
    }

    init?(_ codes: ZstandardCodes, _ input: [UInt8], _ cursor: inout Int, end: Int) {
        guard cursor < end else { return nil }
        let log = Int(input[cursor] & 15) + 5
        guard log <= codes.largestLog else { return nil }
        var position = cursor * 8 + 4
        var shares: [Int] = []
        var remaining = 1 << log
        while remaining > 0 {
            guard shares.count < codes.bases.count, position < end * 8 else { return nil }
            let width = Int.bitWidth - (remaining + 1).leadingZeroBitCount
            let spare = 1 << width - 2 - remaining
            let word = ByteWords.word(input, 0, bit: position)
            var value = ByteWords.low(word, width - 1)
            if value < spare {
                position += width - 1
            } else {
                value = ByteWords.low(word, width)
                if value >> (width - 1) == 1 { value -= spare }
                position += width
            }
            shares.append(value - 1)
            remaining -= abs(value - 1)
            guard value == 1 else { continue }
            var zeros = 3
            while zeros == 3 {
                guard shares.count < codes.bases.count, position < end * 8 else { return nil }
                zeros = ByteWords.low(ByteWords.word(input, 0, bit: position), 2)
                position += 2
                shares += repeatElement(0, count: zeros)
            }
        }
        guard shares.count <= codes.bases.count, position <= end * 8 else { return nil }
        cursor = (position + 7) >> 3
        self.init(codes, shares, log: log)
    }

    static func read(_ codes: ZstandardCodes, mode: Int, last: ZstandardStates?, _ input: [UInt8], _ cursor: inout Int, end: Int) -> ZstandardStates? {
        switch mode {
        case 0: return codes.standard
        case 1:
            guard cursor < end, Int(input[cursor]) < codes.bases.count else { return nil }
            cursor += 1
            return ZstandardStates(codes, only: Int(input[cursor - 1]))
        case 2: return ZstandardStates(codes, input, &cursor, end: end)
        default: return last
        }
    }
}

struct ZstandardCodes {
    static let lengths = ZstandardCodes(
        from: 0, [UInt8](repeating: 0, count: 16) + [1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16], largestLog: 9,
        standard: [4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1], standardLog: 6)
    static let matches = ZstandardCodes(
        from: 3, [UInt8](repeating: 0, count: 32) + [1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16], largestLog: 9,
        standard: [1, 4, 3] + [Int](repeating: 2, count: 6) + [Int](repeating: 1, count: 37) + [Int](repeating: -1, count: 7), standardLog: 6)
    static let offsets = ZstandardCodes(
        from: 1, [UInt8](0...31), largestLog: 8,
        standard: [Int](repeating: 1, count: 6) + [2, 2, 2] + [Int](repeating: 1, count: 15) + [Int](repeating: -1, count: 5), standardLog: 5)

    let bases: [UInt32]
    let extraBits: [UInt8]
    let largestLog: Int
    private(set) var standard: ZstandardStates?

    init(bases: [UInt32], extraBits: [UInt8], largestLog: Int) {
        self.bases = bases
        self.extraBits = extraBits
        self.largestLog = largestLog
    }

    private init(from first: UInt32, _ extraBits: [UInt8], largestLog: Int, standard shares: [Int], standardLog: Int) {
        var next = first
        let bases = extraBits.map { bits -> UInt32 in
            defer { next &+= 1 << UInt32(bits) }
            return next
        }
        self.init(bases: bases, extraBits: extraBits, largestLog: largestLog)
        standard = ZstandardStates(self, shares, log: standardLog)
    }
}
