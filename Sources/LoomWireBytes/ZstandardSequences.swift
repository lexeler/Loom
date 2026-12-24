struct ZstandardSequences {
    struct Literals {
        let bytes: [UInt8]
        let range: Range<Int>
    }

    struct Recent {
        var first = 1
        var second = 4
        var third = 8
    }

    private let count: Int
    private let range: Range<Int>
    private let lengths: [ZstandardStates.Step]
    private let offsets: [ZstandardStates.Step]
    private let matches: [ZstandardStates.Step]
    private let logs: (lengths: Int, offsets: Int, matches: Int)

    init() {
        count = 0
        range = 0..<0
        (lengths, offsets, matches) = ([], [], [])
        logs = (0, 0, 0)
    }

    init(count: Int, range: Range<Int>, lengths: ZstandardStates, offsets: ZstandardStates, matches: ZstandardStates) {
        self.count = count
        self.range = range
        (self.lengths, self.offsets, self.matches) = (lengths.steps, offsets.steps, matches.steps)
        logs = (lengths.log, offsets.log, matches.log)
    }

    func run(_ input: [UInt8], _ literals: Literals, _ recent: inout Recent, into output: inout [UInt8], start: Int, at first: Int, limit: Int) -> Int? {
        var target = first
        var literal = literals.range.lowerBound
        if count > 0 {
            guard let ends = execute(input, literals, &recent, &output, start: start, at: first, end: first + limit) else { return nil }
            (literal, target) = ends
        }
        let rest = literals.range.upperBound - literal
        guard rest <= first + limit - target else { return nil }
        output.replaceSubrange(target..<(target + rest), with: literals.bytes[literal..<literals.range.upperBound])
        return target + rest - first
    }

    private func execute(_ input: [UInt8], _ literals: Literals, _ history: inout Recent, _ output: inout [UInt8], start: Int, at first: Int, end: Int) -> (literal: Int, target: Int)? {
        guard var left = ByteWords.bitsBeforeMarker(input, range), left >= logs.lengths + logs.offsets + logs.matches else { return nil }
        let base = range.lowerBound
        var recent = history
        var target = first
        var literal = literals.range.lowerBound
        left -= logs.lengths
        var lengthStep = lengths[ByteWords.low(ByteWords.word(input, base, bit: left), logs.lengths)]
        left -= logs.offsets
        var offsetStep = offsets[ByteWords.low(ByteWords.word(input, base, bit: left), logs.offsets)]
        left -= logs.matches
        var matchStep = matches[ByteWords.low(ByteWords.word(input, base, bit: left), logs.matches)]
        for remaining in stride(from: count, to: 0, by: -1) {
            left &-= offsetStep.extraBits &+ matchStep.extraBits
            guard left >= 0 else { return nil }
            var word = ByteWords.word(input, base, bit: left)
            let match = matchStep.base &+ ByteWords.low(word, matchStep.extraBits)
            let code = offsetStep.base &+ ByteWords.low(word &>> UInt64(matchStep.extraBits), offsetStep.extraBits)
            var length = lengthStep.base
            if remaining > 1 {
                left &-= lengthStep.extraBits &+ lengthStep.nextBits &+ matchStep.nextBits &+ offsetStep.nextBits
                guard left >= 0 else { return nil }
                word = ByteWords.word(input, base, bit: left)
                let nextOffset = offsetStep.next &+ ByteWords.low(word, offsetStep.nextBits)
                word = word &>> UInt64(offsetStep.nextBits)
                let nextMatch = matchStep.next &+ ByteWords.low(word, matchStep.nextBits)
                word = word &>> UInt64(matchStep.nextBits)
                let nextLength = lengthStep.next &+ ByteWords.low(word, lengthStep.nextBits)
                length &+= ByteWords.low(word &>> UInt64(lengthStep.nextBits), lengthStep.extraBits)
                (offsetStep, matchStep, lengthStep) = (offsets[nextOffset], matches[nextMatch], lengths[nextLength])
            } else {
                left &-= lengthStep.extraBits
                guard left >= 0 else { return nil }
                length &+= ByteWords.low(ByteWords.word(input, base, bit: left), lengthStep.extraBits)
            }
            let offset = recent.offset(code, isAfterLiterals: length > 0)
            guard length <= literals.range.upperBound &- literal, length &+ match <= end &- target,
                  offset > 0, offset <= target &+ length &- start else { return nil }
            ByteWords.copy(literals.bytes, literal, &output, target, length)
            literal &+= length
            target &+= length
            ByteWords.copyBack(&output, target, offset, match)
            target &+= match
        }
        history = recent
        return left == 0 ? (literal, target) : nil
    }
}

extension ZstandardSequences.Recent {
    @inline(__always)
    mutating func offset(_ code: Int, isAfterLiterals: Bool) -> Int {
        if code > 3 {
            (first, second, third) = (code &- 3, first, second)
            return first
        }
        switch isAfterLiterals ? code : code + 1 {
        case 1: break
        case 2: (first, second) = (second, first)
        case 3: (first, second, third) = (third, first, second)
        default: (first, second, third) = (first - 1, first, second)
        }
        return first
    }
}
