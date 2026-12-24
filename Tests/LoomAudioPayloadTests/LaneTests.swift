import XCTest
@testable import LoomAudioPayload

final class LaneTests: XCTestCase {
    private struct Random {
        var state: UInt64

        mutating func below(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }

        mutating func number() -> Float { Float(below(2_000_001) - 1_000_000) / 1000 }
    }

    func testBitsAreTheSameFromEveryPlaceUpToTheEnd() {
        var random = Random(state: 3)
        let bytes = (0..<40).map { _ in UInt8(random.below(256)) }
        for start in 0..<20 {
            for end in [start, start + 1, start + 7, start + 8, start + 9, 40] {
                for _ in 0..<20 {
                    let digits = bytes[start..<end].flatMap { byte in (0..<8).map { Int(byte >> (7 - $0) & 1) } }
                    func expected(_ place: Int, _ count: Int) -> Int { (place..<(place + count)).reduce(0) { $0 << 1 | ($1 < digits.count ? digits[$1] : 0) } }
                    var bits = SoundBits(bytes, start..<end), place = 0
                    while place < digits.count + 70 {
                        let count = 1 + random.below(32)
                        XCTAssertEqual(bits.peek(count), expected(place, count))
                        XCTAssertEqual(Int(truncatingIfNeeded: bits.window(25) >> 39), expected(place, 25))
                        if random.below(4) == 0 {
                            let gap = random.below(130)
                            bits.skip(gap)
                            place += gap
                        } else {
                            XCTAssertEqual(bits.read(count), expected(place, count))
                            place += count
                        }
                        XCTAssertEqual(bits.left, digits.count - place)
                    }
                }
            }
        }
    }

    func testOneSampleOutsideTheLimitIsFoundAtEveryPlace() {
        for count in 0..<34 {
            let quiet = (0..<count).map { [Float(4), -4, 0, -0.0, .leastNonzeroMagnitude][$0 % 5] }
            XCTAssertTrue(quiet.stays(within: 4))
            for place in 0..<count {
                for loud in [Float(4).nextUp, -Float(4).nextUp, .infinity, -.infinity, .nan] {
                    var samples = quiet
                    samples[place] = loud
                    XCTAssertFalse(samples.stays(within: 4), "\(count) \(place) \(loud)")
                }
            }
        }
    }

    func testWholeNumbersOfEveryCountBecomeSamples() {
        var random = Random(state: 5)
        for count in 0..<34 {
            for spare in [Int32(0), 8, 12, 16] {
                let numbers = (0..<40).map { _ in Int32(truncatingIfNeeded: random.below(1 << 31) * 2 - 1 << 31) >> spare }
                var samples = [Float](repeating: 9, count: 40)
                samples.fill(from: numbers, count, shiftedBy: spare)
                XCTAssertEqual(samples, numbers.enumerated().map { $0.offset < count ? Float($0.element << spare) / 2_147_483_648 : 9 })
            }
        }
    }

    func testTheTransformAddsInTheOrderOfThePlainLoop() {
        var random = Random(state: 7)
        for size in [128, 1024] {
            var transform = AACTransform(size: size)
            for round in 0..<12 {
                let spectrum = (0..<(size + 256)).map { _ in round < 6 || random.below(20) == 0 ? random.number() : 0 }, start = round % 3 * 128
                var output = [SoundLanes](repeating: SoundLanes(repeating: 9), count: size / 2)
                transform.inverse(spectrum, at: start, into: &output)
                let expected = plainInverse(Array(spectrum[start..<(start + size)]))
                XCTAssertEqual(output.flatMap { lanes in (0..<4).map { lanes[$0].bitPattern } }, expected.map(\.bitPattern), "\(size) \(round)")
            }
        }
    }

    private func plainInverse(_ spectrum: [Float]) -> [Float] {
        let size = spectrum.count, quarter = size / 2, scale = 1 / (Double(size) * 32768).squareRoot(), width = quarter.trailingZeroBitCount
        let twiddles = (0..<quarter).map { index in
            let angle = Double.pi / Double(size) * (Double(index) + 0.125)
            return SIMD2(Float(cos(angle) * scale), Float(sin(angle) * scale))
        }
        func turned(_ point: SIMD2<Float>, _ root: SIMD2<Float>) -> SIMD2<Float> { SIMD2(point.x * root.x - point.y * root.y, point.x * root.y + point.y * root.x) }
        var points = [SIMD2<Float>](repeating: .zero, count: quarter)
        for index in 0..<quarter {
            let place = (0..<width).reduce(0) { $0 | (index >> $1 & 1) << (width - 1 - $1) }, low = spectrum[2 * index], high = spectrum[size - 1 - 2 * index]
            points[place] = SIMD2(high * twiddles[index].x - low * twiddles[index].y, low * twiddles[index].x + high * twiddles[index].y)
        }
        for span in (0..<width).map({ 1 << $0 }) {
            for start in stride(from: 0, to: quarter, by: 2 * span) {
                for index in 0..<span {
                    let angle = 2 * Double.pi * Double(index * quarter / (2 * span)) / Double(quarter)
                    let low = points[start + index], high = turned(points[start + index + span], SIMD2(Float(cos(angle)), Float(sin(angle))))
                    (points[start + index], points[start + index + span]) = (low + high, low - high)
                }
            }
        }
        for index in 0..<quarter {
            let point = points[index], twiddle = twiddles[index]
            points[index] = SIMD2(point.x * twiddle.x - point.y * twiddle.y, point.y * twiddle.x + point.x * twiddle.y)
        }
        let half = quarter / 2
        let parts: [(Int) -> [Float]] = [
            { [points[half + $0].y, -points[half - 1 - $0].x] }, { [points[$0].x, -points[quarter - 1 - $0].y] },
            { [points[half + $0].x, -points[half - 1 - $0].y] }, { [-points[$0].y, points[quarter - 1 - $0].x] }
        ]
        return parts.flatMap { (0..<half).flatMap($0) }
    }

