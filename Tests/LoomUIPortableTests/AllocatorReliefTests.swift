@testable import LoomUI
import XCTest

final class AllocatorReliefTests: XCTestCase {
    private final class Bench {
        var time = 100.0
        var released: [Double] = []
        private var work: [(due: Double, run: () -> Void)] = []
        lazy var relief = LoomAllocatorRelief(
            now: { [unowned self] in time },
            schedule: { [unowned self] in work.append((time + $0, $1)) },
            release: { [unowned self] in released.append(time) }
        )

        func run(until end: Double) {
            while let next = work.indices.filter({ work[$0].due <= end }).min(by: { work[$0].due < work[$1].due }) {
                let item = work.remove(at: next)
                time = item.due
                item.run()
            }
            time = end
        }
    }

    func testAnEarlierRequestRunsFirstAndAMuchLaterOneStillRuns() {
        let bench = Bench()
        bench.relief.request(after: 2)
        bench.relief.request(after: 1)
        bench.run(until: 110)
        XCTAssertEqual(bench.released, [101, 102])
    }

    func testScreensThatCloseTogetherReleaseOnce() {
        let bench = Bench()
        for step in 0 ..< 5 {
            bench.run(until: 100 + Double(step) * 0.01)
            bench.relief.request(after: 1)
        }
        bench.run(until: 110)
        XCTAssertEqual(bench.released, [101])
    }

    func testAChatThatAsksBeforeItsViewIsGoneReleasesOnce() {
        let bench = Bench()
        bench.relief.request(after: 2)
        bench.run(until: 100.4)
        bench.relief.request(after: 1)
        bench.run(until: 110)
        XCTAssertEqual(bench.released, [101.4])
    }

    func testAScreenThatClosesRightBeforeAReleaseGetsItsOwn() {
        let bench = Bench()
        bench.relief.request(after: 1)
        bench.run(until: 100.9)
        bench.relief.request(after: 1)
        bench.run(until: 110)
        XCTAssertEqual(bench.released.count, 2)
        XCTAssertEqual(bench.released.last ?? 0, 101.9, accuracy: 0.001)
    }

    func testScreensThatKeepClosingReleaseOnceASecond() {
        let bench = Bench()
        for step in 0 ..< 20 {
            bench.run(until: 100 + Double(step) * 0.5)
            bench.relief.request(after: 1)
        }
        bench.run(until: 120)
        XCTAssertEqual(bench.released, (101 ... 110).map(Double.init))
    }

    func testOnlyALargeScreenOnCoreAnimationAsksForIt() {
        XCTAssertTrue(LoomAllocatorRelief.paysOff(closedLayers: 100, drawsWithGPUI: false))
        XCTAssertFalse(LoomAllocatorRelief.paysOff(closedLayers: 99, drawsWithGPUI: false))
        XCTAssertFalse(LoomAllocatorRelief.paysOff(closedLayers: 5_000, drawsWithGPUI: true))
    }
}
