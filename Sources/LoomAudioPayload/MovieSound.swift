extension SoundTrack {
    init(movie bytes: [UInt8]) throws {
        let file = MovieBoxes(bytes, 0..<bytes.count)
        guard let movie = try file.first("moov"), try movie.first("mvex") == nil, try file.first("moof") == nil else { throw LoomAudioPayloadError.badFormat }
        let tracks = try movie.all("trak").filter { track in
            guard let handler = try track.first("mdia", "hdlr"), handler.range.count >= 12 else { return false }
            return bytes[(handler.range.lowerBound + 8)...].starts(with: "soun".utf8)
        }
        guard let track = tracks.first, let media = try track.first("mdia"), let clock = try media.first("mdhd"), let table = try media.first("minf", "stbl"),
              let entry = try table.first("stsd") else {
            throw LoomAudioPayloadError.badFormat
        }
        let packets = try Self.packets(bytes, table)
        let codec = try Self.codec(bytes, entry).resolved(bytes, packets)
        self.init(codec: codec, packets: packets)
        let scale = try clock.word(clock.word(0) >> 24 == 1 ? 20 : 12)
        guard scale > 0 else { throw LoomAudioPayloadError.badFormat }
        let length = try Self.length(table)
        end = try Self.convert(length, scale, codec.rate)
        if let edit = try Self.edit(movie, track) {
            skipped = try Self.convert(edit.start, scale, codec.rate)
            let slack = scale / edit.scale + 1, stop = try edit.start + Self.convert(edit.length, edit.scale, scale)
            if edit.length > 0, stop < length - slack { end = try Self.convert(stop, scale, codec.rate) }
        } else if let gaps = try Self.gaps(bytes, movie) {
            (skipped, end) = (gaps.start * codec.gapScale, (gaps.start + gaps.length) * codec.gapScale)
        }
    }

    private static func convert(_ ticks: Int, _ scale: Int, _ target: Int) throws -> Int {
        guard scale != target else { return ticks }
        let converted = (Double(ticks) * Double(target) / Double(scale)).rounded()
        guard converted < 0x1p40 else { throw LoomAudioPayloadError.limitExceeded }
        return Int(converted)
    }

    private static func codec(_ bytes: [UInt8], _ table: MovieBoxes) throws -> Codec {
        guard try table.word(4) >= 1 else { throw LoomAudioPayloadError.badFormat }
        let entries = MovieBoxes(bytes, (table.range.lowerBound + 8)..<table.range.upperBound)
        guard let sound = try entries.next(entries.range.lowerBound), sound.body.count >= 28 else { throw LoomAudioPayloadError.badFormat }
        let details = MovieBoxes(bytes, (sound.body.lowerBound + 28)..<sound.body.upperBound)
        switch sound.name {
        case MovieBoxes.name("mp4a"):
            guard let setup = try details.first("esds"), setup.range.count > 4 else { throw LoomAudioPayloadError.badFormat }
            return try aac(descriptor: bytes, (setup.range.lowerBound + 4)..<setup.range.upperBound)
        case MovieBoxes.name("alac"):
            guard let setup = try details.first("alac"), setup.range.count > 4 else { throw LoomAudioPayloadError.badFormat }
            return .alac(try ALACDecoder(bytes, (setup.range.lowerBound + 4)..<setup.range.upperBound))
        default:
            throw LoomAudioPayloadError.badFormat
        }
    }

    private static func packets(_ bytes: [UInt8], _ table: MovieBoxes) throws -> [Range<Int>] {
        guard let sizes = try table.first("stsz"), let runs = try table.first("stsc") else { throw LoomAudioPayloadError.badFormat }
        let long = try table.first("co64")
        guard let places = try long ?? table.first("stco") else { throw LoomAudioPayloadError.badFormat }
        let fixed = try sizes.word(4), count = try sizes.word(8), chunks = try places.word(4), runCount = try runs.word(4)
        guard count > 0, count <= bytes.count / shortestPacket, chunks <= bytes.count, runCount > 0, runCount <= chunks else { throw LoomAudioPayloadError.badFormat }
        var packets: [Range<Int>] = [], run = 0
        packets.reserveCapacity(count)
        for chunk in 0..<chunks where packets.count < count {
            if run + 1 < runCount, try runs.word(8 + (run + 1) * 12) == chunk + 1 { run += 1 }
            guard try run > 0 || runs.word(8) == 1, try runs.word(16 + run * 12) == 1 else { throw LoomAudioPayloadError.badFormat }
            var offset = try long == nil ? places.word(8 + chunk * 4) : places.word(8 + chunk * 8) << 32 | places.word(12 + chunk * 8)
            for _ in 0..<min(try runs.word(12 + run * 12), count - packets.count) {
                let size = fixed > 0 ? fixed : try sizes.word(12 + packets.count * 4)
                guard size >= shortestPacket else { throw LoomAudioPayloadError.badFormat }
                guard (0...bytes.count).contains(offset), size <= bytes.count - offset else { throw LoomAudioPayloadError.truncated }
                packets.append(offset..<(offset + size))
                offset += size
            }
        }
        guard packets.count == count else { throw LoomAudioPayloadError.truncated }
        return packets
    }

    private static func length(_ table: MovieBoxes) throws -> Int {
        guard let times = try table.first("stts") else { throw LoomAudioPayloadError.badFormat }
        let count = try times.word(4)
        guard count <= times.range.count / 8 else { throw LoomAudioPayloadError.truncated }
        var length = 0
        for index in 0..<count {
            let (part, isPartTooLong) = try times.word(8 + index * 8).multipliedReportingOverflow(by: times.word(12 + index * 8))
            let (sum, isTooLong) = length.addingReportingOverflow(part)
            guard !isPartTooLong, !isTooLong, sum < 1 << 40 else { throw LoomAudioPayloadError.limitExceeded }
            length = sum
        }
        return length
    }

    private static func edit(_ movie: MovieBoxes, _ track: MovieBoxes) throws -> (start: Int, length: Int, scale: Int)? {
        guard let list = try track.first("edts", "elst"), let clock = try movie.first("mvhd") else { return nil }
        let isLong = try list.word(0) >> 24 == 1, count = try list.word(4), width = isLong ? 20 : 12
        let scale = try clock.word(clock.word(0) >> 24 == 1 ? 20 : 12)
        guard scale > 0, count <= list.range.count / width else { throw LoomAudioPayloadError.badFormat }
        var edits: [(start: Int, length: Int, scale: Int)] = []
        for index in 0..<count {
            let entry = 8 + index * width
            let length = try isLong ? list.word(entry) << 32 | list.word(entry + 4) : list.word(entry)
            let start = try isLong ? list.word(entry + 8) << 32 | list.word(entry + 12) : Int(Int32(truncatingIfNeeded: list.word(entry + 4)))
            guard start >= 0 else { continue }
            guard start < 1 << 40, (0..<(1 << 40)).contains(length) else { throw LoomAudioPayloadError.limitExceeded }
            edits.append((start, length, scale))
        }
        guard edits.count < 2 else { throw LoomAudioPayloadError.badFormat }
        return edits.first
    }

    private static func gaps(_ bytes: [UInt8], _ movie: MovieBoxes) throws -> (start: Int, length: Int)? {
        guard let meta = try movie.first("udta", "meta"), meta.range.count > 4 else { return nil }
        let items = MovieBoxes(bytes, (meta.range.lowerBound + 4)..<meta.range.upperBound)
        for item in try items.first("ilst")?.all("----") ?? [] {
            guard let name = try item.first("name"), name.range.count == 12, bytes[(name.range.lowerBound + 4)...].starts(with: "iTunSMPB".utf8),
                  let text = try item.first("data"), text.range.count > 8 else { continue }
            let words = bytes[(text.range.lowerBound + 8)..<text.range.upperBound].split(separator: 32, maxSplits: 4).prefix(4).map { word -> Int? in
                guard word.count <= 16 else { return nil }
                let digits = String(decoding: word, as: UTF8.self)
                return digits.allSatisfy(\.isHexDigit) ? Int(digits, radix: 16) : nil
            }
            guard words.count == 4, let start = words[1], let length = words[3], start < 1 << 40, length > 0, length < 1 << 40 else { return nil }
            return (start, length)
        }
        return nil
    }
}

