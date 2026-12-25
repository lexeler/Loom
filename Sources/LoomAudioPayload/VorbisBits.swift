struct VorbisBits {
    private let bytes: [UInt8]
    private let end: Int
    private var position: Int

    var left: Int { end &- position }

    init(_ bytes: [UInt8], _ range: Range<Int>) {
        self.bytes = bytes
        end = range.upperBound * 8
        position = range.lowerBound * 8
    }

    @inline(__always)
    var window: UInt64 {
        let start = position &>> 3
        guard left >= 64, start >= 0, start < bytes.count - 7 else { return lastWindow() }
        let word = UInt64(bytes[start])
            | UInt64(bytes[start &+ 1]) << 8
            | UInt64(bytes[start &+ 2]) << 16
            | UInt64(bytes[start &+ 3]) << 24
            | UInt64(bytes[start &+ 4]) << 32
            | UInt64(bytes[start &+ 5]) << 40
            | UInt64(bytes[start &+ 6]) << 48
            | UInt64(bytes[start &+ 7]) << 56
        return word &>> UInt64(truncatingIfNeeded: position & 7)
    }

    @inline(never)
    private func lastWindow() -> UInt64 {
        guard left > 0 else { return 0 }
        return bytes[(position / 8)..<min(position / 8 + 8, end / 8)].reversed().reduce(0) { $0 << 8 | UInt64($1) } >> UInt64(position % 8)
    }

    @inline(__always)
    mutating func skip(_ count: Int) { position += count }

    @inline(__always)
    mutating func read(_ count: Int) -> Int {
        let value = Int(truncatingIfNeeded: window & (1 &<< UInt64(truncatingIfNeeded: count) &- 1))
        skip(count)
        return value
    }

    @inline(__always)
    mutating func flag() -> Bool { read(1) == 1 }

    static func width(_ value: Int) -> Int { Int.bitWidth - max(0, value).leadingZeroBitCount }
}
