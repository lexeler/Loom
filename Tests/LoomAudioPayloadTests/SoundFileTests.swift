import Foundation
import LoomAudioPayload
import XCTest

final class SoundFileTests: XCTestCase {
    private let limits = LoomAudioLimits.plugin

    private func source(_ frames: Int, _ channels: Int, isDeep: Bool = false, seed: UInt32) -> [[Float]] {
        var state = seed, planes = [[Float]](repeating: [], count: channels)
        for frame in 0..<frames {
            for channel in 0..<channels {
                state = state &* 1_664_525 &+ 1_013_904_223
                let value = (abs((frame * (37 + channel * 8)) % 2048 - 1024) - 512) * 24 + Int(state >> 28) - 8
                planes[channel].append(isDeep ? Float(value << 8 | Int(state >> 8 & 255)) / 8_388_608 : Float(value) / 32768)
            }
        }
        return planes
    }

    private func decode(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws -> LoomAudioPayload {
        let payload = try LoomAudioPayload.decodeFile(data, limits: limits)
        XCTAssertNoThrow(try payload.validate(limits: limits), file: file, line: line)
        return payload
    }

    private func reject(_ data: Data, _ expected: LoomAudioPayloadError = .badFormat, limits: LoomAudioLimits = .plugin, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try LoomAudioPayload.decodeFile(data, limits: limits), file: file, line: line) {
            XCTAssertEqual($0 as? LoomAudioPayloadError, expected, file: file, line: line)
        }
    }

