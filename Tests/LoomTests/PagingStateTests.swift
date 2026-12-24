import LoomCore
import XCTest

final class PagingStateTests: XCTestCase {
    func testHorizontalSwipeBeginTrackReleaseAndMomentumSwallow() {
        var state = LoomPagingState()
        XCTAssertFalse(state.isPaging)

        let zeroBegan = state.handle(
            momentumActive: false, momentumEnded: false, phaseEmpty: false,
            phaseBegins: true, phaseBegan: true, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: 0, scrollingDeltaY: 0, timestamp: 1.0, inverted: false,
            canBegin: { _ in true }
        )
        XCTAssertEqual(zeroBegan.consumed, false)
        XCTAssertEqual(zeroBegan.step, .none)

        let begin = state.handle(
            momentumActive: false, momentumEnded: false, phaseEmpty: false,
            phaseBegins: false, phaseBegan: false, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: -20, scrollingDeltaY: 2, timestamp: 1.02, inverted: false,
            canBegin: { $0 > 0 }
        )
        XCTAssertEqual(begin.consumed, true)
        XCTAssertEqual(begin.step, .begin(20))
        XCTAssertTrue(state.isPaging)

        let track = state.handle(
            momentumActive: false, momentumEnded: false, phaseEmpty: false,
            phaseBegins: false, phaseBegan: false, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: -10, scrollingDeltaY: 0, timestamp: 1.04, inverted: false,
            canBegin: { _ in true }
        )
        XCTAssertEqual(track.consumed, true)
        XCTAssertEqual(track.step, .track(10))

        let release = state.handle(
            momentumActive: false, momentumEnded: false, phaseEmpty: false,
            phaseBegins: false, phaseBegan: false, phaseEnded: true, phaseCancelled: false,
            scrollingDeltaX: 0, scrollingDeltaY: 0, timestamp: 1.06, inverted: false,
            canBegin: { _ in true }
        )
        XCTAssertEqual(release.consumed, false)
        XCTAssertFalse(state.isPaging)
        if case let .release(velocity) = release.step {
            XCTAssertEqual(velocity, 750, accuracy: 1e-6)
        } else {
            XCTFail("Expected release step")
        }

        let momentumMid = state.handle(
            momentumActive: true, momentumEnded: false, phaseEmpty: true,
            phaseBegins: false, phaseBegan: false, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: 0, scrollingDeltaY: 0, timestamp: 1.08, inverted: false,
            canBegin: { _ in true }
        )
        XCTAssertEqual(momentumMid.consumed, true)
        XCTAssertEqual(momentumMid.step, .none)

        let momentumEnd = state.handle(
            momentumActive: true, momentumEnded: true, phaseEmpty: true,
            phaseBegins: false, phaseBegan: false, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: 0, scrollingDeltaY: 0, timestamp: 1.1, inverted: false,
            canBegin: { _ in true }
        )
        XCTAssertEqual(momentumEnd.consumed, true)

        let afterMomentum = state.handle(
            momentumActive: true, momentumEnded: false, phaseEmpty: true,
            phaseBegins: false, phaseBegan: false, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: 0, scrollingDeltaY: 0, timestamp: 1.12, inverted: false,
            canBegin: { _ in true }
        )
        XCTAssertEqual(afterMomentum.consumed, false)
    }

    func testVerticalAndCancelledGesturesAndInvertedDelta() {
        var state = LoomPagingState()
        XCTAssertEqual(LoomPagingState.fingerDelta(scrollingDeltaX: 12, inverted: true), 12)
        XCTAssertEqual(LoomPagingState.fingerDelta(scrollingDeltaX: 12, inverted: false), -12)

        _ = state.handle(
            momentumActive: false, momentumEnded: false, phaseEmpty: false,
            phaseBegins: true, phaseBegan: true, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: 2, scrollingDeltaY: 15, timestamp: 2.0, inverted: true,
            canBegin: { _ in true }
        )
        XCTAssertFalse(state.isPaging)
        let ignored = state.handle(
            momentumActive: false, momentumEnded: false, phaseEmpty: false,
            phaseBegins: false, phaseBegan: false, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: 30, scrollingDeltaY: 0, timestamp: 2.02, inverted: true,
            canBegin: { _ in true }
        )
        XCTAssertEqual(ignored.consumed, false)
        XCTAssertEqual(ignored.step, .none)

        let begin = state.handle(
            momentumActive: false, momentumEnded: false, phaseEmpty: false,
            phaseBegins: true, phaseBegan: true, phaseEnded: false, phaseCancelled: false,
            scrollingDeltaX: 15, scrollingDeltaY: 1, timestamp: 3.0, inverted: true,
            canBegin: { _ in true }
        )
        XCTAssertEqual(begin.consumed, true)
        XCTAssertEqual(begin.step, .begin(15))

        let cancelled = state.handle(
            momentumActive: false, momentumEnded: false, phaseEmpty: false,
            phaseBegins: false, phaseBegan: false, phaseEnded: false, phaseCancelled: true,
            scrollingDeltaX: 0, scrollingDeltaY: 0, timestamp: 3.05, inverted: true,
            canBegin: { _ in true }
        )
        XCTAssertEqual(cancelled.consumed, true)
        XCTAssertEqual(cancelled.step, .cancel)
    }

    func testOffsetNeighborAndTargetMath() {
        XCTAssertEqual(LoomPagingState.offset(0, adding: 50, selected: 0, count: 3, width: 200), 0)
        XCTAssertEqual(LoomPagingState.offset(0, adding: -250, selected: 1, count: 3, width: 200), -200)
        XCTAssertEqual(LoomPagingState.offset(0, adding: -50, selected: 2, count: 3, width: 200), 0)

        XCTAssertEqual(LoomPagingState.neighbor(of: 1, offset: 10), 0)
        XCTAssertEqual(LoomPagingState.neighbor(of: 1, offset: -10), 2)
        XCTAssertNil(LoomPagingState.neighbor(of: 1, offset: 0))

        XCTAssertEqual(LoomPagingState.target(selected: 1, offset: 0, width: 200, velocity: 500), 1)
        XCTAssertEqual(LoomPagingState.target(selected: 1, offset: 10, width: 200, velocity: 300), 0)
        XCTAssertEqual(LoomPagingState.target(selected: 1, offset: 10, width: 200, velocity: -300), 1)
        XCTAssertEqual(LoomPagingState.target(selected: 1, offset: -71, width: 200, velocity: 0), 2)
        XCTAssertEqual(LoomPagingState.target(selected: 1, offset: -70, width: 200, velocity: 0), 1)
    }

    func testReleaseRespectsTheCurrentSelectionAndPageCount() {
        func target(startedAt: Int?, count: Int = 3, disabled: Bool = false) -> Int {
            LoomPagingState.releaseTarget(
                startedAt: startedAt, selected: 1, count: count, disabled: disabled,
                offset: -80, width: 200, velocity: 0
            )
        }

        XCTAssertEqual(target(startedAt: 1), 2)
        XCTAssertEqual(target(startedAt: 0), 1)
        XCTAssertEqual(target(startedAt: nil), 1)
        XCTAssertEqual(target(startedAt: 1, count: 2), 1)
        XCTAssertEqual(target(startedAt: 1, disabled: true), 1)
    }
}
