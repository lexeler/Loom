struct VorbisBook {
    private static let fastWidth = 10
    private static let mostEntries = 1 << 20
    private static let mostValues = 1 << 22

    let dimensions: Int
    let entries: Int
    private(set) var values: [Float] = []
    private var fast: [UInt32] = []
    private var fastMask: UInt64 = 0
    private var codes: [UInt32] = []
    private var places: [UInt32] = []

    var hasValues: Bool { !values.isEmpty }

    init(_ bits: inout VorbisBits, room: inout (entries: Int, values: Int)) throws {
        guard bits.read(24) == 0x564342 else { throw LoomAudioPayloadError.badFormat }
        dimensions = bits.read(16)
        entries = bits.read(24)
        guard dimensions > 0, entries > 0, entries <= room.entries else { throw LoomAudioPayloadError.badFormat }
        room.entries -= entries
        try index(Self.lengths(&bits, entries))
        let kind = bits.read(4)
        guard kind <= 2 else { throw LoomAudioPayloadError.badFormat }
        if kind > 0 { try readValues(&bits, isShared: kind == 1, room: &room.values) }
        guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
    }

    static func room() -> (entries: Int, values: Int) { (mostEntries, mostValues) }

    private static func lengths(_ bits: inout VorbisBits, _ entries: Int) throws -> [UInt8] {
        var lengths: [UInt8] = []
        if bits.flag() {
            var length = bits.read(5) + 1
            while lengths.count < entries {
                let count = bits.read(VorbisBits.width(entries - lengths.count))
                guard length <= 32, count <= entries - lengths.count, bits.left >= 0 else { throw LoomAudioPayloadError.badFormat }
                lengths += [UInt8](repeating: UInt8(length), count: count)
                length += 1
            }
        } else {
            let isSparse = bits.flag()
            guard bits.left >= entries * (isSparse ? 1 : 5) else { throw LoomAudioPayloadError.truncated }
            lengths.reserveCapacity(entries)
            for _ in 0..<entries { lengths.append(!isSparse || bits.flag() ? UInt8(bits.read(5) + 1) : 0) }
        }
        return lengths
    }

    private mutating func index(_ lengths: [UInt8]) throws {
        let used = lengths.indices.filter { lengths[$0] > 0 }
        guard let longest = lengths.max(), longest > 0 else { return }
        if used.count == 1 {
            guard longest == 1 else { throw LoomAudioPayloadError.badFormat }
            (fast, fastMask) = ([UInt32](repeating: UInt32(used[0]) << 6 | 1, count: 2), 1)
            return
        }
        let width = min(Self.fastWidth, Int(longest))
        fast = [UInt32](repeating: 0, count: 1 << width)
        fastMask = UInt64(1 << width - 1)
        var free = [UInt32](repeating: 0, count: 33), long: [(code: UInt32, place: UInt32)] = [], isOpen = false
        for entry in used {
            let length = Int(lengths[entry])
            var code: UInt32 = 0
            if isOpen {
                guard let from = (1...length).last(where: { free[$0] > 0 }) else { throw LoomAudioPayloadError.badFormat }
                code = free[from]
                free[from] = 0
                for step in from..<length { free[step + 1] = code | 1 << UInt32(31 - step) }
            } else {
                for step in 1...length { free[step] = 1 << UInt32(32 - step) }
                isOpen = true
            }
            let place = UInt32(entry) << 6 | UInt32(length)
            if length <= width {
                for index in stride(from: Int(Self.reversed(code)), to: fast.count, by: 1 << length) { fast[index] = place }
            } else {
                long.append((code, place))
            }
        }
        guard free.allSatisfy({ $0 == 0 }) else { throw LoomAudioPayloadError.badFormat }
        long.sort { $0.code < $1.code }
        (codes, places) = (long.map(\.code), long.map(\.place))
    }

    private mutating func readValues(_ bits: inout VorbisBits, isShared: Bool, room: inout Int) throws {
        let least = Self.number(bits.read(32)), step = Self.number(bits.read(32)), width = bits.read(4) + 1, isSequence = bits.flag()
        let (total, overflow) = entries.multipliedReportingOverflow(by: dimensions)
        guard !overflow, total <= room else { throw LoomAudioPayloadError.badFormat }
        room -= total
        let count = isShared ? Self.root(entries, dimensions) : total
        guard bits.left >= count * width else { throw LoomAudioPayloadError.truncated }
        let steps = (0..<count).map { _ in Float(bits.read(width)) }
        values.reserveCapacity(total)
        for entry in 0..<entries {
            var last: Float = 0, rest = entry
            for dimension in 0..<dimensions {
                let value = steps[isShared ? rest % count : entry * dimensions + dimension] * step + least + last
                if isSequence { last = value }
                values.append(value)
                rest /= count
            }
        }
    }

    private static func root(_ entries: Int, _ dimensions: Int) -> Int {
        func fits(_ value: Int) -> Bool {
            var product = 1
            for _ in 0..<dimensions {
                product *= value
                if product > entries { return false }
                if value == 1 { return true }
            }
            return true
        }
        var value = 1
        while fits(value + 1) { value += 1 }
        return value
    }

    private static func number(_ bits: Int) -> Float {
        Float(Double(sign: bits >> 31 & 1 == 0 ? .plus : .minus, exponent: (bits >> 21 & 1023) - 788, significand: Double(bits & 0x1f_ffff)))
    }

    private static func reversed(_ value: UInt32) -> UInt32 {
        var value = value
        for (shift, mask) in [(1, 0x5555_5555), (2, 0x3333_3333), (4, 0x0f0f_0f0f), (8, 0x00ff_00ff)] as [(UInt32, UInt32)] {
            value = value >> shift & mask | (value & mask) << shift
        }
        return value >> 16 | value << 16
    }

    @inline(__always)
    func decode(_ bits: inout VorbisBits) -> Int? {
        guard !fast.isEmpty else { return nil }
        let window = bits.window
        var place = fast[Int(truncatingIfNeeded: window & fastMask)]
        if place == 0 { place = find(window) }
        bits.skip(Int(place & 63))
        return bits.left >= 0 ? Int(place >> 6) : nil
    }

    @inline(never)
    private func find(_ window: UInt64) -> UInt32 {
        let code = Self.reversed(UInt32(truncatingIfNeeded: window))
        var low = 0, high = codes.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if codes[middle] <= code { low = middle } else { high = middle }
        }
        return places[low]
    }
}
