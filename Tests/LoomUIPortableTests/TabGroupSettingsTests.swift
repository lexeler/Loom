import Foundation
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class TabGroupSettingsTests: XCTestCase {
    func testTheClockIsTheUptimeThatStampsEvents() {
        let before = LoomHostClock.now, now = LoomTabGroup.now()
        XCTAssertLessThanOrEqual(before, now)
        XCTAssertLessThanOrEqual(now, LoomHostClock.now)
        #if os(macOS)
        XCTAssertEqual(now, ProcessInfo.processInfo.systemUptime, accuracy: 5)
        #endif
    }

    #if LOOM_PORTABLE
    func testTheLensAndTheMotionFollowTheSystemUntilTheAppAnswers() {
        let input = LoomPortableInput.shared, known = (input.reducesTransparency, input.reducesMotion)
        defer { (input.reducesTransparency, input.reducesMotion) = known }
        for reduced in [false, true] {
            (input.reducesTransparency, input.reducesMotion) = (reduced, false)
            XCTAssertEqual(LoomTabGroup.lensEnabled(), !reduced)
            XCTAssertFalse(LoomTabGroup.reduceMotion())
            (input.reducesTransparency, input.reducesMotion) = (false, reduced)
            XCTAssertTrue(LoomTabGroup.lensEnabled())
            XCTAssertEqual(LoomTabGroup.reduceMotion(), reduced)
        }
    }

    func testADragIsTimedByTheEventThatMovesIt() {
        let window = LoomViewWindow(size: CGSize(width: 100, height: 100)), drag = InputEventStub(at: 42)
        drag.eventKind = .primaryDragged
        var times: [TimeInterval] = []
        let monitor = LoomView.input.monitor([.primaryDragged]) { _ in
            times.append(LoomTabGroup.eventTime())
            return false
        }
        defer { monitor.cancel() }
        _ = window.send(drag)
        drag.timestamp = 43
        _ = window.send(drag)
        XCTAssertEqual(times, [42, 43])
    }
    #endif
}
