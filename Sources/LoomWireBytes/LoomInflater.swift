public struct LoomInflater {
    private struct Table {
        static let literal: UInt32 = 1 << 8
        static let blockEnd: UInt32 = 1 << 9
        static let link: UInt32 = 1 << 10

        var entries = ContiguousArray<UInt32>(repeating: 0, count: 1 << LoomInflater.quickBits)
        var quickBits = 1
    }

    private struct Codes {
        private let meanings: [UInt32]
        private var counts = [Int](repeating: 0, count: 16)
        private var places = [Int](repeating: 0, count: 17)
        private var symbols = [Int](repeating: 0, count: 288)
        private(set) var table = Table()

        init(_ meanings: [UInt32]) { self.meanings = meanings }

        mutating func build(_ lengths: [UInt8], _ range: Range<Int>, isMeta: Bool = false) -> Bool {
            for length in 0..<16 { counts[length] = 0 }
            for index in range { counts[Int(lengths[index])] += 1 }
            counts[0] = 0
            places[1] = 0
            var left = 1
            var longest = 1
            for length in 1...15 {
                left = left * 2 - counts[length]
                if left < 0 { return false }
                places[length + 1] = places[length] + counts[length]
                if counts[length] > 0 { longest = length }
            }
            let used = places[16]
            if left > 0, used > 0, isMeta || used != counts[1] { return false }
            for index in range where lengths[index] > 0 {
                let length = Int(lengths[index])
                symbols[places[length]] = index - range.lowerBound
                places[length] += 1
            }
            fillTable(longest)
            return true
        }

        private mutating func fillTable(_ longest: Int) {
            let quickBits = min(LoomInflater.quickBits, longest)
            table.quickBits = quickBits
            table.entries[0] = 0
            var code = 0
            var index = 0
            var size = 1
            for length in 1...quickBits {
                for place in 0..<size { table.entries[size + place] = table.entries[place] }
                size *= 2
                for _ in 0..<counts[length] {
                    table.entries[code] = entry(index, length)
                    index += 1
                    code = Self.following(code, length)
                }
            }
            var start = 0
            var end = size
            for length in quickBits..<longest {
                for remaining in stride(from: counts[length + 1], to: 0, by: -1) {
                    if code & (size - 1) == code {
                        var bits = length + 1 - quickBits
                        var free = 1 << bits - remaining
                        while free > 0 {
                            bits += 1
                            free = free * 2 - counts[quickBits + bits]
                        }
                        start = end
                        end += 1 << bits
                        if table.entries.count < end { table.entries += repeatElement(0, count: end - table.entries.count) }
                        table.entries[code] = UInt32(start << 16 | bits << 4) | Table.link
                    }
                    let entry = entry(index, length + 1)
                    for place in stride(from: start + code >> quickBits, to: end, by: 1 << (length + 1 - quickBits)) { table.entries[place] = entry }
                    index += 1
                    code = Self.following(code, length + 1)
                }
            }
        }

        private func entry(_ index: Int, _ length: Int) -> UInt32 {
            let meaning = meanings[symbols[index]]
            return meaning == 0 ? 0 : meaning | UInt32(length)
        }

        private static func following(_ code: Int, _ length: Int) -> Int {
            var code = code
            var bit = 1 << (length - 1)
            while code & bit != 0 {
                code ^= bit
                bit >>= 1
            }
            return code | bit
        }
    }

    private static let quickBits = 10
    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let literalMeanings = (0..<256).map { $0 << 16 | Table.literal } + [Table.blockEnd] + meanings(lengthBase, lengthExtra)
    private static let distanceMeanings = meanings(distanceBase, distanceExtra)
    private static let metaOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let fixedLiterals = fixedCodes(literalMeanings, [UInt8](repeating: 8, count: 144) + [UInt8](repeating: 9, count: 112) + [UInt8](repeating: 7, count: 24) + [UInt8](repeating: 8, count: 8))
    private static let fixedDistances = fixedCodes(distanceMeanings, [UInt8](repeating: 5, count: 32))

    private static func meanings(_ bases: [Int], _ extras: [Int]) -> [UInt32] {
        zip(bases, extras).map { UInt32($0 << 16 | $1 << 4) } + [0, 0]
    }

    private static func fixedCodes(_ meanings: [UInt32], _ lengths: [UInt8]) -> Table {
        var codes = Codes(meanings)
        _ = codes.build(lengths, lengths.indices)
        return codes.table
    }

    private let input: [UInt8]
    private let end: Int
    private let expected: Int
    private var cursor: Int
    private var held: UInt64 = 0
    private var heldCount = 0
    private var output: ContiguousArray<UInt8> = []
    private var filled = 0
    private var lengths = [UInt8](repeating: 0, count: 320)
    private var meta = Codes((0..<19).map { $0 << 16 | Table.literal })
    private var literals = Codes(literalMeanings)
    private var distances = Codes(distanceMeanings)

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
        return Array(inflater.output)
    }

    @available(macOS 10.14.4, *)
    @inline(__always)
    private static func word(_ bytes: Span<UInt8>, _ start: Int) -> UInt64 {
        precondition(start >= 0 && start < bytes.count - 7)
        var word: UInt64 = 0
        var index = 0
        while index < 8 {
            word |= UInt64(bytes[start &+ index]) &<< UInt64(index &* 8)
            index &+= 1
        }
        return word
    }

    public static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var low: UInt32 = 1
        var high: UInt32 = 0
        var start = 0
        while start < bytes.count {
            let part = bytes[start..<min(bytes.count, start + 5552)]
            let (sum, weighted) = sums(part)
            high = (high + low * UInt32(part.count) + weighted % 65521) % 65521
            low = (low + sum) % 65521
            start += part.count
        }
        return high << 16 | low
    }

    private static func sums(_ part: ArraySlice<UInt8>) -> (UInt32, UInt32) {
        var sum: UInt32 = 0
        var weighted: UInt32 = 0
        if #available(macOS 10.14.4, *) {
            let bytes = part.span
            var index = 0
            while index < bytes.count {
                sum &+= UInt32(bytes[index])
                weighted &+= UInt32(bytes[index]) &* UInt32(truncatingIfNeeded: bytes.count &- index)
                index &+= 1
            }
        } else {
            for (index, byte) in part.enumerated() {
                sum += UInt32(byte)
                weighted += UInt32(byte) * UInt32(part.count - index)
            }
        }
        return (sum, weighted)
    }

    public static func crc32(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var value = ~UInt32(0)
        var index = 0
        if #available(macOS 10.14.4, *) { (value, index) = crcOfWords(bytes.span) }
        for byte in bytes.dropFirst(index) { value = crcTable[Int(truncatingIfNeeded: value) & 0xFF ^ Int(byte)] ^ (value >> 8) }
        return ~value
    }

    public static func crc32(_ bytes: [UInt8], _ range: Range<Int>) -> UInt32 { crc32(bytes[range]) }

    @available(macOS 10.14.4, *)
    private static func crcOfWords(_ bytes: Span<UInt8>) -> (UInt32, Int) {
        let slices = crcTable, table = slices.span
        var lanes: (UInt32, UInt32, UInt32, UInt32) = (~0, 0, 0, 0)
        var index = 0
        while index < bytes.count - 63 {
            lanes.0 = crc(table, word(bytes, index) ^ UInt64(lanes.0), 31)
            lanes.1 = crc(table, word(bytes, index &+ 8) ^ UInt64(lanes.1), 31)
            lanes.2 = crc(table, word(bytes, index &+ 16) ^ UInt64(lanes.2), 31)
            lanes.3 = crc(table, word(bytes, index &+ 24) ^ UInt64(lanes.3), 31)
            index &+= 32
        }
        var value = lanes.0
        lanes.0 = 0
        while index < bytes.count - 7 {
            value = crc(table, word(bytes, index) ^ UInt64(value ^ lanes.0), 7)
            lanes = (lanes.1, lanes.2, lanes.3, 0)
            index &+= 8
        }
        return (value, index)
    }

    @available(macOS 10.14.4, *)
    @inline(__always)
    private static func crc(_ table: Span<UInt32>, _ word: UInt64, _ farthest: Int) -> UInt32 {
        var value: UInt32 = 0
        var place = 0
        while place < 8 {
            value ^= table[(farthest &- place) &* 256 &+ Int(truncatingIfNeeded: word &>> UInt64(place &* 8)) & 0xFF]
            place &+= 1
        }
        return value
    }

    private static let crcTable: ContiguousArray<UInt32> = {
        var table: ContiguousArray<UInt32> = []
        table.reserveCapacity(8192)
        for index in 0..<8192 {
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
        if cursor <= end - 8 {
            held |= ByteWords.word(input, cursor) &<< UInt64(heldCount)
            cursor += (63 - heldCount) >> 3
            heldCount |= 56
            return
        }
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

    private mutating func entry(_ table: Table) -> UInt32? {
        if heldCount < 15 { fill() }
        var entry = table.entries[Int(truncatingIfNeeded: held) & (1 << table.quickBits - 1)]
        if entry & Table.link != 0 { entry = table.entries[Self.value(entry, held >> UInt64(table.quickBits))] }
        guard entry != 0, entry & 15 <= heldCount else { return nil }
        drop(Int(entry & 15))
        return entry
    }

    @available(macOS 10.14.4, *)
    @inline(__always)
    private static func entry(_ table: Span<UInt32>, _ quickBits: Int, _ held: UInt64) -> UInt32 {
        let entry = table[Int(truncatingIfNeeded: held) & (1 &<< quickBits &- 1)]
        return entry & Table.link == 0 ? entry : table[value(entry, held &>> UInt64(quickBits))]
    }

    @inline(__always)
    private static func value(_ entry: UInt32, _ held: UInt64) -> Int {
        Int(entry >> 16) &+ Int(truncatingIfNeeded: held) & (1 &<< Int(entry >> 4 & 15) &- 1)
    }

    private mutating func run() -> Bool {
        while true {
            guard let last = bits(1), let kind = bits(2) else { return false }
            switch kind {
            case 0:
                guard copyStored() else { return false }
            case 1:
                guard expand(Self.fixedLiterals, Self.fixedDistances) else { return false }
            case 2:
                guard readCodes(), expand(literals.table, distances.table) else { return false }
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
        guard let counts = bits(32), counts & 0xFFFF == ~counts >> 16 & 0xFFFF else { return false }
        returnWholeBytes()
        let count = counts & 0xFFFF
        if count == 0 { return true }
        guard count <= end - cursor, count <= expected - filled else { return false }
        grow(for: count)
        output.replaceSubrange(filled..<(filled + count), with: input[cursor..<(cursor + count)])
        filled += count
        cursor += count
        return true
    }

    private mutating func readCodes() -> Bool {
        guard let literalCount = bits(5).map({ $0 + 257 }), let distanceCount = bits(5).map({ $0 + 1 }), let metaCount = bits(4).map({ $0 + 4 }),
              literalCount <= 286, distanceCount <= 30 else { return false }
        for index in 0..<19 {
            guard let length = index < metaCount ? bits(3) : 0 else { return false }
            lengths[Self.metaOrder[index]] = UInt8(length)
        }
        guard meta.build(lengths, 0..<19, isMeta: true) else { return false }
        let meta = self.meta
        let total = literalCount + distanceCount
        var count = 0
        while count < total {
            guard let code = entry(meta.table).map({ $0 >> 16 }) else { return false }
            var value = UInt8(0)
            var times = 1
            switch code {
            case 16:
                guard count > 0, let extra = bits(2) else { return false }
                (value, times) = (lengths[count - 1], extra + 3)
            case 17:
                guard let extra = bits(3) else { return false }
                times = extra + 3
            case 18:
                guard let extra = bits(7) else { return false }
                times = extra + 11
            default:
                value = UInt8(code)
            }
            guard times <= total - count else { return false }
            for place in count..<(count + times) { lengths[place] = value }
            count += times
        }
        return lengths[256] > 0 && literals.build(lengths, 0..<literalCount) && distances.build(lengths, literalCount..<total)
    }

    private mutating func expand(_ literals: Table, _ distances: Table) -> Bool {
        let start = filled
        while true {
            guard let entry = entry(literals) else { return false }
            if entry & Table.blockEnd != 0 { return true }
            guard write(entry, distances) else { return false }
            if filled - start < 8 { continue }
            if output.count - filled < 512 { grow(for: min(expected - filled, 512)) }
            if #available(macOS 10.14.4, *), expandQuickly(literals, distances) { return true }
        }
    }

    @available(macOS 10.14.4, *)
    private mutating func expandQuickly(_ literals: Table, _ distances: Table) -> Bool {
        let slice = self.input[...], input = slice.span
        let literalTable = literals.entries.span, literalBits = literals.quickBits
        let distanceTable = distances.entries.span, distanceBits = distances.quickBits
        var held = self.held, heldCount = self.heldCount, cursor = self.cursor, filled = self.filled
        var isFinished = false
        let lastWord = end - 8, lastPlace = self.output.count - 266
        var output = self.output.mutableSpan
        while cursor <= lastWord, filled <= lastPlace {
            if heldCount < 48 {
                held |= Self.word(input, cursor) &<< UInt64(heldCount)
                cursor &+= (63 &- heldCount) &>> 3
                heldCount |= 56
            }
            let entry = Self.entry(literalTable, literalBits, held)
            if entry & Table.literal != 0 {
                held &>>= UInt64(entry & 15)
                heldCount &-= Int(entry & 15)
                output[filled] = UInt8(truncatingIfNeeded: entry >> 16)
                filled &+= 1
                continue
            }
            if entry & Table.blockEnd != 0 {
                held &>>= UInt64(entry & 15)
                heldCount &-= Int(entry & 15)
                isFinished = true
                break
            }
            if entry == 0 { break }
            let length = Self.value(entry, held &>> UInt64(entry & 15))
            var used = Int(entry & 15 + entry >> 4 & 15)
            let far = Self.entry(distanceTable, distanceBits, held &>> UInt64(used))
            if far == 0 { break }
            used &+= Int(far & 15)
            let distance = Self.value(far, held &>> UInt64(used))
            if distance > filled { break }
            used &+= Int(far >> 4 & 15)
            held &>>= UInt64(used)
            heldCount &-= used
            Self.copy(&output, filled, distance, length)
            filled &+= length
        }
        (self.held, self.heldCount, self.cursor, self.filled) = (held, heldCount, cursor, filled)
        return isFinished
    }

    @available(macOS 10.14.4, *)
    @inline(__always)
    private static func copy(_ output: inout MutableSpan<UInt8>, _ start: Int, _ distance: Int, _ length: Int) {
        var word = Self.word(output.span, start &- distance)
        if distance >= 8 {
            put(word, &output, start)
            var place = 8
            while place < length {
                put(Self.word(output.span, start &+ place &- distance), &output, start &+ place)
                place &+= 8
            }
            return
        }
        word &= 1 &<< UInt64(distance &* 8) &- 1
        var width = distance
        while width < 8 {
            word |= word &<< UInt64(width &* 8)
            width *= 2
        }
        var place = 0
        let step = 8 - 8 % distance
        while place < length {
            put(word, &output, start &+ place)
            place &+= step
        }
    }

    @available(macOS 10.14.4, *)
    @inline(__always)
    private static func put(_ word: UInt64, _ output: inout MutableSpan<UInt8>, _ place: Int) {
        precondition(place >= 0 && place < output.count - 7)
        var index = 0
        while index < 8 {
            output[place &+ index] = UInt8(truncatingIfNeeded: word &>> UInt64(index &* 8))
            index &+= 1
        }
    }

    private mutating func write(_ entry: UInt32, _ distances: Table) -> Bool {
        if entry & Table.literal != 0 {
            guard filled < expected else { return false }
            grow(for: 1)
            output[filled] = UInt8(entry >> 16)
            filled += 1
            return true
        }
        guard let lengthBits = bits(Int(entry >> 4 & 15)), let far = self.entry(distances), let farBits = bits(Int(far >> 4 & 15)) else { return false }
        let length = Int(entry >> 16) + lengthBits, distance = Int(far >> 16) + farBits
        guard distance <= filled, length <= expected - filled else { return false }
        grow(for: length)
        for _ in 0..<length {
            output[filled] = output[filled - distance]
            filled += 1
        }
        return true
    }
}