    private func assertClose(_ values: [Float], _ expected: [Float], _ accuracy: Float = 2e-6, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(values.count, expected.count, file: file, line: line)
        let worst = zip(values, expected).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, accuracy, file: file, line: line)
    }

    private func tone(_ lines: [Int: Double], frames: Int) -> [Float] {
        func block(_ index: Int) -> Double {
            let window = sin(Double.pi / 2048 * (Double(index) + 0.5))
            return window * lines.reduce(0) { $0 + $1.value * cos(Double.pi / 1024 * (Double(index) + 512.5) * (Double($1.key) + 0.5)) }
        }
        let head = (0..<1024).map(block), tail = (1024..<2048).map(block)
        return (0..<frames).flatMap { frame in (0..<1024).map { Float(head[$0] + (frame > 0 ? tail[$0] : 0)) } }
    }

    private func sound(_ channels: Int, setup: [UInt8]? = nil, _ packets: [[UInt8]]) throws -> LoomAudioPayload {
        let cookie = SoundBuilder.descriptor(setup ?? SoundBuilder.setup(channels: channels))
        return try decode(SoundBuilder.coreAudio("aac ", cookie: cookie, packets: packets, frames: packets.count * 1024, channels: channels))
    }

    private func mono(_ body: @escaping (inout SoundBuilder) -> Void) -> [UInt8] {
        SoundBuilder.packet {
            $0.write(0, 7)
            body(&$0)
        }
    }

    func testAppleLosslessReturnsTheExactSource() throws {
        let long = try decode(SoundSamples.longLossless), stereo = try decode(SoundSamples.stereoLossless), deep = try decode(SoundSamples.deepLossless)
        XCTAssertEqual([long.sampleRate, long.channels, long.frames], [22050, 1, 4300])
        XCTAssertEqual(long.samples, source(4300, 1, seed: 1)[0])
        XCTAssertEqual([stereo.sampleRate, stereo.channels, stereo.frames], [44100, 2, 600])
        XCTAssertEqual(stereo.samples, source(600, 2, seed: 2).flatMap { $0 })
        XCTAssertEqual([deep.sampleRate, deep.channels, deep.frames], [48000, 2, 300])
        XCTAssertEqual(deep.samples, source(300, 2, isDeep: true, seed: 3).flatMap { $0 })
        let joint = try decode(SoundSamples.jointLossless)
        var state: UInt32 = 9
        for frame in 0..<2600 {
            state = state &* 1_664_525 &+ 1_013_904_223
            let isQuiet = frame % 1500 < 900, left = isQuiet ? 0 : (abs(frame * 29 % 512 - 256) - 128) * 40
            XCTAssertEqual([joint.channel(0), joint.channel(1)].map { $0[$0.startIndex + frame] }, [left, isQuiet ? 0 : left + Int(state >> 30)].map { Float($0) / 32768 })
        }
        state = 5
        XCTAssertEqual(try decode(SoundSamples.rawLossless).samples, (0..<200).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(Int(state >> 16) - 32768) / 32768
        })
    }

    func testRareLosslessPacketsAreRead() throws {
        func values(_ data: Data) throws -> [Float] { try decode(data).samples.map { $0 * 32768 } }
        XCTAssertEqual(try values(SoundBuilder.lossless(16, [SoundBuilder.losslessPacket([[50, -30, 20, -45]], width: 16, mode: 15, weights: [])], frames: 4)), [50, 20, 40, -5])
        XCTAssertEqual(try values(SoundBuilder.lossless(16, [SoundBuilder.losslessPacket([[50, -30, 20, -45]], width: 16, mode: 0, weights: [Int](repeating: 0, count: 31))], frames: 4)), [50, 20, 40, -5])
        XCTAssertEqual(try values(SoundBuilder.lossless(16, [SoundBuilder.losslessPacket([[50, 30, 20, 45]], width: 16, mode: 0, weights: [16, 0])], frames: 4)), [50, 80, 100, 145])
        XCTAssertEqual(try values(SoundBuilder.lossless(16, [SoundBuilder.losslessPacket([[90, -60, 40]], width: 16, mode: 0, weights: [])], frames: 3)), [90, -60, 40])
        XCTAssertEqual(try values(SoundBuilder.lossless(16, [SoundBuilder.losslessPacket([[100, 200, -300, 400], [40, -80, 60, 20]], width: 17, mix: (2, 1), mode: 0, weights: [])], frames: 4, channels: 2)),
                       [130, 140, -255, 415, 90, 220, -315, 395])
        XCTAssertEqual(try values(SoundBuilder.lossless(16, [SoundBuilder.losslessPacket([[100, 200, -300, 400], [40, -80, 60, 20]], width: 17, mix: (1, -1), mode: 0, weights: [])], frames: 4, channels: 2)).prefix(4), [160, 80, -210, 430])
        XCTAssertThrowsError(try decode(SoundBuilder.lossless(16, [SoundBuilder.losslessPacket([[90, -60, 40]], width: 16, mode: 0, weights: [])], frames: 3, channels: 2)))
    }

    func testLosslessPredictionFollowsThePlainFormula() throws {
        func restored(_ residuals: [Int], _ start: [Int], shift: Int, width: Int) -> [Int] {
            var weights = start, values: [Int] = []
            for (frame, residual) in residuals.enumerated() {
                let recent = Array(values.suffix(weights.count + 1).reversed()), sign = residual.signum()
                var error = residual, sum = residual + (values.last ?? 0)
                if frame > weights.count {
                    let base = recent[weights.count]
                    sum = residual + base + Int(Int32(truncatingIfNeeded: weights.indices.reduce(1 << (shift - 1)) { $0 + weights[$1] * (recent[$1] - base) })) >> shift
                    for index in weights.indices.reversed() where error * sign > 0 {
                        let difference = base - recent[index], step = difference.signum() * sign
                        weights[index] -= step
                        error -= (weights.count - index) * ((step * difference) >> shift)
                    }
                }
                values.append((sum << (64 - width)) >> (64 - width))
            }
            return values
        }
        var state: UInt32 = 77
        func random(_ size: Int) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 8) % (2 * size + 1) - size
        }
        for (depth, size) in [(16, 900), (24, 20_000), (32, 20_000)] {
            for count in [1, 2, 3, 4, 5, 6, 7, 8, 9, 16, 30] {
                for shift in [5, 9] {
                    let weights = (0..<count).map { _ in random(30) }, residuals = (0..<400).map { $0 % 4 == 3 ? random(6) : random(size) }
                    let packet = SoundBuilder.losslessPacket([residuals], width: depth, mode: 0, shift: shift, weights: weights)
                    let expected = restored(residuals, weights, shift: shift, width: depth).map { Float($0) / Float(1 << (depth - 1)) }
                    XCTAssertEqual(try decode(SoundBuilder.lossless(depth, [packet], frames: 400, length: 400)).samples, expected, "\(depth) \(count) \(shift)")
                }
            }
        }
    }

    func testEncodedSoundsMatchTheReferenceDecoder() throws {
        for (data, values, rate, channels, frames) in [(SoundSamples.clicks, SoundSamples.clicksValues, 44100, 2, 4410), (SoundSamples.noise, SoundSamples.noiseValues, 32000, 2, 4800),
                                                       (SoundSamples.sweep, SoundSamples.sweepValues, 22050, 1, 6144)] {
            let payload = try decode(data)
            XCTAssertEqual([payload.sampleRate, payload.channels, payload.frames], [rate, channels, frames])
            assertClose((0..<12).map { payload.samples[$0 % channels * frames + $0 * (frames / 13) + 7] }, values)
        }
    }

    #if os(Linux)
    func testEveryBitOfLayer3SoundsStaysTheSameOnLinux() throws {
        let sounds: [(String, Data, UInt64)] = [
            ("joint", SoundSamples.jointLayer3, 0xb928_8c4c_558d_71ff),
            ("low", SoundSamples.lowLayer3, 0x08c1_e425_a09b_2d0c), ("intensity", SoundSamples.intensityLayer3, 0xa5e3_9440_89d9_d4d3), ("mixed", SoundSamples.mixedLayer3, 0x5432_9ee5_6569_4e26)
        ]
        for (name, data, expected) in sounds {
            let hash = try decode(data).samples.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1.bitPattern)) &* 0x100_0000_01b3 }
            XCTAssertEqual(hash, expected, name)
        }
    }
    #endif

    func testLinesAndPulsesFollowTheFormulaOfTheStandard() throws {
        let plain = mono { $0.channel(lines: [8: 1, 20: -1]) }
        assertClose(try sound(1, [plain, plain, plain]).samples, tone([8: 1, 20: -1], frames: 3))
        let quiet = mono { $0.channel(gain: 192, lines: [36: 1]) }
        assertClose(try sound(1, [quiet, quiet]).samples, tone([36: 0.25], frames: 2))
        let pulsed = mono { $0.channel(gain: 188, lines: [8: 1], pulses: [(0, 3), (5, 2)]) }
        assertClose(try sound(1, [pulsed, pulsed]).samples, tone([8: pow(4, 4.0 / 3) / 8, 13: -pow(2, 4.0 / 3) / 8], frames: 2))
        let halves = try [[(0, 3)], [(0, 3), (5, 2)]].map { pulses in
            let half = mono { bits in
                bits.channel(gain: 188, lines: [8: 1], pulses: pulses, sections: [(1, 3), (0, 7)]) { $0.write(0, 3) }
            }
            return try sound(1, [half, half]).samples
        }
        XCTAssertEqual(halves[0], halves[1])
    }

    func testEveryCodebookGivesTheLinesOfTheStandard() throws {
        let cases: [(book: Int, codes: [(Int, Int)], lines: [Int: Double])] = [
            (1, [(16, 5)], [8: 1]), (2, [(2, 4)], [8: 1]), (2, [(6, 5)], [8: -1]), (3, [(24, 5), (1, 2)], [8: 1, 9: -1]), (4, [(1, 4), (5, 3)], [9: -1, 10: 1, 11: -1]),
            (5, [(8, 4), (10, 4)], [8: -1, 11: 1]), (6, [(5, 4), (2, 4)], [8: 1, 9: 1, 11: -1]), (7, [(12, 4), (2, 2), (5, 3), (1, 1)], [8: -1, 9: 1, 11: -1]),
            (8, [(2, 4), (1, 2), (3, 4), (0, 1)], [8: 2, 9: -1, 10: 1]), (9, [(52, 6), (3, 2), (0, 1)], [8: -2, 9: -1]), (10, [(1, 4), (2, 2), (8, 5), (1, 1)], [8: -1, 9: 2, 11: -1]),
            (11, [(4, 5), (1, 2), (0, 1), (5, 4), (6, 3), (36, 6), (5, 5), (1, 1)], [8: 21, 9: -100, 10: -1]), (11, [(4, 5), (2, 2), (510, 9), (4095, 12), (0, 1), (0, 4), (0, 4)], [8: -8191, 9: 16])
        ]
        for (book, codes, lines) in cases {
            let gain = book == 11 ? 132 : 192, scale = pow(2, Double(gain - 200) / 4)
            let packet = mono { bits in
                bits.channel(gain: gain, sections: [(0, 2), (book, 1), (0, 7)], codes: codes) { $0.write(0, 1) }
            }
            assertClose(try sound(1, [packet, packet]).samples, tone(lines.mapValues { ($0 < 0 ? -1 : 1) * pow(abs($0), 4 / 3) * scale }, frames: 2), 6e-6)
        }
    }

    func testNoiseShapingFiltersTheLinesInBothDirections() throws {
        let first = sin(Double.pi / 2 / 3.5), second = sin(-Double.pi / 4.5), weights = [first + second * first, second]
        for isReversed in [false, true] {
            let filter = [(1, 2), (0, 1), (47, 6), (2, 5), (isReversed ? 1 : 0, 1), (0, 1), (1, 3), (6, 3)]
            let packet = mono { $0.channel(gain: 188, lines: [8: 1, 20: -1, 28: 1], filters: filter) }
            var lines = [8: 0.125, 20: -0.125, 28: 0.125]
            for line in isReversed ? Array((8..<40).reversed()) : Array(8..<40) {
                for (index, weight) in weights.enumerated() {
                    let last = isReversed ? line + index + 1 : line - index - 1
                    if (8..<40).contains(last) { lines[line, default: 0] -= weight * (lines[last] ?? 0) }
                }
            }
            assertClose(try sound(1, [packet, packet]).samples, tone(lines, frames: 2))
        }
    }

    func testWindowsOfAllLengthsJoinWithoutGaps() throws {
        func sine(_ size: Int, _ index: Int) -> Double { index < 0 ? 0 : index < size ? sin(Double.pi / Double(2 * size) * (Double(index) + 0.5)) : 1 }
        func wave(_ size: Int, _ index: Int, _ line: Double) -> Double { cos(Double.pi / Double(size) * (Double(index) + Double(size + 1) / 2) * (line + 0.5)) }
        let sequences = [0, 1, 2, 3, 0]
        var expected = [Double](repeating: 0, count: 6 * 1024)
        for (frame, sequence) in sequences.enumerated() {
            for index in 0..<2048 where sequence != 2 {
                let rise = sequence == 3 ? sine(128, index - 448) : sine(1024, index), fall = sequence == 1 ? sine(128, 1599 - index) : sine(1024, 2047 - index)
                expected[frame * 1024 + index] += 0.25 * (index < 1024 ? rise : fall) * wave(1024, index, 8)
            }
            for index in 0..<2048 where sequence == 2 {
                expected[frame * 1024 + 448 + index / 256 * 128 + index % 256] += 2 * sine(128, min(index % 256, 255 - index % 256)) * wave(128, index % 256, 4)
            }
        }
        let packets = sequences.map { sequence in
            mono { bits in
                for (value, width) in [(192, 8), (0, 1), (sequence, 2), (0, 1), sequence == 2 ? (2, 4) : (3, 6), sequence == 2 ? (127, 7) : (0, 1), (1, 4), sequence == 2 ? (2, 3) : (3, 5)] { bits.write(value, width) }
                bits.write(0, sequence == 2 ? 2 : 3)
                bits.write(0, 3)
                for index in 0..<(sequence == 2 ? 16 : 3) { (sequence == 2 ? index > 7 : index == 2) ? bits.write(16, 5) : bits.write(0, 1) }
            }
        }
        assertClose(try sound(1, packets).samples, expected.prefix(5120).map { Float($0) })
    }

    func testLoudSamplesAreCutAtFour() throws {
        let packet = mono { $0.channel(gain: 212, lines: [8: 1, 20: -1]) }, samples = try sound(1, [packet, packet]).samples
        XCTAssertEqual(samples.max(), 4)
        XCTAssertEqual(samples.min(), -4)
        assertClose(samples, tone([8: 8, 20: -8], frames: 2).map { min(max($0, -4), 4) }, 1e-5)
    }

    func testShortWindowsFollowTheFormulaOfTheStandard() throws {
        let packet = mono { bits in
            for (value, width) in [(188, 8), (0, 1), (2, 2), (1, 1), (3, 4), (127, 7), (1, 4), (3, 3), (0, 3), (0, 3)] { bits.write(value, width) }
            for index in 0..<24 { index < 8 ? bits.write(0, 1) : index < 16 ? bits.write(16, 5) : bits.write(0, 1) }
        }
        func bessel(_ value: Double) -> Double {
            var term = 1.0, sum = 1.0
            for index in 1...60 {
                term *= pow(value / 2 / Double(index), 2)
                sum += term
            }
            return sum
        }
        let weights = (0...128).map { index in bessel(Double.pi * 6 * sqrt(1 - pow(Double(index) / 64 - 1, 2))) }, total = weights.reduce(0, +)
        let kaiser = (0..<128).map { index in sqrt(weights[0...index].reduce(0, +) / total) }
        let sine = (0..<128).map { index in sin(Double.pi / 256 * (Double(index) + 0.5)) }
        var expected = [Double](repeating: 0, count: 4 * 1024)
        for block in 0..<24 {
            let start = block / 8 * 1024 + 448 + block % 8 * 128, rise = block == 0 ? sine : kaiser
            for index in 0..<256 {
                let window = index < 128 ? rise[index] : kaiser[255 - index]
                expected[start + index] += window * cos(Double.pi / 128 * (Double(index) + 64.5) * 4.5)
            }
        }
        assertClose(try sound(1, [packet, packet, packet]).samples, expected.prefix(3072).map { Float($0) })
    }

    private func pair(mode: Int, masked: Set<Int> = [], left: [Int: Int], right: [Int: Int] = [:], sections: [(Int, Int)] = [(1, 10)],
                      factors: @escaping (inout SoundBuilder) -> Void = { $0.write(0, 10) }) -> [UInt8] {
        SoundBuilder.packet { bits in
            bits.write(1, 3)
            bits.write(0, 4)
            bits.write(1, 1)
            bits.window()
            bits.write(mode, 2)
            if mode == 1 { for band in 0..<10 { bits.write(masked.contains(band) ? 1 : 0, 1) } }
            bits.channel(gain: 192, lines: left, isShared: true)
            bits.channel(gain: 192, lines: right, isShared: true, sections: sections, factors: factors)
        }
    }

    func testStereoToolsCombineTheChannels() throws {
        func check(_ packet: [UInt8], _ left: [Int: Double], _ right: [Int: Double], line: UInt = #line) throws {
            assertClose(try sound(2, [packet, packet]).samples, tone(left, frames: 2) + tone(right, frames: 2), line: line)
        }
        try check(pair(mode: 0, left: [8: 1], right: [8: 1]), [8: 0.25], [8: 0.25])
        try check(pair(mode: 1, masked: [2], left: [8: 1, 20: 1], right: [8: 1, 20: -1]), [8: 0.5, 20: 0.25], [20: -0.25])
        try check(pair(mode: 2, left: [8: 1], right: [20: 1]), [8: 0.25, 20: 0.25], [8: 0.25, 20: -0.25])
        let louder = pow(2, 0.25) / 4
        for (book, mode, sign) in [(15, 0, 1.0), (14, 0, -1), (15, 1, -1), (14, 1, 1), (15, 2, 1)] {
            let packet = pair(mode: mode, masked: [2], left: [8: 1], sections: [(0, 2), (book, 1), (0, 7)]) { $0.write(4, 3) }
            try check(packet, [8: 0.25], [8: sign * louder])
        }
    }

    func testNoiseIsSharedOnlyWhereThePairSaysSo() throws {
        func noise(_ masked: Set<Int>) throws -> (left: ArraySlice<Float>, right: ArraySlice<Float>) {
            let packet = SoundBuilder.packet { bits in
                bits.write(1, 3)
                bits.write(0, 4)
                bits.write(1, 1)
                bits.window()
                bits.write(1, 2)
                for band in 0..<10 { bits.write(masked.contains(band) ? 1 : 0, 1) }
                for level in [256 - 30, 256 - 26] {
                    bits.channel(gain: 180, isShared: true, sections: [(0, 2), (13, 1), (0, 7)]) { $0.write(level, 9) }
                }
            }
            let payload = try sound(2, [packet, packet])
            return (payload.channel(0), payload.channel(1))
        }
        let shared = try noise([2]), separate = try noise([])
        XCTAssertGreaterThan(shared.left.map(abs).max() ?? 0, 1e-6)
        assertClose(shared.right.map { $0 }, shared.left.map { $0 * 2 }, 1e-9)
        XCTAssertGreaterThan(zip(separate.right, separate.left).map { abs($0 - $1 * 2) }.max() ?? 0, 1e-6)
    }

    func testChannelsAreFoundByTheirTags() throws {
        let setup = SoundBuilder.setup(channels: 0) { bits in
            bits.write(0, 3)
            for (value, width) in [(0, 4), (1, 2), (4, 4), (2, 4), (0, 4), (0, 4), (0, 2), (0, 3), (0, 4), (1, 1), (3, 4), (1, 1), (2, 4), (1, 1), (5, 3), (0, 1), (5, 4), (0, 1), (9, 4), (0, 1), (1, 8), (77, 8)] { bits.write(value, width) }
        }
        func packet(_ order: [(tag: Int, line: Int)]) -> [UInt8] {
            SoundBuilder.packet { bits in
                for item in order {
                    bits.write(0, 3)
                    bits.write(item.tag, 4)
                    bits.channel(gain: 192, lines: [item.line: 1])
                }
            }
        }
        let payload = try sound(2, setup: setup, [packet([(5, 8), (9, 20)]), packet([(9, 20), (5, 8)])])
        assertClose(payload.samples, tone([8: 0.25], frames: 2) + tone([20: 0.25], frames: 2))
        XCTAssertThrowsError(try sound(2, setup: setup, [packet([(5, 8), (5, 20)])]))
        XCTAssertThrowsError(try sound(2, setup: setup, [packet([(5, 8), (7, 20)])]))
    }

    func testEveryContainerCutsTheSilenceOfTheEncoder() throws {
        let packets = (0..<4).map { index in mono { $0.channel(lines: [index * 4: 1]) } }
        let setup = SoundBuilder.setup(channels: 1), cookie = SoundBuilder.descriptor(setup)
        let whole = try decode(SoundBuilder.stream(packets, channels: 1)).samples
        XCTAssertEqual(whole.count, 4096)
        XCTAssertEqual(try decode(SoundBuilder.movie(setup, packets: packets)).samples, whole)
        XCTAssertEqual(try decode(SoundBuilder.movie(setup, packets: packets, chunks: [1, 1, 2])).samples, whole)
        XCTAssertEqual(try decode(SoundBuilder.coreAudio("aac ", cookie: cookie, packets: packets, skipped: 1024, frames: 2500, channels: 1)).samples, Array(whole[1024..<3524]))
        XCTAssertEqual(try decode(SoundBuilder.movie(setup, packets: packets, edit: (1024, 50))).samples, Array(whole[1024..<3229]))
        XCTAssertEqual(try decode(SoundBuilder.movie(setup, packets: packets, edit: (1024, 0))).samples, Array(whole[1024...]))
        let gaps = " 00000000 00000840 000001CA 00000000000005F6 00000000 00000000"
        XCTAssertEqual(try decode(SoundBuilder.movie(setup, packets: packets, gaps: gaps)).samples, Array(whole[2112..<3638]))
        XCTAssertEqual(try decode(SoundBuilder.stream(packets, channels: 1) + Data("TAG".utf8) + Data(count: 125)).samples, whole)
    }

    func testCoreAudioSamplesKeepTheirValues() throws {
        func file(_ flags: Int, _ depth: Int, _ samples: [UInt8], channels: Int = 1, isOpen: Bool = false) -> Data {
            let description = SoundBuilder.number(Int(Double(8000).bitPattern), 8) + Array("lpcm".utf8) + [flags, channels * depth / 8, 1, channels, depth].flatMap { SoundBuilder.number($0) }
            var data = SoundBuilder.coreAudio([("desc", description), ("data", SoundBuilder.number(0) + samples)])
            if isOpen { data.replaceSubrange((data.count - samples.count - 12)..<(data.count - samples.count - 4), with: [UInt8](repeating: 255, count: 8)) }
            return data
        }
        XCTAssertEqual(try decode(file(0, 8, [128, 0, 64])).samples, [-1, 0, 0.5])
        XCTAssertEqual(try decode(file(0, 16, [128, 0, 64, 0], channels: 2)).channel(1), [0.5])
        XCTAssertEqual(try decode(file(2, 16, [0, 128, 0, 64], isOpen: true)).samples, [-1, 0.5])
        XCTAssertEqual(try decode(file(2, 24, [0, 0, 128, 0, 0, 64])).samples, [-1, 0.5])
        XCTAssertEqual(try decode(file(0, 32, [64, 0, 0, 0])).samples, [0.5])
        XCTAssertEqual(try decode(file(1, 32, SoundBuilder.number(Int(Float(-1.5).bitPattern)))).samples, [-1.5])
        XCTAssertEqual(try decode(file(3, 64, SoundBuilder.number(Int(Double(0.25).bitPattern), 8).reversed())).samples, [0.25])
        reject(file(1, 32, SoundBuilder.number(Int(Float.nan.bitPattern))), .badSamples)
        reject(file(1, 16, [0, 0]))
        reject(file(0, 16, [1, 2, 3]))
        reject(file(0, 16, [UInt8](repeating: 0, count: 8000 * 2 * 61)), .limitExceeded)
    }

    func testOtherKindsOfSoundAreRefused() throws {
        let packet = mono { $0.channel(lines: [8: 1]) }
        func file(_ setup: [UInt8], channels: Int = 1, rate: Double = 44100, _ packet: [UInt8]) -> Data {
            SoundBuilder.coreAudio("aac ", cookie: SoundBuilder.descriptor(setup), packets: [packet, packet], frames: 2048, rate: rate, channels: channels)
        }
        XCTAssertNoThrow(try decode(file(SoundBuilder.setup(channels: 1), packet)))
        for kind in [1, 4, 5, 29] { reject(file(SoundBuilder.setup(kind: kind, channels: 1), packet)) }
        reject(file(SoundBuilder.setup(channels: 1) { $0.write(4, 3) }, packet))
        reject(file(SoundBuilder.setup(channels: 1) { bits in for (value, width) in [(0, 3), (0x2b7, 11), (5, 5), (1, 1), (3, 4)] { bits.write(value, width) } }, packet))
        reject(file(SoundBuilder.setup(channels: 3), channels: 3, packet))
        reject(file(SoundBuilder.setup(rate: 0, channels: 1), rate: 96000, packet))
        reject(file(SoundBuilder.setup(channels: 1), rate: 48000, packet))
        let widened = SoundBuilder.packet { bits in
            bits.write(0, 7)
            bits.channel(lines: [8: 1])
            for (value, width) in [(6, 3), (1, 4), (13, 4), (0, 4)] { bits.write(value, width) }
        }
        reject(file(SoundBuilder.setup(channels: 1), widened))
        reject(SoundBuilder.stream([packet], channels: 3))
        reject(SoundBuilder.coreAudio("ulaw", packets: [packet], frames: 1024, channels: 1))
        reject(Data("OggS".utf8) + Data(count: 60), .badMagic)
    }

    func testLimitsStopLongAndRepeatedSounds() throws {
        let packet = mono { $0.channel(lines: [8: 1]) }, setup = SoundBuilder.setup(channels: 1), long = SoundBuilder.movie(setup, packets: [[UInt8]](repeating: packet, count: 400))
        XCTAssertEqual(try decode(long).frames, 400 * 1024)
        reject(long, .limitExceeded, limits: .untrusted)
        reject(long, .limitExceeded, limits: LoomAudioLimits(maxFileBytes: long.count - 1, maxSeconds: 60, maxPayloadBytes: 24 << 20))
        reject(long, .limitExceeded, limits: LoomAudioLimits(maxFileBytes: long.count, maxSeconds: 60, maxPayloadBytes: 400 * 4096 + 12))
        XCTAssertNoThrow(try LoomAudioPayload.decodeFile(long, limits: LoomAudioLimits(maxFileBytes: long.count, maxSeconds: 60, maxPayloadBytes: 400 * 4096 + 16)))
        XCTAssertEqual(try decode(SoundBuilder.movie(setup, packets: [packet, packet, [0, 0, 0, 0]], edit: (1024, 5))).frames, 221)
        XCTAssertThrowsError(try decode(SoundBuilder.movie(setup, packets: [packet, [0, 0, 0, 0], packet], edit: (1024, 5))))
        reject(SoundBuilder.movie(setup, packets: [[UInt8]](repeating: packet, count: 400), edit: (400_000, 5)), .limitExceeded, limits: .untrusted)
        let heavy = [packet + [UInt8](repeating: 0, count: 4000)]
        XCTAssertNoThrow(try decode(SoundBuilder.movie(setup, packets: heavy)))
        reject(SoundBuilder.movie(setup, packets: heavy, copies: 3))
    }

    private func changed(_ file: Data, _ box: String, _ offset: Int, _ value: Int, width: Int = 4) throws -> Data {
        let start = try XCTUnwrap(file.range(of: Data(box.utf8))).upperBound + offset
        return file[..<start] + Data(SoundBuilder.number(value, width)) + file[(start + width)...]
    }

    func testEveryCountInAMovieIsChecked() throws {
        let packet = mono { $0.channel(lines: [8: 1]) }, packets = [[UInt8]](repeating: packet, count: 4), setup = SoundBuilder.setup(channels: 1), all = 0xffff_ffff
        let plain = SoundBuilder.movie(setup, packets: packets), edited = SoundBuilder.movie(setup, packets: packets, edit: (1024, 50))
        let refused: [(String, Int, Int, LoomAudioPayloadError)] = [
            ("moov", -8, all, .truncated), ("moov", -8, 7, .truncated), ("stsd", 4, 0, .badFormat), ("stts", 4, 2, .truncated), ("stts", 4, all, .truncated), ("stts", 12, 0, .badFormat),
            ("stsz", 4, all, .truncated), ("stsz", 4, 3, .badFormat), ("stsz", 8, 0, .badFormat), ("stsz", 8, 5, .truncated), ("stsz", 8, all, .badFormat), ("stsz", 12, plain.count, .truncated),
            ("stsz", 12, 0, .badFormat), ("stsc", 4, 0, .badFormat), ("stsc", 4, all, .badFormat), ("stsc", 8, 2, .badFormat), ("stsc", 12, 0, .truncated), ("stsc", 16, 2, .badFormat),
            ("stco", 4, 0, .badFormat), ("stco", 4, all, .badFormat), ("stco", 8, all, .truncated), ("mdhd", 12, 0, .badFormat)
        ]
        for (box, offset, value, error) in refused { reject(try changed(plain, box, offset, value), error) }
        for (box, offset, value, error) in [("elst", 4, 2, LoomAudioPayloadError.badFormat), ("elst", 4, all, .badFormat), ("elst", 12, 0x7fff_ffff, .badFormat), ("mvhd", 12, 0, .badFormat), ("mdhd", 12, 1, .badFormat)] {
            reject(try changed(edited, box, offset, value), error)
        }
        reject(try changed(changed(plain, "stts", 8, all), "stts", 12, all), .limitExceeded)
        XCTAssertEqual(try decode(changed(plain, "stts", 12, 1)).frames, 4)
        XCTAssertEqual(try decode(changed(plain, "stts", 12, all)).frames, 4096)
        XCTAssertEqual(try decode(changed(edited, "elst", 8, all)).frames, 3072)
        XCTAssertEqual(try decode(changed(edited, "elst", 12, all)).frames, 4096)
        let far = " 00000000 7FFFFFFF 00000000 0000000000001000", endless = " 00000000 00000400 00000000 FFFFFFFFFFFFFFFF"
        reject(SoundBuilder.movie(setup, packets: packets, gaps: far), .limitExceeded)
        XCTAssertEqual(try decode(SoundBuilder.movie(setup, packets: packets, gaps: endless)).frames, 4096)
        reject(try changed(SoundBuilder.movie(setup, packets: packets, gaps: endless), "udta", -4, 0x6d76_6578))
        reject(plain + Data(SoundBuilder.number(8)) + Data("moof".utf8))
        for (start, length) in [("-0001000", "0000000000000001"), ("-0000001", "0000000000001000"), ("+0000400", "0000000000000400"), ("00000400", "-000000000000400"), ("00000400", "+000000000000400")] {
            XCTAssertEqual(try decode(SoundBuilder.movie(setup, packets: packets, gaps: " 00000000 \(start) 00000000 \(length)")).frames, 4096, start + length)
        }
    }

    func testEveryCountInOtherFilesIsChecked() throws {
        let packet = mono { $0.channel(lines: [8: 1]) }, packets = [[UInt8]](repeating: packet, count: 4), all = 0xffff_ffff
        let file = SoundBuilder.coreAudio("aac ", cookie: SoundBuilder.descriptor(SoundBuilder.setup(channels: 1)), packets: packets, frames: 4096, channels: 1)
        let refused: [(String, Int, Int, LoomAudioPayloadError)] = [
            ("pakt", 0, 1, .truncated), ("pakt", 4, all, .truncated), ("pakt", 8, 1, .badFormat), ("pakt", 12, 5, .truncated), ("pakt", 12, all, .truncated), ("pakt", 20, 0, .badFormat),
            ("pakt", 24, 0x7fff_ffff, .limitExceeded), ("pakt", 24, all, .badFormat), ("pakt", 32, 3 << 24, .badFormat), ("pakt", 32, all, .truncated), ("data", 4, all, .truncated)
        ]
        for (chunk, offset, value, error) in refused { reject(try changed(file, chunk, offset, value), error) }
        XCTAssertEqual(try decode(changed(file, "pakt", 20, 1)).frames, 1)
        XCTAssertEqual(try decode(changed(file, "pakt", 16, 0x7fff_fffe)).frames, 4096)
        let stream = SoundBuilder.stream(packets, channels: 1), length = packet.count + 7
        func resized(_ length: Int) -> Data { stream.prefix(4) + Data([UInt8(length >> 3 & 255), UInt8(length & 7) << 5 | 31]) + stream.dropFirst(6) }
        XCTAssertEqual(resized(length), stream)
        reject(resized(7))
        reject(resized(2000), .truncated)
        for (offset, value) in [(4, 0), (4, 16385), (4, all), (24, 0), (24, all)] { reject(try changed(SoundSamples.deepLossless, "\u{0}\u{0}\u{0}$alac", offset, value)) }
    }

    func testDamagedFilesEndQuicklyOnASmallStack() throws {
        let packet = mono { $0.channel(lines: [8: 1], pulses: [(0, 3)]) }
        let files = [SoundSamples.stereoLossless, SoundSamples.deepLossless, SoundSamples.rawLossless, SoundSamples.clicks, SoundSamples.noise, SoundSamples.sweep,
                     SoundSamples.lowLayer3, SoundSamples.intensityLayer3,
                     SoundBuilder.movie(SoundBuilder.setup(channels: 1), packets: [packet, packet], gaps: " 00000000 00000840 000001CA 00000000000005F6")]
        let done = expectation(description: "done"), limits = limits
        let thread = Thread {
            var state: UInt64 = 88_172_645_463_325_252
            func next(_ count: Int) -> Int {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                return Int(state % UInt64(count))
            }
            for file in files {
                for length in stride(from: 0, to: file.count, by: max(1, file.count / 60)) { _ = try? LoomAudioPayload.decodeFile(file.prefix(length), limits: limits) }
                for _ in 0..<200 {
                    var data = file
                    for _ in 0...next(4) { data[next(next(2) == 0 ? min(700, data.count) : data.count)] = UInt8(next(256)) }
                    if let payload = try? LoomAudioPayload.decodeFile(data, limits: limits) { XCTAssertNotNil(try? payload.validate(limits: limits)) }
                }
            }
            done.fulfill()
        }
        thread.stackSize = 512 << 10
        thread.start()
        wait(for: [done], timeout: 60)
    }
}
