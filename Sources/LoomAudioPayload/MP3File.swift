struct MP3File {
    private static let farthestFrame = 5760
    private static let farthestStart = 1 << 16
    private static let mostSteps = 1 << 20

    let header: MP3Header
    let channels: Int
    let packets: [Range<Int>]
    var skipped = 0
    var end = Int.max

    init(_ bytes: [UInt8]) throws {
        let sound = try Self.trim(bytes)
        var offset = sound.lowerBound, header: MP3Header?, free = 0, steps = Self.mostSteps
        while offset < min(sound.upperBound, sound.lowerBound + Self.farthestStart), header == nil {
            if let found = MP3Header(bytes, at: offset) {
                free = found.bitRate > 0 ? 0 : Self.freeLength(bytes, offset, found, sound.upperBound, &steps)
                if Self.follows(bytes, offset, found, free, sound.upperBound, count: 3) { header = found }
            }
            if header == nil { offset += 1 }
        }
        if let first = MP3Header(bytes, at: sound.lowerBound), first.bitRate > 0, first.whole <= sound.count, header.map(first.continues) ?? true { (offset, header) = (sound.lowerBound, first) }
        guard let header else { throw LoomAudioPayloadError.badFormat }
        self.header = header
        var packets: [Range<Int>] = [], channels = header.channels
        while let length = Self.length(bytes, offset, header, free, sound.upperBound) {
            packets.append(offset..<min(offset + length, sound.upperBound))
            channels = max(channels, MP3Header(bytes, at: offset)?.channels ?? 1)
            offset += length
            guard offset < sound.upperBound, MP3Header(bytes, at: offset)?.continues(header) != true else { continue }
            while offset < sound.upperBound, !(MP3Header(bytes, at: offset).map { $0.continues(header) && Self.follows(bytes, offset, $0, free, sound.upperBound, count: 1) } ?? false) { offset += 1 }
        }
        if let note = Self.note(bytes, packets[0], header) {
            packets.removeFirst()
            if let gaps = note.gaps {
                skipped = gaps.start + 529
                if let frames = note.frames { end = max(0, frames * header.granules * 576 - gaps.end + 529) }
            }
        }
        (self.packets, self.channels) = (packets, channels)
    }

    static func starts(_ bytes: [UInt8]) -> Bool {
        let start = bytes.firstIndex { $0 != 0 } ?? 0
        return bytes[start...].starts(with: "ID3".utf8) || MP3Header(bytes, at: start) != nil
    }

    private static func trim(_ bytes: [UInt8]) throws -> Range<Int> {
        func size(_ start: Int) -> Int { (0..<4).reduce(0) { $0 << 7 | Int(bytes[start + $1] & 127) } }
        var start = bytes.firstIndex { $0 != 0 } ?? 0, end = bytes.count
        while end - start >= 10, bytes[start...].starts(with: "ID3".utf8) {
            start += size(start + 6) + (bytes[start + 5] & 16 == 0 ? 10 : 20)
            guard start <= end else { throw LoomAudioPayloadError.truncated }
        }
        if end - start >= 128, bytes[(end - 128)...].starts(with: "TAG".utf8) { end -= 128 }
        if end - start >= 32, bytes[(end - 32)...].starts(with: "APETAGEX".utf8) {
            let length = (0..<4).reduce(0) { $0 | Int(bytes[end - 20 + $1]) << ($1 * 8) } + (bytes[end - 9] & 128 == 0 ? 0 : 32)
            if length <= end - start { end -= length }
        }
        return start..<end
    }

    private static func length(_ bytes: [UInt8], _ offset: Int, _ first: MP3Header, _ free: Int, _ end: Int) -> Int? {
        guard offset < end, let header = MP3Header(bytes, at: offset), header.continues(first) else { return nil }
        guard header.bitRate == 0 else { return header.whole }
        return free > 0 ? free + (header.isPadded ? 1 : 0) : nil
    }

    private static func follows(_ bytes: [UInt8], _ start: Int, _ first: MP3Header, _ free: Int, _ end: Int, count: Int) -> Bool {
        var offset = start
        for _ in 0..<count {
            guard let length = length(bytes, offset, first, free, end) else { return false }
            offset += length
            if offset >= end { return offset == end || offset > end && start + length < end }
        }
        return length(bytes, offset, first, free, end) != nil
    }

    private static func freeLength(_ bytes: [UInt8], _ start: Int, _ first: MP3Header, _ end: Int, _ steps: inout Int) -> Int {
        let nearest = start + 4 + first.sideLength
        for offset in stride(from: nearest, to: min(end - 4, start + farthestFrame, nearest + steps), by: 1) {
            steps -= 1
            guard let next = MP3Header(bytes, at: offset), next.continues(first) else { continue }
            let length = offset - start - (first.isPadded ? 1 : 0), third = offset + length + (next.isPadded ? 1 : 0)
            if third == end || third < end && MP3Header(bytes, at: third)?.continues(first) == true { return length }
        }
        return 0
    }

    private static func note(_ bytes: [UInt8], _ packet: Range<Int>, _ header: MP3Header) -> (frames: Int?, gaps: (start: Int, end: Int)?)? {
        func word(_ offset: Int) -> Int { offset + 4 <= packet.upperBound ? (0..<4).reduce(0) { $0 << 8 | Int(bytes[offset + $1]) } : 0 }
        if word(packet.lowerBound + 36) == 0x5642_5249 { return (word(packet.lowerBound + 50), nil) }
        var offset = packet.lowerBound + 4 + header.sideLength
        guard [0x5869_6e67, 0x496e_666f].contains(word(offset)) else { return nil }
        let flags = word(offset + 4), frames = flags & 1 == 1 && word(offset + 8) > 0 ? word(offset + 8) : nil
        offset += 8 + (flags & 1 == 0 ? 0 : 4) + (flags & 2 == 0 ? 0 : 4) + (flags & 4 == 0 ? 0 : 100) + (flags & 8 == 0 ? 0 : 4)
        guard [0x4c41_4d45, 0x4c61_7666, 0x4c61_7663].contains(word(offset)), offset + 24 <= packet.upperBound else { return (frames, nil) }
        let gaps = word(offset + 21) >> 8
        return (frames, (gaps >> 12, gaps & 0xfff))
    }
}