    func testPredictorsOfEveryLengthFollowThePlainLoop() {
        var random = Random(state: 11)
        for count in 0..<12 {
            for (width, shift, loudness) in [(16, 0, 15), (17, 0, 16), (20, 3, 19), (25, 0, 24), (25, 5, 24), (26, 0, 25), (32, 0, 30), (32, 9, 30), (17, 11, 6), (17, 15, 4)] {
                let taps = (0..<count).map { _ in [Int32(random.below(1 << 14) - 1 << 13), 32767, -32768][max(0, random.below(6) - 3)] }
                var builder = SoundBuilder()
                for (value, size) in [(0, 4), (shift, 4), (4, 3), (count, 5)] + taps.map({ (Int($0), 16) }) { builder.write(value, size) }
                var bits = SoundBits(builder.bytes, 0..<builder.bytes.count)
                let predictor = ALACPredictor(&bits)
                for frames in [1, 2, count + 1, count + 2, 300] {
                    var residuals = (0..<frames).map { _ in random.below(3) == 0 ? 0 : Int32(random.below(1 << loudness) - 1 << (loudness - 1)) }
                    let expected = plainPrediction(residuals, taps, Int32(shift), width)
                    var output = [Int32](repeating: 9, count: frames)
                    predictor.restore(&residuals, into: &output, frames, width)
                    XCTAssertEqual(output, expected, "\(count) taps, \(width) bits, \(frames) frames")
                }
            }
        }
    }

    func testResidualsOfEveryLengthAreReadAsByThePlainWay() {
        for order in 0...16 {
            for ones in 0...9 {
                for tail in Set([0, 1, 2, (1 << order) - 1]) where tail < 1 << order {
                    for (before, after) in [(0, 0), (0, 40), (3, 40), (7, 3), (61, 40)] {
                        var builder = SoundBuilder()
                        for (value, width) in [(0, before), ((1 << ones) - 1, ones), (0, ones < 9 ? 1 : 0), (tail, order), (0x2a_5a5a_5a5a, after)] { builder.write(value, width) }
                        var bits = SoundBits(builder.bytes, 0..<builder.bytes.count), plain = bits
                        bits.skip(before)
                        plain.skip(before)
                        XCTAssertEqual(ALACDecoder.readRice(&bits, order, 17), plainRice(&plain, order, 17), "\(order) \(ones) \(tail)")
                        XCTAssertEqual(bits.left, plain.left, "\(order) \(ones) \(tail)")
                        XCTAssertEqual(bits.peek(9), plain.peek(9), "\(order) \(ones) \(tail)")
                    }
                }
            }
        }
    }

    private func plainRice(_ bits: inout SoundBits, _ order: Int, _ width: Int) -> Int {
        var ones = 0
        while ones < 9, bits.flag() { ones += 1 }
        if ones == 9 { return bits.read(width) }
        if order < 2 { return ones * order }
        let tail = bits.peek(order)
        bits.skip(tail < 2 ? order - 1 : order)
        return ones * (1 << order - 1) + max(0, tail - 1)
    }

    private func plainPrediction(_ residuals: [Int32], _ taps: [Int32], _ shift: Int32, _ width: Int) -> [Int32] {
        guard !taps.isEmpty else { return residuals }
        let spare = Int32(32 - width), count = taps.count, half: Int32 = shift > 0 ? 1 << (shift - 1) : 0
        var output = [residuals[0]], taps = taps
        for frame in 1..<max(1, residuals.count) {
            guard frame > count else {
                output.append(((residuals[frame] &+ output[frame - 1]) << spare) >> spare)
                continue
            }
            let base = output[frame - count - 1]
            let sum = (0..<count).reduce(half) { $0 &+ taps[$1] &* (output[frame - 1 - $1] &- base) }
            var error = residuals[frame]
            output.append(((error &+ base &+ sum >> shift) << spare) >> spare)
            guard error != 0 else { continue }
            let sign: Int32 = error > 0 ? 1 : -1
            for index in (0..<count).reversed() {
                let difference = base &- output[frame - 1 - index], step = difference.signum() * sign
                taps[index] = Int32(Int16(truncatingIfNeeded: taps[index] &- step))
                error &-= Int32(count - index) &* ((step &* difference) >> shift)
                if error &* sign <= 0 { break }
            }
        }
        return output
    }
}
