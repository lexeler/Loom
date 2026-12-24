import LoomCoreAnimation
import XCTest

final class RetirementTests: XCTestCase {
    func testAnItemLeavesOnTheSecondFrameAfterItsRemoval() {
        var retirement = LoomRetirement<Int>()
        XCTAssertEqual(retirement.turn(to: 1, now: 1), [])
        retirement.retire(10)
        XCTAssertEqual(retirement.turn(to: 2, now: 2), [])
        retirement.retire(20)
        XCTAssertEqual(retirement.turn(to: 3, now: 3), [10])
        XCTAssertEqual(retirement.turn(to: 4, now: 4), [20])
        XCTAssertTrue(retirement.isEmpty)
        XCTAssertEqual(retirement.turn(to: 5, now: 5), [])
    }

    func testSeveralClocksTurnOneFrameOnce() {
        var retirement = LoomRetirement<Int>()
        retirement.retire(10)
        XCTAssertEqual(retirement.turn(to: 1, now: 1), [])
        XCTAssertEqual(retirement.turn(to: 1, now: 1.001), [])
        XCTAssertFalse(retirement.isEmpty)
        XCTAssertEqual(retirement.turn(to: 2, now: 1.008), [10])
    }

    func testStepsTurnItOnlyWhenNoClockDoes() {
        var retirement = LoomRetirement<Int>()
        _ = retirement.turn(to: 1, now: 1)
        retirement.retire(10)
        XCTAssertEqual(retirement.turnIfStalled(now: 1.05), [])
        XCTAssertEqual(retirement.turnIfStalled(now: 1.2), [])
        XCTAssertEqual(retirement.turnIfStalled(now: 1.25), [])
        XCTAssertEqual(retirement.turnIfStalled(now: 1.4), [10])
        XCTAssertEqual(retirement.turnIfStalled(now: 2), [])
    }

    func testTakeAllEmptiesBothGenerationsInOrder() {
        var retirement = LoomRetirement<Int>()
        retirement.retire(1)
        _ = retirement.turn(to: 1, now: 1)
        retirement.retire(2)
        XCTAssertEqual(retirement.takeAll(), [1, 2])
        XCTAssertTrue(retirement.isEmpty)
        XCTAssertEqual(retirement.takeAll(), [])
    }
}
