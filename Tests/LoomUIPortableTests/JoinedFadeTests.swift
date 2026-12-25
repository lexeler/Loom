@testable import LoomCore
import LoomCoreAnimation
@testable import LoomUI
import XCTest

final class JoinedFadeTests: XCTestCase {
    private func tracks(_ name: String) throws -> [LoomEntranceTrack] {
        LoomEntranceTrack.tracks(LoomTransition(name).enter, duration: 0.25, curve: nil, animation: 0.25, outside: 0)
    }

    func testOneFadeStandsForTheCellAndTheTextInside() throws {
        let pop = try tracks("pop")
        XCTAssertNil(LoomJoinedFade(pop[0], textFade: 0.25), "the spring stays")
        let fade = try XCTUnwrap(LoomJoinedFade(pop[1], textFade: 0.25))
        XCTAssertEqual(fade.seconds, 0.25)
        XCTAssertEqual(fade.values.count, 31)
        XCTAssertEqual(fade.values.first, 0)
        XCTAssertEqual(try XCTUnwrap(fade.values.last), 1, accuracy: 1e-9)
        let text = LoomCurve(kind: .timing("easeOut"), duration: 0.25, delay: 0)
        for (step, value) in fade.values.enumerated() {
            let time = 0.25 * Double(step) / 30
            XCTAssertEqual(Double(value), min(1, time / 0.2) * text.progress(at: time), accuracy: 1e-9, "\(time)")
        }
        XCTAssertEqual(fade.values, fade.values.sorted())
    }

    func testOnlyAPlainFadeIsJoined() throws {
        for track in try tracks("pop") { XCTAssertNil(LoomJoinedFade(track, textFade: 0)) }
        for side in ["grow", "bounce", "softGrow", "fade/0.4/spring"] {
            for track in try tracks(side) { XCTAssertNil(LoomJoinedFade(track, textFade: 0.25), side) }
        }
    }

    func testEntrancesShareOnlyMatchingTracksTextFadesAndTimings() throws {
        let pop = try tracks("pop")
        var samples = 0
        var made = 0
        var cache = LoomSharedEntrances<Int, Int>(
            make: { _, _ in
                made += 1
                return -made
            },
            sampled: { fade in
                samples += 1
                return fade.values.count
            })
        func entrance(_ track: LoomEntranceTrack, _ text: Double, _ timing: Int) -> Int {
            cache.animation(for: track, textFade: text, timing: timing)
        }
        XCTAssertEqual(entrance(pop[1], 0.25, 1), 31)
        XCTAssertEqual(entrance(pop[1], 0.25, 1), 31)
        XCTAssertEqual(entrance(pop[1], 0.25, 2), 31)
        XCTAssertEqual(entrance(pop[1], 0.251, 1), 32)
        XCTAssertEqual(entrance(pop[1], 0.1, 1), 25)
        XCTAssertEqual(entrance(pop[0], 0.25, 1), -1)
        XCTAssertEqual(entrance(pop[1], 0, 1), -2)
        XCTAssertEqual(entrance(pop[1], 0.25, 1), 31)
        XCTAssertEqual(samples, 4)
    }

    func testNinthEntranceEvictsTheOldestEvenAfterAHit() throws {
        let track = try tracks("grow")[0]
        var made = 0
        var cache = LoomSharedEntrances<Int, Int>(
            make: { _, _ in
                made += 1
                return made
            },
            sampled: { _ in 0 })
        func entrance(_ timing: Int) -> Int {
            cache.animation(for: track, textFade: 0, timing: timing)
        }
        XCTAssertEqual((1...8).map(entrance), Array(1...8))
        XCTAssertEqual(entrance(1), 1)
        XCTAssertEqual(entrance(9), 9)
        XCTAssertEqual(entrance(2), 2)
        XCTAssertEqual(entrance(1), 10)
        XCTAssertEqual(entrance(2), 11)
    }

    func testJoinedFadeIncludesBothEndsEvenBelowOneSampleInterval() throws {
        var track = LoomEntranceTrack(
            property: .opacity, from: 0, to: 1, motion: .timed(0.001, .plain))
        let fade = try XCTUnwrap(LoomJoinedFade(track, textFade: 0.002))
        XCTAssertEqual(fade.seconds, 0.002)
        XCTAssertEqual(fade.values, [0, 1])
        track.holds = true
        XCTAssertNil(LoomJoinedFade(track, textFade: 0.002))
        track.holds = false
        track.to = 0.5
        XCTAssertNil(LoomJoinedFade(track, textFade: 0.002))
        let instant = LoomEntranceTrack(property: .opacity, from: 0, motion: .timed(0, .plain))
        XCTAssertNil(LoomJoinedFade(instant, textFade: 0.002))
    }
}
