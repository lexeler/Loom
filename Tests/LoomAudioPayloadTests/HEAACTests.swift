import XCTest
@testable import LoomAudioPayload

final class HEAACTests: XCTestCase {
    private func bits(_ fields: [(Int, Int)]) -> SoundBits {
        var builder = SoundBuilder()
        for (value, width) in fields { builder.write(value, width) }
        builder.write(0, 64)
        return SoundBits(builder.bytes, 0..<builder.bytes.count)
    }

    func testFrequencyTablesKeepTheirOrderForEveryHeader() throws {
        var built = 0
        for rate in [16000, 22050, 24000, 32000, 44100, 48000] {
            let stops = SBRBands.stopTable(rate)
            XCTAssertEqual(stops.count, 14)
            XCTAssertEqual(stops.first, SBRBands.stopMinimum(rate))
            XCTAssertEqual(stops.last, 64)
            XCTAssertEqual(stops, stops.sorted())
            for start in 0..<16 {
                for stop in 0..<16 {
                    for scale in 0..<4 {
                        var header = SBRHeader()
                        (header.startFrequency, header.stopFrequency, header.frequencyScale, header.alterScale) = (start, stop, scale, stop % 2)
                        header.limiterBands = start % 4 == 3 ? 2 : start % 4
                        guard let bands = try? SBRBands(header, rate: rate) else { continue }
                        built += 1
                        XCTAssertEqual(bands.high.first, bands.crossover)
                        XCTAssertEqual(bands.high.last, bands.crossover + bands.count)
                        XCTAssertEqual(bands.low.first, bands.high.first)
                        XCTAssertEqual(bands.low.last, bands.high.last)
                        XCTAssertEqual(bands.noise.first, bands.low.first)
                        XCTAssertEqual(bands.noise.last, bands.low.last)
                        XCTAssertEqual(bands.limiter.first, bands.crossover)
                        XCTAssertLessThanOrEqual(bands.limiter.last ?? 99, bands.crossover + bands.count)
                        XCTAssertGreaterThan(bands.limiter.last ?? 0, bands.crossover)
                        XCTAssertEqual(bands.limiter, bands.limiter.sorted())
                        XCTAssertTrue((bands.count - 2...bands.count).contains(bands.patches.reduce(0) { $0 + $1.count }))
                        XCTAssertTrue(bands.patches.allSatisfy { $0.source >= 0 && $0.source + $0.count <= bands.start })
                        XCTAssertLessThanOrEqual(bands.count, 48)
                    }
                }
            }
        }
        XCTAssertGreaterThan(built, 100)
    }

    func testHeaderWithoutExtraFieldsUsesTheDefaults() {
        var input = bits([(1, 1), (5, 4), (9, 4), (2, 3), (0, 2), (0, 1), (0, 1)])
        let header = SBRHeader(&input)
        XCTAssertEqual([header.amplitudeResolution, header.startFrequency, header.stopFrequency, header.crossover], [1, 5, 9, 2])
        XCTAssertEqual([header.frequencyScale, header.alterScale, header.noiseBands], [2, 1, 2])
        XCTAssertEqual([header.limiterBands, header.limiterGains, header.smoothingMode], [2, 2, 1])
        XCTAssertTrue(header.interpolatesFrequency)
    }

    func testGridsReadBordersResolutionsAndTransients() throws {
        var fixed = bits([(0, 2), (2, 2), (1, 1)])
        var frame = SBRFrame()
        try frame.readGrid(&fixed, amplitudeResolution: 1)
        XCTAssertEqual(frame.borders, [0, 4, 8, 12, 16])
        XCTAssertEqual(frame.resolutions, [1, 1, 1, 1])
        XCTAssertEqual(frame.noiseBorders, [0, 8, 16])
        XCTAssertEqual(frame.amplitudeResolution, 1)
        var single = bits([(0, 2), (0, 2), (0, 1)])
        try frame.readGrid(&single, amplitudeResolution: 1)
        XCTAssertEqual(frame.borders, [0, 16])
        XCTAssertEqual(frame.noiseBorders, [0, 16])
        XCTAssertEqual(frame.amplitudeResolution, 0)
        var late = bits([(1, 2), (2, 2), (2, 2), (1, 2), (2, 2), (2, 2), (1, 1), (0, 1), (0, 1)])
        try frame.readGrid(&late, amplitudeResolution: 0)
        XCTAssertEqual(frame.borders, [0, 8, 14, 18])
        XCTAssertEqual(frame.resolutions, [0, 0, 1])
        XCTAssertEqual(frame.transient, 2)
        XCTAssertEqual(frame.noiseBorders, [0, 14, 18])
        var early = bits([(2, 2), (1, 2), (1, 2), (1, 2), (2, 2), (0, 1), (1, 1)])
        try frame.readGrid(&early, amplitudeResolution: 0)
        XCTAssertEqual(frame.borders, [1, 5, 16])
        XCTAssertEqual(frame.resolutions, [0, 1])
        XCTAssertEqual(frame.transient, 1)
        XCTAssertEqual(frame.noiseBorders, [1, 5, 16])
    }

    func testBadGridsAreRefused() {
        var frame = SBRFrame()
        var tooMany = bits([(0, 2), (3, 2), (0, 1)])
        XCTAssertThrowsError(try frame.readGrid(&tooMany, amplitudeResolution: 0))
        var reversed = bits([(2, 2), (3, 2), (3, 2), (3, 2), (3, 2), (3, 2), (0, 3), (0, 1), (0, 1), (0, 1), (0, 1)])
        XCTAssertThrowsError(try frame.readGrid(&reversed, amplitudeResolution: 0))
    }

    func testLimitedBitsEndWhereTheyAreCut() {
        var input = bits([(0xabc, 12), (0xdef, 12)])
        input.skip(4)
        var cut = input.limited(8)
        XCTAssertEqual(cut.left, 8)
        XCTAssertEqual(cut.read(8), 0xbc)
        XCTAssertEqual(cut.left, 0)
        XCTAssertEqual(cut.read(8), 0)
        XCTAssertEqual(input.limited(-5).left, 0)
        XCTAssertGreaterThanOrEqual(input.limited(1 << 40).left, 8)
    }

    func testPackagesWithoutTablesStillRefuseHighEfficiencySounds() throws {
        guard !HEAACTables.isAvailable else { throw XCTSkip("tables present") }
        let setup = SoundBuilder.setup(channels: 1) { bits in
            for (value, width) in [(0, 3), (0x2b7, 11), (5, 5), (1, 1), (3, 4)] { bits.write(value, width) }
        }
        var bits = SoundBits(setup, 0..<setup.count)
        XCTAssertThrowsError(try AACConfiguration(&bits)) { XCTAssertEqual($0 as? LoomAudioPayloadError, .badFormat) }
    }
}
