import LoomCore
import XCTest
@testable import LoomUI

final class StepSliderStateTests: XCTestCase {
    private let geometry = LoomStepSliderGeometry(size: CGSize(width: 400, height: 70), count: 4, insets: Insets(top: 12, leading: 14, bottom: 12, trailing: 14), titled: true, markerWidths: [], scale: 1)

    private func shown(_ value: Double = 0, count: Int = 4) -> LoomStepSliderState {
        var state = LoomStepSliderState()
        XCTAssertTrue(state.show(value, count: count, changed: false, at: 0))
        return state
    }

    private func press(_ state: inout LoomStepSliderState, step: Int, reduceMotion: Bool = false, time: TimeInterval = 10) -> CGFloat? {
        state.press(at: CGPoint(x: geometry.center(step), y: 47), in: geometry, lifts: true, reduceMotion: reduceMotion, time: time)
    }

    func testTheSettleCurveOvershootsOnceAndEndsOnTheStep() {
        let settle = LoomStepSliderSettle(from: 1, to: 3, begin: 10)
        let positions = settle.positions
        XCTAssertEqual(positions.first, 1)
        XCTAssertEqual(positions.last, 3)
        let peak = positions.max() ?? 0
        XCTAssertGreaterThan(peak, 3.002)
        XCTAssertLessThan(peak, 3.02)
        XCTAssertEqual(settle.position(at: 9), 1)
        XCTAssertEqual(settle.position(at: 10 + 0.35 / 2), positions[30], accuracy: 1e-6)
        XCTAssertEqual(settle.position(at: 11), 3)
    }

    func testDotsChangeColorWhenTheThumbPassesThem() throws {
        let forward = LoomStepSliderSettle(from: 0, to: 2, begin: 0)
        XCTAssertNil(forward.dotTrack(0))
        XCTAssertNil(forward.dotTrack(3))
        let near = try XCTUnwrap(forward.dotTrack(1)), far = try XCTUnwrap(forward.dotTrack(2))
        XCTAssertEqual(near.passed, [false, true])
        XCTAssertEqual(near.times.count, 3)
        XCTAssertEqual(near.times.first, 0)
        XCTAssertEqual(near.times.last, 1)
        XCTAssertLessThan(near.times[1], far.times[1])
        XCTAssertEqual(LoomStepSliderSettle(from: 2, to: 0, begin: 0).dotTrack(1)?.passed, [true, false])
    }

    func testAPressMovesTheThumbToThePointerAndAReleaseToTheNearestStep() throws {
        var state = shown()
        XCTAssertNil(state.press(at: CGPoint(x: 200, y: 8), in: geometry, lifts: true, reduceMotion: false, time: 10))
        XCTAssertFalse(state.tracking)
        XCTAssertEqual(press(&state, step: 2), 0)
        XCTAssertTrue(state.lifted)
        XCTAssertEqual(state.settle(at: 10), LoomStepSliderSettle(from: 0, to: 2, begin: 10))
        XCTAssertTrue(state.drag(toX: geometry.center(1) + 31, in: geometry))
        XCTAssertEqual(state.dragPosition, 1.25)
        XCTAssertNil(state.settle(at: 10))
        XCTAssertEqual(state.release(reduceMotion: false, time: 11), .init(from: 1.25, index: 1, changes: true))
        XCTAssertEqual(state.settle(at: 11.3), LoomStepSliderSettle(from: 1.25, to: 1, begin: 11))
        XCTAssertNil(state.settle(at: 11.4))
        XCTAssertFalse(state.tracking)
        XCTAssertEqual(state.target, 1)
        XCTAssertFalse(state.drag(toX: 0, in: geometry))
    }

    func testAPressDuringASettleStartsFromTheVisiblePlace() throws {
        var state = shown()
        _ = press(&state, step: 3)
        let from = try XCTUnwrap(press(&state, step: 1, time: 10.1))
        XCTAssertGreaterThan(from, 0.1)
        XCTAssertLessThan(from, 2.9)
        XCTAssertEqual(state.settle(at: 10.1), LoomStepSliderSettle(from: from, to: 1, begin: 10.1))
    }

    func testReducedMotionNeitherLiftsNorSettles() {
        var state = shown()
        XCTAssertEqual(press(&state, step: 3, reduceMotion: true), 0)
        XCTAssertFalse(state.lifted)
        XCTAssertNil(state.settle(at: 10))
        XCTAssertEqual(state.position(at: 10), 3)
        XCTAssertEqual(state.release(reduceMotion: true, time: 10)?.changes, true)
        XCTAssertNil(state.settle(at: 10))
    }

    func testLensUpdatesWhileLiftedOrInstalledAndSkipsIdleChecks() {
        var state = shown()
        var checks = 0
        func enabled() -> Bool { checks += 1; return true }
        XCTAssertEqual(state.lens(installed: false, reduceMotion: false, enabled: enabled()), .unchanged)
        XCTAssertEqual(checks, 0)
        _ = press(&state, step: 2)
        XCTAssertEqual(state.lens(installed: false, reduceMotion: false, enabled: enabled()), .update)
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(state.lens(installed: true, reduceMotion: false, enabled: false), .remove)
        _ = state.release(reduceMotion: false, time: 10.1)
        XCTAssertEqual(state.lens(installed: true, reduceMotion: false, enabled: true), .update)
    }

