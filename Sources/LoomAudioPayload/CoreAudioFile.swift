struct CoreAudioFile {
    private enum Content {
        case samples(Range<Int>, isFloat: Bool, isLittle: Bool, width: Int, rate: Int, channels: Int)
        case track(SoundTrack)
    }

    private let content: Content

    init(_ bytes: [UInt8]) throws {
        var chunks: [Int: Range<Int>] = [:], offset = 8
        while offset < bytes.count {
            guard bytes.count - offset >= 12 else { throw LoomAudioPayloadError.truncated }
            var bits = SoundBits(bytes, offset..<(offset + 12))
            let name = bits.read(32), high = bits.read(32), low = bits.read(32)
            offset += 12
            let isOpen = name == 0x6461_7461 && high == 0xffff_ffff && low == 0xffff_ffff
            let size = isOpen ? bytes.count - offset : low
            guard isOpen || high == 0, size <= bytes.count - offset else { throw LoomAudioPayloadError.truncated }
            if [0x6465_7363, 0x6461_7461, 0x6b75_6b69, 0x7061_6b74].contains(name) {
                guard chunks.updateValue(offset..<(offset + size), forKey: name) == nil else { throw LoomAudioPayloadError.badFormat }
            }
            offset += size
        }
        guard let description = chunks[0x6465_7363], description.count >= 32, let data = chunks[0x6461_7461], data.count > 4 else {
            throw LoomAudioPayloadError.badFormat
        }
        var bits = SoundBits(bytes, description)
        let exact = Double(bitPattern: UInt64(bits.read(32)) << 32 | UInt64(bits.read(32)))
        guard let rate = Int(exactly: exact), rate > 0 else { throw LoomAudioPayloadError.badFormat }
        let format = bits.read(32), flags = bits.read(32), packetBytes = bits.read(32), packetFrames = bits.read(32)
        let channels = bits.read(32), depth = bits.read(32), audio = (data.lowerBound + 4)..<data.upperBound
        if format == 0x6c70_636d {
            let isFloat = flags & 1 == 1, width = depth / 8
            guard (isFloat ? [32, 64] : [8, 16, 24, 32]).contains(depth), packetFrames == 1, (1...2).contains(channels), packetBytes == channels * width else {
                throw LoomAudioPayloadError.badFormat
            }
            content = .samples(audio, isFloat: isFloat, isLittle: flags & 2 == 2, width: width, rate: rate, channels: channels)
            return
        }
        guard let cookie = chunks[0x6b75_6b69], let table = chunks[0x7061_6b74] else { throw LoomAudioPayloadError.badFormat }
        let codec: SoundTrack.Codec
        switch format {
        case 0x6161_6320:
            let hasVersion = cookie.count > 4 && bytes[cookie.lowerBound] == 0
            codec = try SoundTrack.aac(descriptor: bytes, (cookie.lowerBound + (hasVersion ? 4 : 0))..<cookie.upperBound)
        case 0x616c_6163:
            let isWrapped = cookie.count >= 48 && bytes[(cookie.lowerBound + 4)...].starts(with: "frma".utf8)
            codec = .alac(try ALACDecoder(bytes, (cookie.lowerBound + (isWrapped ? 24 : 0))..<cookie.upperBound))
        default:
            throw LoomAudioPayloadError.badFormat
        }
        let packets = try Self.packets(bytes, table, audio, packetBytes)
        guard codec.coreRate == rate, codec.coreChannels == channels else { throw LoomAudioPayloadError.badFormat }
        let resolved = codec.resolved(bytes, packets)
        var track = SoundTrack(codec: resolved, packets: packets)
        bits = SoundBits(bytes, table)
        bits.skip(64)
        let high = bits.read(32), valid = high << 32 | bits.read(32)
        track.skipped = bits.readSigned(32)
        let scale = resolved.gapScale
        guard high < 0x7fff_ffff / scale, track.skipped >= 0 else { throw LoomAudioPayloadError.badFormat }
        track.skipped *= scale
        track.end = track.skipped + valid * scale
        content = .track(track)
    }

    private static func packets(_ bytes: [UInt8], _ table: Range<Int>, _ audio: Range<Int>, _ fixed: Int) throws -> [Range<Int>] {
        var bits = SoundBits(bytes, table)
        guard table.count >= 24, bits.read(32) == 0 else { throw LoomAudioPayloadError.badFormat }
        let count = bits.read(32)
        guard count <= audio.count / SoundTrack.shortestPacket else { throw LoomAudioPayloadError.truncated }
        bits.skip(128)
        var offset = audio.lowerBound
        return try (0..<count).map { _ in
            var size = fixed
            if fixed == 0 {
                var byte = 0
                repeat {
                    byte = bits.read(8)
                    size = size << 7 | byte & 127
                } while byte > 127 && size <= audio.count
            }
            guard bits.left >= 0, size <= audio.upperBound - offset else { throw LoomAudioPayloadError.truncated }
            guard size >= SoundTrack.shortestPacket else { throw LoomAudioPayloadError.badFormat }
            offset += size
            return (offset - size)..<offset
        }
    }

    func decode(_ bytes: [UInt8], limits: LoomAudioLimits) throws -> LoomAudioPayload {
        switch content {
        case .track(let track):
            return try track.decode(bytes, limits: limits)
        case .samples(let range, let isFloat, let isLittle, let width, let rate, let channels):
            guard channels <= limits.maxChannels, rate >= limits.minSampleRate, rate <= limits.maxSampleRate, range.count.isMultiple(of: width * channels) else {
                throw LoomAudioPayloadError.badFormat
            }
            let frames = range.count / width / channels
            guard frames <= limits.maxFrames(sampleRate: rate), frames * channels <= (limits.maxPayloadBytes - LoomAudioPayload.headerSize) / 4 else {
                throw LoomAudioPayloadError.limitExceeded
            }
            var samples: [Float] = []
            samples.reserveCapacity(frames * channels)
            for channel in 0..<channels {
                for frame in 0..<frames {
                    let start = range.lowerBound + (frame * channels + channel) * width
                    var word: UInt64 = 0
                    for index in 0..<width { word = word << 8 | UInt64(bytes[start + (isLittle ? width - 1 - index : index)]) }
                    let value: Double
                    if isFloat {
                        value = width == 4 ? Double(Float(bitPattern: UInt32(word))) : Double(bitPattern: word)
                    } else {
                        value = Double(Int64(bitPattern: word << UInt64(64 - width * 8))) / 0x1p63
                    }
                    guard abs(value) <= Double(LoomAudioPayload.maxAmplitude) else { throw LoomAudioPayloadError.badSamples }
                    samples.append(Float(value))
                }
            }
            return LoomAudioPayload(sampleRate: rate, channels: channels, frames: frames, samples: samples)
        }
    }
}
