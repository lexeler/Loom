import Foundation
import LoomWireBytes

extension LoomAudioPayload {
    public static func decodeWave(_ data: Data, limits: LoomAudioLimits) throws -> LoomAudioPayload {
        guard data.count <= limits.maxFileBytes else { throw LoomAudioPayloadError.limitExceeded }
        guard data.count >= 12 else { throw LoomAudioPayloadError.truncated }
        guard LoomAudioContainer.sniff(data) == .wav else { throw LoomAudioPayloadError.badMagic }
        let size = LoomWireBytes.word(data, at: data.startIndex + 4, as: UInt32.self)
        guard size <= data.count - 8 else { throw LoomAudioPayloadError.truncated }
        guard size == data.count - 8 else { throw LoomAudioPayloadError.trailingBytes }

        var format: WaveFormat?
        var audio: Range<Int>?
        var offset = data.startIndex + 12
        while offset < data.endIndex {
            guard data.endIndex - offset >= 8 else { throw LoomAudioPayloadError.truncated }
            let id = LoomWireBytes.word(data, at: offset, as: UInt32.self)
            let length = LoomWireBytes.word(data, at: offset + 4, as: UInt32.self)
            offset += 8
            guard length <= data.endIndex - offset else { throw LoomAudioPayloadError.truncated }
            let body = offset..<(offset + Int(length))
            switch id {
            case 0x2074_6d66:
                guard format == nil else { throw LoomAudioPayloadError.badFormat }
                format = try WaveFormat(data[body], limits: limits)
            case 0x6174_6164:
                guard format != nil, audio == nil else { throw LoomAudioPayloadError.badFormat }
                audio = body
            default:
                break
            }
            offset = body.upperBound
            if !length.isMultiple(of: 2) {
                guard offset < data.endIndex else { throw LoomAudioPayloadError.truncated }
                offset += 1
            }
        }
        guard let format, let audio else { throw LoomAudioPayloadError.badFormat }
        return try format.decode(data, in: audio, limits: limits)
    }
}

private struct WaveFormat {
    let channels: Int
    let rate: Int
    let width: Int
    let floatingPoint: Bool
    let paddingMask: UInt32

    init(_ data: Data, limits: LoomAudioLimits) throws {
        let start = data.startIndex
        func short(_ offset: Int) -> Int {
            Int(LoomWireBytes.word(data, at: start + offset, as: UInt16.self))
        }
        func word(_ offset: Int) -> UInt32 {
            LoomWireBytes.word(data, at: start + offset, as: UInt32.self)
        }
        guard data.count >= 16 else { throw LoomAudioPayloadError.badFormat }
        var tag = short(0)
        channels = short(2)
        let bits = short(14)
        width = bits / 8
        guard (1...2).contains(channels), channels <= limits.maxChannels,
              let sampleRate = Int(exactly: word(4)), sampleRate > 0,
              sampleRate >= limits.minSampleRate, sampleRate <= limits.maxSampleRate,
              short(12) == channels * width, UInt64(word(8)) == UInt64(sampleRate) * UInt64(short(12)) else {
            throw LoomAudioPayloadError.badFormat
        }
        rate = sampleRate
        var precision = bits
        if tag == 0xfffe {
            guard data.count == 40, short(16) == 22,
                  word(20) == 0 || word(20) == (channels == 1 ? 4 : 3),
                  data.suffix(14).elementsEqual([0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71]) else {
                throw LoomAudioPayloadError.badFormat
            }
            tag = short(24)
            precision = short(18)
        } else if data.count != 16 && !(data.count == 18 && short(16) == 0) {
            throw LoomAudioPayloadError.badFormat
        }
        switch tag {
        case 1 where [8, 16, 24, 32].contains(bits) && (1...bits).contains(precision):
            floatingPoint = false
            paddingMask = (1 << (bits - precision)) - 1
        case 3 where (bits == 32 || bits == 64) && precision == bits:
            floatingPoint = true
            paddingMask = 0
        default:
            throw LoomAudioPayloadError.badFormat
        }
    }

    func decode(_ data: Data, in audio: Range<Int>, limits: LoomAudioLimits) throws -> LoomAudioPayload {
        let stride = channels * width
        guard !audio.isEmpty, audio.count.isMultiple(of: stride) else { throw LoomAudioPayloadError.badFormat }
        let frames = audio.count / stride
        let count = audio.count / width
        guard frames <= limits.maxFrames(sampleRate: rate), limits.maxPayloadBytes >= LoomAudioPayload.headerSize,
              count <= (limits.maxPayloadBytes - LoomAudioPayload.headerSize) / 4 else {
            throw LoomAudioPayloadError.limitExceeded
        }
        var samples = [Float](repeating: 0, count: count)
        let valid: Bool
        if #available(macOS 10.14.4, *) {
            let start = audio.lowerBound - data.startIndex
            let bytes = data.span.extracting(start..<(start + audio.count))
            switch width {
            case 1: valid = fill(&samples, width: 1) { UInt64(bytes[$0]) }
            case 2: valid = fill(&samples, width: 2) { UInt64(LoomWireBytes.u16(bytes, at: $0)) }
            case 3: valid = fill(&samples, width: 3) { UInt64(LoomWireBytes.u16(bytes, at: $0)) | UInt64(bytes[$0 + 2]) << 16 }
            case 4: valid = fill(&samples, width: 4) { UInt64(LoomWireBytes.u32(bytes, at: $0)) }
            default: valid = fill(&samples, width: 8) { UInt64(LoomWireBytes.u32(bytes, at: $0)) | UInt64(LoomWireBytes.u32(bytes, at: $0 + 4)) << 32 }
            }
        } else {
            valid = fill(&samples, width: width) { offset in
                (0..<width).reduce(0) { $0 | UInt64(data[audio.lowerBound + offset + $1]) << ($1 * 8) }
            }
        }
        guard valid else { throw LoomAudioPayloadError.badSamples }
        return LoomAudioPayload(sampleRate: rate, channels: channels, frames: frames, samples: samples)
    }

    @inline(__always)
    private func fill(_ samples: inout [Float], width: Int, word: (Int) -> UInt64) -> Bool {
        floatingPoint ? fill(&samples, width: width, floatingPoint: true, word: word)
            : fill(&samples, width: width, floatingPoint: false, word: word)
    }

    @inline(__always)
    private func fill(_ samples: inout [Float], width: Int, floatingPoint: Bool, word: (Int) -> UInt64) -> Bool {
        let frames = samples.count / channels, stride = channels * width
        var valid = true
        for channel in 0..<channels {
            let first = channel &* width, plane = channel &* frames
            for frame in 0..<frames {
                let (sample, fits) = convert(word(first &+ frame &* stride), width: width, floatingPoint: floatingPoint)
                samples[plane &+ frame] = sample
                valid = fits && valid
            }
        }
        return valid
    }

    @inline(__always)
    private func convert(_ word: UInt64, width: Int, floatingPoint: Bool) -> (sample: Float, valid: Bool) {
        if floatingPoint {
            let value = width == 4 ? Double(Float(bitPattern: UInt32(truncatingIfNeeded: word))) : Double(bitPattern: word)
            return (Float(value), abs(value) <= Double(LoomAudioPayload.maxAmplitude))
        }
        let raw = UInt32(truncatingIfNeeded: word) ^ (width == 1 ? 0x80 : 0)
        return (Float(Int32(bitPattern: raw << (32 - width * 8))) / 2_147_483_648, raw & paddingMask == 0)
    }
}
