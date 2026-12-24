struct SoundBits {
    private let bytes: [UInt8]
    private var next: Int
    private let end: Int
    private var cache: UInt64 = 0
    private var held = 0
    private(set) var left: Int

    init(_ bytes: [UInt8], _ range: Range<Int>) {
        self.bytes = bytes
        next = range.lowerBound
        end = range.upperBound
        left = range.count * 8
    }

    mutating func peek(_ count: Int) -> Int {
        if held < count { fill() }
        return Int(truncatingIfNeeded: (cache &>> 1) &>> UInt64(truncatingIfNeeded: 63 &- count))
    }

    @inline(__always)
    mutating func window(_ count: Int) -> UInt64 {
        if held < count { fill() }
        return cache
    }

    mutating func skip(_ count: Int) {
        left -= count
        if count < held {
            cache = cache &<< UInt64(truncatingIfNeeded: count)
            held -= count
            return
        }
        let missing = count - held, whole = missing / 8
        (cache, held) = (0, 0)
        next = whole < end - next ? next + whole : end
        fill()
        cache <<= UInt64(missing % 8)
        held -= missing % 8
    }

    mutating func read(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        let value = peek(count)
        skip(count)
        return value
    }

    mutating func readSigned(_ count: Int) -> Int {
        let shift = Int.bitWidth - count
        return (read(count) << shift) >> shift
    }

    mutating func flag() -> Bool { read(1) == 1 }

    mutating func align() { skip(left & 7) }

    private mutating func fill() {
        if next + 8 <= end {
            cache |= word(next) >> UInt64(held)
            next += (63 - held) >> 3
            held |= 56
            return
        }
        while held <= 56 {
            if next < end {
                cache |= UInt64(bytes[next]) << UInt64(56 - held)
                next += 1
            }
            held += 8
        }
    }

    private func word(_ start: Int) -> UInt64 {
        precondition(start >= 0 && start < bytes.count - 7)
        let high: UInt32 = UInt32(bytes[start]) << 24 | UInt32(bytes[start &+ 1]) << 16 | UInt32(bytes[start &+ 2]) << 8 | UInt32(bytes[start &+ 3])
        let low: UInt32 = UInt32(bytes[start &+ 4]) << 24 | UInt32(bytes[start &+ 5]) << 16 | UInt32(bytes[start &+ 6]) << 8 | UInt32(bytes[start &+ 7])
        return UInt64(high) << 32 | UInt64(low)
    }
}
