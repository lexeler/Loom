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
        return Int(truncatingIfNeeded: cache >> UInt64(64 - count))
    }

    mutating func skip(_ count: Int) {
        left -= count
        if count <= held {
            cache <<= UInt64(count)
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
        while held <= 56 {
            if next < end {
                cache |= UInt64(bytes[next]) << UInt64(56 - held)
                next += 1
            }
            held += 8
        }
    }
}
