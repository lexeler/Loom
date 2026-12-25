import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomUI

final class VoiceBlobTests: XCTestCase {
    private var window: NSWindow?

    override func setUpWithError() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty, "Core Animation starts no animation without a display")
    }

    override func tearDown() {
        window?.close()
        window = nil
        super.tearDown()
    }

    private final class CountedCycle: CABasicAnimation {
        static var reads = 0

        override var duration: CFTimeInterval {
            get {
                CountedCycle.reads += 1
                return super.duration
            }
            set { super.duration = newValue }
        }
    }

    private func speaker() throws -> (view: LoomView, wave: VoiceBlobShape) {
        let view = LoomView(document: try LoomCompiler.compile("""
        VoiceBlob(level: 1, max: 1, animated: true, blobs: [[0.5, 1], [0.7, 0.8], [0, 0]]).id("speaker")
        """), frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        self.window = window
        view.updateNow()
        let blob = try XCTUnwrap(view.element(id: "speaker")?.renderObject as? VoiceBlobLayer)
        return (view, try XCTUnwrap(blob.blobs.first { $0.config.isVisible && !$0.config.isCircle }))
    }

    private func begin(of wave: VoiceBlobShape) -> Double {
        wave.shape.animation(forKey: VoiceBlobShape.morphKey)?.beginTime ?? 0
    }

    private func waitForCycle(of wave: VoiceBlobShape, after begin: Double) {
        let deadline = Date().addingTimeInterval(5)
        while self.begin(of: wave) <= begin, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    func testCyclesNeedNoCommitOfTheirOwn() throws {
        let (view, wave) = try speaker()
        var begins: Set<Double> = []
        XCTAssertEqual(FrameCommitTests.commitsBetweenFrames(of: view, frames: 120) { _ in
            wave.hear(1)
            begins.insert(self.begin(of: wave))
            XCTAssertNil(wave.shape.animation(forKey: VoiceBlobShape.morphKey)?.delegate)
        }, 0)
        XCTAssertGreaterThan(begins.count, 3)
    }

    func testAPausedCycleGoesOnWhenItsLayerResumes() throws {
        let (view, wave) = try speaker()
        waitForCycle(of: wave, after: 0)
        let paused = begin(of: wave)
        view.content.pauseAnimations()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(begin(of: wave), paused)
        XCTAssertNotNil(wave.shape.animation(forKey: VoiceBlobShape.morphKey)?.delegate)
        view.content.resumeAnimations()
        waitForCycle(of: wave, after: paused)
        XCTAssertGreaterThan(begin(of: wave), paused)
    }

    func testCyclesCatchUpAfterAStall() throws {
        let (_, wave) = try speaker()
        waitForCycle(of: wave, after: 0)
        Thread.sleep(forTimeInterval: 2)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let track = try XCTUnwrap(wave.shape.timingTracks(for: [VoiceBlobShape.morphKey]).first)
        XCTAssertGreaterThan(try XCTUnwrap(track.startTime) + track.duration + 0.5, CACurrentMediaTime())
    }

    func testABlobRestsOutsideAWindow() throws {
        let (_, wave) = try speaker()
        waitForCycle(of: wave, after: 0)
        window?.contentView = nil
        let path = wave.shape.path
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(wave.shape.path, path)
    }

    func testACycleRestartedAsItEndsPlaysInFull() throws {
        let (_, wave) = try speaker()
        waitForCycle(of: wave, after: 0)
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        for _ in 0 ..< 2 {
            XCTAssertTrue(LoomFrameCommit.inNextFrame {
                wave.stop(CACurrentMediaTime())
                wave.start(CACurrentMediaTime())
            })
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            LoomFrameCommit.frame(bracket: true) {
                XCTAssertEqual(wave.shape.animation(forKey: VoiceBlobShape.morphKey)?.beginTime, 0)
            }
        }
    }

    func testACycleThatBeginsLateIsShownToItsEnd() throws {
        let (_, wave) = try speaker()
        waitForCycle(of: wave, after: 0)
        CATransaction.begin()
        wave.start(CACurrentMediaTime())
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        CATransaction.commit()
        waitForCycle(of: wave, after: 0)
        let late = try XCTUnwrap(wave.shape.timingTracks(for: [VoiceBlobShape.morphKey]).first)
        waitForCycle(of: wave, after: begin(of: wave))
        XCTAssertGreaterThanOrEqual(CACurrentMediaTime(), try XCTUnwrap(late.startTime) + late.duration)
    }

    func testAFastCycleIsNotHeldByTheSlowOneItReplaces() throws {
        let (_, wave) = try speaker()
        waitForCycle(of: wave, after: 0)
        waitForCycle(of: wave, after: begin(of: wave))
        wave.hear(1)
        let restart = CACurrentMediaTime()
        wave.start(restart)
        waitForCycle(of: wave, after: restart)
        waitForCycle(of: wave, after: begin(of: wave))
        XCTAssertLessThan(CACurrentMediaTime() - restart, 0.6)
    }

    func testARestartedCycleIsWaitedForOnce() throws {
        let (view, wave) = try speaker(), clock = LoomFrameClock(view: view)
        view.frameClock = clock
        clock.visibilityOverride = true
        waitForCycle(of: wave, after: 0)
        for _ in 0 ..< 20 {
            wave.stop(CACurrentMediaTime())
            wave.start(CACurrentMediaTime())
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        let cycle = CountedCycle(keyPath: "path")
        cycle.duration = 60
        wave.shape.add(cycle, forKey: VoiceBlobShape.morphKey)
        CATransaction.flush()
        CountedCycle.reads = 0
        let frames = clock.frames
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertLessThan(clock.frames - frames, 3)
        XCTAssertGreaterThan(CountedCycle.reads, 0)
        XCTAssertLessThan(CountedCycle.reads, 20)
    }
}
