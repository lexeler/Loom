import Foundation
import LoomAudioPayload
import XCTest

private struct InterchangeBuilder {
    private(set) var bytes: [UInt8] = []

    mutating func byte(_ value: Int) {
        bytes.append(UInt8(truncatingIfNeeded: value))
    }

    mutating func text(_ value: String) {
        for item in value.utf8 {
            bytes.append(item)
        }
    }

    mutating func number(_ value: Int, _ width: Int) {
        for shift in stride(from: (width - 1) * 8, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }

    mutating func raw(_ values: [UInt8]) {
        for value in values {
            bytes.append(value)
        }
    }

    mutating func chunk(_ name: String, _ body: [UInt8], size: Int? = nil, pad: Bool = true) {
        text(name)
        number(size ?? body.count, 4)
        raw(body)
        if pad, body.count.isMultiple(of: 2) == false {
            byte(0)
        }
    }
}

final class InterchangeFileTests: XCTestCase {
    private let limits = LoomAudioLimits.plugin

    private func extendedRaw(_ exponent: UInt16, _ mantissa: UInt64) -> [UInt8] {
        var result: [UInt8] = [UInt8(truncatingIfNeeded: exponent >> 8), UInt8(truncatingIfNeeded: exponent)]
        for shift in stride(from: 56, through: 0, by: -8) {
            result.append(UInt8(truncatingIfNeeded: mantissa >> UInt64(shift)))
        }
        return result
    }

    private func extendedBytes(_ value: Int) -> [UInt8] {
        guard value > 0 else { return [UInt8](repeating: 0, count: 10) }
        var exponent = 16383 + 63
        var mantissa = UInt64(value)
        while mantissa < (UInt64(1) << 63) {
            mantissa <<= 1
            exponent -= 1
        }
        return extendedRaw(UInt16(exponent), mantissa)
    }

    private func commBody(channels: Int = 1, frames: Int, bits: Int, rate: Int = 8000, type: String? = nil,
                          name: [UInt8] = [0, 0], rateBytes: [UInt8]? = nil) -> [UInt8] {
        var builder = InterchangeBuilder()
        builder.number(channels, 2)
        builder.number(frames, 4)
        builder.number(bits, 2)
        builder.raw(rateBytes ?? extendedBytes(rate))
        if let type {
            builder.text(type)
            builder.raw(name)
        }
        return builder.bytes
    }

    private func ssndBody(offset: Int = 0, block: Int = 0, skipped: [UInt8] = [], data: [UInt8]) -> [UInt8] {
        var builder = InterchangeBuilder()
        builder.number(offset, 4)
        builder.number(block, 4)
        builder.raw(skipped)
        builder.raw(data)
        return builder.bytes
    }

    private func chunk(_ name: String, _ body: [UInt8], size: Int? = nil, pad: Bool = true) -> [UInt8] {
        var builder = InterchangeBuilder()
        builder.chunk(name, body, size: size, pad: pad)
        return builder.bytes
    }

    private func form(_ chunks: [[UInt8]], kind: String = "AIFF", size: Int? = nil) -> Data {
        var body = InterchangeBuilder()
        for item in chunks {
            body.raw(item)
        }
        var file = InterchangeBuilder()
        file.text("FORM")
        file.number(size ?? body.bytes.count + 4, 4)
        file.text(kind)
        file.raw(body.bytes)
        return Data(file.bytes)
    }

    private func soundFile(kind: String = "AIFF", type: String? = nil, channels: Int = 1, frames: Int, bits: Int,
                           rate: Int = 8000, data: [UInt8], offset: Int = 0, skipped: [UInt8] = [], block: Int = 0,
                           ssndSize: Int? = nil, commBefore: Bool = true, formSize: Int? = nil, extra: [[UInt8]] = [],
                           commSize: Int? = nil, commName: [UInt8] = [0, 0], rateBytes: [UInt8]? = nil) -> Data {
        let comm = chunk("COMM", commBody(channels: channels, frames: frames, bits: bits, rate: rate, type: type,
                                          name: commName, rateBytes: rateBytes), size: commSize)
        let ssnd = chunk("SSND", ssndBody(offset: offset, block: block, skipped: skipped, data: data), size: ssndSize)
        let ordered = commBefore ? extra + [comm, ssnd] : extra + [ssnd, comm]
        return form(ordered, kind: kind, size: formSize)
    }

