import Foundation
import XCTest
@testable import LoomCore
@testable import LoomUI

private struct MomentumFixture: Decodable {
    struct Case: Decodable {
        let id, source: String
        let inputs, scalars, pos, speed, vector: Data
        let edge, pos120: Data?
        let ms, velMs: [Int]

        var model: LoomScrollMomentum {
            let numbers = decodeDoubles(inputs)
            return LoomScrollMomentum(initialOrigin: numbers[0], velocity: numbers[1], documentHeight: numbers[3], clipHeight: numbers[4],
                                      constrainedMinOrigin: numbers[5], documentOrigin: numbers[2])
        }
    }

    let cases: [Case]
}

private func decodeDoubles(_ data: Data?) -> [Double] {
    guard let data else { return [] }
    return data.withUnsafeBytes { raw in
        (0..<(data.count / 8)).map { index in
            Double(bitPattern: raw.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self).littleEndian)
        }
    }
}

private func loadMomentumFixture() throws -> [MomentumFixture.Case] {
    try JSONDecoder().decode(MomentumFixture.self, from: appKitRecording("appkit-cates-momentum")).cases
}

private func relativeError(_ value: Double, _ expected: Double) -> Double {
    value == expected ? 0 : abs(value - expected) / max(abs(expected), Double.leastNormalMagnitude)
}

final class ScrollMomentumModelTests: XCTestCase {
    func testFixtureCoversEveryFamily() throws {
        let cases = try loadMomentumFixture()
        let sources = Set(cases.map { $0.source })
        XCTAssertEqual(sources, ["live", "snapback", "pipeline", "probe"])
        XCTAssertGreaterThanOrEqual(cases.count, 800)
        XCTAssertTrue(cases.contains { $0.id.contains("halfPoint") })
        XCTAssertTrue(cases.contains { $0.id.contains("huge") })
        XCTAssertTrue(cases.contains { $0.id.contains("doc600/clip800") })
        XCTAssertTrue(cases.contains { $0.id.contains("overscrolledTop") })
        XCTAssertTrue(cases.contains { $0.id.contains("overscrolledBottom") })
    }

    func testDurationAndDestinationMatchAppKit() throws {
        for fixture in try loadMomentumFixture() {
            let model = fixture.model
            XCTAssertEqual([model.durationUntilStop, model.destinationOrigin], decodeDoubles(fixture.scalars), fixture.id)
        }
    }

    private func compare(_ fixture: MomentumFixture.Case, _ recorded: Data?, at time: (Int) -> Double, count: Int? = nil) {
        let positions = decodeDoubles(recorded), times = (0..<(count ?? positions.count)).map(time)
        XCTAssertEqual(times.count, positions.count, fixture.id)
        let model = fixture.model
        if let (time, expected) = zip(times, positions).first(where: { model.calculatedPosition(at: $0) != $1 }) {
            XCTFail("\(fixture.id) at \(time) s: \(model.calculatedPosition(at: time)) vs \(expected)")
        }
    }

    func testPositionMatchesAppKitAtEverySample() throws {
        for fixture in try loadMomentumFixture() {
            compare(fixture, fixture.pos, at: { Double(fixture.ms[$0]) / 1000 }, count: fixture.ms.count)
        }
    }

    func testPositionAtOneOver120MatchesAppKit() throws {
        for fixture in try loadMomentumFixture() { compare(fixture, fixture.pos120, at: { Double($0) / 120 }) }
    }

    private func matches(_ value: Double, _ expected: Double) -> Bool {
        #if canImport(Darwin)
        return value == expected
        #else
        return relativeError(value, expected) <= 1e-9
        #endif
    }

    func testEdgeTimesMatchAppKit() throws {
        for fixture in try loadMomentumFixture() {
            let model = fixture.model, edge = decodeDoubles(fixture.edge)
            for index in stride(from: 0, to: edge.count, by: 3) {
                let time = edge[index], speed = model.speed(at: time)
                XCTAssertEqual(model.calculatedPosition(at: time), edge[index + 1], fixture.id)
                XCTAssertTrue(matches(speed, edge[index + 2]), "\(fixture.id): \(speed)")
            }
        }
    }

    func testSpeedAndVelocityMatchAppKit() throws {
        for fixture in try loadMomentumFixture() {
            let model = fixture.model, speeds = decodeDoubles(fixture.speed), vectors = decodeDoubles(fixture.vector)
            for (index, millisecond) in fixture.velMs.enumerated() {
                let speed = model.speed(at: Double(millisecond) / 1000), vector = model.velocity(at: Double(millisecond) / 1000)
                if !matches(speed, speeds[index]) || !matches(vector, vectors[index]) {
                    XCTFail("\(fixture.id) at \(millisecond) ms: \(speed) \(vector) vs \(speeds[index]) \(vectors[index])")
                    break
                }
            }
        }
    }

