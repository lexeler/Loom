import LoomCore
import XCTest

final class MotionLimitsTests: XCTestCase {
    private func frames(duration: Double = 60, repeats: Float = 1000, delay: Double = 30, settle: Double = 40) -> LoomKeyframes {
        var made = LoomKeyframes(values: ["opacity": [1, 0]], duration: duration, repeatCount: repeats, autoreverse: false, delay: delay, timing: .named("linear"))
        made.settle = settle
        return made
    }

    func testTheTrustDecidesTheLimits() {
        XCTAssertEqual(LoomMotionLimits.of(.untrusted), LoomMotionLimits(duration: 10, repeats: 100))
        XCTAssertEqual(LoomMotionLimits.of(.user), LoomMotionLimits(duration: 600, repeats: .infinity))
        XCTAssertEqual(LoomMotionLimits.of(.app), LoomMotionLimits.trusted)
    }

    func testAnUntrustedTimelineStopsAtTenSecondsAndAHundredRepeats() {
        let limited = LoomMotionLimits.untrusted.limited(frames())
        XCTAssertEqual(limited.duration, 10)
        XCTAssertEqual(limited.repeatCount, 100)
        XCTAssertEqual(limited.delay, 10)
        XCTAssertEqual(limited.settle, 10)
        XCTAssertEqual(limited.values, frames().values, "only the times are cut")
    }

    func testATimelineWithinTheLimitsIsNotChanged() {
        let own = frames(duration: 2, repeats: 3, delay: 0.5, settle: 0.25)
        XCTAssertEqual(LoomMotionLimits.untrusted.limited(own), own)
        XCTAssertEqual(LoomMotionLimits.trusted.limited(frames(duration: 500, repeats: .infinity, delay: 100, settle: 5)).repeatCount, .infinity)
        XCTAssertEqual(LoomMotionLimits.trusted.limited(frames(duration: 1000)).duration, 600)
    }

    func testPlainSecondsAndTheStartOfAViewClock() {
        XCTAssertEqual(LoomMotionLimits.untrusted.seconds(1000), 10)
        XCTAssertEqual(LoomMotionLimits.untrusted.seconds(0.25), 0.25)
        XCTAssertEqual(LoomMotionLimits.untrusted.begin(1e9), 10, "beginTime 1e9 must not freeze a view for ever")
        XCTAssertEqual(LoomMotionLimits.untrusted.begin(-3), 0)
        XCTAssertEqual(LoomMotionLimits.trusted.begin(30), 30)
    }
}
