struct FLACFile {
    private let bytes: [UInt8]
    private let audio: Int
    private let rate: Int
    private let channels: Int
    private let depth: Int
    private let total: Int
    private let longestBlock: Int

    static func starts(_ bytes: [UInt8]) -> Bool { bytes[tagEnd(bytes)...].starts(with: "fLaC".utf8) }

    private static func tagEnd(_ bytes: [UInt8]) -> Int {
        guard bytes.count >= 10, bytes.starts(with: "ID3".utf8) else { return 0 }
        let size = bytes[6..<10].reduce(0) { $0 << 7 | Int($1 & 127) }
        return min(bytes.count, size + (bytes[5] & 16 == 0 ? 10 : 20))
    }

    init(_ bytes: [UInt8]) throws {
        var offset = Self.tagEnd(bytes) + 4, isLast = false, information: Range<Int>?
        while !isLast {
            guard bytes.count - offset >= 4 else { throw LoomAudioPayloadError.truncated }
            let kind = bytes[offset] & 127, size = bytes[(offset + 1)..<(offset + 4)].reduce(0) { $0 << 8 | Int($1) }
            isLast = bytes[offset] > 127
            offset += 4
            guard kind < 127, (kind == 0) == (information == nil) else { throw LoomAudioPayloadError.badFormat }
            guard size <= bytes.count - offset else { throw LoomAudioPayloadError.truncated }
            if kind == 0 { information = offset..<(offset + size) }
            offset += size
        }
        guard let information, information.count == 34 else { throw LoomAudioPayloadError.badFormat }
        var bits = SoundBits(bytes, information)
        bits.skip(16)
        longestBlock = bits.read(16)
        bits.skip(48)
        rate = bits.read(20)
        channels = bits.read(3) + 1
        depth = bits.read(5) + 1
        total = bits.read(36)
        guard longestBlock >= 16, (4...24).contains(depth) else { throw LoomAudioPayloadError.badFormat }
        (self.bytes, audio) = (bytes, offset)
    }

    func decode(limits: LoomAudioLimits) throws -> LoomAudioPayload {
        guard channels <= limits.maxChannels, rate >= limits.minSampleRate, rate <= limits.maxSampleRate else { throw LoomAudioPayloadError.badFormat }
        let longest = min(limits.maxFrames(sampleRate: rate), max(0, limits.maxPayloadBytes - LoomAudioPayload.headerSize) / 4 / channels)
        guard total <= longest else { throw LoomAudioPayloadError.limitExceeded }
        var planes = [[Float]](repeating: [], count: channels), offset = audio, last: FLACFrame?
        let likely = min(total, bytes.count * 8 / channels)
        for channel in planes.indices { planes[channel].reserveCapacity(channel == 0 ? likely * channels : likely) }
        var decoder = FLACDecoder(bytes, channels: channels, depth: depth, longestBlock: longestBlock)
        while total > 0 ? planes[0].count < total : !isTail(at: offset) {
            let frame = try header(at: offset)
            guard last.map(frame.follows) ?? true else { throw LoomAudioPayloadError.badFormat }
            guard frame.count <= longest - planes[0].count else { throw LoomAudioPayloadError.limitExceeded }
            last = frame
            offset = try decoder.decode(frame, startingAt: offset, into: &planes)
        }
        let frames = planes[0].count
        guard frames > 0, total == 0 || frames == total else { throw LoomAudioPayloadError.badFormat }
        var samples = planes.removeFirst()
        samples.reserveCapacity(frames * channels)
        for index in planes.indices {
            samples += planes[index]
            planes[index] = []
        }
        return LoomAudioPayload(sampleRate: rate, channels: channels, frames: frames, samples: samples)
    }

    private func isTail(at offset: Int) -> Bool {
        let rest = bytes[offset...]
        return rest.starts(with: "APETAGEX".utf8) || rest.count == 128 && rest.starts(with: "TAG".utf8) || rest.first ?? 0 == 0 && rest.allSatisfy { $0 == 0 }
    }

