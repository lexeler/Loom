import Foundation
import LoomAudioPayload
import XCTest

final class Layer3Tests: XCTestCase {
    private func decode(_ bytes: [UInt8], limits: LoomAudioLimits = .plugin) throws -> LoomAudioPayload { try LoomAudioPayload.decodeFile(Data(bytes), limits: limits) }

    private func reject(_ bytes: [UInt8], _ expected: LoomAudioPayloadError = .badFormat, limits: LoomAudioLimits = .plugin, line: UInt = #line) {
        XCTAssertThrowsError(try decode(bytes, limits: limits), line: line) { XCTAssertEqual($0 as? LoomAudioPayloadError, expected, line: line) }
    }

    private func frame(version: Int = 3, layer: Int = 1, bitRate: Int = 9, rate: Int = 0, isPadded: Bool = false, mode: Int = 3, length: Int = 417, _ note: [UInt8] = []) -> [UInt8] {
        let head = [255, UInt8(0xe1 | version << 3 | layer << 1), UInt8(bitRate << 4 | rate << 2 | (isPadded ? 2 : 0)), UInt8(mode << 6)], side = mode == 3 ? 17 : 32
        let body = head + [UInt8](repeating: 0, count: side) + note
        return body + [UInt8](repeating: 0, count: length + (isPadded ? 1 : 0) - body.count)
    }

    private func note(_ name: String, _ values: [UInt8] = [], zeros: Int = 0) -> [UInt8] { Array(name.utf8) + values + [UInt8](repeating: 0, count: zeros) }

    private func info(frames: Int, start: Int, end: Int) -> [UInt8] {
        note("Info", SoundBuilder.number(1) + SoundBuilder.number(frames)) + note("LAME3.100", zeros: 12) + SoundBuilder.number(start << 12 | end, 3)
    }

    func testEncodedSoundsMatchTheReferenceDecoder() throws {
        let sounds = [(SoundSamples.jointLayer3, SoundSamples.jointLayer3Values, 44100, 2, 4410), (SoundSamples.lowLayer3, SoundSamples.lowLayer3Values, 8000, 1, 900),
                      (SoundSamples.intensityLayer3, SoundSamples.intensityLayer3Values, 22050, 2, 4032), (SoundSamples.mixedLayer3, SoundSamples.mixedLayer3Values, 44100, 1, 5760)]
        for (data, values, rate, channels, frames) in sounds {
            let payload = try decode([UInt8](data))
            XCTAssertEqual([payload.sampleRate, payload.channels, payload.frames], [rate, channels, frames])
            for (index, value) in values.enumerated() { XCTAssertEqual(payload.samples[index % channels * frames + index * (frames / 13) + 7], value, accuracy: 4e-6) }
        }
    }

    func testAnEncodedToneStartsOnTheSameSample() throws {
        let samples = try decode([UInt8](SoundSamples.lowLayer3)).samples
        for index in 40..<860 { XCTAssertEqual(samples[index], 0.4 * sin(Float(index) * 0.3), accuracy: 0.05, "\(index)") }
    }

    func testNotesAroundTheFramesAreSkipped() throws {
        let sound = [[UInt8]](repeating: frame(), count: 4).flatMap { $0 }, page = [UInt8](repeating: 7, count: 300), size: [UInt8] = [0, 0, 2, 44]
        let first = note("ID3", [3, 0, 0] + size) + page, second = note("ID3", [4, 0, 16] + size) + page + note("3DI", [4, 0, 16] + size)
        let tag = note("TAG", zeros: 125), last = page + note("APETAGEX", [208, 7, 0, 0, 76, 1, 0, 0], zeros: 16)
        let files: [[UInt8]] = [sound, first + sound, second + sound, first + second + sound, sound + tag, sound + last + tag, [0, 0, 0] + sound, first + [0, 0, 1, 2, 3] + sound]
        for file in files {
            XCTAssertEqual(try decode(file).frames, 4 * 1152)
        }
        XCTAssertEqual(try decode(sound + page + sound).frames, 8 * 1152)
        XCTAssertEqual(try decode(sound + page).frames, 4 * 1152)
        XCTAssertEqual(try decode(sound + frame().prefix(100)).frames, 5 * 1152)
        reject(note("ID3", [3, 0, 0, 127, 127, 127, 127]) + sound, .truncated)
        reject([1, 2, 3] + sound, .badMagic)
        reject(first)
        for count in 1...3 {
            let short = [[UInt8]](repeating: frame(), count: count).flatMap { $0 }
            XCTAssertEqual(try decode(short + note("LYRICSBEGIN", zeros: 700) + tag).frames, count * 1152)
        }
        XCTAssertEqual(try decode(frame() + frame() + page + sound).frames, 6 * 1152)
    }