    func testReducingMotionOnReleaseRemovesTheLensWithoutLosingTheSelection() {
        var state = shown()
        _ = press(&state, step: 2)
        XCTAssertTrue(state.lifted)
        XCTAssertNotNil(state.settle(at: 10))
        let release = state.release(reduceMotion: true, time: 10.1)
        XCTAssertEqual(release?.index, 2)
        XCTAssertEqual(release?.changes, true)
        XCTAssertNil(state.settle(at: 10.1))
        XCTAssertEqual(state.lens(installed: true, reduceMotion: true, enabled: true), .remove)
    }

    func testAChosenStepHoldsUntilTheHostAnswersOrTheHoldEnds() {
        let end = 10 + LoomStepSliderMotion.applyDelay + LoomStepSliderMotion.commitHold
        var state = shown()
        func choose() {
            _ = press(&state, step: 2)
            _ = state.release(reduceMotion: true, time: 10)
        }
        choose()
        XCTAssertFalse(state.show(0, count: 4, changed: false, at: end))
        XCTAssertEqual(state.current, 2)
        XCTAssertTrue(state.show(0, count: 4, changed: false, at: end + 0.01))
        XCTAssertEqual(state.current, 0)
        choose()
        XCTAssertFalse(state.show(2, count: 4, changed: false, at: 10.5))
        XCTAssertTrue(state.show(1, count: 4, changed: false, at: 10.6))
        XCTAssertEqual(state.current, 1)
        choose()
        XCTAssertTrue(state.show(1, count: 2, changed: true, at: 10.1))
        XCTAssertEqual(state.current, 1)
        choose()
        state.dropCommit()
        XCTAssertTrue(state.show(0, count: 4, changed: false, at: 10.1))
        XCTAssertEqual(state.current, 0)
    }

    func testReleasingOnTheHostStepChangesNothing() {
        var state = shown(1)
        _ = press(&state, step: 1)
        XCTAssertEqual(state.release(reduceMotion: false, time: 10)?.changes, false)
        XCTAssertTrue(state.show(3, count: 4, changed: false, at: 10))
        XCTAssertEqual(state.current, 3)
    }

    func testGoingBackToTheHostStepIsAChangeWhileAnotherStepIsReported() {
        var state = shown()
        func pick(_ step: Int, at time: TimeInterval) -> Bool? {
            _ = press(&state, step: step, time: time)
            return state.release(reduceMotion: false, time: time)?.changes
        }
        XCTAssertEqual(pick(3, at: 10), true)
        XCTAssertEqual(pick(0, at: 10.1), false)
        XCTAssertEqual(pick(3, at: 10.2), true)
        state.report(3)
        XCTAssertFalse(state.show(0, count: 4, changed: false, at: 10.7))
        XCTAssertEqual(pick(0, at: 10.8), true)
        state.report(0)
        XCTAssertFalse(state.show(0, count: 4, changed: false, at: 11.3))
        XCTAssertEqual(pick(0, at: 11.4), false)
        XCTAssertEqual(pick(3, at: 11.5), true)
        state.report(3)
        XCTAssertTrue(state.show(3, count: 4, changed: true, at: 11.6))
        XCTAssertEqual(pick(3, at: 11.7), false)
    }

    func testARefusedStepIsForgottenWhenTheHoldEnds() {
        var state = shown()
        _ = press(&state, step: 3)
        _ = state.release(reduceMotion: false, time: 10)
        state.report(3)
        XCTAssertTrue(state.show(0, count: 4, changed: false, at: 60))
        _ = press(&state, step: 0, time: 61)
        XCTAssertEqual(state.release(reduceMotion: false, time: 61)?.changes, false)
    }

    func testCancellingAPressReturnsToTheHostStep() {
        var state = shown(1)
        XCTAssertFalse(state.cancelPress())
        _ = press(&state, step: 3)
        XCTAssertTrue(state.cancelPress())
        XCTAssertEqual(state.current, 1)
        XCTAssertEqual(state.position(at: 10), 1)
        XCTAssertNil(state.release(reduceMotion: false, time: 10))
    }

    func testAReleaseWithoutStepsEndsThePress() {
        var state = shown(1)
        _ = press(&state, step: 3)
        XCTAssertTrue(state.show(1, count: 0, changed: true, at: 10))
        XCTAssertNil(state.release(reduceMotion: false, time: 11))
        XCTAssertFalse(state.tracking)
        XCTAssertTrue(state.show(1, count: 4, changed: true, at: 12))
        XCTAssertEqual(state.position(at: 12), 1)
    }

    func testStepsStopAtBothEnds() {
        var state = shown(2)
        XCTAssertEqual(state.step(5), 3)
        XCTAssertNil(state.step(1))
        XCTAssertEqual(state.step(-9), 0)
        XCTAssertNil(state.step(-1))
        var empty = shown(count: 0)
        XCTAssertNil(empty.step(1))
    }
}
