@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class ClockTests: XCTestCase {
    func testDelayStartsAtTheCallAfterAnIdlePeriod() {
        let clock = Clock()
        var uptime = 100.0, fired = false
        clock.uptime = { uptime }
        clock.advance(to: 1)
        uptime += 2
        clock.schedule(0.5) { fired = true }
        clock.advance(to: 3)
        XCTAssertFalse(fired)
        clock.advance(to: 3.5)
        XCTAssertTrue(fired)
    }

    func testARepeatingTimerKeepsItsIntervalAtEveryFrameRate() {
        for rate in [60.0, 144] {
            for (interval, expected) in [(0.01, 1000), (0.04, 250), (0.42, 23)] {
                let clock = Clock()
                var time = 0.0, ticks = 0, late = 0
                clock.uptime = { time }
                let cancel = clock.timer(.every, interval) { ticks += 1 }
                _ = clock.timer(.every, interval) { late += 1 }
                for frame in 1...Int(rate * 10.005) {
                    time = Double(frame) / rate
                    clock.advance(to: time)
                }
                XCTAssertEqual(ticks, expected, "\(interval) at \(rate)")
                cancel()
                time += 60
                clock.advance(to: time)
                XCTAssertEqual(ticks, expected)
                XCTAssertEqual(late, expected + 1)
            }
        }
    }

    func testTheClockMovesInSmallSteps() throws {
        let clock = Clock()
        let steps = (0..<10).map { _ -> Double in
            let start = clock.uptime()
            var next = start
            while next == start { next = clock.uptime() }
            return next - start
        }
        XCTAssertLessThan(try XCTUnwrap(steps.min()), 0.002)
    }
}
