public struct LoomZstandard {
    private struct Tables {
        var literals: ZstandardHuffman?
        var lengths: ZstandardStates?
        var offsets: ZstandardStates?
        var matches: ZstandardStates?
        var recent = ZstandardSequences.Recent()
    }

    private static let largestBlock = 1 << 17
    private static let smallestBlock = 4
    private static let usualRatio = 16
    private static let margin = 32

    private let input: [UInt8]
    private let end: Int
    private let expected: Int
    private var cursor = 0
    private var output: [UInt8]
    private var produced = 0
    private var literals: [UInt8] = []

    public static func frames(_ input: ArraySlice<UInt8>, expected: Int) -> [UInt8]? {
        guard !input.isEmpty, expected >= 0, expected / (largestBlock / smallestBlock) <= input.count else { return nil }
        var decoder = LoomZstandard(input, expected: expected)
        while decoder.cursor < decoder.end {
            guard decoder.readFrame() else { return nil }
        }
        guard decoder.produced == expected else { return nil }
        decoder.output.removeLast(margin)
        return decoder.output
    }

    private init(_ input: ArraySlice<UInt8>, expected: Int) {
        self.input = input + [UInt8](repeating: 0, count: Self.margin)
        self.expected = expected
        end = input.count
        output = [UInt8](repeating: 0, count: min(expected, input.count * Self.usualRatio + Self.largestBlock) + Self.margin)
    }

    private mutating func makeRoom(for count: Int) {
        guard output.count < min(produced + count, expected) + Self.margin else { return }
        let size = min(expected, max(output.count * 2, produced + count)) + Self.margin
        output += repeatElement(0, count: size - output.count)
    }

    private mutating func number(_ count: Int) -> Int? {
        guard count <= end - cursor else { return nil }
        var value: UInt64 = 0
        for index in 0..<count { value |= UInt64(input[cursor + index]) << UInt64(index * 8) }
        cursor += count
        return Int(exactly: value)
    }

    private mutating func readFrame() -> Bool {
        guard let magic = number(4) else { return false }
        if magic >> 4 == 0x184_D2A5 {
            guard let size = number(4), size <= end - cursor else { return false }
            cursor += size
            return true
        }
        guard magic == 0xFD2F_B528, let descriptor = number(1), descriptor & 0x08 == 0 else { return false }
        let isSingleSegment = descriptor & 0x20 != 0
        var window = 0
        if !isSingleSegment {
            guard let scale = number(1) else { return false }
            window = (8 + scale & 7) << (7 + scale >> 3)
        }
        guard let dictionary = number([0, 1, 2, 4][descriptor & 3]), dictionary == 0 else { return false }
        let sizeWidth = [isSingleSegment ? 1 : 0, 2, 4, 8][descriptor >> 6]
        guard let storedSize = number(sizeWidth) else { return false }
        let size = sizeWidth == 2 ? storedSize + 256 : storedSize
        let start = produced
        guard size <= expected - start else { return false }
        if isSingleSegment { window = size }
        guard readBlocks(limit: min(window, Self.largestBlock)), sizeWidth == 0 || produced - start == size else { return false }
        guard descriptor & 0x04 != 0 else { return true }
        guard let checksum = number(4) else { return false }
        return checksum == Int(UInt32(truncatingIfNeeded: XXHash64.digest(output, start..<produced)))
    }

    private mutating func readBlocks(limit: Int) -> Bool {
        let start = produced
        var tables = Tables()
        while true {
            guard let header = number(3) else { return false }
            let size = header >> 3
            guard size <= limit else { return false }
            makeRoom(for: limit)
            switch header >> 1 & 3 {
            case 0:
                guard size <= end - cursor, size <= expected - produced else { return false }
                output.replaceSubrange(produced..<(produced + size), with: input[cursor..<(cursor + size)])
                cursor += size
                produced += size
            case 1:
                guard let byte = number(1), size <= expected - produced else { return false }
                for index in produced..<(produced + size) { output[index] = UInt8(byte) }
                produced += size
            case 2:
                guard size <= end - cursor, readCompressed(cursor + size, limit: limit, start: start, &tables) else { return false }
            default:
                return false
            }
            if header & 1 == 1 { return true }
        }
    }