    private func decode(_ data: Data, limits: LoomAudioLimits? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> LoomAudioPayload {
        let payload = try LoomAudioPayload.decodeFile(data, limits: limits ?? self.limits)
        XCTAssertNoThrow(try payload.validate(limits: limits ?? self.limits), file: file, line: line)
        return payload
    }

    private func reject(_ data: Data, _ expected: LoomAudioPayloadError = .badFormat, limits: LoomAudioLimits? = nil,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try LoomAudioPayload.decodeFile(data, limits: limits ?? self.limits), file: file, line: line) {
            XCTAssertEqual($0 as? LoomAudioPayloadError, expected, file: file, line: line)
        }
    }

    private func integerBytes(_ raw: Int, width: Int, isLittle: Bool) -> [UInt8] {
        var result: [UInt8] = []
        for index in 0..<width {
            let shift = (isLittle ? index : width - 1 - index) * 8
            result.append(UInt8(truncatingIfNeeded: raw >> shift))
        }
        return result
    }

    private func signExtended(_ raw: Int, width: Int) -> Int {
        guard raw >= 0 else { return raw }
        let sign = 1 << (width * 8 - 1)
        return raw & sign == 0 ? raw : raw - (1 << (width * 8))
    }

    private func expectedInteger(_ raw: Int, width: Int) -> Float {
        Float(Double(signExtended(raw, width: width)) / Double(1 << (width * 8 - 1)))
    }

    private func floatBytes(_ value: Float) -> [UInt8] {
        let bits = UInt64(value.bitPattern)
        return (0..<4).map { UInt8(truncatingIfNeeded: bits >> UInt64((3 - $0) * 8)) }
    }

    private func doubleBytes(_ value: Double) -> [UInt8] {
        let bits = value.bitPattern
        return (0..<8).map { UInt8(truncatingIfNeeded: bits >> UInt64((7 - $0) * 8)) }
    }

    private func alawSample(_ code: UInt8) -> Float {
        let value = code ^ 0x55
        let segment = Int(value & 0x70) >> 4
        let low = Int(value & 0x0f) << 4
        let magnitude = segment == 0 ? low + 8 : (low + 0x108) << (segment - 1)
        return Float(value & 0x80 != 0 ? magnitude : -magnitude) / 32768
    }

    private func ulawSample(_ code: UInt8) -> Float {
        let value = UInt8(255 - Int(code))
        let segment = Int(value & 0x70) >> 4
        let magnitude = (((Int(value & 0x0f) << 3) + 0x84) << segment) - 0x84
        return Float(value & 0x80 != 0 ? -magnitude : magnitude) / 32768
    }

    func testAIFFDepthsKeepLeftAlignedSamples() throws {
        let vectors: [(Int, [UInt8], [Float])] = [
            (8, [0x80, 0x40, 0x7f], [-1, 0.5, Float(127) / 128]),
            (12, [0x12, 0x34, 0x80, 0x00, 0xff, 0xf0], [Float(0x1234) / 32768, -1, Float(-16) / 32768]),
            (16, [0x80, 0x00, 0x40, 0x00, 0xc0, 0x00], [-1, 0.5, -0.5]),
            (20, [0x12, 0x34, 0x5a, 0x80, 0x00, 0x00, 0xff, 0xff, 0xf0],
             [Float(0x12345a) / 8_388_608, -1, Float(-16) / 8_388_608]),
            (24, [0x80, 0x00, 0x00, 0x40, 0x00, 0x00, 0xc0, 0x00, 0x00], [-1, 0.5, -0.5]),
            (32, [0x80, 0x00, 0x00, 0x00, 0x40, 0x00, 0x00, 0x00, 0xc0, 0x00, 0x00, 0x00], [-1, 0.5, -0.5])
        ]
        for (bits, data, expected) in vectors {
            let input = soundFile(frames: expected.count, bits: bits, data: data)
            let payload = try decode(input)
            XCTAssertEqual([payload.sampleRate, payload.channels, payload.frames], [8000, 1, expected.count])
            XCTAssertEqual(payload.samples, expected, "\(bits) bit")
        }
    }