struct MovieBoxes {
    let bytes: [UInt8]
    let range: Range<Int>

    init(_ bytes: [UInt8], _ range: Range<Int>) { (self.bytes, self.range) = (bytes, range) }

    static func name(_ text: String) -> Int { text.utf8.reduce(0) { $0 << 8 | Int($1) } }

    func word(_ offset: Int) throws -> Int {
        guard offset >= 0, offset <= range.count - 4 else { throw LoomAudioPayloadError.truncated }
        return (0..<4).reduce(0) { $0 << 8 | Int(bytes[range.lowerBound + offset + $1]) }
    }

    func next(_ start: Int) throws -> (name: Int, body: Range<Int>)? {
        guard range.upperBound - start >= 8 else { return nil }
        let offset = start - range.lowerBound, name = try word(offset + 4)
        var size = try word(offset), header = 8
        if size == 1 {
            size = try word(offset + 8) << 32 | word(offset + 12)
            header = 16
        } else if size == 0 {
            size = range.upperBound - start
        }
        guard size >= header, size <= range.upperBound - start else { throw LoomAudioPayloadError.truncated }
        return (name, (start + header)..<(start + size))
    }

    func all(_ name: String) throws -> [MovieBoxes] {
        var found: [MovieBoxes] = [], offset = range.lowerBound
        let name = Self.name(name)
        while let box = try next(offset) {
            if box.name == name { found.append(MovieBoxes(bytes, box.body)) }
            offset = box.body.upperBound
        }
        return found
    }

    func first(_ path: String...) throws -> MovieBoxes? {
        var box = self
        for name in path {
            guard let inner = try box.all(name).first else { return nil }
            box = inner
        }
        return box
    }
}
