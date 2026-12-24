struct PCMFile {
    enum Encoding {
        case signed(width: Int, isLittle: Bool)
        case unsignedByte
        case float(width: Int, isLittle: Bool)
        case alaw
        case ulaw
    }

    let range: Range<Int>
    let encoding: Encoding
    let rate: Int
    let channels: Int

    func decode(_ bytes: [UInt8], limits: LoomAudioLimits) throws -> LoomAudioPayload {
        let width = try Self.checkedWidth(encoding: encoding, channels: channels, rate: rate, limits: limits)
        let (stride, overflow) = width.multipliedReportingOverflow(by: channels)
        guard !overflow, range.lowerBound >= 0, range.upperBound <= bytes.count, range.count.isMultiple(of: stride) else {
            throw LoomAudioPayloadError.badFormat
        }
        let frames = range.count / stride
        guard frames > 0 else { throw LoomAudioPayloadError.badFormat }
        guard frames <= limits.maxFrames(sampleRate: rate) else { throw LoomAudioPayloadError.limitExceeded }
        let (count, countOverflow) = frames.multipliedReportingOverflow(by: channels)
        guard !countOverflow, limits.maxPayloadBytes >= LoomAudioPayload.headerSize else {
            throw LoomAudioPayloadError.limitExceeded
        }
        guard count <= (limits.maxPayloadBytes - LoomAudioPayload.headerSize) / 4,
              count <= (Int.max - LoomAudioPayload.headerSize) / 4 else {
            throw LoomAudioPayloadError.limitExceeded
        }
        let samples = try render(width: width, frames: frames, count: count, bytes: bytes)
        return LoomAudioPayload(sampleRate: rate, channels: channels, frames: frames, samples: samples)
    }

    static func checkedWidth(encoding: Encoding, channels: Int, rate: Int, limits: LoomAudioLimits) throws -> Int {
        guard channels > 0, channels <= limits.maxChannels,
              rate > 0, rate >= limits.minSampleRate, rate <= limits.maxSampleRate else {
            throw LoomAudioPayloadError.badFormat
        }
        switch encoding {
        case .signed(let width, _):
            guard (1...4).contains(width) else { throw LoomAudioPayloadError.badFormat }
            return width
        case .float(let width, _):
            guard width == 4 || width == 8 else { throw LoomAudioPayloadError.badFormat }
            return width
        case .unsignedByte, .alaw, .ulaw:
            return 1
        }
    }

    private func render(width: Int, frames: Int, count: Int, bytes: [UInt8]) throws -> [Float] {
        switch encoding {
        case .signed(_, let isLittle):
            return signedSamples(width: width, isLittle: isLittle, frames: frames, count: count, bytes: bytes)
        case .unsignedByte:
            return unsignedSamples(frames: frames, count: count, bytes: bytes)
        case .float(_, let isLittle):
            return try floatSamples(width: width, isLittle: isLittle, frames: frames, count: count, bytes: bytes)
        case .alaw:
            return lawSamples(Self.alaw, frames: frames, count: count, bytes: bytes)
        case .ulaw:
            return lawSamples(Self.ulaw, frames: frames, count: count, bytes: bytes)
        }
    }

    private func signedSamples(width: Int, isLittle: Bool, frames: Int, count: Int, bytes: [UInt8]) -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        let stride = width * channels
        let denominator = Double(UInt64(1) << UInt64(width * 8 - 1))
        let start = range.lowerBound
        let read: (Int) -> Int64
        switch (width, isLittle) {
        case (1, _):
            read = { Int64(Int8(bitPattern: bytes[$0])) }
        case (2, false):
            read = { Int64(Int16(bitPattern: UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]))) }
        case (2, true):
            read = { Int64(Int16(bitPattern: UInt16(bytes[$0 + 1]) << 8 | UInt16(bytes[$0]))) }
        case (3, false):
            read = { at in
                let word = Int32(bytes[at]) << 16 | Int32(bytes[at + 1]) << 8 | Int32(bytes[at + 2])
                return Int64((word << 8) >> 8)
            }
        case (3, true):
            read = { at in
                let word = Int32(bytes[at + 2]) << 16 | Int32(bytes[at + 1]) << 8 | Int32(bytes[at])
                return Int64((word << 8) >> 8)
            }
        case (4, false):
            read = { at in
                let word = UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
                return Int64(Int32(bitPattern: word))
            }
        case (4, true):
            read = { at in
                let word = UInt32(bytes[at + 3]) << 24 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at])
                return Int64(Int32(bitPattern: word))
            }
        default:
            read = { _ in 0 }
        }
        for channel in 0..<channels {
            var place = start + channel * width
            var out = channel * frames
            for _ in 0..<frames {
                samples[out] = Float(Double(read(place)) / denominator)
                place += stride
                out += 1
            }
        }
        return samples
    }

    private func unsignedSamples(frames: Int, count: Int, bytes: [UInt8]) -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        let start = range.lowerBound
        for channel in 0..<channels {
            var index = start + channel
            var out = channel * frames
            for _ in 0..<frames {
                samples[out] = Float(Int(bytes[index]) - 128) / 128
                index += channels
                out += 1
            }
        }
        return samples
    }

    private func lawSamples(_ table: [Float], frames: Int, count: Int, bytes: [UInt8]) -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        let start = range.lowerBound
        for channel in 0..<channels {
            var index = start + channel
            var out = channel * frames
            for _ in 0..<frames {
                samples[out] = table[Int(bytes[index])]
                index += channels
                out += 1
            }
        }
        return samples
    }

    private func floatSamples(width: Int, isLittle: Bool, frames: Int, count: Int, bytes: [UInt8]) throws -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        let stride = width * channels
        let start = range.lowerBound
        let read: (Int) -> Double
        switch (width, isLittle) {
        case (4, false):
            read = { at in
                let word = UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
                return Double(Float(bitPattern: word))
            }
        case (4, true):
            read = { at in
                let word = UInt32(bytes[at + 3]) << 24 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at])
                return Double(Float(bitPattern: word))
            }
        case (8, false):
            read = { at in
                let word = UInt64(bytes[at]) << 56 | UInt64(bytes[at + 1]) << 48 | UInt64(bytes[at + 2]) << 40 | UInt64(bytes[at + 3]) << 32
                    | UInt64(bytes[at + 4]) << 24 | UInt64(bytes[at + 5]) << 16 | UInt64(bytes[at + 6]) << 8 | UInt64(bytes[at + 7])
                return Double(bitPattern: word)
            }
        case (8, true):
            read = { at in
                let word = UInt64(bytes[at + 7]) << 56 | UInt64(bytes[at + 6]) << 48 | UInt64(bytes[at + 5]) << 40 | UInt64(bytes[at + 4]) << 32
                    | UInt64(bytes[at + 3]) << 24 | UInt64(bytes[at + 2]) << 16 | UInt64(bytes[at + 1]) << 8 | UInt64(bytes[at])
                return Double(bitPattern: word)
            }
        default:
            read = { _ in 0 }
        }
        for channel in 0..<channels {
            var place = start + channel * width
            var out = channel * frames
            for _ in 0..<frames {
                let value = read(place)
                guard abs(value) <= Double(LoomAudioPayload.maxAmplitude) else {
                    throw LoomAudioPayloadError.badSamples
                }
                samples[out] = Float(value)
                place += stride
                out += 1
            }
        }
        return samples
    }

    private static let alaw: [Float] = (0..<256).map { code in
        let value = UInt8(code) ^ 0x55
        let segment = Int(value & 0x70) >> 4
        let low = Int(value & 0x0f) << 4
        let magnitude = segment == 0 ? low + 8 : (low + 0x108) << (segment - 1)
        let signed = value & 0x80 != 0 ? magnitude : -magnitude
        return Float(signed) / 32768
    }

    private static let ulaw: [Float] = (0..<256).map { code in
        let value = UInt8(255 - code)
        let segment = Int(value & 0x70) >> 4
        let magnitude = (((Int(value & 0x0f) << 3) + 0x84) << segment) - 0x84
        let signed = value & 0x80 != 0 ? -magnitude : magnitude
        return Float(signed) / 32768
    }
}
