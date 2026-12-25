import LoomCore
import XCTest
@testable import LoomUI

final class KeyframePlaybackTests: XCTestCase {
    private func playback(scrubbed: Bool = false, now: Double = 100, _ change: (inout LoomKeyframes) -> Void = { _ in }) throws -> LoomKeyframePlayback {
        var frames = try XCTUnwrap(LoomKeyframes.parse(["opacity": [0, 1], "duration": 2]))
        change(&frames)
        return LoomKeyframePlayback(frames, maximumDuration: 10, maximumRepeats: 5, scrubbed: scrubbed, now: now)
    }

    func testATrackStartsAtOnceOrAfterItsDelay() throws {
        let plain = try playback()
        XCTAssertEqual(plain.begin, .atOnce)
        XCTAssertEqual([plain.duration, plain.timeOffset], [2, 0])
        XCTAssertFalse(plain.autoreverses || plain.staysInstalled)
        XCTAssertEqual(try playback { $0.delay = 0.5 }.begin, .afterCommit(delay: 0.5))
        XCTAssertEqual(try playback { $0.offset = 0.7 }.timeOffset, 0.7)
    }

    func testAKnownStartFillsTheTimeBeforeIt() throws {
        let track = try playback { ($0.since, $0.delay, $0.offset, $0.globalPhase) = (42, 0.5, 0.25, true) }
        XCTAssertEqual(track.begin, .hostTime(42, delay: 0.5, fillsBefore: true))
        XCTAssertEqual(track.timeOffset, 0.25)
    }

    func testAGlobalPhaseDependsOnlyOnTheHostTime() throws {
        let track = try playback(now: 101) { ($0.globalPhase, $0.delay, $0.offset) = (true, 0.5, 0.25) }
        XCTAssertEqual(track.begin, .hostTime(101.5, delay: 0, fillsBefore: false))
        XCTAssertEqual(track.timeOffset, 1.75, accuracy: 1e-12)
        XCTAssertEqual(try playback(now: 103) { ($0.globalPhase, $0.autoreverse) = (true, true) }.timeOffset, 3, accuracy: 1e-12)
        XCTAssertEqual(try playback(now: 107) { $0.globalPhase = true }.timeOffset, try playback(now: 101) { $0.globalPhase = true }.timeOffset, accuracy: 1e-12)
    }

    func testAScrubbedTrackIsHeldAndNeverRuns() throws {
        let track = try playback(scrubbed: true) { ($0.repeatCount, $0.autoreverse, $0.delay, $0.offset, $0.since) = (.infinity, true, 3, 1, 42) }
        XCTAssertEqual(track.begin, .held(at: 1e-6))
        XCTAssertEqual(track.repeatCount, 0)
        XCTAssertEqual(track.timeOffset, 0)
        XCTAssertFalse(track.autoreverses)
        XCTAssertTrue(track.staysInstalled)
    }

    func testAClockRunsAsThePlaybackSays() throws {
        func clock(_ change: @escaping (inout LoomKeyframes) -> Void = { _ in }) throws -> LoomKeyframeClock {
            var frames = try XCTUnwrap(LoomKeyframes.parse(["opacity": [0, 1], "duration": 2]))
            change(&frames)
            return LoomKeyframePlayback(frames, maximumDuration: 10, maximumRepeats: 5, scrubbed: false, now: 101).clock(of: frames, from: 101)
        }
        XCTAssertEqual(try clock().progress(at: 102), 0.5)
        XCTAssertEqual(try clock().end, 103)
        XCTAssertEqual(try clock { $0.delay = 0.5 }.end, 103.5)
        XCTAssertEqual(try clock { ($0.since, $0.offset) = (100, 0.5) }.progress(at: 101), 0.75)
        XCTAssertEqual(try clock { ($0.duration, $0.repeatCount) = (60, .infinity) }.end, 151)
        XCTAssertEqual(try clock { $0.globalPhase = true }.progress(at: 101), 0.5)
        XCTAssertEqual(try clock { $0.autoreverse = true }.end, 105)
    }

    func testLimitsApplyToDurationDelayAndRepeats() throws {
        let track = try playback { ($0.duration, $0.delay, $0.repeatCount) = (60, 30, .infinity) }
        XCTAssertEqual(track.duration, 10)
        XCTAssertEqual(track.begin, .afterCommit(delay: 10))
        XCTAssertEqual(track.repeatCount, 5)
        XCTAssertFalse(track.staysInstalled)
        var frames = try XCTUnwrap(LoomKeyframes.parse(["opacity": [0, 1]]))
        frames.repeatCount = .infinity
        XCTAssertTrue(LoomKeyframePlayback(frames, maximumDuration: 10, maximumRepeats: .infinity, scrubbed: false, now: 0).staysInstalled)
    }
}
