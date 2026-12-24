public struct LoomInflater {
    private struct Codes {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []
        var quick: [UInt16] = []

        init?(_ lengths: ArraySlice<Int>, isMeta: Bool = false) {
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            var left = 1
            for length in 1...15 {
                left = left * 2 - counts[length]
                if left < 0 { return nil }
            }
            let used = counts.reduce(0, +)
            if left > 0, used > 0, isMeta || used != counts[1] { return nil }
            var next = [Int](repeating: 0, count: 17)
            for length in 1...15 { next[length + 1] = next[length] + counts[length] }
            symbols = [Int](repeating: 0, count: used)
            for (symbol, length) in lengths.enumerated() where length > 0 {
                symbols[next[length]] = symbol
                next[length] += 1
            }
            let longest = counts.lastIndex { $0 > 0 } ?? 1
            fillQuick(min(LoomInflater.quickBits, longest))
        }

        private mutating func fillQuick(_ bits: Int) {
            quick = [UInt16](repeating: 0, count: 1 << bits)
            var code = 0
            var index = 0
            for length in 1...bits {
                for _ in 0..<counts[length] {
                    var reversed = 0
                    for bit in 0..<length where code >> bit & 1 == 1 { reversed |= 1 << (length - 1 - bit) }
                    for slot in stride(from: reversed, to: quick.count, by: 1 << length) {
                        quick[slot] = UInt16(symbols[index] << 4 | length)
                    }
                    code += 1
                    index += 1
                }
                code <<= 1
            }
        }
    }

    private static let quickBits = 10
    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let metaOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let fixedLiterals = Codes([Int](repeating: 8, count: 144)[...] + [Int](repeating: 9, count: 112) + [Int](repeating: 7, count: 24) + [Int](repeating: 8, count: 8))
    private static let fixedDistances = Codes([Int](repeating: 5, count: 32)[...])

    private let input: [UInt8]
    private let end: Int
    private let expected: Int
    private var cursor: Int
    private var held: UInt64 = 0
    private var heldCount = 0
    private var output: [UInt8] = []
    private var filled = 0

    public static func zlib(_ input: [UInt8], expected: Int) -> [UInt8]? {
        guard input.count > 6, input[0] & 0x0F == 8, input[0] >> 4 <= 7, input[1] & 0x20 == 0, (Int(input[0]) << 8 | Int(input[1])) % 31 == 0,
              let output = raw(input, 2..<(input.count - 4), expected: expected) else { return nil }
        let stored = input.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return adler32(output) == stored ? output : nil
    }

    public static func raw(_ input: ArraySlice<UInt8>, expected: Int) -> [UInt8]? {
        raw(Array(input), 0..<input.count, expected: expected)
    }

    private static func raw(_ input: [UInt8], _ range: Range<Int>, expected: Int) -> [UInt8]? {
        guard expected >= 0 else { return nil }
        var inflater = LoomInflater(input: input, expected: expected, range: range)
        guard inflater.run(), inflater.cursor == inflater.end, inflater.filled == expected else { return nil }
        return inflater.output
    }

    public static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var low: UInt32 = 1
        var high: UInt32 = 0
        var index = 0
        while index < bytes.count {
            let stop = min(bytes.count, index + 5552)
            while index + 8 <= stop {
                let word = ByteWords.word(bytes, index), lanes: UInt64 = 0x00FF_00FF_00FF_00FF
                let even = word & lanes, odd = (word >> 8) & lanes
                let evenShare = (even &* 0x0008_0006_0004_0002) >> 48
                let oddShare = (odd &* 0x0007_0005_0003_0001) >> 48
                let sum = ((even &+ odd) &* 0x0001_0001_0001_0001) >> 48
                high += low * 8 + UInt32(truncatingIfNeeded: evenShare &+ oddShare)
                low += UInt32(truncatingIfNeeded: sum)
                index += 8
            }
            while index < stop {
                low += UInt32(bytes[index])
                high += low
                index += 1
            }
            low %= 65521
            high %= 65521
        }
        return high << 16 | low
    }

    public static func crc32(_ bytes: ArraySlice<UInt8>) -> UInt32 { crc32(Array(bytes), 0..<bytes.count) }

    public static func crc32(_ bytes: [UInt8], _ range: Range<Int>) -> UInt32 {
        let table = crcTable
        var value = ~UInt32(0)
        var index = range.lowerBound
        while index + 8 <= range.upperBound {
            let word = ByteWords.word(bytes, index) ^ UInt64(value)
            value = 0
            for place in 0..<8 {
                let byte = Int(truncatingIfNeeded: word &>> UInt64(place * 8)) & 0xFF
                value ^= table[(7 - place) * 256 + byte]
            }
            index += 8
        }
        while index < range.upperBound {
            let place = Int(truncatingIfNeeded: value) & 0xFF ^ Int(bytes[index])
            value = table[place] ^ (value >> 8)
            index += 1
        }
        return ~value
    }

    private static let crcTable: [UInt32] = {
        var table: [UInt32] = []
        table.reserveCapacity(2048)
        for index in 0..<2048 {
            var value = index < 256 ? UInt32(index) : table[index - 256]
            for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
            table.append(value)
        }
        return table
    }()

    private init(input: [UInt8], expected: Int, range: Range<Int>) {
        self.input = input
        self.expected = expected
        cursor = range.lowerBound
        end = range.upperBound
    }

    private mutating func grow(for count: Int) {
        guard output.count < filled + count else { return }
        let size = min(expected, max(output.count * 2, filled + count, 1 << 16))
        output += repeatElement(0, count: size - output.count)
    }

    private mutating func fill() {
        while heldCount <= 48, cursor < end {
            held |= UInt64(input[cursor]) << UInt64(heldCount)
            cursor += 1
            heldCount += 8
        }
    }

    private mutating func drop(_ count: Int) {
        held >>= UInt64(count)
        heldCount -= count
    }

    private mutating func returnWholeBytes() {
        cursor -= heldCount / 8
        held = 0
        heldCount = 0
    }

    private mutating func bits(_ count: Int) -> Int? {
        if heldCount < count { fill() }
        guard heldCount >= count else { return nil }
        let value = Int(held & ((1 << UInt64(count)) - 1))
        drop(count)
        return value
    }

    private mutating func symbol(_ codes: Codes) -> Int? {
        if heldCount < 15 { fill() }
        let entry = Int(codes.quick[Int(held & UInt64(codes.quick.count - 1))])
        if entry != 0 {
            guard entry & 15 <= heldCount else { return nil }
            drop(entry & 15)
            return entry >> 4
        }
        var code = 0
        var first = 0
        var index = 0
        for length in 1...15 {
            guard let bit = bits(1) else { return nil }
            code |= bit
            let count = codes.counts[length]
            if code - first < count { return codes.symbols[index + code - first] }
            index += count
            first = (first + count) << 1
            code <<= 1
        }
        return nil
    }

    private mutating func run() -> Bool {
        while true {
            guard let last = bits(1), let kind = bits(2) else { return false }
            switch kind {
            case 0:
                guard copyStored() else { return false }
            case 1:
                guard let literals = Self.fixedLiterals, let distances = Self.fixedDistances, expand(literals, distances) else { return false }
            case 2:
                guard let (literals, distances) = readCodes(), expand(literals, distances) else { return false }
            default:
                return false
            }
            if last == 1 {
                returnWholeBytes()
                return true
            }
        }
    }

    private mutating func copyStored() -> Bool {
        returnWholeBytes()
        guard let count = bits(16), let check = bits(16), count == ~check & 0xFFFF else { return false }
        returnWholeBytes()
        guard count <= end - cursor, count <= expected - filled else { return false }
        grow(for: count)
        output.replaceSubrange(filled..<(filled + count), with: input[cursor..<(cursor + count)])
        filled += count
        cursor += count
        return true
    }

    private mutating func readCodes() -> (Codes, Codes)? {
        guard let literalCount = bits(5).map({ $0 + 257 }), let distanceCount = bits(5).map({ $0 + 1 }), let metaCount = bits(4).map({ $0 + 4 }),
              literalCount <= 286, distanceCount <= 30 else { return nil }
        var metaLengths = [Int](repeating: 0, count: 19)
        for index in 0..<metaCount {
            guard let length = bits(3) else { return nil }
            metaLengths[Self.metaOrder[index]] = length
        }
        guard let meta = Codes(metaLengths[...], isMeta: true) else { return nil }
        var lengths: [Int] = []
        while lengths.count < literalCount + distanceCount {
            guard let code = symbol(meta) else { return nil }
            var value = 0
            var times = 1
            switch code {
            case 16:
                guard let last = lengths.last, let extra = bits(2) else { return nil }
                (value, times) = (last, extra + 3)
            case 17:
                guard let extra = bits(3) else { return nil }
                times = extra + 3
            case 18:
                guard let extra = bits(7) else { return nil }
                times = extra + 11
            default:
                value = code
            }
            guard times <= literalCount + distanceCount - lengths.count else { return nil }
            lengths += repeatElement(value, count: times)
        }
        guard lengths[256] > 0, let literals = Codes(lengths[..<literalCount]), let distances = Codes(lengths[literalCount...]) else { return nil }
        return (literals, distances)
    }

    private mutating func expand(_ literals: Codes, _ distances: Codes) -> Bool {
        let input = self.input, lengthBase = Self.lengthBase, lengthExtra = Self.lengthExtra
        let distanceBase = Self.distanceBase, distanceExtra = Self.distanceExtra
        let quickLiterals = literals.quick, quickDistances = distances.quick
        let literalMask = UInt64(quickLiterals.count - 1), distanceMask = UInt64(quickDistances.count - 1)
        while true {
            if output.count - filled < 512 { grow(for: min(expected - filled, 512)) }
            var output: [UInt8] = []
            swap(&output, &self.output)
            var held = self.held, heldCount = self.heldCount, cursor = self.cursor, filled = self.filled
            var isFinished = false
            let lastWord = end - 8, lastPlace = output.count - 266
            while cursor <= lastWord, filled <= lastPlace {
                if heldCount < 48 {
                    held |= ByteWords.word(input, cursor) &<< UInt64(heldCount)
                    cursor += (63 - heldCount) >> 3
                    heldCount |= 56
                }
                let entry = Int(quickLiterals[Int(truncatingIfNeeded: held & literalMask)])
                if entry == 0 { break }
                let code = entry >> 4
                if code < 256 {
                    held &>>= UInt64(entry & 15)
                    heldCount -= entry & 15
                    output[filled] = UInt8(truncatingIfNeeded: code)
                    filled += 1
                    continue
                }
                if code == 256 {
                    held &>>= UInt64(entry & 15)
                    heldCount -= entry & 15
                    isFinished = true
                    break
                }
                guard code - 257 < lengthBase.count else { break }
                let extra = lengthExtra[code - 257]
                var used = entry & 15 + extra
                let far = Int(quickDistances[Int(truncatingIfNeeded: held &>> UInt64(used) & distanceMask)])
                guard far != 0, far >> 4 < distanceBase.count else { break }
                let length = lengthBase[code - 257] + Int(held &>> UInt64(entry & 15)) & (1 << extra - 1)
                used += far & 15
                let farExtra = distanceExtra[far >> 4]
                let distance = distanceBase[far >> 4] + Int(truncatingIfNeeded: held &>> UInt64(used)) & (1 << farExtra - 1)
                guard distance <= filled else { break }
                used += farExtra
                held &>>= UInt64(used)
                heldCount -= used
                Self.copy(&output, filled, distance, length)
                filled += length
            }
            swap(&output, &self.output)
            (self.held, self.heldCount, self.cursor, self.filled) = (held, heldCount, cursor, filled)
            if isFinished { return true }
            guard let hasMore = expandOne(literals, distances) else { return false }
            if !hasMore { return true }
        }
    }

    @inline(__always)
    private static func copy(_ output: inout [UInt8], _ start: Int, _ distance: Int, _ length: Int) {
        var place = start
        let stop = start + length
        if distance >= 8 {
            while place < stop {
                let word = ByteWords.word(output, place - distance)
                precondition(place >= 0 && place < output.count - 7)
                for index in 0..<8 { output[place &+ index] = UInt8(truncatingIfNeeded: word &>> UInt64(index &* 8)) }
                place += 8
            }
        } else {
            while place < stop {
                output[place] = output[place - distance]
                place += 1
            }
        }
    }

    private mutating func expandOne(_ literals: Codes, _ distances: Codes) -> Bool? {
        guard let code = symbol(literals) else { return nil }
        if code == 256 { return false }
        if code < 256 {
            guard filled < expected else { return nil }
            grow(for: 1)
            output[filled] = UInt8(code)
            filled += 1
            return true
        }
        guard code - 257 < Self.lengthBase.count, let lengthBits = bits(Self.lengthExtra[code - 257]),
              let far = symbol(distances), far < Self.distanceBase.count, let distanceBits = bits(Self.distanceExtra[far]) else { return nil }
        let length = Self.lengthBase[code - 257] + lengthBits
        let distance = Self.distanceBase[far] + distanceBits
        guard distance <= filled, length <= expected - filled else { return nil }
        grow(for: length)
        for _ in 0..<length {
            output[filled] = output[filled - distance]
            filled += 1
        }
        return true
    }
}
