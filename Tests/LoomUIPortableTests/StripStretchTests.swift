import LoomCore
@testable import LoomUI
import XCTest

final class StripStretchTests: XCTestCase {
    private let track = LoomStripStretch.Track(furthest: 400, width: 300, left: true, right: true)
    private var stretch = LoomStripStretch()
    private var time = 10.0

    private func send(_ dx: CGFloat, _ phase: LoomEventPhase = [], momentum: LoomEventPhase = [], from x: CGFloat, along track: LoomStripStretch.Track? = nil) -> CGFloat {
        time += 1.0 / 60
        return stretch.offset(after: InputEventStub(dx: dx, phase: phase, momentum: momentum, at: time), from: x, along: track ?? self.track, scale: 2, at: time)
    }

    func testInsideTheStripTheOffsetFollowsTheFingersExactly() {
        XCTAssertEqual(send(-30, .began, from: 0), 30)
        XCTAssertEqual(send(-45, .changed, from: 30), 75)
        XCTAssertEqual(send(20, .changed, from: 75), 55)
        XCTAssertEqual(send(0, .ended, from: 55), 55)
        XCTAssertNil(stretch.settling)
    }

    func testAPullPastAnEdgeStretchesLessAndLessAndSettlesAtTheEdge() throws {
        var x: CGFloat = 0, steps: [CGFloat] = []
        for phase in [LoomEventPhase.began] + Array(repeating: .changed, count: 20) {
            let next = send(150, phase, from: x)
            steps.append(x - next)
            x = next
        }
        XCTAssertLessThan(x, -20)
        XCTAssertGreaterThan(x, -track.width)
        XCTAssertGreaterThan(steps[2], steps[20])
        XCTAssertEqual(send(0, .ended, from: x), x)
        let plan = try XCTUnwrap(stretch.settling)
        let half = try XCTUnwrap(stretch.settledOffset(at: (time + plan.finish) / 2))
        XCTAssertTrue(half > x && half <= 0)
        XCTAssertEqual(stretch.settledOffset(at: plan.finish), 0)
        XCTAssertNil(stretch.settling)
    }

    func testAFlingBouncesAtTheEndAndTheRestOfItsMomentumIsIgnored() throws {
        XCTAssertEqual(send(-40, .began, from: 330), 370)
        XCTAssertEqual(send(-20, momentum: .began, from: 370), 390)
        XCTAssertEqual(send(-20, momentum: .changed, from: 390), 390)
        let plan = try XCTUnwrap(stretch.settling)
        let offsets = stride(from: time, through: plan.finish, by: 1.0 / 120).map(plan.offset(at:))
        XCTAssertGreaterThan(try XCTUnwrap(offsets.max()), 400)
        XCTAssertEqual(plan.rest, 400)
        XCTAssertEqual(send(-20, momentum: .changed, from: 396), 396)
        XCTAssertEqual(send(0, .mayBegin, from: 404), 404)
        XCTAssertNil(stretch.settling)
        XCTAssertEqual(send(0, .cancelled, from: 404), 404)
        XCTAssertNotNil(stretch.settling)
    }

    func testAStiffEdgeHoldsTheOffset() {
        let stiff = LoomStripStretch.Track(furthest: 400, width: 300, left: false, right: true)
        XCTAssertEqual(send(50, .began, from: 20, along: stiff), 0)
        XCTAssertEqual(send(50, .changed, from: 0, along: stiff), 0)
        XCTAssertEqual(send(0, .ended, from: 0, along: stiff), 0)
        XCTAssertEqual(send(30, momentum: .changed, from: 0, along: stiff), 0)
        XCTAssertNil(stretch.settling)
    }
}