    func testAIFCFixedTypesHaveExactSamples() throws {
        for type in ["in24", "twos"] {
            let raw = [0x800000, 0x000000, 0x400000, 0x123456]
            var data: [UInt8] = []
            var expected: [Float] = []
            for value in raw {
                data += integerBytes(value, width: 3, isLittle: false)
                expected.append(expectedInteger(value, width: 3))
            }
            let input = soundFile(kind: "AIFC", type: type, frames: raw.count, bits: 24, data: data)
            XCTAssertEqual(try decode(input).samples, expected, type)
        }
        for type in ["in32", "NONE", "twos"] {
            let raw = [0x80000000, 0x00000000, 0x40000000, 0x12345678, 0xffffffff]
            var data: [UInt8] = []
            var expected: [Float] = []
            for value in raw {
                data += integerBytes(value, width: 4, isLittle: false)
                expected.append(expectedInteger(value, width: 4))
            }
            let input = soundFile(kind: "AIFC", type: type, frames: raw.count, bits: 32, data: data)
            XCTAssertEqual(try decode(input).samples, expected, type)
        }
        for type in ["fl32", "FL32"] {
            let values: [Float] = [0.5, -0.5, 4, -4, 0.25]
            let data = values.flatMap { floatBytes($0) }
            let input = soundFile(kind: "AIFC", type: type, frames: values.count, bits: 32, data: data)
            XCTAssertEqual(try decode(input).samples, values, type)
        }
        for type in ["fl64", "FL64"] {
            let values: [Double] = [0.25, -0.5, 4, -4, 0.1]
            let data = values.flatMap { doubleBytes($0) }
            let input = soundFile(kind: "AIFC", type: type, frames: values.count, bits: 64, data: data)
            XCTAssertEqual(try decode(input).samples, values.map { Float($0) }, type)
        }
        for type in ["raw "] {
            let data: [UInt8] = [0, 1, 64, 127, 128, 129, 192, 254, 255]
            let expected = data.map { Float(Int($0) - 128) / 128 }
            let input = soundFile(kind: "AIFC", type: type, frames: data.count, bits: 8, data: data)
            XCTAssertEqual(try decode(input).samples, expected, type)
        }
        for type in ["alaw", "ALAW"] {
            let data = (0..<256).map { UInt8($0) }
            let expected = data.map { alawSample($0) }
            let input = soundFile(kind: "AIFC", type: type, frames: data.count, bits: 8, data: data)
            XCTAssertEqual(try decode(input).samples, expected, type)
        }
        for type in ["ulaw", "ULAW"] {
            let data = (0..<256).map { UInt8($0) }
            let expected = data.map { ulawSample($0) }
            let input = soundFile(kind: "AIFC", type: type, frames: data.count, bits: 8, data: data)
            XCTAssertEqual(try decode(input).samples, expected, type)
        }
    }

    func testIntegerTypesAndDepthsUseTheirByteOrder() throws {
        let depths = [8, 12, 16, 20, 24, 32]
        let valuesByWidth: [[Int]] = [
            [0x80, 0x00, 0x40, 0x7f],
            [0x8000, 0x0000, 0x4000, 0xffff, 0x1234],
            [0x800000, 0x000000, 0x400000, 0xffffff, 0x12345a],
            [0x80000000, 0x00000000, 0x40000000, 0xffffffff, 0x12345678]
        ]
        for bits in depths {
            let width = (bits + 7) / 8
            let raw = valuesByWidth[width - 1]
            let expected = raw.map { expectedInteger($0, width: width) }
            for (kind, type, isLittle) in [("AIFF", nil, false), ("AIFC", "NONE", false), ("AIFC", "twos", false), ("AIFC", "sowt", true)] as [(String, String?, Bool)] {
                var data: [UInt8] = []
                for value in raw {
                    data += integerBytes(value, width: width, isLittle: isLittle)
                }
                let input = soundFile(kind: kind, type: type, frames: raw.count, bits: bits, data: data)
                XCTAssertEqual(try decode(input).samples, expected, "\(kind) \(type ?? "AIFF") \(bits)")
            }
        }
    }

