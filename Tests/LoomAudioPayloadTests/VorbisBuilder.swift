import Foundation

struct VorbisBuilder {
    private(set) var bytes: [UInt8] = []
    private var count = 0

    init(kind: UInt8? = nil) {
        guard let kind else { return }
        for byte in [kind] + Array("vorbis".utf8) { write(Int(byte), 8) }
    }

    mutating func write(_ value: Int, _ width: Int) {
        for shift in 0..<width {
            if count.isMultiple(of: 8) { bytes.append(0) }
            bytes[count / 8] |= UInt8(value >> shift & 1) << UInt8(count % 8)
            count += 1
        }
    }

    mutating func write(_ fields: [(Int, Int)]) { for (value, width) in fields { write(value, width) } }

    static func header(channels: Int = 1, rate: Int = 8000, version: Int = 0, short: Int = 6, long: Int = 8, end: Int = 1) -> [UInt8] {
        var bits = VorbisBuilder(kind: 1)
        bits.write([(version, 32), (channels, 8), (rate, 32), (0, 48), (0, 48), (short, 4), (long, 4), (end, 1)])
        return bits.bytes
    }

    static let comment = VorbisBuilder(kind: 3).bytes + [UInt8](repeating: 0, count: 8) + [1]

    mutating func book(dimensions: Int, lengths: [Int], values: (kind: Int, steps: [Int], isSequence: Bool)? = nil) {
        let isSparse = lengths.contains(0)
        write([(0x564342, 24), (dimensions, 16), (lengths.count, 24), (0, 1), (isSparse ? 1 : 0, 1)])
        for length in lengths {
            if isSparse { write(length > 0 ? 1 : 0, 1) }
            if length > 0 { write(length - 1, 5) }
        }
        write(values)
    }

    mutating func book(dimensions: Int, first: Int, counts: [Int], values: (kind: Int, steps: [Int], isSequence: Bool)? = nil) {
        var left = counts.reduce(0, +)
        write([(0x564342, 24), (dimensions, 16), (left, 24), (1, 1), (first - 1, 5)])
        for count in counts {
            write(count, Self.width(left))
            left -= count
        }
        write(values)
    }

    private mutating func write(_ values: (kind: Int, steps: [Int], isSequence: Bool)?) {
        write(values?.kind ?? 0, 4)
        guard let values else { return }
        write([(Self.number(-3, 4), 32), (Self.number(1, 4), 32), (3, 4), (values.isSequence ? 1 : 0, 1)])
        for step in values.steps { write(step, 4) }
    }

    static func width(_ value: Int) -> Int { Int.bitWidth - value.leadingZeroBitCount }

    static func number(_ size: Int, _ shift: Int) -> Int { abs(size) | (788 - shift) << 21 | (size < 0 ? 1 << 31 : 0) }

    static let modes = 7

    static func setup(channels: Int = 1, couples: Int = 1, isSparse: Bool = false) -> [UInt8] {
        var bits = VorbisBuilder(kind: 5)
        bits.write(6, 8)
        if isSparse {
            bits.book(dimensions: 2, lengths: [1, 0, 2, 4, 0, 4, 4, 4], values: (1, [0, 3], false))
        } else {
            bits.book(dimensions: 2, lengths: [1, 2, 4, 4, 4, 4])
        }
        bits.book(dimensions: 2, first: 3, counts: [7, 2], values: (1, [0, 3, 6], false))
        bits.book(dimensions: 4, lengths: [1, 0, 1], values: (2, [3, 4, 2, 3, 0, 0, 0, 0, 2, 3, 3, 5], true))
        bits.book(dimensions: 1, lengths: Array(1...12) + [12], values: (1, Array(0..<13), false))
        bits.book(dimensions: 3, lengths: [0, 1], values: (2, [0, 0, 0, 5, 2, 4], false))
        bits.book(dimensions: 1, first: 1, counts: [0, 0, 0, 0, 0, 64])
        bits.book(dimensions: 3, lengths: [2, 2, 2, 2], values: (2, [9, 10, 11, 10, 9, 10, 11, 9, 9, 9, 11, 10], true))
        bits.write([(0, 6), (0, 16)])
        bits.write(2, 6)
        bits.write([(0, 16), (7, 8), (8000, 16), (40, 16), (4, 6), (40, 8), (1, 4), (6, 8), (6, 8)])
        bits.write([(1, 16), (3, 5), (0, 4), (1, 4), (0, 4)])
        bits.write([(1, 3), (0, 2), (6, 8), (2, 3), (1, 2), (0, 8), (0, 8), (6, 8)])
        bits.write([(1, 2), (5, 4), (12, 5), (3, 5), (20, 5), (7, 5), (28, 5), (30, 5), (9, 5)])
        bits.write([(1, 16), (0, 5), (3, 2), (7, 4)])
        bits.write(2, 6)
        for (kind, start, end, size) in [(0, 0, 128, 8), (1, 6, 90, 12), (2, 0, 250, 8)] {
            bits.write([(kind, 16), (start, 24), (end, 24), (size - 1, 24), (1, 6), (0, 8)])
            bits.write([(5, 3), (0, 1), (2, 3), (1, 1), (17, 5), (1, 8), (3, 8), (2, 8), (3, 8), (4, 8)])
        }
        bits.write(modes - 1, 6)
        for index in 0..<modes {
            let isSplit = index == 6 && channels > 1
            bits.write([(0, 16), (isSplit ? 1 : 0, 1)])
            if isSplit { bits.write(1, 4) }
            bits.write(channels > 1 ? 1 : 0, 1)
            if channels > 1 {
                bits.write(couples - 1, 8)
                for _ in 0..<couples { bits.write([(index % 2, width(channels - 1)), (1 - index % 2, width(channels - 1))]) }
            }
            bits.write(0, 2)
            if isSplit { for channel in 0..<channels { bits.write(channel % 2, 4) } }
            bits.write([(0, 8), (index == 6 ? 2 : index % 2, 8), (index % 3, 8)])
            if isSplit { bits.write([(0, 8), (1, 8), (1, 8)]) }
        }
        bits.write(modes * 2 - 1, 6)
        for index in 0..<(modes * 2) { bits.write([(index % 2, 1), (0, 32), (index / 2, 8)]) }
        bits.write(1, 1)
        return bits.bytes
    }

