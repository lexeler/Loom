@testable import LoomCore
import XCTest

final class KeyframeSamplerTests: XCTestCase {
    private let overshoot = LoomTiming.bezier(0.34, 1.56, 0.64, 1)
    private let moments = [0.1, 0.25, 0.5, 0.75, 0.9]

    private func keyframes(times: [Double]? = nil, duration: Double = 1, repeatCount: Float = 0, autoreverse: Bool = false, timing: LoomTiming = .named("linear"), curves: [LoomTiming]? = nil) -> LoomKeyframes {
        LoomKeyframes(values: [:], times: times, duration: duration, repeatCount: repeatCount, autoreverse: autoreverse, delay: 0, timing: timing, curves: curves)
    }

    private func assertEqual(_ values: [Double?], _ expected: [Double?], _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(values.count, expected.count, message, line: line)
        for (value, wanted) in zip(values, expected) {
            guard let value, let wanted else {
                XCTAssertEqual(value, wanted, message, line: line)
                continue
            }
            XCTAssertEqual(value, wanted, accuracy: 1e-9, message, line: line)
        }
    }

    func testEveryCurveEasesBetweenTwoKeys() {
        let expected: [(LoomTiming, [Double])] = [
            (.named("linear"), [12, 15, 20, 25, 28]),
            (.bezier(0, 0, 1, 1), [12, 15, 20, 25, 28]),
            (.named("easeIn"), [10.340532209827522, 11.869293080315266, 16.30713637527697, 22.437237492979044, 26.788556973310506]),
            (.named("easeOut"), [13.211443158646714, 17.562762755841952, 23.692863906146172, 28.130707069545572, 29.659467828345804]),
            (.named("easeInOut"), [10.39444909571912, 12.583238775223798, 20.00000038537486, 27.41676155512912, 29.60555095928582]),
            (.named("default"), [11.895926124080555, 18.170211839874717, 26.048067757342395, 29.20917956822239, 29.886329549875985]),
            (overshoot, [18.078660529604484, 26.32578351138027, 31.748013006829762, 31.1929370119936, 30.25231154039033])
        ]
        for (timing, values) in expected {
            let track = LoomKeyframeTrack([10, 30], in: keyframes(timing: timing))
            assertEqual(moments.map { track.value(at: $0) }, values, "\(timing)")
            assertEqual([-1, 0, 1, 2].map { track.value(at: $0) }, [10, 10, 30, 30], "\(timing)")
        }
    }

    func testTracksShareTimesAndSegmentCurvesUnlessTheyHaveTheirOwn() {
        var k = keyframes(times: [0, 0.3, 0.6, 1], curves: [.named("easeIn"), overshoot])
        k.trackCurves["opacity"] = .named("easeOut")
        let opacity = LoomKeyframeTrack([0, 1, 0.4, 1], in: k, named: "opacity")
        let x = LoomKeyframeTrack([0, 12, -6, 3], in: k, named: "x")
        let y = LoomKeyframeTrack([5, 25, 15], in: k, named: "y")
        let twice = LoomKeyframeTrack([0, 24, -12, 6], alongside: x)
        let eased = [1.87396710676023, 8.875916089144987, -7.528870444308538, 3.0565577117085123, 3.5368216553971195]
        assertEqual(moments.map { opacity.value(at: $0) }, [0.4883490105712881, 0.9555017310286962, 0.49369834910549915, 0.7243208291628715, 0.9439212120863671])
        assertEqual(moments.map { x.value(at: $0) }, eased)
        assertEqual(moments.map { y.value(at: $0) }, [6.245640051828358, 11.307136375276968, 25, 14.125993496585119, 14.575256265292554])
        assertEqual(moments.map { twice.value(at: $0) }, eased.map { $0 * 2 })
    }