    func testChannelsAreInterleavedAndPlanesAreOrdered() throws {
        let frames = 4
        let left: [Int] = [-32768, -1234, 0, 32767]
        let right: [Int] = [12345, -23456, 100, -100]
        var data: [UInt8] = []
        for index in 0..<frames {
            data += integerBytes(left[index], width: 2, isLittle: false)
            data += integerBytes(right[index], width: 2, isLittle: false)
        }
        let input = soundFile(channels: 2, frames: frames, bits: 16, data: data)
        let payload = try decode(input)
        XCTAssertEqual(Array(payload.channel(0)), left.map { expectedInteger($0, width: 2) })
        XCTAssertEqual(Array(payload.channel(1)), right.map { expectedInteger($0, width: 2) })
        var floatData: [UInt8] = []
        for index in 0..<frames {
            floatData += floatBytes(Float(left[index]) / 32768)
            floatData += floatBytes(Float(right[index]) / 32768)
        }
        let floatInput = soundFile(kind: "AIFC", type: "fl32", channels: 2, frames: frames, bits: 32, data: floatData)
        let floatPayload = try decode(floatInput)
        XCTAssertEqual(Array(floatPayload.channel(0)), left.map { Float($0) / 32768 })
        XCTAssertEqual(Array(floatPayload.channel(1)), right.map { Float($0) / 32768 })
    }

    private func coreAudioFile(flags: Int, channels: Int, bits: Int, data: [UInt8]) -> Data {
        let fields = [flags, channels * bits / 8, 1, channels, bits]
        let description = SoundBuilder.number(Int(Double(8000).bitPattern), 8) + Array("lpcm".utf8) + fields.flatMap { SoundBuilder.number($0) }
        return SoundBuilder.coreAudio([("desc", description), ("data", SoundBuilder.number(0) + data)])
    }

    private func checkBothPlanes(_ name: String, bits: Int, isLittle: Bool = false, isFloat: Bool = false,
                                 value: ((UInt8) -> Float)? = nil, file: ([UInt8]) -> Data, line: UInt = #line) throws {
        let width = bits / 8, frames = 11
        var samples: [[UInt8]] = [], values: [Float] = []
        func floating(_ value: Float) -> [UInt8] {
            let bytes = bits == 32 ? floatBytes(value) : doubleBytes(Double(value))
            return isLittle ? bytes.reversed() : bytes
        }
        for index in 0..<frames * 2 {
            if isFloat {
                values.append(Float(index - 10) / 32)
                samples.append(floating(values[index]))
            } else {
                let raw = (index * 0x1357_9bdf + 0x0181_8283) & ((1 << bits) - 1)
                values.append(value?(UInt8(truncatingIfNeeded: raw)) ?? expectedInteger(raw, width: width))
                samples.append(integerBytes(raw, width: width, isLittle: isLittle))
            }
        }
        let expected = (0..<2).flatMap { channel in (0..<frames).map { values[$0 * 2 + channel] } }
        XCTAssertEqual(try decode(file(samples.flatMap { $0 })).samples, expected, "\(name) \(bits)", line: line)
        guard isFloat else { return }
        for index in samples.indices {
            var bad = samples
            bad[index] = floating(5)
            reject(file(bad.flatMap { $0 }), .badSamples, line: line)
        }
    }

    func testEveryInterchangeTypeFillsBothPlanesAndChecksEveryFloat() throws {
        func file(_ type: String?, _ bits: Int) -> ([UInt8]) -> Data {
            { self.soundFile(kind: type == nil ? "AIFF" : "AIFC", type: type, channels: 2, frames: 11, bits: bits, data: $0) }
        }
        for bits in [8, 16, 24, 32] {
            for type in [nil, "NONE", "twos", "sowt"] as [String?] {
                try checkBothPlanes(type ?? "AIFF", bits: bits, isLittle: type == "sowt", file: file(type, bits))
            }
        }
        try checkBothPlanes("in24", bits: 24, file: file("in24", 24))
        try checkBothPlanes("in32", bits: 32, file: file("in32", 32))
        try checkBothPlanes("raw ", bits: 8, value: { Float(Int($0) - 128) / 128 }, file: file("raw ", 8))
        for type in ["alaw", "ALAW"] { try checkBothPlanes(type, bits: 8, value: alawSample, file: file(type, 8)) }
        for type in ["ulaw", "ULAW"] { try checkBothPlanes(type, bits: 8, value: ulawSample, file: file(type, 8)) }
        for type in ["fl32", "FL32"] { try checkBothPlanes(type, bits: 32, isFloat: true, file: file(type, 32)) }
        for type in ["fl64", "FL64"] { try checkBothPlanes(type, bits: 64, isFloat: true, file: file(type, 64)) }
    }

