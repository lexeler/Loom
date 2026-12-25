import LoomCoreAnimation
import XCTest

final class RepeatBoundaryTests: XCTestCase {
    func testRepeatingTrackWrapsOnlyAtTheBoundary() throws {
        let track = LoomScalarTrack(.opacity, .tween(0, 1), duration: 0.1, repeats: true)
        let boundary = 5 * track.duration
        XCTAssertGreaterThan(try XCTUnwrap(track.sample(elapsed: boundary.nextDown)), 0.99)
        XCTAssertEqual(track.sample(elapsed: boundary), 0)
        XCTAssertLessThan(try XCTUnwrap(track.sample(elapsed: boundary.nextUp)), 0.01)
    }
}
