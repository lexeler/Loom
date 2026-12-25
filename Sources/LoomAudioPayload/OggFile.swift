struct OggFile {
    private struct Page {
        static let shortest = 27

        let start: Int
        let body: Int
        let kind: UInt8
        let granule: Int
        let serial: Int
        let number: Int
        let checksum: UInt32

        var isFirst: Bool { kind & 2 != 0 }
        var isLast: Bool { kind & 4 != 0 }

        init?(_ bytes: [UInt8], at start: Int) {
            guard bytes.count - start >= Self.shortest, bytes[start...].starts(with: "OggS".utf8), bytes[start + 4] == 0 else { return nil }
            func number(_ offset: Int, _ count: Int) -> UInt64 { (0..<count).reduce(0) { $0 | UInt64(bytes[start + offset + $1]) << UInt64($1 * 8) } }
            self.start = start
            body = start + Self.shortest + Int(bytes[start + 26])
            kind = bytes[start + 5]
            granule = Int(truncatingIfNeeded: number(6, 8))
            serial = Int(number(14, 4))
            self.number = Int(number(18, 4))
            checksum = UInt32(number(22, 4))
        }
    }

    struct Mark {
        let packets: Int
        let granule: Int
        let isLast: Bool
    }

    private(set) var bytes: [UInt8] = []
    private(set) var packets: [Range<Int>] = []
    private(set) var marks: [Mark] = []

    static func starts(_ bytes: [UInt8]) -> Bool { bytes.starts(with: "OggS".utf8) }

    init(_ file: [UInt8], streamStartingWith magic: [UInt8]) throws {
        var offset = 0, serial: Int?, next = 0, start = 0, isInside = false, isOver = false
        while offset < file.count {
            guard let page = Page(file, at: offset) else {
                if isOver || file.count - offset >= Page.shortest { break }
                throw LoomAudioPayloadError.truncated
            }
            guard page.body <= file.count else { throw LoomAudioPayloadError.truncated }
            let sizes = file[(offset + Page.shortest)..<page.body], end = page.body + sizes.reduce(0) { $0 + Int($1) }
            guard end <= file.count else { throw LoomAudioPayloadError.truncated }
            offset = end
            if serial == nil {
                guard page.isFirst else { throw LoomAudioPayloadError.badMagic }
                guard file[page.body..<end].starts(with: magic) else { continue }
                serial = page.serial
            } else if page.isFirst, isOver || next > 1 {
                throw LoomAudioPayloadError.badFormat
            }
            guard page.serial == serial, !isOver else { continue }
            guard Self.checksum(file, page.start..<end) == page.checksum, page.number == next, (page.kind & 1 != 0) == isInside else { throw LoomAudioPayloadError.badFormat }
            next += 1
            let base = bytes.count
            bytes += file[page.body..<end]
            var place = base
            for size in sizes {
                place += Int(size)
                isInside = size == 255
                guard !isInside else { continue }
                if start < place { packets.append(start..<place) }
                start = place
            }
            if page.granule != -1 {
                guard page.granule >= 0 else { throw LoomAudioPayloadError.badFormat }
                marks.append(Mark(packets: packets.count, granule: page.granule, isLast: page.isLast))
            }
            isOver = page.isLast
        }
        guard serial != nil else { throw LoomAudioPayloadError.badMagic }
        guard offset == file.count || isOver else { throw LoomAudioPayloadError.badFormat }
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index) << 24) { value, _ in value << 1 ^ (value & 0x8000_0000 == 0 ? 0 : 0x04c1_1db7) }
    }

    private static func checksum(_ bytes: [UInt8], _ range: Range<Int>) -> UInt32 {
        let table = table, field = (range.lowerBound + 22)..<(range.lowerBound + 26)
        var value: UInt32 = 0
        for index in range {
            value = value << 8 ^ table[Int(value >> 24 ^ UInt32(field.contains(index) ? 0 : bytes[index]))]
        }
        return value
    }
}
