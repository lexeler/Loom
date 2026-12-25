import LoomCore
@testable import LoomUI
import XCTest

final class PieChartPresentationPolicyTests: XCTestCase {
    func testParticleCycle() throws {
        let track = PieChartParticles.tracks[0]
        let frames = try XCTUnwrap(PieChartParticleKeyframes(track))
        XCTAssertEqual(frames.duration, track.total)
        XCTAssertEqual(frames.positions.first, frames.initial.position)
        XCTAssertEqual(frames.positionTimes.count, track.cycle.count * 2)
        XCTAssertEqual(frames.alphas, track.cycle.map { $0.alpha })
        XCTAssertEqual(frames.scales, track.cycle.map { $0.scale })
        XCTAssertEqual(frames.discreteTimes.count, track.cycle.count + 1)
        XCTAssertEqual(frames.discreteTimes.last, 1)
    }
}