    func testATrackRestsUntilItsValueChanges() {
        func rests(_ values: [Double], _ times: [Double]? = nil, at moments: [Double]) -> [Double?] {
            moments.map(LoomKeyframeTrack(values, in: keyframes(times: times)).rest)
        }
        XCTAssertEqual(rests([0, 40, 40], [0, 0.35, 1], at: [0, 0.2, 0.35, 0.9, 1]), [nil, nil, 1, 1, 1])
        XCTAssertEqual(rests([5, 5, 5, 9, 9], [0.1, 0.2, 0.5, 0.6, 0.8], at: [0, 0.1, 0.3, 0.5, 0.55, 0.7]), [0.5, 0.5, 0.5, nil, nil, 1])
        XCTAssertEqual(rests([0, 0, 1, 1], [0, 0.5, 0.5, 1], at: [0.2, 0.5]), [0.5, 1])
        XCTAssertEqual(rests([3, 3, 3], at: [0, 0.5, 1]), [1, 1, 1])
        XCTAssertEqual(rests([3], at: [0, 0.5]), [1, 1])
        XCTAssertEqual(rests([], at: [0.5]), [nil])
        XCTAssertEqual(rests([.nan, .nan], at: [0.5]), [nil])
    }

    func testAClockWaitsForAMomentOfTheCycle() {
        func wait(_ repeatCount: Float, autoreverse: Bool = false, for progress: Double, at now: Double) -> Double? {
            LoomKeyframeClock(keyframes(duration: 2, repeatCount: repeatCount, autoreverse: autoreverse), start: 10).wait(for: progress, at: now)
        }
        XCTAssertEqual(wait(.infinity, for: 1, at: 11), 1)
        XCTAssertEqual(wait(.infinity, for: 1, at: 13.5), 0.5)
        XCTAssertEqual(wait(.infinity, for: 0.75, at: 12.5), 1)
        XCTAssertEqual(wait(0, for: 0.5, at: 9), 2)
        XCTAssertEqual(wait(2, for: 1, at: 13), 1)
        XCTAssertNil(wait(.infinity, autoreverse: true, for: 1, at: 11))
    }

    func testKeysAtTheSameTimeJumpToTheLastOfThem() {
        let start = LoomKeyframeTrack([1, 2, 3, 4], in: keyframes(times: [0, 0, 0, 1]))
        assertEqual([0, 0.5].map { start.value(at: $0) }, [3, 3.5])
        let middle = LoomKeyframeTrack([0, 1, 5, 6], in: keyframes(times: [0, 0.5, 0.5, 1]))
        assertEqual([0.25, 0.5, 0.75].map { middle.value(at: $0) }, [0.5, 5, 5.5])
    }

    func testClockRepeatsReversesAndEnds() {
        let expected: [(Float, Bool, [Double?])] = [
            (0, false, [0, 0.125, 0.75, nil, nil, nil]),
            (2, false, [0, 0.125, 0.75, 0.375, nil, nil]),
            (2, true, [0, 0.125, 0.75, 0.625, 0.625, nil]),
            (.infinity, true, [0, 0.125, 0.75, 0.625, 0.625, 0.5])
        ]
        for (repeatCount, autoreverse, progress) in expected {
            var k = keyframes(duration: 0.8, repeatCount: repeatCount, autoreverse: autoreverse)
            k.offset = 0.1
            let clock = LoomKeyframeClock(k, start: 10)
            assertEqual([9.5, 10, 10.5, 11, 12, 13.5].map { clock.progress(at: $0) }, progress, "\(repeatCount) \(autoreverse)")
        }
    }

    func testWarpPlaysAPartOfTheTrackOnItsOwnCurve() {
        let track = LoomKeyframeTrack([0, 12, -6, 3], in: keyframes(times: [0, 0.3, 0.6, 1], curves: [.named("easeIn"), overshoot]))
        let expected: [(LoomTiming, [Double])] = [
            (.named("linear"), [0, -7.2677435668792505, -3.6134602861594174, 3.8512096393351616]),
            (.named("easeOut"), [0, -7.016440057461345, 1.6724006989166575, 3.8273044412386685]),
            (.bezier(0.333333, 0, 0.666667, 1), [0, -3.9938881511274715, -4.332206863889003, 3.834904491177152]),
            (.bezier(0.2, 0.1, 0.3, 0.9), [0, -6.716397747949792, 2.0662790169497303, 3.805692972733876])
        ]
        for (curve, values) in expected {
            let timeline = LoomKeyframeTimeline(since: 1, from: 0.5, to: 2, duration: 0.2, curve: curve)
            let shown = [0.9, 1.05, 1.1, 1.15].map { LoomKeyframeWarp(timeline, since: 1, duration: 2, at: $0).map(track.value) }
            assertEqual(shown, values, "\(curve)")
            XCTAssertNil(LoomKeyframeWarp(timeline, since: 1, duration: 2, at: 1.25))
        }
    }
}