    private mutating func readCompressed(_ blockEnd: Int, limit: Int, start: Int, _ tables: inout Tables) -> Bool {
        guard let first = number(1) else { return false }
        cursor -= 1
        let format = first >> 2 & 3
        let source: ZstandardSequences.Literals
        if first & 2 == 0 {
            let width = [1, 2, 1, 3][format]
            guard width <= blockEnd - cursor, let header = number(width) else { return false }
            let count = header >> (width == 1 ? 3 : 4)
            let isRepeated = first & 1 == 1
            guard count <= limit, (isRepeated ? 1 : count) <= blockEnd - cursor else { return false }
            if isRepeated {
                prepareLiterals()
                for index in 0..<count { literals[index] = input[cursor] }
                cursor += 1
                source = .init(bytes: literals, range: 0..<count)
            } else {
                source = .init(bytes: input, range: cursor..<(cursor + count))
                cursor += count
            }
        } else {
            let width = [3, 3, 4, 5][format]
            let sizeBits = [10, 10, 14, 18][format]
            guard width <= blockEnd - cursor, let header = number(width) else { return false }
            let count = header >> 4 & (1 << sizeBits - 1)
            let size = header >> (4 + sizeBits)
            guard count <= limit, size <= blockEnd - cursor else { return false }
            let literalsEnd = cursor + size
            if first & 1 == 0 {
                guard let table = ZstandardHuffman(input, &cursor, end: literalsEnd) else { return false }
                tables.literals = table
            }
            prepareLiterals()
            guard let table = tables.literals,
                  table.decode(input, cursor..<literalsEnd, into: &literals, count: count, inFour: format != 0) else { return false }
            cursor = literalsEnd
            source = .init(bytes: literals, range: 0..<count)
        }
        guard let sequences = readSequences(blockEnd, &tables) else { return false }
        cursor = blockEnd
        guard let total = sequences.run(input, source, &tables.recent, into: &output, start: start, at: produced, limit: min(limit, expected - produced)) else { return false }
        produced += total
        return true
    }

    private mutating func prepareLiterals() {
        if literals.isEmpty { literals = [UInt8](repeating: 0, count: Self.largestBlock + Self.margin) }
    }

    private mutating func readSequences(_ blockEnd: Int, _ tables: inout Tables) -> ZstandardSequences? {
        guard cursor < blockEnd else { return nil }
        let first = Int(input[cursor])
        let width = first < 128 ? 1 : first < 255 ? 2 : 3
        guard width <= blockEnd - cursor else { return nil }
        var count = first
        if width == 2 { count = (first - 128) << 8 + Int(input[cursor + 1]) }
        if width == 3 { count = 0x7F00 + Int(input[cursor + 1]) + Int(input[cursor + 2]) << 8 }
        cursor += width
        if count == 0 { return cursor == blockEnd ? ZstandardSequences() : nil }
        guard cursor < blockEnd else { return nil }
        let modes = Int(input[cursor])
        cursor += 1
        guard modes & 3 == 0,
              let lengths = ZstandardStates.read(.lengths, mode: modes >> 6, last: tables.lengths, input, &cursor, end: blockEnd),
              let offsets = ZstandardStates.read(.offsets, mode: modes >> 4 & 3, last: tables.offsets, input, &cursor, end: blockEnd),
              let matches = ZstandardStates.read(.matches, mode: modes >> 2 & 3, last: tables.matches, input, &cursor, end: blockEnd),
              cursor < blockEnd else { return nil }
        tables.lengths = lengths
        tables.offsets = offsets
        tables.matches = matches
        return ZstandardSequences(count: count, range: cursor..<blockEnd, lengths: lengths, offsets: offsets, matches: matches)
    }
}
