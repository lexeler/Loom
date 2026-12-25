import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class ScreenFramesTests: XCTestCase {
    private func idleFrames() -> LoomScreenFrames {
        let frames = LoomScreenFrames()
        frames.isForeground = false
        return frames
    }

    @MainActor func testEachLinkKeepsItsOwnCadenceAndReportsItsNominalDuration() {
        let frames = idleFrames()
        var slow: [Double] = []
        var fast: [Double] = []
        let thirty = frames.link(maxFps: 30) { slow.append($0) }
        let screen = frames.link(maxFps: 0) { fast.append($0) }
        for frame in 1...120 {
            frames.deliver(now: Double(frame) / 120, period: 1.0 / 120)
        }
        XCTAssertEqual(slow.count, 30)
        XCTAssertEqual(fast.count, 120)
        XCTAssertTrue(slow.allSatisfy { abs($0 - 1.0 / 30) < 1e-12 })
        XCTAssertTrue(fast.allSatisfy { abs($0 - 1.0 / 120) < 1e-12 })
        withExtendedLifetime((thirty, screen)) {}
    }

    @MainActor func testALimitedLinkReportsItsNominalDurationAtARateItDoesNotDivide() {
        let frames = idleFrames()
        var steps: [Double] = []
        let link = frames.link(maxFps: 60) { steps.append($0) }
        for frame in 1...144 { frames.deliver(timestamp: Double(frame - 1) / 144, target: Double(frame) / 144, refresh: 1.0 / 144) }
        XCTAssertEqual(steps, Array(repeating: 1.0 / 60, count: 48))
        withExtendedLifetime(link) {}
    }

    @MainActor func testPausedInvalidatedAndReleasedLinksStopTicking() {
        let frames = idleFrames()
        var ticks = [0, 0, 0]
        let paused = frames.link(maxFps: 0, paused: true) { _ in ticks[0] += 1 }
        let invalidated = frames.link(maxFps: 0) { _ in ticks[1] += 1 }
        var released: LoomFrameLink? = frames.link(maxFps: 0) { _ in ticks[2] += 1 }
        frames.deliver(now: 1, period: 1.0 / 60)
        invalidated.invalidate()
        released = nil
        frames.deliver(now: 2, period: 1.0 / 60)
        paused.isPaused = false
        frames.deliver(now: 3, period: 1.0 / 60)
        XCTAssertEqual(ticks, [1, 1, 1])
        XCTAssertNil(released)
    }

    @MainActor func testALinkStartedInsideATickWaitsForTheNextFrame() {
        let frames = idleFrames()
        var inner: LoomFrameLink?
        var innerTicks = 0
        let outer = frames.link(maxFps: 0) { _ in
            if inner == nil { inner = frames.link(maxFps: 0) { _ in innerTicks += 1 } }
        }
        frames.deliver(now: 1, period: 1.0 / 60)
        XCTAssertEqual(innerTicks, 0)
        frames.deliver(now: 2, period: 1.0 / 60)
        XCTAssertEqual(innerTicks, 1)
        withExtendedLifetime(outer) {}
    }

    @MainActor func testTweenFollowsItsCurveAndCompletesOnce() {
        let frames = idleFrames()
        var time = 0.0
        var values: [CGFloat] = []
        var completions = 0
        let tween = LoomTween(duration: 0.25, from: 10, to: 20, curve: .timing("easeInOut"), frames: frames, now: { time }, update: { values.append($0) }, completion: { completions += 1 })
        XCTAssertEqual(values, [10])
        for frame in 1...40 {
            time = Double(frame) / 120
            frames.deliver(now: time, period: 1.0 / 120)
        }
        XCTAssertEqual(completions, 1)
        XCTAssertFalse(tween.isRunning)
        XCTAssertEqual(values.last, 20)
        XCTAssertEqual(values, values.sorted())
        XCTAssertEqual(values.count, 31)
        let midpoint = values[15]
        XCTAssertEqual(Double(midpoint), 10 + 10 * LoomCurve.bezier(0.42, 0, 0.58, 1, 0.5), accuracy: 1e-6)
    }

    @MainActor func testInvalidatedTweenNeverCompletes() {
        let frames = idleFrames()
        var time = 0.0
        var completions = 0
        let tween = LoomTween(duration: 0.1, from: 0, to: 1, frames: frames, now: { time }, update: { _ in }, completion: { completions += 1 })
        time = 0.05
        frames.deliver(now: time, period: 1.0 / 60)
        tween.invalidate()
        time = 1
        frames.deliver(now: time, period: 1.0 / 60)
        XCTAssertEqual(completions, 0)
    }

    @MainActor func testSharedFramesRunOnTheMainRunLoopAndStopWhenIdle() {
        let frames = LoomScreenFrames.shared
        var ticks = 0
        let link = frames.link(maxFps: 0) { _ in ticks += 1 }
        XCTAssertTrue(frames.isRunning)
        let done = expectation(description: "frames")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertGreaterThan(ticks, 20)
        link.invalidate()
        XCTAssertFalse(frames.isRunning)
        frames.isForeground = false
        let background = frames.link(maxFps: 0) { _ in }
        XCTAssertFalse(frames.isRunning)
        frames.isForeground = true
        XCTAssertTrue(frames.isRunning)
        background.invalidate()
        XCTAssertFalse(frames.isRunning)
    }
    func testTheLinkRunsAtTheSlowestScreenDivisorThatKeepsEveryCadence() {
        XCTAssertEqual(LoomScreenFrames.rate(for: [1.0 / 25], screenRate: 120), 24)
        XCTAssertEqual(LoomScreenFrames.rate(for: [1.0 / 25], screenRate: 60), 20)
        XCTAssertEqual(LoomScreenFrames.rate(for: [1.0 / 30], screenRate: 120), 30)
        XCTAssertEqual(LoomScreenFrames.rate(for: [1.0 / 60, 1.0 / 30], screenRate: 120), 60)
        XCTAssertEqual(LoomScreenFrames.rate(for: [1.0 / 25, 1.0 / 60], screenRate: 120), 120)
        XCTAssertEqual(LoomScreenFrames.rate(for: [0, 1.0 / 30], screenRate: 120), 120)
        XCTAssertEqual(LoomScreenFrames.rate(for: [1.0 / 120], screenRate: 60), 60)
        for intervals in [[1.0 / 25], [1.0 / 25, 1.0 / 30, 1.0 / 60], [1.0 / 30, 1.0 / 60]] {
            for screen in [60.0, 120.0] {
                let rate = LoomScreenFrames.rate(for: intervals, screenRate: screen)
                for interval in intervals {
                    XCTAssertGreaterThanOrEqual(LoomScreenFrames.ticks(every: interval, at: rate), LoomScreenFrames.ticks(every: interval, at: screen))
                }
            }
        }
    }
}