    func testAFrameAfterAGapHasNoOldBytes() throws {
        var side = SoundBuilder()
        for (value, width) in [(200, 9), (0, 9), (400, 12), (50, 9), (200, 8), (0, 4), (0, 1), (1, 5), (1, 5), (1, 5), (15, 4), (7, 3), (0, 3), (0, 59)] { side.write(value, width) }
        let empty = frame(), full = Array(empty[..<21]) + [UInt8](repeating: 0x55, count: 396), needy = Array(empty[..<4]) + side.bytes + [UInt8](repeating: 0, count: 396)
        func isSilent(_ parts: [UInt8]...) throws -> Bool { try decode(parts.flatMap { $0 }).samples.allSatisfy { $0 == 0 } }
        XCTAssertFalse(try isSilent(full, needy, empty, empty))
        XCTAssertTrue(try isSilent(full, [1, 2, 3, 4, 5], needy, empty, empty))
        XCTAssertTrue(try isSilent(needy, empty, empty, empty))
        func half(kept: Int) -> [UInt8] {
            var side = SoundBuilder()
            for (value, width) in [(100, 9), (0, 5), (kept, 4), (800, 12), (0, 47), (400, 12), (50, 9), (200, 8), (0, 4), (0, 1), (1, 5), (1, 5), (1, 5), (15, 4), (7, 3), (0, 3)] { side.write(value, width) }
            return Array(empty[..<4]) + side.bytes + [UInt8](repeating: 0x55, count: 396)
        }
        XCTAssertFalse(try isSilent(half(kept: 0), empty, empty, empty))
        for kept in [1, 8, 15] { XCTAssertTrue(try isSilent(half(kept: kept), empty, empty, empty)) }
    }

    func testTheSearchForAFreeBitRateIsShort() throws {
        let sound = (0..<5).flatMap { _ in frame(bitRate: 0, length: 333) }
        func file(_ count: Int) -> [UInt8] {
            var bytes = [UInt8](repeating: 1, count: 46_000)
            for index in 0..<count {
                let place = (Int(String(index, radix: 2), radix: 3) ?? 0) * 4
                bytes.replaceSubrange(place..<(place + 4), with: [255, 251, 0, 0])
            }
            return bytes + sound
        }
        XCTAssertEqual(try decode(file(100)).frames, 5 * 1152)
        reject(file(512))
    }

    func testTheSilenceOfTheEncoderIsCut() throws {
        let sound = [[UInt8]](repeating: frame(), count: 4).flatMap { $0 }
        XCTAssertEqual(try decode(frame(info(frames: 4, start: 576, end: 1000)) + sound).frames, 4 * 1152 - 576 - 1000)
        XCTAssertEqual(try decode(frame(info(frames: 4, start: 0, end: 0)) + sound).frames, 4 * 1152 - 529)
        XCTAssertEqual(try decode(frame(info(frames: 2, start: 576, end: 1000)) + sound).frames, 2 * 1152 - 576 - 1000)
        XCTAssertEqual(try decode(frame(note("Xing", SoundBuilder.number(1) + SoundBuilder.number(4))) + sound).frames, 4 * 1152)
        XCTAssertEqual(try decode(frame(note("", zeros: 15) + note("VBRI")) + sound).frames, 4 * 1152)
        XCTAssertEqual(try decode(frame(info(frames: 0, start: 576, end: 1000)) + sound).frames, 4 * 1152 - 576 - 529)
        reject(frame(info(frames: 1, start: 576, end: 4095)) + sound)
        reject(frame(info(frames: 0xffff_ffff, start: 4095, end: 0)) + sound, .limitExceeded, limits: LoomAudioLimits(maxFileBytes: 1 << 20, maxSeconds: 0.1, maxPayloadBytes: 1 << 20))
    }

