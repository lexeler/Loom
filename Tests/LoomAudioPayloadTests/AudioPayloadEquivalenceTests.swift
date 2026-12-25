import Foundation
@testable import LoomAudioPayload
import XCTest

final class AudioPayloadEquivalenceTests: XCTestCase {
    private struct ReferenceMP3Synthesis {
        typealias Lines = SIMD16<Float>

        private static let halfWindow = [
            0, -1, -1, -1, -1, -1, -1, -2, -2, -2, -2, -3, -3, -4, -4, -5, -5, -6, -7, -7, -8, -9, -10, -11, -13, -14, -16, -17, -19, -21, -24, -26, -29, -31,
            -35, -38, -41, -45, -49, -53, -58, -63, -68, -73, -79, -85, -91, -97, -104, -111, -117, -125, -132, -139, -147, -154, -161, -169, -176, -183, -190,
            -196, -202, -208, 213, 218, 222, 225, 227, 228, 228, 227, 224, 221, 215, 208, 200, 189, 177, 163, 146, 127, 106, 83, 57, 29, -2, -36, -72, -111, -153,
            -197, -244, -294, -347, -401, -459, -519, -581, -645, -711, -779, -848, -919, -991, -1064, -1137, -1210, -1283, -1356, -1428, -1498, -1567, -1634,
            -1698, -1759, -1817, -1870, -1919, -1962, -2001, -2032, -2057, -2075, -2085, -2087, -2080, -2063, 2037, 2000, 1952, 1893, 1822, 1739, 1644, 1535,
            1414, 1280, 1131, 970, 794, 605, 402, 185, -45, -288, -545, -814, -1095, -1388, -1692, -2006, -2330, -2663, -3004, -3351, -3705, -4063, -4425, -4788,
            -5153, -5517, -5879, -6237, -6589, -6935, -7271, -7597, -7910, -8209, -8491, -8755, -8998, -9219, -9416, -9585, -9727, -9838, -9916, -9959, -9966,
            -9935, -9863, -9750, -9592, -9389, -9139, -8840, -8492, -8092, -7640, -7134, 6574, 5959, 5288, 4561, 3776, 2935, 2037, 1082, 70, -998, -2122, -3300,
            -4533, -5818, -7154, -8540, -9975, -11455, -12980, -14548, -16155, -17799, -19478, -21189, -22929, -24694, -26482, -28289, -30112, -31947, -33791,
            -35640, -37489, -39336, -41176, -43006, -44821, -46617, -48390, -50137, -51853, -53534, -55178, -56778, -58333, -59838, -61289, -62684, -64019,
            -65290, -66494, -67629, -68692, -69679, -70590, -71420, -72169, -72835, -73415, -73908, -74313, -74630, -74856, -74992, 75038
        ]

        private static func cosine(_ value: Int, _ whole: Int) -> Float { Float(cos(Double.pi * Double(value) / Double(whole))) }

        private static let longWaves = (0..<18).map { place in (0..<18).map { cosine((2 * place + 1) * (2 * $0 + 1), 72) } }
        private static let shortWaves = (0..<6).map { place in (0..<6).map { cosine((2 * place + 1) * (2 * $0 + 1), 24) } }
        private static let waves = (0..<4).flatMap { part in
            (0..<16).map { line in
                let first: Int = 16 + part % 2 + part / 2 * 32, turns: Int = 2 * line + 1
                return lines { cosine((first + 2 * $0) * turns, 64) }
            }
        }
        private static let shapes = (0..<4).map { kind in (0..<36).map { Float(curve(kind, $0)) } }
        private static let folds = (0..<8).map { kind in
            (0..<36).map { index in (0..<2).map { half in lines { line in (kind > 3 && half == 0 && line < 2 ? shapes[0][index] : kind == 6 ? 0 : shapes[kind % 4][index]) * (index < 9 ? 1 : -1) } } }
        }
        private static let shortFolds = (0..<2).map { mixed in (0..<12).map { index in (0..<2).map { half in lines { line in mixed == 1 && half == 0 && line < 2 ? 0 : shapes[2][index] * (index < 3 ? 1 : -1) } } } }
        private static let signs = lines { $0.isMultiple(of: 2) ? 1 : -1 }
        private static let window = (0..<32).map { part in lines { half(part / 2 * 32 + 2 * $0 + part % 2) } }

