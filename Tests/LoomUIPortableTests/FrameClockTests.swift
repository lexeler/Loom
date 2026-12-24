import Foundation
import LoomCore
import LoomCoreAnimation
import XCTest
@testable import LoomUI

private final class StubWindow: LoomHostWindow {
    var frame = CGRect.zero
    var windowNumber = 1
    var backingScaleFactor: CGFloat = 1
    var isKeyWindow = false
    var focusTarget: LoomFocusTarget?
    func convertPoint(toScreen point: CGPoint) -> CGPoint { point }
    func convertPoint(fromScreen point: CGPoint) -> CGPoint { point }
    func makeKeyAndOrderFront(_ sender: Any?) {}
}

private final class StubLink: LoomDisplayLink {
    let step: (LoomFrameTick) -> Void
    var rates: [LoomFrameRatePreference?] = []
    var isValid = true

    init(_ step: @escaping (LoomFrameTick) -> Void) { self.step = step }

    func setRate(_ rate: LoomFrameRatePreference?) { rates.append(rate) }
    func invalidate() { isValid = false }
}

private final class StubHost: LoomFrameHost, LoomFramePlayback {
    let window = StubWindow()
    var visible = true
    var playbackActive = true
    var screenRate: Int? = 120
    var links: [StubLink] = []
    var changed: (() -> Void)?

    var frameWindow: LoomHostWindow? { window }
    var frameScreenRate: Int? { screenRate }
    func showsFrames(ignoringOcclusion: Bool) -> Bool { visible || ignoringOcclusion }

    func makeDisplayLink(_ step: @escaping (LoomFrameTick) -> Void) -> LoomDisplayLink? {
        let link = StubLink(step)
        links.append(link)
        return link
    }

    func observeFrameWindow(_ window: LoomHostWindow, _ changed: @escaping () -> Void) -> () -> Void {
        self.changed = changed
        return { [weak self] in self?.changed = nil }
    }
}

private final class StubLayer: LoomAnimatedLayer {
    var frame = CGRect.zero
    var bounds = CGRect.zero
    var isHidden = false
    var paused = false
    var tracks: [LoomAnimationTimingTrack] = []

    func removeFromSuperlayer() {}
    func pauseAnimations() { paused = true }
    func resumeAnimations() { paused = false }
    func resetAnimations() { paused = false }
    func holdAnimations(at time: Double) { paused = true }
    func timingTracks(for keys: [String]) -> [LoomAnimationTimingTrack] { tracks }
}

final class FrameClockTests: XCTestCase {
    private var mode = LoomFramePacing.mode

    override func setUp() {
        super.setUp()
        mode = LoomFramePacing.mode
        LoomFramePacing.mode = .native
        LoomFrameClock.assumeVisible = false
    }

    override func tearDown() {
        LoomFramePacing.mode = mode
        super.tearDown()
    }

    func testRunsOnlyWhileSubscribedAndVisible() throws {
        let host = StubHost()
        let clock = LoomFrameClock(view: host)
        XCTAssertFalse(clock.isRunning)
        let stop = clock.add(maxFps: 0) { _ in }
        XCTAssertTrue(clock.isRunning)
        host.visible = false
        try XCTUnwrap(host.changed)()
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(host.links.map(\.isValid), [false])
        host.visible = true
        try XCTUnwrap(host.changed)()
        XCTAssertTrue(clock.isRunning)
        host.playbackActive = false
        clock.refresh()
        XCTAssertFalse(clock.isRunning)
        host.playbackActive = true
        clock.refresh()
        stop()
        XCTAssertFalse(clock.isRunning)
        XCTAssertNil(host.changed)
    }

