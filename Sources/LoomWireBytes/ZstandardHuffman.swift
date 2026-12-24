struct ZstandardHuffman {
    private static let largestLength = 11
    private static let largestWeights = 255
    private static let weightCodes = ZstandardCodes(bases: [UInt32](0..<256), extraBits: [UInt8](repeating: 0, count: 256), largestLog: 6)

    private let log: Int
    private let table: [UInt16]

    init?(_ input: [UInt8], _ cursor: inout Int, end: Int) {
        guard cursor < end else { return nil }
        let header = Int(input[cursor])
        cursor += 1
        let weights: [Int]
        if header < 128 {
            guard header <= end - cursor, let unpacked = Self.weights(input, cursor, end: cursor + header) else { return nil }
            weights = unpacked
            cursor += header
        } else {
            let count = header - 127
            guard (count + 1) / 2 <= end - cursor else { return nil }
            weights = (0..<count).map { Int(input[cursor + $0 / 2]) >> ($0 & 1 == 0 ? 4 : 0) & 15 }
            cursor += (count + 1) / 2
        }
        self.init(weights)
    }

    private init?(_ described: [Int]) {
        guard described.allSatisfy({ $0 <= Self.largestLength }) else { return nil }
        let sum = described.reduce(0) { $0 + (1 << $1) >> 1 }
        let log = Int.bitWidth - sum.leadingZeroBitCount
        let rest = 1 << log - sum
        guard sum > 0, log <= Self.largestLength, rest & (rest - 1) == 0 else { return nil }
        let weights = described + [rest.trailingZeroBitCount + 1]
        guard weights.contains(1) else { return nil }
        var starts = [Int](repeating: 0, count: log + 2)
        for weight in weights where weight > 0 { starts[weight + 1] += (1 << weight) >> 1 }
        for weight in 1...(log + 1) { starts[weight] += starts[weight - 1] }
        var table = [UInt16](repeating: 0, count: 1 << log)
        for (symbol, weight) in weights.enumerated() where weight > 0 {
            let next = starts[weight] + (1 << weight) >> 1
            for cell in starts[weight]..<next { table[cell] = UInt16(symbol << 8 | (log + 1 - weight)) }
            starts[weight] = next
        }
        self.log = log
        self.table = table
    }

    private static func weights(_ input: [UInt8], _ start: Int, end: Int) -> [Int]? {
        var cursor = start
        guard let states = ZstandardStates(weightCodes, input, &cursor, end: end),
              var left = ByteWords.bitsBeforeMarker(input, cursor..<end), left >= states.log * 2 else { return nil }
        func bits(_ count: Int) -> Int {
            left -= count
            return ByteWords.low(ByteWords.word(input, cursor, bit: left), count)
        }
        var state = bits(states.log)
        var other = bits(states.log)
        var weights: [Int] = []
        while weights.count < largestWeights - 1 {
            let step = states.steps[state]
            weights.append(step.base)
            guard step.nextBits <= left else { return weights + [states.steps[other].base] }
            (state, other) = (other, step.next + bits(step.nextBits))
        }
        return nil
    }

    func decode(_ input: [UInt8], _ range: Range<Int>, into output: inout [UInt8], count: Int, inFour: Bool) -> Bool {
        guard inFour else {
            guard let left = ByteWords.bitsBeforeMarker(input, range) else { return false }
            return finish(input, range.lowerBound - 8, left, &output, 0..<count)
        }
        guard range.count >= 10, count >= 6 else { return false }
        let share = (count + 3) / 4
        var starts = [range.lowerBound + 6]
        for index in 0..<3 {
            let field = range.lowerBound + index * 2
            starts.append(starts[index] + Int(input[field]) + Int(input[field + 1]) << 8)
        }
        let (first, second, third, fourth) = (starts[0], starts[1], starts[2], starts[3])
        guard fourth < range.upperBound, share * 3 <= count,
              var firstLeft = ByteWords.bitsBeforeMarker(input, first..<second),
              var secondLeft = ByteWords.bitsBeforeMarker(input, second..<third),
              var thirdLeft = ByteWords.bitsBeforeMarker(input, third..<fourth),
              var fourthLeft = ByteWords.bitsBeforeMarker(input, fourth..<range.upperBound) else { return false }
        let last = share * 3
        var done = 0
        while done &+ 8 <= count - last {
            ByteWords.store(five(input, first - 8, &firstLeft), &output, done)
            ByteWords.store(five(input, second - 8, &secondLeft), &output, share &+ done)
            ByteWords.store(five(input, third - 8, &thirdLeft), &output, share &* 2 &+ done)
            ByteWords.store(five(input, fourth - 8, &fourthLeft), &output, last &+ done)
            guard firstLeft | secondLeft | thirdLeft | fourthLeft >= 0 else { return false }
            done &+= 5
        }
        return finish(input, first - 8, firstLeft, &output, done..<share)
            && finish(input, second - 8, secondLeft, &output, (share + done)..<(share * 2))
            && finish(input, third - 8, thirdLeft, &output, (share * 2 + done)..<last)
            && finish(input, fourth - 8, fourthLeft, &output, (last + done)..<count)
    }

    private func finish(_ input: [UInt8], _ start: Int, _ bits: Int, _ output: inout [UInt8], _ range: Range<Int>) -> Bool {
        var left = bits
        var target = range.lowerBound
        while target + 8 <= range.upperBound {
            ByteWords.store(five(input, start, &left), &output, target)
            guard left >= 0 else { return false }
            target += 5
        }
        while target < range.upperBound {
            let entry = table[Int(truncatingIfNeeded: top(input, start, left) &>> UInt64(64 - log))]
            output[target] = UInt8(entry >> 8)
            left -= Int(entry & 0xFF)
            target += 1
            guard left >= 0 else { return false }
        }
        return left == 0
    }

    @inline(__always)
    private func top(_ input: [UInt8], _ start: Int, _ left: Int) -> UInt64 {
        ByteWords.word(input, start + (left + 7) >> 3) &<< UInt64(truncatingIfNeeded: (0 &- left) & 7)
    }

    @inline(__always)
    private func five(_ input: [UInt8], _ start: Int, _ left: inout Int) -> UInt64 {
        let shift = UInt64(truncatingIfNeeded: 64 &- log)
        var word = top(input, start, left)
        var symbols: UInt64 = 0
        var used = 0
        for index in 0..<5 {
            let entry = table[Int(truncatingIfNeeded: word &>> shift)]
            symbols |= UInt64(entry >> 8) &<< UInt64(truncatingIfNeeded: index &* 8)
            word = word &<< UInt64(entry)
            used &+= Int(entry)
        }
        left &-= used & 0xFF
        return symbols
    }
}