    func testAtOrAfterDurationShowsDestinationOrigin() throws {
        for fixture in try loadMomentumFixture() {
            let model = fixture.model, positions = decodeDoubles(fixture.pos)
            let duration = model.durationUntilStop
            XCTAssertEqual(model.position(at: duration), model.destinationOrigin, fixture.id)
            XCTAssertEqual(model.position(at: duration + 0.001), model.destinationOrigin, fixture.id)
            XCTAssertEqual(model.position(at: duration + 10), model.destinationOrigin, fixture.id)
            for (index, millisecond) in fixture.ms.enumerated() {
                let time = Double(millisecond) / 1000
                let expected = time < duration ? positions[index] : model.destinationOrigin
                XCTAssertEqual(model.position(at: time), expected, "\(fixture.id) at \(millisecond) ms")
            }
        }
    }

    func testFarEdgeTeleportIsReproduced() {
        let model = LoomScrollMomentum(initialOrigin: -10, velocity: 900, documentHeight: 500, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(model.calculatedPosition(at: 0), 90)
        XCTAssertEqual(model.destinationOrigin, 100)
        XCTAssertEqual(model.durationUntilStop, 0.4453125)
    }

    func testTwoSecondCapRefitsTheCurve() {
        let model = LoomScrollMomentum(initialOrigin: 0, velocity: 40000, documentHeight: 200000, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(model.destinationOrigin, 21543)
        XCTAssertEqual(model.durationUntilStop, 2.1542999999999997)
        XCTAssertGreaterThan(model.decelerationRate, 1000)
    }

    func testTwoSecondCapRaisesVelocityWhenRoundingAddsAPoint() {
        let model = LoomScrollMomentum(initialOrigin: 10704.125, velocity: 32039.571439637606, documentHeight: 200000, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(model.destinationOrigin, 26731.125)
        XCTAssertEqual(model.durationUntilStop, 2.0008432165894368)
        XCTAssertEqual(model.initialVelocity, 32040.30404186785)
        XCTAssertEqual(model.decelerationRate, 0)
    }

    func testZeroHeightClipMatchesAppKit() {
        let atDocumentStart = LoomScrollMomentum(initialOrigin: 0, velocity: 0, documentHeight: 50, clipHeight: 0, constrainedMinOrigin: 0)
        XCTAssertEqual(atDocumentStart.durationUntilStop, 0)
        XCTAssertEqual(atDocumentStart.destinationOrigin, 0)

        let insideDocument = LoomScrollMomentum(initialOrigin: 400, velocity: 1, documentHeight: 2000, clipHeight: 0, constrainedMinOrigin: 0)
        XCTAssertEqual(insideDocument.durationUntilStop, 0.64453125)
        XCTAssertEqual(insideDocument.destinationOrigin, 2000)
        XCTAssertEqual(insideDocument.elasticOffset, -1600)

        let emptyBounds = LoomScrollMomentum(initialOrigin: 0, velocity: 0, documentHeight: 0, clipHeight: 0, constrainedMinOrigin: 30)
        XCTAssertEqual(emptyBounds.durationUntilStop, 0.322265625)
        XCTAssertEqual(emptyBounds.destinationOrigin, 30)
        XCTAssertEqual(emptyBounds.elasticOffset, -30)
    }

    func testDocumentWithinBoundsEpsilonUsesClipBounds() {
        let model = LoomScrollMomentum(initialOrigin: 0, velocity: 900, documentHeight: 300.00005, clipHeight: 300, constrainedMinOrigin: 0)
        XCTAssertEqual(model.durationUntilStop, 0.439453125)
        XCTAssertEqual(model.destinationOrigin.bitPattern, (0.0).bitPattern)
        XCTAssertEqual(model.durationUntilRubberBand, 0)
    }

    func testSnapDistanceDecidesTheSignOfZero() {
        let snapped = LoomScrollMomentum(initialOrigin: 0, velocity: 4.728, documentHeight: 2000, clipHeight: 400, constrainedMinOrigin: 0)
        let unsnapped = LoomScrollMomentum(initialOrigin: 0, velocity: 4.729, documentHeight: 2000, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(snapped.destinationOrigin.bitPattern, (0.0).bitPattern)
        XCTAssertEqual(unsnapped.destinationOrigin.bitPattern, (-0.0).bitPattern)
    }

    func testRestingModelStopsImmediately() {
        let model = LoomScrollMomentum(initialOrigin: 300, velocity: 0, documentHeight: 2000, clipHeight: 400, constrainedMinOrigin: 0)
        XCTAssertEqual(model.durationUntilStop, 0)
        XCTAssertEqual(model.destinationOrigin, 300)
        XCTAssertEqual(model.position(at: 0), 300)
    }
}