    func testEveryCoreAudioSampleTypeFillsBothPlanesAndChecksEveryFloat() throws {
        for isLittle in [false, true] {
            for (isFloat, depths) in [(false, [8, 16, 24, 32]), (true, [32, 64])] {
                for bits in depths {
                    let flags = (isFloat ? 1 : 0) + (isLittle ? 2 : 0)
                    try checkBothPlanes("CAF flags \(flags)", bits: bits, isLittle: isLittle, isFloat: isFloat) {
                        self.coreAudioFile(flags: flags, channels: 2, bits: bits, data: $0)
                    }
                }
            }
        }
    }

    func testChunkOrdersMarkersPaddingAndFormSizes() throws {
        let data: [UInt8] = [0x40, 0x00, 0xc0, 0x00]
        let expected: [Float] = [0.5, -0.5]
        let comm = chunk("COMM", commBody(frames: 2, bits: 16))
        let ssnd = chunk("SSND", ssndBody(data: data))
        let forward = form([comm, ssnd])
        let reverse = form([ssnd, comm])
        XCTAssertEqual(try decode(forward).samples, expected)
        XCTAssertEqual(try decode(reverse).samples, expected)
        for size in [0, 4, 8, 12, forward.count + 100, 0xffff_ffff] {
            XCTAssertEqual(try decode(form([comm, ssnd], size: size)).samples, expected, "\(size)")
        }
        let markers = [
            chunk("MARK", [0, 1, 0, 1, 0, 0, 0, 1, 0x41]),
            chunk("INST", [1, 2, 3]),
            chunk("NAME", Array("a".utf8)),
            chunk("ID3 ", [4, 5, 6, 7, 8]),
            chunk("FVER", [0xa2, 0x80, 0x51, 0x40]),
            chunk("CHAN", [1, 2]),
            chunk("APPL", [9, 8, 7, 6, 5])
        ]
        var marked: [UInt8] = []
        for marker in markers {
            marked += marker
        }
        let withMarkers = form([marked, comm, marked, ssnd])
        XCTAssertEqual(try decode(withMarkers).samples, expected)
        let oddTail = form([comm, ssnd, chunk("NAME", [1, 2, 3], pad: false)])
        XCTAssertEqual(try decode(oddTail).samples, expected)
        let oddBefore = form([chunk("NAME", [1, 2, 3]), comm, ssnd])
        XCTAssertEqual(try decode(oddBefore).samples, expected)
        let oddSound = soundFile(frames: 3, bits: 8, data: [0x80, 0x40, 0x7f], extra: [chunk("MARK", [1, 2, 3])])
        XCTAssertEqual(try decode(oddSound).samples, [-1, 0.5, Float(127) / 128])
        let missingPadBody = chunk("COMM", commBody(frames: 3, bits: 8)) + chunk("SSND", ssndBody(data: [0x80, 0x40, 0x7f]), pad: false)
        XCTAssertEqual(try decode(form([missingPadBody])).samples, [-1, 0.5, Float(127) / 128])
        let aifcOddComm = soundFile(kind: "AIFC", type: "NONE", frames: 2, bits: 16, data: data,
                                    commName: [3, 0x41, 0x42, 0x43, 0])
        XCTAssertEqual(try decode(aifcOddComm).samples, expected)
    }

