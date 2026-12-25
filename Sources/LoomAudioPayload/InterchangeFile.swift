struct InterchangeFile {
    private struct Format {
        let channels: Int
        let frames: UInt32
        let rate: Int
        let encoding: PCMFile.Encoding
    }

    private let bytes: [UInt8]
    private let format: Format
    private let sound: Range<Int>

    static func starts(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 12, word(bytes, 0) == 0x464f_524d else { return false }
        let kind = word(bytes, 8)
        return kind == 0x4149_4646 || kind == 0x4149_4643
    }

    init(_ bytes: [UInt8]) throws {
        guard Self.starts(bytes) else { throw LoomAudioPayloadError.badMagic }
        let isAIFC = Self.word(bytes, 8) == 0x4149_4643
        var offset = 12
        var comm: Range<Int>?
        var ssnd: Range<Int>?
        while offset < bytes.count {
            guard bytes.count - offset >= 8 else {
                if comm != nil, ssnd != nil { break }
                throw LoomAudioPayloadError.truncated
            }
            let id = Self.word(bytes, offset)
            let size = Self.word(bytes, offset + 4)
            offset += 8
            let remaining = bytes.count - offset
            let isWhole = UInt64(size) <= UInt64(remaining)
            guard isWhole || id == 0x5353_4e44 || comm != nil && ssnd != nil else { throw LoomAudioPayloadError.truncated }
            let length = isWhole ? Int(size) : remaining
            let body = offset..<(offset + length)
            if id == 0x434f_4d4d {
                guard comm == nil else { throw LoomAudioPayloadError.badFormat }
                comm = body
            } else if id == 0x5353_4e44 {
                guard ssnd == nil else { throw LoomAudioPayloadError.badFormat }
                ssnd = body
            }
            offset += length
            if size & 1 == 1, offset < bytes.count {
                offset += 1
            }
        }
        guard let comm, let ssnd else { throw LoomAudioPayloadError.badFormat }
        format = try Self.parseFormat(bytes, comm, isAIFC: isAIFC)
        sound = ssnd
        self.bytes = bytes
    }

    func decode(limits: LoomAudioLimits) throws -> LoomAudioPayload {
        let width = try PCMFile.checkedWidth(encoding: format.encoding, channels: format.channels, rate: format.rate, limits: limits)
        guard format.frames > 0 else { throw LoomAudioPayloadError.badFormat }
        let range = try Self.soundRange(bytes, sound, channels: format.channels, width: width, frames: format.frames)
        let pcm = PCMFile(range: range, encoding: format.encoding, rate: format.rate, channels: format.channels)
        return try pcm.decode(bytes, limits: limits)
    }

    private static func word(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        UInt32(bytes[index]) << 24 | UInt32(bytes[index + 1]) << 16 | UInt32(bytes[index + 2]) << 8 | UInt32(bytes[index + 3])
    }

    private static func parseFormat(_ bytes: [UInt8], _ range: Range<Int>, isAIFC: Bool) throws -> Format {
        guard range.count >= (isAIFC ? 22 : 18) else { throw LoomAudioPayloadError.badFormat }
        let start = range.lowerBound
        let channels = Int(UInt16(bytes[start]) << 8 | UInt16(bytes[start + 1]))
        let frames = word(bytes, start + 2)
        let bits = Int(UInt16(bytes[start + 6]) << 8 | UInt16(bytes[start + 7]))
        let rate = try extendedRate(bytes, at: start + 8)
        guard channels > 0 else { throw LoomAudioPayloadError.badFormat }
        let encoding: PCMFile.Encoding
        if isAIFC {
            switch word(bytes, start + 18) {
            case 0x4e4f_4e45, 0x7477_6f73:
                encoding = try integerEncoding(bits: bits, isLittle: false)
            case 0x736f_7774:
                encoding = try integerEncoding(bits: bits, isLittle: true)
            case 0x696e_3234:
                encoding = .signed(width: 3, isLittle: false)
            case 0x696e_3332:
                encoding = .signed(width: 4, isLittle: false)
            case 0x666c_3332, 0x464c_3332:
                encoding = .float(width: 4, isLittle: false)
            case 0x666c_3634, 0x464c_3634:
                encoding = .float(width: 8, isLittle: false)
            case 0x7261_7720:
                encoding = .unsignedByte
            case 0x616c_6177, 0x414c_4157:
                encoding = .alaw
            case 0x756c_6177, 0x554c_4157:
                encoding = .ulaw
            default:
                throw LoomAudioPayloadError.badFormat
            }
        } else {
            encoding = try integerEncoding(bits: bits, isLittle: false)
        }
        return Format(channels: channels, frames: frames, rate: rate, encoding: encoding)
    }

    private static func integerEncoding(bits: Int, isLittle: Bool) throws -> PCMFile.Encoding {
        guard (1...32).contains(bits) else { throw LoomAudioPayloadError.badFormat }
        return .signed(width: (bits + 7) / 8, isLittle: isLittle)
    }

    private static func extendedRate(_ bytes: [UInt8], at index: Int) throws -> Int {
        let raw = UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
        let mantissa = UInt64(word(bytes, index + 2)) << 32 | UInt64(word(bytes, index + 6))
        guard raw & 0x8000 == 0 else { throw LoomAudioPayloadError.badFormat }
        let exponent = Int(raw & 0x7fff)
        guard exponent != 0, exponent != 0x7fff, mantissa != 0 else { throw LoomAudioPayloadError.badFormat }
        let shift = exponent - 16383 - 63
        let value: UInt64
        if shift >= 0 {
            guard shift < 64, mantissa <= UInt64.max >> UInt64(shift) else { throw LoomAudioPayloadError.badFormat }
            value = mantissa << UInt64(shift)
        } else {
            let drop = -shift
            guard drop < 64 else { throw LoomAudioPayloadError.badFormat }
            value = mantissa >> UInt64(drop) + mantissa >> UInt64(drop - 1) & 1
        }
        guard value > 0, let rate = Int(exactly: value) else { throw LoomAudioPayloadError.badFormat }
        return rate
    }

    private static func soundRange(_ bytes: [UInt8], _ range: Range<Int>, channels: Int, width: Int, frames: UInt32) throws -> Range<Int> {
        guard range.count >= 8 else { throw LoomAudioPayloadError.truncated }
        let start = range.lowerBound
        let offset = word(bytes, start)
        let soundStart = start + 8
        let soundCount = range.upperBound - soundStart
        guard UInt64(offset) <= UInt64(soundCount) else { throw LoomAudioPayloadError.truncated }
        let audioStart = soundStart + Int(offset)
        let available = range.upperBound - audioStart
        let (stride, overflow) = width.multipliedReportingOverflow(by: channels)
        guard !overflow, stride > 0 else { throw LoomAudioPayloadError.badFormat }
        let availableFrames = available / stride
        let usable = min(UInt64(frames), UInt64(availableFrames))
        guard usable > 0 else { throw LoomAudioPayloadError.truncated }
        let count = Int(usable)
        let (length, lengthOverflow) = count.multipliedReportingOverflow(by: stride)
        guard !lengthOverflow, length <= available else { throw LoomAudioPayloadError.truncated }
        return audioStart..<(audioStart + length)
    }
}