        private var tail = [Lines](repeating: .zero, count: 36)
        private var history = [Lines](repeating: .zero, count: 64)
        private var newest = 0

        private static func lines(_ value: (Int) -> Float) -> Lines {
            var lines = Lines.zero
            for index in lines.indices { lines[index] = value(index) }
            return lines
        }

        private static func curve(_ kind: Int, _ index: Int) -> Double {
            let long = sin(Double.pi / 36 * (Double(index) + 0.5))
            switch kind {
            case 1: return index < 18 ? long : index < 24 ? 1 : index < 30 ? sin(Double.pi / 12 * (Double(index) - 17.5)) : 0
            case 2: return index < 12 ? sin(Double.pi / 12 * (Double(index) + 0.5)) : 0
            case 3: return curve(1, 35 - index)
            default: return long
            }
        }

        private static func half(_ place: Int) -> Float {
            Float(place <= 256 ? halfWindow[place] : place.isMultiple(of: 64) ? halfWindow[512 - place] : -halfWindow[512 - place]) / 65536
        }

        mutating func render(_ spectrum: [Lines], kind: Int, isMixed: Bool, into sound: inout [Float]) {
            var block = [Lines](repeating: .zero, count: 72)
            for half in 0..<2 {
                if kind == 2 {
                    let folds = Self.shortFolds[isMixed ? 1 : 0]
                    for window in 0..<3 {
                        for place in 0..<6 {
                            let waves = Self.shortWaves[place]
                            var sum = Lines.zero
                            for line in 0..<6 { sum += spectrum[2 * (3 * line + window) + half] * waves[line] }
                            for index in [place < 3 ? 9 + place : place - 3, 8 - place] { block[2 * (6 + 6 * window + index) + half] += sum * folds[index][half] }
                        }
                    }
                }
                if kind != 2 || isMixed {
                    let folds = Self.folds[kind + (isMixed ? 4 : 0)]
                    for place in 0..<18 {
                        let waves = Self.longWaves[place]
                        var sum = Lines.zero
                        for line in 0..<18 { sum += spectrum[2 * line + half] * waves[line] }
                        for index in [place < 9 ? 27 + place : place - 9, 26 - place] { block[2 * index + half] += sum * folds[index][half] }
                    }
                }
            }
            for time in 0..<18 {
                let first: Int = 2 * time, second: Int = first + 1
                var low: Lines = block[first] + tail[first], high: Lines = block[second] + tail[second]
                if !time.isMultiple(of: 2) { (low, high) = (low * Self.signs, high * Self.signs) }
                (tail[first], tail[second]) = (block[36 + first], block[36 + second])
                let mirrored = Lines(
                    high[15], high[14], high[13], high[12], high[11], high[10], high[9], high[8],
                    high[7], high[6], high[5], high[4], high[3], high[2], high[1], high[0]
                )
                newest = (newest + 60) & 63
                history[newest] = Self.turn(low + mirrored, 0)
                history[newest + 1] = Self.turn(low - mirrored, 1)
                history[newest + 2] = Self.turn(low + mirrored, 2)
                history[newest + 3] = Self.turn(low - mirrored, 3)
                var (left, right) = (Lines.zero, Lines.zero)
                for part in 0..<16 {
                    let slot = (newest + 4 * part) & 63 + (part & 1) * 2
                    left += history[slot] * Self.window[2 * part]
                    right += history[slot + 1] * Self.window[2 * part + 1]
                }
                let place = 32 * time
                for index in 0..<16 {
                    sound[place + 2 * index] = left[index]
                    sound[place + 2 * index + 1] = right[index]
                }
            }
        }