    func testOffsetsBlockSizesAndFrameCounts() throws {
        let expected: [Float] = [0.5, -0.5, 0.25]
        let samples: [UInt8] = [0x40, 0x00, 0xc0, 0x00, 0x20, 0x00]
        let skipped: [UInt8] = [0x11, 0x22, 0x33, 0x44]
        let offsetFile = soundFile(frames: 3, bits: 16, data: samples, offset: 4, skipped: skipped, block: 7)
        XCTAssertEqual(try decode(offsetFile).samples, expected)
        let blockOnly = soundFile(frames: 3, bits: 16, data: samples, block: 123)
        XCTAssertEqual(try decode(blockOnly).samples, expected)
        let more = soundFile(frames: 2, bits: 16, data: samples)
        XCTAssertEqual(try decode(more).frames, 2)
        XCTAssertEqual(try decode(more).samples, [0.5, -0.5])
        let shorter = soundFile(frames: 5, bits: 16, data: Array(samples.prefix(4)))
        XCTAssertEqual(try decode(shorter).frames, 2)
        XCTAssertEqual(try decode(shorter).samples, [0.5, -0.5])
        let partialFrame = soundFile(frames: 5, bits: 16, data: Array(samples.prefix(3)))
        XCTAssertEqual(try decode(partialFrame).frames, 1)
        XCTAssertEqual(try decode(partialFrame).samples, [0.5])
        let hugeFrames = soundFile(frames: 0xffff_ffff, bits: 16, data: Array(samples.prefix(4)))
        XCTAssertEqual(try decode(hugeFrames).frames, 2)
        let oversizedSSND = soundFile(frames: 2, bits: 16, data: Array(samples.prefix(4)), ssndSize: 1000)
        XCTAssertEqual(try decode(oversizedSSND).samples, [0.5, -0.5])
        let maxSSND = soundFile(frames: 2, bits: 16, data: Array(samples.prefix(4)), ssndSize: 0xffff_ffff)
        XCTAssertEqual(try decode(maxSSND).samples, [0.5, -0.5])
        let offsetLeavesOne = soundFile(frames: 2, bits: 16, data: Array(samples.prefix(2)), offset: 2, skipped: [0x11, 0x22])
        XCTAssertEqual(try decode(offsetLeavesOne).frames, 1)
        XCTAssertEqual(try decode(offsetLeavesOne).samples, [0.5])
        let clampedSSND = soundFile(frames: 5, bits: 16, data: Array(samples.prefix(4)), ssndSize: 100)
        XCTAssertEqual(try decode(clampedSSND).frames, 2)
        XCTAssertEqual(try decode(clampedSSND).samples, [0.5, -0.5])
    }

    func testRateIsRoundedToAnInteger() throws {
        let fractions: [([UInt8], Int)] = [
            (extendedRaw(0x400d, 0xaddd_1745_d174_5d17), 22255), (extendedRaw(0x400c, 0xaddd_1745_d174_5d17), 11127),
            (extendedRaw(0x400e, UInt64(88201) << 47), 44101), (extendedRaw(0x400e, (UInt64(88201) << 47) - 1), 44100)
        ]
        for (rateBytes, rate) in fractions {
            XCTAssertEqual(try decode(soundFile(frames: 1, bits: 16, data: [0, 0], rateBytes: rateBytes)).sampleRate, rate)
        }
        for rate in [8000, 11025, 22050, 44100, 48000] {
            let input = soundFile(frames: 1, bits: 16, rate: rate, data: [0, 0])
            XCTAssertEqual(try decode(input).sampleRate, rate)
        }
        var high = LoomAudioLimits.plugin
        high.maxSampleRate = 192_000
        let highFile = soundFile(frames: 1, bits: 16, rate: 96_000, data: [0, 0])
        XCTAssertEqual(try decode(highFile, limits: high).sampleRate, 96_000)
        reject(highFile, .badFormat)
        let badRates: [[UInt8]] = [
            extendedRaw(0, 0),
            extendedRaw(0x3fff, UInt64(1) << 63),
            extendedRaw(0x7fff, UInt64(1) << 63),
            extendedRaw(0x407d, UInt64(1) << 63),
            extendedRaw(0x800e, UInt64(44100) << 48),
            extendedRaw(0xc00e, UInt64(44100) << 48),
            extendedRaw(1, UInt64(1) << 63),
            extendedRaw(1, 0)
        ]
        for rateBytes in badRates {
            let input = soundFile(frames: 1, bits: 16, data: [0, 0], rateBytes: rateBytes)
            reject(input, .badFormat)
        }
        reject(soundFile(frames: 1, bits: 16, rate: 7999, data: [0, 0]), .badFormat)
        reject(soundFile(frames: 1, bits: 16, rate: 48001, data: [0, 0]), .badFormat)
        var low = LoomAudioLimits.plugin
        low.minSampleRate = 44101
        reject(soundFile(frames: 1, bits: 16, rate: 44100, data: [0, 0]), .badFormat, limits: low)
    }

