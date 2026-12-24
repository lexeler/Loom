enum ByteWords {
    private static let repeats: [UInt64] = [0, 0x0101_0101_0101_0101, 0x0001_0001_0001_0001, 0x0001_0000_0100_0001, 0x1_0000_0001, 0x100_0000_0001, 0x1_0000_0000_0001, 0x100_0000_0000_0001]
    private static let gaps = [0, 7, 6, 6, 4, 5, 6, 7]

    @inline(__always)
    static func word(_ bytes: [UInt8], _ start: Int) -> UInt64 {
        precondition(start >= 0 && start < bytes.count - 7)
        return read(bytes, start)
    }

    @inline(__always)
    static func word(_ bytes: [UInt8], _ start: Int, bit: Int) -> UInt64 {
        word(bytes, start + bit >> 3) &>> UInt64(truncatingIfNeeded: bit & 7)
    }

    @inline(__always)
    static func store(_ word: UInt64, _ bytes: inout [UInt8], _ start: Int) {
        precondition(start >= 0 && start < bytes.count - 7)
        write(word, &bytes, start)
    }

    @inline(__always)
    static func copy(_ source: [UInt8], _ start: Int, _ bytes: inout [UInt8], _ target: Int, _ count: Int) {
        var from = start
        var place = target
        let stop = target + count
        repeat {
            precondition(from >= 0 && from < source.count - 15 && place >= 0 && place < bytes.count - 15)
            write(read(source, from), &bytes, place)
            write(read(source, from &+ 8), &bytes, place &+ 8)
            from += 16
            place += 16
        } while place < stop
    }

    @inline(__always)
    static func copyBack(_ bytes: inout [UInt8], _ target: Int, _ distance: Int, _ count: Int) {
        var from = target - distance
        var place = target
        let stop = target + count
        if distance < 8 {
            let unit = word(bytes, from) & (1 &<< UInt64(truncatingIfNeeded: distance &* 8) &- 1)
            store(unit &* repeats[distance], &bytes, target)
            place += gaps[distance]
        }
        repeat {
            precondition(from >= 0 && from < place && place < bytes.count - 15)
            write(read(bytes, from), &bytes, place)
            write(read(bytes, from &+ 8), &bytes, place &+ 8)
            from += 16
            place += 16
        } while place < stop
    }

    @inline(__always)
    static func low(_ word: UInt64, _ count: Int) -> Int {
        Int(truncatingIfNeeded: word & (1 &<< UInt64(truncatingIfNeeded: count) &- 1))
    }

    static func bitsBeforeMarker(_ bytes: [UInt8], _ range: Range<Int>) -> Int? {
        guard let last = bytes[range].last, last != 0 else { return nil }
        return range.count * 8 - 1 - last.leadingZeroBitCount
    }

    @inline(__always)
    private static func read(_ bytes: [UInt8], _ start: Int) -> UInt64 {
        UInt64(bytes[start])
            | UInt64(bytes[start &+ 1]) << 8
            | UInt64(bytes[start &+ 2]) << 16
            | UInt64(bytes[start &+ 3]) << 24
            | UInt64(bytes[start &+ 4]) << 32
            | UInt64(bytes[start &+ 5]) << 40
            | UInt64(bytes[start &+ 6]) << 48
            | UInt64(bytes[start &+ 7]) << 56
    }

    @inline(__always)
    private static func write(_ word: UInt64, _ bytes: inout [UInt8], _ start: Int) {
        for index in 0..<8 { bytes[start &+ index] = UInt8(truncatingIfNeeded: word &>> UInt64(truncatingIfNeeded: index &* 8)) }
    }
}