    func testDeliversTheLinkTargetAndClampsThePeriod() throws {
        let host = StubHost()
        let clock = LoomFrameClock(view: host)
        var steps: [Double] = []
        let stop = clock.add(maxFps: 0) { steps.append($0) }
        defer { stop() }
        let link = try XCTUnwrap(host.links.first)
        link.step(LoomFrameTick(timestamp: 1, target: 1.01))
        link.step(LoomFrameTick(timestamp: 1.01, target: 1.02))
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0], 0)
        XCTAssertEqual(steps[1], 0.01, accuracy: 1e-9)
        XCTAssertEqual(clock.frameTarget, 1.02)
        XCTAssertEqual(clock.framePeriod, 0.01, accuracy: 1e-9)
        link.step(LoomFrameTick(timestamp: 2, target: 5))
        XCTAssertEqual(clock.framePeriod, 0.1)
    }

    func testAsksTheLinkForTheRateItsSubscribersNeed() throws {
        let host = StubHost()
        let clock = LoomFrameClock(view: host)
        let slow = clock.add(maxFps: 30) { _ in }
        let link = try XCTUnwrap(host.links.first)
        XCTAssertEqual(link.rates.last, LoomFrameRatePreference(minimum: 10, maximum: 30, preferred: 30))
        let full = clock.add(maxFps: 0) { _ in }
        XCTAssertEqual(link.rates.count, 2)
        XCTAssertNil(try XCTUnwrap(link.rates.last))
        full()
        LoomFramePacing.mode = .fixed(60)
        let fast = clock.add(maxFps: 0, fast: true) { _ in }
        XCTAssertEqual(link.rates.last, .steady(60))
        XCTAssertEqual(clock.rateDivisor, 2)
        fast()
        slow()
    }

    func testReleasingTheClockStopsItsLink() throws {
        let host = StubHost()
        var clock: LoomFrameClock? = LoomFrameClock(view: host)
        _ = clock?.add(maxFps: 0) { _ in }
        let link = try XCTUnwrap(host.links.first)
        XCTAssertTrue(link.isValid)
        clock = nil
        XCTAssertFalse(link.isValid)
        XCTAssertNil(host.changed)
    }

    func testLayerAnimationsPauseWhileHidden() throws {
        let host = StubHost(), layer = StubLayer()
        let clock = LoomFrameClock(view: host)
        clock.pauseAnimationsWhenHidden(in: layer)
        XCTAssertFalse(layer.paused)
        host.visible = false
        try XCTUnwrap(host.changed)()
        XCTAssertTrue(layer.paused)
        host.visible = true
        try XCTUnwrap(host.changed)()
        XCTAssertFalse(layer.paused)
        host.visible = false
        clock.refresh()
        clock.pauseAnimationsWhenHidden(in: nil)
        XCTAssertFalse(layer.paused)
    }

    func testFastSubscribersBatchFrameCommits() {
        let host = StubHost()
        let clock = LoomFrameClock(view: host)
        let stop = clock.add(maxFps: 0, fast: true) { _ in }
        XCTAssertTrue(LoomFrameCommit.defers)
        var order: [String] = []
        LoomFrameCommit.deliver { order.append("delivery") }
        XCTAssertEqual(order, [])
        LoomFrameCommit.frame { order.append("step") }
        XCTAssertEqual(order, ["delivery", "step"])
        stop()
        XCTAssertFalse(LoomFrameCommit.defers)
    }

    func testWorkThatWaitsForAFrameRunsWhenItsClockGoesAway() throws {
        let host = StubHost()
        var clock: LoomFrameClock? = LoomFrameClock(view: host)
        var runs = 0
        XCTAssertTrue(LoomFrameCommit.inNextFrame { runs += 1 })
        host.visible = false
        try XCTUnwrap(host.changed)()
        XCTAssertEqual(clock?.isRunning, false)
        XCTAssertEqual(runs, 0)
        clock = nil
        let deadline = Date().addingTimeInterval(2)
        while runs == 0, Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005)) }
        XCTAssertEqual(runs, 1)
        LoomFrameCommit.drainInFrame()
        XCTAssertEqual(runs, 1)
    }

    private func runLoop(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !done(), Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    private func track(speed: Double = 1, startTime: Double?) -> LoomAnimationTimingTrack {
        LoomAnimationTimingTrack(repeatCount: 0, repeatDuration: 0, autoreverses: false, speed: speed, startTime: startTime, duration: 0.05)
    }

    func testWorkWaitsForAnimationsThatBeganLate() {
        let layer = StubLayer()
        var ran = false
        layer.tracks = [track(startTime: nil)]
        LoomFrameCommit.afterAnimations(on: layer, keys: ["fade"]) { ran = true }
        let begin = LoomHostClock.now + 0.2
        layer.tracks = [track(startTime: begin)]
        runLoop { ran }
        XCTAssertTrue(ran)
        XCTAssertGreaterThanOrEqual(LoomHostClock.now, begin + 0.05)
    }

    func testWorkWaitsOnceMoreForAnimationsThatHaveNotBegun() {
        let layer = StubLayer()
        for (speed, wait) in [(0, 0.05), (1, 0.1)] as [(Double, Double)] {
            let start = LoomHostClock.now
            var ran = false
            layer.tracks = [track(speed: speed, startTime: nil)]
            LoomFrameCommit.afterAnimations(on: layer, keys: ["fade"]) { ran = true }
            XCTAssertFalse(ran)
            runLoop { ran }
            XCTAssertTrue(ran)
            XCTAssertGreaterThanOrEqual(LoomHostClock.now, start + wait)
        }
    }

    func testWorkDoesNotWaitForAnimationsThatAreOver() {
        let layer = StubLayer(), start = LoomHostClock.now
        var ran = false
        layer.tracks = [LoomAnimationTimingTrack(repeatCount: 0, repeatDuration: 0, autoreverses: false, speed: 1, startTime: start - 10, duration: 2)]
        LoomFrameCommit.afterAnimations(on: layer, keys: ["fade"]) { ran = true }
        runLoop { ran }
        XCTAssertLessThan(LoomHostClock.now, start + 2)
    }

    func testWorkAfterAnimationsRunsInTheNextFrameWhileFramesRun() {
        let layer = StubLayer()
        var ran = false
        layer.tracks = [track(startTime: LoomHostClock.now)]
        LoomFrameCommit.afterAnimations(on: layer, keys: ["fade"]) { ran = true }
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        runLoop {
            XCTAssertFalse(ran, "the work ran outside a frame")
            LoomFrameCommit.frame(bracket: true) {}
            return ran
        }
        XCTAssertTrue(ran)
    }

    func testWorkForALayerThatIsGoneAsksForNoFrame() {
        let host = StubHost(), clock = LoomFrameClock(view: host)
        var layer: StubLayer? = StubLayer(), due = false
        layer?.tracks = [track(startTime: LoomHostClock.now)]
        layer.map { LoomFrameCommit.afterAnimations(on: $0, keys: ["fade"]) {} }
        layer = nil
        LoomFrameCommit.after(0.1, if: { due = true; return false }) {}
        withExtendedLifetime(clock) { runLoop { due } }
        XCTAssertTrue(due)
        XCTAssertTrue(host.links.isEmpty)
    }

    func testWaitsNeedNoTimerWhileFramesRun() {
        var ran: [String] = []
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        LoomFrameCommit.after(3600) { ran.append("later") }
        LoomFrameCommit.after(0.05) { ran.append("due") }
        LoomFrameCommit.after(0, if: { false }) { ran.append("outdated") }
        Thread.sleep(forTimeInterval: 0.06)
        LoomFrameCommit.frame(bracket: true) {}
        XCTAssertEqual(ran, ["due"])
    }

    func testWaitsGoOnWhenFramesStop() {
        let host = StubHost(), clock = LoomFrameClock(view: host)
        var outdated = false, ran = false
        func wait(if needed: @escaping () -> Bool, until done: () -> Bool) {
            LoomFrameCommit.beginFrames()
            LoomFrameCommit.after(0.3, if: needed) { ran = true }
            LoomFrameCommit.endFrames()
            withExtendedLifetime(clock) { runLoop(until: done) }
        }
        wait(if: { outdated = true; return false }) { outdated }
        XCTAssertTrue(outdated)
        XCTAssertTrue(host.links.isEmpty)
        wait(if: { true }) { ran }
        XCTAssertTrue(ran)
        XCTAssertEqual(host.links.count, 1)
    }

    func testScreenFramesDeliverToEveryDueLink() {
        let frames = LoomScreenFrames()
        frames.isForeground = false
        var fast = 0, slow = 0
        let first = frames.link(maxFps: 0) { _ in fast += 1 }
        let second = frames.link(maxFps: 30) { _ in slow += 1 }
        for index in 0..<4 { frames.deliver(timestamp: 1 + Double(index) / 60, target: 1 + Double(index + 1) / 60, refresh: 1.0 / 60) }
        XCTAssertEqual(fast, 4)
        XCTAssertEqual(slow, 2)
        XCTAssertEqual(frames.vsyncPeriod, 1.0 / 60, accuracy: 1e-6)
        first.invalidate()
        frames.deliver(now: 2, period: 1.0 / 60)
        XCTAssertEqual(fast, 4)
        XCTAssertEqual(slow, 3)
        second.invalidate()
    }

    func testTweenFollowsItsCurveAndCompletesOnce() {
        let frames = LoomScreenFrames()
        frames.isForeground = false
        var time = 0.0, values: [CGFloat] = [], completions = 0
        let tween = LoomTween(duration: 1, from: 10, to: 20, curve: .timing("linear"), frames: frames, now: { time }, update: { values.append($0) }, completion: { completions += 1 })
        for step in [0.5, 1, 1.5] {
            time = step
            frames.deliver(now: 1 + step, period: 0.5)
        }
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(Double(values[1]), 15, accuracy: 0.01)
        XCTAssertEqual(values.last, 20)
        XCTAssertEqual(completions, 1)
        XCTAssertFalse(tween.isRunning)
    }
}