        private static func turn(_ lines: Lines, _ part: Int) -> Lines {
            let place = 16 * part
            var sum = Lines.zero
            for index in 0..<16 { sum += waves[place + index] * lines[index] }
            return sum
        }
    }

    func testMP3SynthesisMatchesReferenceAcrossAllBlockTypes() {
        var state: UInt64 = 0x5eed_cafe_1234_5678
        func nextFloat() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(bitPattern: UInt32(truncatingIfNeeded: state >> 32))) / Float(Int32.max) * 0.25
        }
        var reference = ReferenceMP3Synthesis()
        var fast = MP3Synthesis()
        var expected = [Float](repeating: 0, count: 576)
        var actual = [Float](repeating: 0, count: 576)
        var spectrum = [MP3Synthesis.Lines](repeating: .zero, count: 36)
        let sequence: [(Int, Bool)] = [
            (0, false), (1, false), (2, false), (3, false),
            (0, true), (1, true), (2, true), (3, true),
            (2, false), (2, true), (0, false), (0, true),
        ]
        var maxDiff: Float = 0
        for (kind, isMixed) in sequence {
            for row in 0..<36 {
                for lane in 0..<16 { spectrum[row][lane] = nextFloat() }
            }
            reference.render(spectrum, kind: kind, isMixed: isMixed, into: &expected)
            fast.render(spectrum, kind: kind, isMixed: isMixed, into: &actual)
            for index in 0..<576 {
                maxDiff = max(maxDiff, abs(expected[index] - actual[index]))
            }
        }
        XCTAssertLessThanOrEqual(maxDiff, 4e-6)
    }

    func testMP3FactorsPartsMatchesReferenceTable() {
        let counts = [
            [[6, 5, 5, 5], [9, 9, 9, 9], [6, 9, 9, 9]],
            [[6, 5, 7, 3], [9, 9, 12, 6], [6, 9, 12, 6]],
            [[11, 10, 0, 0], [18, 18, 0, 0], [15, 18, 0, 0]],
            [[7, 7, 7, 0], [12, 12, 12, 0], [6, 15, 12, 0]],
            [[6, 6, 6, 3], [12, 9, 9, 6], [6, 12, 9, 6]],
            [[8, 8, 5, 0], [15, 12, 9, 0], [6, 18, 9, 0]]
        ]
        for isIntensity in [false, true] {
            for shape in 0..<3 {
                for code in 0..<512 {
                    let table: Int, lengths: [Int]
                    switch isIntensity ? code >> 1 + 512 : code {
                    case 0..<400: (table, lengths) = (0, [code >> 4 / 5, code >> 4 % 5, code >> 2 & 3, code & 3])
                    case 400..<500: (table, lengths) = (1, [(code - 400) >> 2 / 5, (code - 400) >> 2 % 5, code & 3, 0])
                    case 500..<512: (table, lengths) = (2, [(code - 500) / 3, (code - 500) % 3, 0, 0])
                    case 512..<692: (table, lengths) = (3, [code >> 1 / 36, code >> 1 % 36 / 6, code >> 1 % 6, 0])
                    case 692..<756: (table, lengths) = (4, [(code >> 1 - 180) >> 4, (code >> 1 - 180) >> 2 & 3, (code >> 1 - 180) & 3, 0])
                    default: (table, lengths) = (5, [(code >> 1 - 244) / 3, (code >> 1 - 244) % 3, 0, 0])
                    }
                    let got = MP3Factors.parts(code, isIntensity: isIntensity, shape: shape)
                    let row = counts[table][shape]
                    XCTAssertEqual(got.0.0, row[0])
                    XCTAssertEqual(got.0.1, lengths[0])
                    XCTAssertEqual(got.1.0, row[1])
                    XCTAssertEqual(got.1.1, lengths[1])
                    XCTAssertEqual(got.2.0, row[2])
                    XCTAssertEqual(got.2.1, lengths[2])
                    XCTAssertEqual(got.3.0, row[3])
                    XCTAssertEqual(got.3.1, lengths[3])
                }
            }
        }
    }

    func testAACFiltersCoverHighOrdersAndShortWindows() throws {
        func makePacket(isShort: Bool, order: Int, isReversed: Bool) -> [UInt8] {
            SoundBuilder.packet { bits in
                bits.write(0, 3)
                bits.write(0, 4)
                bits.write(188, 8)
                bits.write(0, 1)
                bits.write(isShort ? 2 : 0, 2)
                bits.write(0, 1)
                if isShort {
                    bits.write(3, 4)
                    bits.write(127, 7)
                    bits.write(1, 4)
                    bits.write(3, 3)
                    bits.write(0, 3)
                } else {
                    bits.write(10, 6)
                    bits.write(0, 1)
                    bits.write(1, 4)
                    bits.write(10, 5)
                    bits.write(0, 10)
                }
                bits.write(0, 1)
                bits.write(1, 1)
                if isShort {
                    for window in 0..<8 {
                        if window == 0 {
                            bits.write(1, 1)
                            bits.write(1, 1)
                            bits.write(2, 4)
                            bits.write(order, 3)
                            bits.write(isReversed ? 1 : 0, 1)
                            bits.write(0, 1)
                            for index in 0..<order { bits.write(index.isMultiple(of: 2) ? 1 : 15, 4) }
                        } else {
                            bits.write(0, 1)
                        }
                    }
                } else {
                    bits.write(1, 2)
                    bits.write(1, 1)
                    bits.write(47, 6)
                    bits.write(order, 5)
                    bits.write(isReversed ? 1 : 0, 1)
                    bits.write(0, 1)
                    for index in 0..<order { bits.write(index.isMultiple(of: 2) ? 1 : 15, 4) }
                }
                bits.write(0, 1)
                let count = isShort ? 24 : 10
                for index in 0..<count {
                    if index == 2 { bits.write(16, 5) } else { bits.write(0, 1) }
                }
            }
        }
        let cookie = SoundBuilder.descriptor(SoundBuilder.setup(channels: 1))
        for isReversed in [false, true] {
            for order in [1, 4, 8, 12] {
                let packet = makePacket(isShort: false, order: order, isReversed: isReversed)
                let data = SoundBuilder.coreAudio("aac ", cookie: cookie, packets: [packet, packet], frames: 2048, channels: 1)
                let payload = try LoomAudioPayload.decodeFile(data, limits: .plugin)
                XCTAssertEqual(payload.frames, 2048)
                XCTAssertNoThrow(try payload.validate(limits: .plugin))
            }
            for order in [1, 4, 7] {
                let packet = makePacket(isShort: true, order: order, isReversed: isReversed)
                let data = SoundBuilder.coreAudio("aac ", cookie: cookie, packets: [packet, packet], frames: 2048, channels: 1)
                let payload = try LoomAudioPayload.decodeFile(data, limits: .plugin)
                XCTAssertEqual(payload.frames, 2048)
                XCTAssertNoThrow(try payload.validate(limits: .plugin))
            }
        }
    }

    func testMP3ReservoirCompactsAcrossManyFrames() throws {
        let base = [UInt8](SoundSamples.jointLayer3)
        let file = try MP3File(base)
        let header = file.header
        var decoder = MP3Decoder(header, channels: file.channels)
        var planes = [[Float]](repeating: [], count: file.channels)
        for _ in 0..<15 {
            for packet in file.packets { decoder.decode(base, packet, into: &planes) }
        }
        let expectedPerPass = file.packets.count * header.granules * 576
        XCTAssertEqual(planes[0].count, expectedPerPass * 15)
        XCTAssertEqual(planes[1].count, expectedPerPass * 15)
        for sample in planes[0] { XCTAssertTrue(sample.isFinite) }
    }
}
