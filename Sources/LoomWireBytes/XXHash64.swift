enum XXHash64 {
    private static let primes: (UInt64, UInt64, UInt64, UInt64, UInt64) = (0x9E37_79B1_85EB_CA87, 0xC2B2_AE3D_27D4_EB4F, 0x1656_67B1_9E37_79F9, 0x85EB_CA77_C2B2_AE63, 0x27D4_EB2F_1656_67C5)

    @inline(__always)
    private static func rotate(_ value: UInt64, _ count: UInt64) -> UInt64 { value << count | value >> (64 - count) }

    @inline(__always)
    private static func mix(_ sum: UInt64, _ word: UInt64) -> UInt64 { rotate(sum &+ word &* primes.1, 31) &* primes.0 }

    static func digest(_ bytes: [UInt8], _ range: Range<Int>) -> UInt64 {
        var cursor = range.lowerBound
        var hash = primes.4
        if range.count >= 32 {
            var lanes = (primes.0 &+ primes.1, primes.1, UInt64(0), 0 &- primes.0)
            while range.upperBound - cursor >= 32 {
                lanes.0 = mix(lanes.0, ByteWords.word(bytes, cursor))
                lanes.1 = mix(lanes.1, ByteWords.word(bytes, cursor + 8))
                lanes.2 = mix(lanes.2, ByteWords.word(bytes, cursor + 16))
                lanes.3 = mix(lanes.3, ByteWords.word(bytes, cursor + 24))
                cursor += 32
            }
            hash = rotate(lanes.0, 1) &+ rotate(lanes.1, 7) &+ rotate(lanes.2, 12) &+ rotate(lanes.3, 18)
            for lane in [lanes.0, lanes.1, lanes.2, lanes.3] { hash = (hash ^ mix(0, lane)) &* primes.0 &+ primes.3 }
        }
        hash &+= UInt64(range.count)
        while range.upperBound - cursor >= 8 {
            hash = rotate(hash ^ mix(0, ByteWords.word(bytes, cursor)), 27) &* primes.0 &+ primes.3
            cursor += 8
        }
        if range.upperBound - cursor >= 4 {
            let half = bytes[cursor..<(cursor + 4)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            hash = rotate(hash ^ half &* primes.0, 23) &* primes.1 &+ primes.2
            cursor += 4
        }
        for byte in bytes[cursor..<range.upperBound] { hash = rotate(hash ^ UInt64(byte) &* primes.4, 11) &* primes.0 }
        hash = (hash ^ hash >> 33) &* primes.1
        hash = (hash ^ hash >> 29) &* primes.2
        return hash ^ hash >> 32
    }
}
