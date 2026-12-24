struct SoundBits {
    private let bytes: [UInt8]
    private var end: Int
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
        let word = UInt64(bytes[start]) << 56
            | UInt64(bytes[start &+ 1]) << 48
            | UInt64(bytes[start &+ 2]) << 40
            | UInt64(bytes[start &+ 3]) << 32
            | UInt64(bytes[start &+ 4]) << 24
            | UInt64(bytes[start &+ 5]) << 16
            | UInt64(bytes[start &+ 6]) << 8
            | UInt64(bytes[start &+ 7])
        return word &<< UInt64(truncatingIfNeeded: position & 7)
    }

    @inline(never)
    private func lastWindow() -> UInt64 {
        guard left > 0 else { return 0 }
        let rest = bytes[(position / 8)..<min(position / 8 + 8, (end + 7) / 8)]
        let word = rest.reduce(0) { $0 << 8 | UInt64($1) } << UInt64(64 - rest.count * 8 + position % 8)
        return end & 7 == 0 ? word : word & (UInt64.max << UInt64(truncatingIfNeeded: 64 - min(left, 64)))
    }

    @inline(__always)
    func peek(_ count: Int) -> Int { Self.top(window, count) }

    @inline(__always)
    static func top(_ window: UInt64, _ count: Int) -> Int { Int(truncatingIfNeeded: (window &>> 1) &>> UInt64(truncatingIfNeeded: 63 &- count)) }

    @inline(__always)
    mutating func skip(_ count: Int) { position += count }

    @inline(__always)
    mutating func read(_ count: Int) -> Int {
        let value = peek(count)
        skip(count)
        return value
    }

    @inline(__always)
    mutating func readSigned(_ count: Int) -> Int {
        let shift = Int.bitWidth - count
        return (read(count) << shift) >> shift
    }

    @inline(__always)
    mutating func flag() -> Bool { read(1) == 1 }

    mutating func align() { skip(left & 7) }

    func limited(_ count: Int) -> SoundBits {
        var copy = self
        copy.end = min(end, position &+ max(count, 0))
        return copy
    }
}