    func testAnyBitRateAndChannelCountMayFollow() throws {
        let free = (0..<5).flatMap { frame(bitRate: 0, isPadded: $0 % 3 == 1, length: 333) }
        XCTAssertEqual(try decode(free).frames, 5 * 1152)
        let sizes = [(1, 104), (9, 417), (14, 1044), (5, 208)]
        XCTAssertEqual(try decode(sizes.flatMap { frame(bitRate: $0.0, length: $0.1) }).frames, 4 * 1152)
        let switched = try decode(frame() + frame() + frame(mode: 0) + frame(mode: 1) + frame())
        XCTAssertEqual([switched.channels, switched.frames], [2, 5 * 1152])
        for (version, rate, expected, length) in [(3, 1, 48000, 384), (3, 2, 32000, 576), (2, 0, 22050, 261), (2, 2, 16000, 360), (0, 0, 11025, 522), (0, 1, 12000, 480), (0, 2, 8000, 720)] {
            let payload = try decode([[UInt8]](repeating: frame(version: version, rate: rate, length: length), count: 4).flatMap { $0 })
            XCTAssertEqual([payload.sampleRate, payload.frames], [expected, version == 3 ? 4608 : 2304])
        }
    }

    func testBytesOfAMissingFrameAreSilence() throws {
        let file = [UInt8](SoundSamples.intensityLayer3), whole = try decode(file), length = 131
        let rest = try decode(Array(file[length...]))
        XCTAssertEqual(rest.frames, whole.frames - 576)
        for channel in 0..<2 {
            let end = whole.channel(channel).suffix(2 * 576), other = rest.channel(channel).suffix(2 * 576)
            XCTAssertEqual(rest.samples[channel * rest.frames], 0)
            for (value, expected) in zip(other, end) { XCTAssertEqual(value, expected, accuracy: 1e-6) }
        }
    }

    func testOtherSoundsAndLongSoundsAreRefused() throws {
        for layer in [2, 3] { reject([[UInt8]](repeating: frame(layer: layer), count: 4).flatMap { $0 }, .badMagic) }
        reject(frame(version: 1) + frame(version: 1), .badMagic)
        reject(note("ID3", [4, 0, 0, 0, 0, 0, 0]) + [[UInt8]](repeating: frame(layer: 2), count: 4).flatMap { $0 })
        reject(Array(frame().prefix(400)))
        let long = [[UInt8]](repeating: frame(version: 0, rate: 2, length: 720), count: 120).flatMap { $0 }
        XCTAssertEqual(try decode(long).frames, 120 * 576)
        reject(long, .limitExceeded, limits: .untrusted)
        reject(long, .limitExceeded, limits: LoomAudioLimits(maxFileBytes: long.count, maxSeconds: 60, maxPayloadBytes: 120 * 2304 + 12))
        XCTAssertNoThrow(try decode(long, limits: LoomAudioLimits(maxFileBytes: long.count, maxSeconds: 60, maxPayloadBytes: 120 * 2304 + 16)))
        reject(long, limits: LoomAudioLimits(maxFileBytes: long.count, maxSeconds: 60, maxPayloadBytes: 24 << 20, minSampleRate: 11025))
    }

    func testFramesWithAnyFieldsAreDecoded() throws {
        var state: UInt64 = 88_172_645_463_325_252
        func next(_ count: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state >> 11) % count
        }
        for (version, length) in [(0, 522), (2, 261), (3, 417)] {
            for mode in 0..<16 {
                for _ in 0..<3 {
                    var file: [UInt8] = []
                    for _ in 0..<4 { file += frame(version: version, length: length).prefix(3) + [UInt8(mode << 4)] + (4..<length).map { _ in UInt8(next(256)) } }
                    let payload = try decode(file)
                    XCTAssertEqual(payload.frames, version == 3 ? 4608 : 2304)
                    XCTAssertNoThrow(try payload.validate(limits: .plugin))
                }
            }
        }
    }
}