    private func header(at offset: Int) throws -> FLACFrame {
        var bits = SoundBits(bytes, offset..<bytes.count)
        guard bits.left >= 48 else { throw LoomAudioPayloadError.truncated }
        guard bits.read(15) == 0x7ffc else { throw LoomAudioPayloadError.badFormat }
        let isNumberedBySample = bits.flag(), size = bits.read(4), speed = bits.read(4), layout = bits.read(4), width = bits.read(3)
        guard !bits.flag() else { throw LoomAudioPayloadError.badFormat }
        let first = bits.read(8), more = max(0, (~first & 0xff).leadingZeroBitCount - (Int.bitWidth - 8) - 1)
        guard first & 0xc0 != 0x80, first < 0xff else { throw LoomAudioPayloadError.badFormat }
        var number = more == 0 ? first : first & (63 >> more)
        for _ in 0..<more {
            guard bits.read(2) == 2 else { throw LoomAudioPayloadError.badFormat }
            number = number << 6 | bits.read(6)
        }
        let count: Int
        switch size {
        case 0: throw LoomAudioPayloadError.badFormat
        case 1: count = 192
        case 2...5: count = 144 << size
        case 6: count = bits.read(8) + 1
        case 7: count = bits.read(16) + 1
        default: count = 1 << size
        }
        let found: Int
        switch speed {
        case 0: found = rate
        case 12: found = bits.read(8) * 1000
        case 13: found = bits.read(16)
        case 14: found = bits.read(16) * 10
        case 15: throw LoomAudioPayloadError.badFormat
        default: found = Self.rates[speed - 1]
        }
        let end = bytes.count - bits.left / 8
        guard bits.left >= 8 else { throw LoomAudioPayloadError.truncated }
        guard FLACChecksum.header(bytes[offset..<end]) == bits.read(8), found == rate, width == 0 || Self.depths[width] == depth,
              (layout < 8 ? layout + 1 : 2) == channels, layout < 11, count <= longestBlock else { throw LoomAudioPayloadError.badFormat }
        return FLACFrame(number: number, isNumberedBySample: isNumberedBySample, count: count, stereo: FLACStereo(rawValue: layout) ?? .separate, start: end + 1)
    }

    private static let rates = [88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000]
    private static let depths = [0, 8, 12, 0, 16, 20, 24, 32]
}

struct FLACFrame {
    let number: Int
    let isNumberedBySample: Bool
    let count: Int
    let stereo: FLACStereo
    let start: Int

    func follows(_ last: FLACFrame) -> Bool {
        let step = number - last.number
        return step == last.count || step == 1 && !last.isNumberedBySample
    }
}

enum FLACStereo: Int {
    case separate, leftAndSide = 8, sideAndRight, middleAndSide
}

enum FLACChecksum {
    private static let table: [UInt16] = {
        var table = (0..<256).map { index in
            (0..<8).reduce(UInt16(index) << 8) { value, _ in value << 1 ^ (value & 0x8000 == 0 ? 0 : 0x8005) }
        }
        for index in 256..<2048 { table.append(table[index - 256] << 8 ^ table[Int(table[index - 256] >> 8)]) }
        return table
    }()

    static func header(_ bytes: ArraySlice<UInt8>) -> Int {
        Int(bytes.reduce(UInt8(0)) { value, byte in (0..<8).reduce(value ^ byte) { value, _ in value << 1 ^ (value & 128 == 0 ? 0 : 7) } })
    }

    static func frame(_ bytes: [UInt8], _ range: Range<Int>) -> Int {
        let table = table
        precondition(range.lowerBound >= 0 && range.upperBound <= bytes.count && table.count == 2048)
        var value: UInt16 = 0, index = range.lowerBound
        while index &+ 8 <= range.upperBound {
            let first = Int(value &>> 8 ^ UInt16(bytes[index])), second = Int(value & 255 ^ UInt16(bytes[index &+ 1]))
            let near = table[1792 &+ first] ^ table[1536 &+ second] ^ table[1280 &+ Int(bytes[index &+ 2])] ^ table[1024 &+ Int(bytes[index &+ 3])]
            let far = table[768 &+ Int(bytes[index &+ 4])] ^ table[512 &+ Int(bytes[index &+ 5])] ^ table[256 &+ Int(bytes[index &+ 6])] ^ table[Int(bytes[index &+ 7])]
            value = near ^ far
            index &+= 8
        }
        while index < range.upperBound {
            value = value &<< 8 ^ table[Int(value &>> 8 ^ UInt16(bytes[index]))]
            index &+= 1
        }
        return Int(value)
    }
}
