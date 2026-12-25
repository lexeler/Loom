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
        switch (width, isLittle) {
        case (1, _):
            deinterleave(&samples, width: 1, frames: frames) { Self.scaled(UInt32(bytes[$0]) << 24) }
        case (2, false):
            deinterleave(&samples, width: 2, frames: frames) { Self.scaled(UInt32(bytes[$0]) << 24 | UInt32(bytes[$0 &+ 1]) << 16) }
        case (2, true):
            deinterleave(&samples, width: 2, frames: frames) { Self.scaled(UInt32(bytes[$0 &+ 1]) << 24 | UInt32(bytes[$0]) << 16) }
        case (3, false):
            deinterleave(&samples, width: 3, frames: frames) { at in
                Self.scaled(UInt32(bytes[at]) << 24 | UInt32(bytes[at &+ 1]) << 16 | UInt32(bytes[at &+ 2]) << 8)
            }
        case (3, true):
            deinterleave(&samples, width: 3, frames: frames) { at in
                Self.scaled(UInt32(bytes[at &+ 2]) << 24 | UInt32(bytes[at &+ 1]) << 16 | UInt32(bytes[at]) << 8)
            }
        case (4, false):
            deinterleave(&samples, width: 4, frames: frames) { Self.scaled(Self.word(bytes, $0, isLittle: false)) }
        case (4, true):
            deinterleave(&samples, width: 4, frames: frames) { Self.scaled(Self.word(bytes, $0, isLittle: true)) }
        default:
            break
        }
        return samples
    }

    private func unsignedSamples(frames: Int, count: Int, bytes: [UInt8]) -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        deinterleave(&samples, width: 1, frames: frames) { Float(Int(bytes[$0]) - 128) / 128 }
        return samples
    }

    private func lawSamples(_ table: [Float], frames: Int, count: Int, bytes: [UInt8]) -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        deinterleave(&samples, width: 1, frames: frames) { table[Int(bytes[$0])] }
        return samples
    }

    private func floatSamples(width: Int, isLittle: Bool, frames: Int, count: Int, bytes: [UInt8]) throws -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        let valid: Bool
        switch (width, isLittle) {
        case (4, false): valid = fillFloats(&samples, width: 4, isLittle: false, frames: frames, bytes: bytes)
        case (4, true): valid = fillFloats(&samples, width: 4, isLittle: true, frames: frames, bytes: bytes)
        case (8, false): valid = fillFloats(&samples, width: 8, isLittle: false, frames: frames, bytes: bytes)
        case (8, true): valid = fillFloats(&samples, width: 8, isLittle: true, frames: frames, bytes: bytes)
        default: valid = true
        }
        guard valid else { throw LoomAudioPayloadError.badSamples }
        return samples
    }

    @inline(__always)
    private func fillFloats(_ samples: inout [Float], width: Int, isLittle: Bool, frames: Int, bytes: [UInt8]) -> Bool {
        let stride = width * channels
        for channel in 0..<channels {
            var place = range.lowerBound + channel * width
            var out = channel * frames
            for _ in 0..<frames {
                let value = width == 4 ? Double(Float(bitPattern: Self.word(bytes, place, isLittle: isLittle)))
                    : Double(bitPattern: Self.longWord(bytes, place, isLittle: isLittle))
                guard abs(value) <= Double(LoomAudioPayload.maxAmplitude) else { return false }
                samples[out] = Float(value)
                place &+= stride
                out &+= 1
            }
        }
        return true
    }

    @inline(__always)
    private func deinterleave(_ samples: inout [Float], width: Int, frames: Int, read: (Int) -> Float) {
        let stride = width * channels
        for channel in 0..<channels {
            var place = range.lowerBound + channel * width
            var out = channel * frames
            for _ in 0..<frames {
                samples[out] = read(place)
                place &+= stride
                out &+= 1
            }
        }
    }

    @inline(__always)
    private static func scaled(_ word: UInt32) -> Float {
        Float(Int32(bitPattern: word)) / 2_147_483_648
    }

    @inline(__always)
    private static func word(_ bytes: [UInt8], _ at: Int, isLittle: Bool) -> UInt32 {
        let first = UInt32(bytes[at]), second = UInt32(bytes[at &+ 1]), third = UInt32(bytes[at &+ 2]), fourth = UInt32(bytes[at &+ 3])
        if isLittle {
            let low = first | second << 8
            return low | third << 16 | fourth << 24
        }
        let high = first << 24 | second << 16
        return high | third << 8 | fourth
    }

    @inline(__always)
    private static func longWord(_ bytes: [UInt8], _ at: Int, isLittle: Bool) -> UInt64 {
        if isLittle {
            return UInt64(bytes[at &+ 7]) << 56 | UInt64(bytes[at &+ 6]) << 48 | UInt64(bytes[at &+ 5]) << 40 | UInt64(bytes[at &+ 4]) << 32
                | UInt64(bytes[at &+ 3]) << 24 | UInt64(bytes[at &+ 2]) << 16 | UInt64(bytes[at &+ 1]) << 8 | UInt64(bytes[at])
        }
        return UInt64(bytes[at]) << 56 | UInt64(bytes[at &+ 1]) << 48 | UInt64(bytes[at &+ 2]) << 40 | UInt64(bytes[at &+ 3]) << 32
            | UInt64(bytes[at &+ 4]) << 24 | UInt64(bytes[at &+ 5]) << 16 | UInt64(bytes[at &+ 6]) << 8 | UInt64(bytes[at &+ 7])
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