    func testMalformedChunksAndUnsupportedFormatsAreRejected() throws {
        let data: [UInt8] = [0x40, 0x00, 0xc0, 0x00]
        let comm = chunk("COMM", commBody(frames: 2, bits: 16))
        let ssnd = chunk("SSND", ssndBody(data: data))
        reject(Data("FORM".utf8) + Data(count: 4) + Data("ILBW".utf8) + Data(comm + ssnd), .badMagic)
        reject(Data("OggS".utf8) + Data(count: 60), .badMagic)
        reject(form([comm]), .badFormat)
        reject(form([ssnd]), .badFormat)
        reject(form([comm, comm, ssnd]), .badFormat)
        reject(form([comm, ssnd, ssnd]), .badFormat)
        reject(form([chunk("COMM", Array(commBody(frames: 2, bits: 16).prefix(16))), ssnd]), .badFormat)
        reject(form([chunk("COMM", commBody(frames: 2, bits: 16)), ssnd], kind: "AIFC"), .badFormat)
        reject(form([chunk("COMM", Array(commBody(frames: 2, bits: 16, type: "NONE").prefix(21))), ssnd], kind: "AIFC"), .badFormat)
        let shortestAIFC = soundFile(kind: "AIFC", type: "NONE", frames: 2, bits: 16, data: data, commName: [])
        XCTAssertEqual(try decode(shortestAIFC).samples, [0.5, -0.5])
        for type in ["raw\0", "raw", "none", "xyz ", "ima4"] {
            reject(soundFile(kind: "AIFC", type: type, frames: 2, bits: 16, data: data))
        }
        for bits in [0, 33, 64] {
            reject(soundFile(frames: 2, bits: bits, data: data))
            reject(soundFile(kind: "AIFC", type: "NONE", frames: 2, bits: bits, data: data))
            reject(soundFile(kind: "AIFC", type: "sowt", frames: 2, bits: bits, data: data))
        }
        reject(soundFile(channels: 0, frames: 2, bits: 16, data: data), .badFormat)
        reject(soundFile(channels: 3, frames: 2, bits: 16, data: data), .badFormat)
        reject(soundFile(frames: 0, bits: 16, data: data), .badFormat)
        reject(form([comm, chunk("SSND", [], size: 0)]), .truncated)
        for size in [1, 4, 7] {
            let bad = form([comm, chunk("SSND", [UInt8](repeating: 0, count: size), size: size, pad: false)])
            reject(bad, .truncated)
        }
        reject(soundFile(frames: 2, bits: 16, data: data, offset: 9, skipped: [0, 0, 0, 0]), .truncated)
        reject(soundFile(frames: 2, bits: 16, data: [], offset: 0), .truncated)
        reject(soundFile(frames: 2, bits: 16, data: [0]), .truncated)
        reject(form([comm, chunk("NOPE", [1, 2, 3, 4], size: 100), ssnd]), .truncated)
        for tail in 1...7 {
            reject(form([ssnd]) + Data(repeating: 0, count: tail), .truncated)
        }
        reject(form([ssnd, chunk("COMM", commBody(frames: 2, bits: 16), size: 100)]), .truncated)
        reject(form([chunk("NAME", [1, 2, 3], pad: false) + comm + ssnd]), .truncated)
        reject(form([comm, chunk("COMM", commBody(frames: 2, bits: 16), size: 18) + Array("junk".utf8) + ssnd]), .badFormat)
    }

    func testFloatAndLawSampleErrors() throws {
        for bad in [Float.nan, .infinity, -.infinity, Float(4).nextUp, Float(-4).nextDown] {
            let input = soundFile(kind: "AIFC", type: "fl32", frames: 1, bits: 32, data: floatBytes(bad))
            reject(input, .badSamples)
        }
        for bad in [Double.nan, .infinity, -.infinity, Double(4).nextUp, Double(-4).nextDown] {
            let input = soundFile(kind: "AIFC", type: "fl64", frames: 1, bits: 64, data: doubleBytes(bad))
            reject(input, .badSamples)
        }
        for type in ["fl32", "FL32", "fl64", "FL64"] {
            let input = soundFile(kind: "AIFC", type: type, frames: 1, bits: type.hasSuffix("64") ? 64 : 32, data: type.hasSuffix("64") ? doubleBytes(-4) : floatBytes(-4))
            XCTAssertNoThrow(try decode(input))
        }
    }

