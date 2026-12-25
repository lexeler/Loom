#if LOOM_CAPTURE
import CLoomHost
import Foundation
@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class StageTimesTests: XCTestCase {
    override func setUp() {
        StageTimes.current = StageTimes(frames: 2)
        loom_host_on_stage { StageTimes.current.enter(Int($0)) }
    }

    override func tearDown() { StageTimes.current = StageTimes(frames: 0) }

    private func work(_ milliseconds: Int) {
        let began = ContinuousClock.now
        while ContinuousClock.now - began < .milliseconds(milliseconds) {}
    }

    private func value(_ rows: [[Double]], _ frame: Int, _ stage: FrameStage) -> Double { rows[frame][Int(stage.rawValue)] }

    func testAStageInsideAnotherTakesOnlyItsOwnTime() {
        StageTimes.current.start(frame: 0)
        timed(.layout) {
            work(3)
            timed(.painter) { work(6) }
            work(3)
        }
        StageTimes.current.start(frame: 1)
        timed(.shaping) { work(4) }
        StageTimes.current.start(frame: 2)
        timed(.painter) { work(2) }
        let report = StageTimes.report()
        XCTAssertEqual(report.names.count, FrameStage.allCases.count)
        XCTAssertEqual(report.wallMs.count, 2)
        XCTAssertGreaterThanOrEqual(value(report.wallMs, 0, .layout), 6)
        XCTAssertGreaterThanOrEqual(value(report.wallMs, 0, .painter), 6)
        XCTAssertEqual(value(report.wallMs, 0, .shaping), 0)
        XCTAssertGreaterThanOrEqual(value(report.wallMs, 1, .shaping), 4)
        XCTAssertEqual(value(report.wallMs, 1, .painter), 0)
        XCTAssertGreaterThan(value(report.cpuMs, 1, .shaping), 0)
        XCTAssertGreaterThan(report.switchMs, 0)
    }

    func testWaitingTakesNoProcessorTime() {
        StageTimes.current.start(frame: 0)
        timed(.acquire) { Thread.sleep(forTimeInterval: 0.05) }
        StageTimes.current.start(frame: 1)
        let report = StageTimes.report()
        XCTAssertGreaterThanOrEqual(value(report.wallMs, 0, .acquire), 49)
        XCTAssertLessThan(value(report.cpuMs, 0, .acquire), 25)
    }

    func testMeasuringTheCostKeepsTheTimes() {
        StageTimes.current.start(frame: 0)
        timed(.handlers) { work(2) }
        StageTimes.current.start(frame: 1)
        XCTAssertEqual(StageTimes.report().wallMs[0], StageTimes.report().wallMs[0])
    }
}
#endif
