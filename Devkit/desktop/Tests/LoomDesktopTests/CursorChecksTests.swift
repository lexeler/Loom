@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class CursorChecksTests: XCTestCase {
    private let point = CGPoint(x: 10, y: 20)

    func testAStillPointerIsCheckedAtIntervalsWhileFramesFollow() {
        var checks = CursorChecks()
        let due = (0..<13).filter { checks.isDue(at: point, time: Double($0) / 120, drawsAgainSoon: true) }
        XCTAssertEqual(due, [0, 6, 12])
    }

    func testTheLastFrameAndEveryMoveAreChecked() {
        var checks = CursorChecks()
        XCTAssertTrue(checks.isDue(at: point, time: 1, drawsAgainSoon: true))
        XCTAssertFalse(checks.isDue(at: point, time: 1.01, drawsAgainSoon: true))
        XCTAssertTrue(checks.isDue(at: point, time: 1.02, drawsAgainSoon: false))
        XCTAssertTrue(checks.isDue(at: CGPoint(x: 11, y: 20), time: 1.03, drawsAgainSoon: true))
        XCTAssertTrue(checks.isDue(at: CGPoint(x: 11, y: 20), time: 0.5, drawsAgainSoon: true))
    }
}