    func testLimitsUseTheSameRulesAsCAF() throws {
        let data: [UInt8] = [0x80, 0x00, 0x40, 0x00, 0x20, 0x00, 0x10, 0x00]
        let input = soundFile(channels: 2, frames: 4, bits: 8, data: data)
        XCTAssertEqual(input.count, 12 + 8 + 18 + 8 + 8 + 8)
        let exact = LoomAudioLimits(maxFileBytes: input.count, maxSeconds: 0.001, maxPayloadBytes: 48)
        XCTAssertEqual(try decode(input, limits: exact).byteCount, 48)
        var changed = exact
        changed.maxFileBytes -= 1
        reject(input, .limitExceeded, limits: changed)
        changed = exact
        changed.maxSeconds = 0.00049
        reject(input, .limitExceeded, limits: changed)
        changed = exact
        changed.maxSeconds = 0
        reject(input, .limitExceeded, limits: changed)
        for budget in [47, 16, 15, Int.min] {
            changed = exact
            changed.maxPayloadBytes = budget
            reject(input, .limitExceeded, limits: changed)
        }
        changed = exact
        changed.maxChannels = 1
        reject(input, .badFormat, limits: changed)
        changed = exact
        changed.minSampleRate = 8001
        reject(input, .badFormat, limits: changed)
        changed = exact
        changed.maxSampleRate = 7999
        reject(input, .badFormat, limits: changed)
        changed = exact
        changed.maxPayloadBytes = Int.max
        XCTAssertEqual(try decode(input, limits: changed).samples.count, 8)
    }

    func testAFileThatEndsAfterItsSoundKeepsTheSound() throws {
        let comm = chunk("COMM", commBody(frames: 2, bits: 16)), ssnd = chunk("SSND", ssndBody(data: [0x40, 0x00, 0xc0, 0x00]))
        for file in [form([comm, ssnd]), form([ssnd, comm])] {
            for tail in 0...7 { XCTAssertEqual(try decode(file + Data(repeating: 0, count: tail)).samples, [0.5, -0.5]) }
            for size in [5, 256, 0xffff_ffff] {
                XCTAssertEqual(try decode(file + Data(chunk("ID3 ", [1, 2, 3, 4], size: size))).samples, [0.5, -0.5])
            }
        }
    }

    func testEveryCutOfASmallFileIsSafe() throws {
        let frames = 6
        let left: [Int] = [-32768, -1234, 0, 1234, 32767, 16384]
        let right: [Int] = [100, -100, 200, -200, 300, -300]
        var data: [UInt8] = []
        for index in 0..<frames {
            data += integerBytes(left[index], width: 2, isLittle: false)
            data += integerBytes(right[index], width: 2, isLittle: false)
        }
        let expected = [left.map { expectedInteger($0, width: 2) }, right.map { expectedInteger($0, width: 2) }]
        let base = soundFile(channels: 2, frames: frames, bits: 16, data: data,
                             extra: [chunk("NAME", [1, 2, 3]), chunk("MARK", [4, 5, 6, 7, 8])])
        let bytes = [UInt8](base)
        var decoded = 0
        for end in 0...bytes.count {
            let cut = Data(bytes.prefix(end))
            guard let payload = try? LoomAudioPayload.decodeFile(cut, limits: .untrusted) else { continue }
            decoded += 1
            XCTAssertNoThrow(try payload.validate(limits: .untrusted))
            XCTAssertEqual(payload.sampleRate, 8000)
            XCTAssertEqual(payload.channels, 2)
            XCTAssertGreaterThan(payload.frames, 0)
            XCTAssertLessThanOrEqual(payload.frames, frames)
            for channel in 0..<2 {
                XCTAssertEqual(Array(payload.channel(channel)), Array(expected[channel].prefix(payload.frames)))
            }
        }
        XCTAssertGreaterThan(decoded, 0)
    }

    func testRandomByteChangesNeverCrash() {
        let data: [UInt8] = (0..<32).map { UInt8(truncatingIfNeeded: ($0 * 37 + 11) & 0xff) }
        let base = soundFile(channels: 2, frames: 8, bits: 16, data: data,
                             extra: [chunk("NAME", [1, 2, 3]), chunk("MARK", [4, 5, 6, 7, 8])])
        let source = [UInt8](base)
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        func next(_ bound: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(bound))
        }
        for _ in 0..<20_000 {
            var bytes = source
            bytes[next(bytes.count)] = UInt8(next(256))
            if let payload = try? LoomAudioPayload.decodeFile(Data(bytes), limits: .untrusted) {
                XCTAssertNoThrow(try payload.validate(limits: .untrusted))
            }
        }
    }
}