    static func sound(mode: Int, isLong: Bool, _ content: [UInt8]) -> [UInt8] {
        var bits = VorbisBuilder()
        bits.write([(0, 1), (mode * 2 + (isLong ? 1 : 0), width(modes * 2 - 1))])
        if isLong { bits.write(3, 2) }
        for byte in content { bits.write(Int(byte), 8) }
        return bits.bytes
    }

    static func sounds(count: Int, seed: UInt64) -> [[UInt8]] {
        var state = seed
        func next(_ count: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state >> 11) % count
        }
        return (0..<count).map { _ in sound(mode: next(modes), isLong: next(3) > 0, (0..<next(60)).map { _ in UInt8(next(256)) }) }
    }

    static func file(channels: Int, count: Int = 40, seed: UInt64, perPage: Int = 4, shift: Int = 0, cut: Int = 0) -> [UInt8] {
        let sounds = sounds(count: count, seed: seed)
        return OggBuilder.file([header(channels: channels), comment, setup(channels: channels)] + sounds, frames: frames(sounds), perPage: perPage, shift: shift, cut: cut)
    }

    static func frames(_ sounds: [[UInt8]], short: Int = 6, long: Int = 8) -> [Int] {
        var last = 0, count = 0
        return sounds.map { packet in
            let size = 1 << (Int(packet[0]) >> 1 & 1 == 1 ? long : short)
            count += last == 0 ? 0 : (last + size) / 4
            last = size
            return count
        }
    }
}

struct OggBuilder {
    var bytes: [UInt8] = []
    var serial = 7
    private var number = 0

    static func file(_ packets: [[UInt8]], frames: [Int], perPage: Int = 4, shift: Int = 0, cut: Int = 0) -> [UInt8] {
        var file = OggBuilder()
        file.page([packets[0]], granule: 0, kind: 2)
        file.page([packets[1], packets[2]], granule: 0)
        let sounds = Array(packets.dropFirst(3))
        for start in stride(from: 0, to: sounds.count, by: perPage) {
            let end = min(start + perPage, sounds.count), isLast = end == sounds.count
            file.page(Array(sounds[start..<end]), granule: frames[end - 1] + shift - (isLast ? cut : 0), kind: isLast ? 4 : 0)
        }
        return file.bytes
    }

    mutating func page(_ packets: [[UInt8]], granule: Int, kind: UInt8 = 0) {
        page(sizes: packets.flatMap { [UInt8](repeating: 255, count: $0.count / 255) + [UInt8($0.count % 255)] }, packets.flatMap { $0 }, granule: granule, kind: kind)
    }

    mutating func page(sizes: [UInt8], _ body: [UInt8], granule: Int, kind: UInt8 = 0) {
        var page = Array("OggS".utf8) + [0, kind]
        for (value, count) in [(granule, 8), (serial, 4), (number, 4), (0, 4), (sizes.count, 1)] {
            page += (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        page += sizes
        page += body
        bytes += Self.sealed(page)
        self.number += 1
    }

    static func sealed(_ page: [UInt8]) -> [UInt8] {
        var page = page, value: UInt32 = 0
        for index in 22..<26 { page[index] = 0 }
        for byte in page {
            value ^= UInt32(byte) << 24
            for _ in 0..<8 { value = value << 1 ^ (value >> 31 == 1 ? 0x04c1_1db7 : 0) }
        }
        for index in 0..<4 { page[22 + index] = UInt8(truncatingIfNeeded: value >> UInt32(index * 8)) }
        return page
    }
}
