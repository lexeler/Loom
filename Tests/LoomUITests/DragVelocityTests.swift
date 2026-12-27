import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class DragVelocityTests: LoomUITestCase {
    private func makeView(_ extra: String = "") throws -> LoomView {
        return shown(try loomView("""
        state vxs = []
        state vys = []
        state begins = []
        state ends = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 200, height: 200)
                .onDrag { vxs = vxs + [vx]; vys = vys + [vy]; begins = begins + [began]; if ended { ends += 1 } }
                \(extra)
                .id("pad")
        }
        """, width: 400, height: 300, encoded: true))
    }

    func testVelocityFollowsTimestampedMovesAndBeganMarksTheFirstCall() throws {
        let view = try makeView()
        let t0 = ProcessInfo.processInfo.systemUptime
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 20, y: 20), at: t0))
        for i in 1...6 {
            view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 20 + CGFloat(i) * 10, y: 20 + CGFloat(i) * 5), at: t0 + Double(i) * 0.01))
        }
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 80, y: 50), at: t0 + 0.065))
        let vxs = list(view, "vxs").compactMap { $0.asDouble }
        let vys = list(view, "vys").compactMap { $0.asDouble }
        let begins = list(view, "begins").map { $0.isTruthy }
        XCTAssertEqual(begins.first, true)
        XCTAssertEqual(begins.dropFirst().filter { $0 }.count, 0)
        XCTAssertEqual(view.runtime.value(of: "ends")?.asInt, 1)
        XCTAssertEqual(vxs.last ?? 0, 1000, accuracy: 50)
        XCTAssertEqual(vys.last ?? 0, 500, accuracy: 25)
        XCTAssertEqual(vxs[vxs.count - 2], 1000, accuracy: 50)
    }

    func testReleaseAfterAPauseReportsZeroVelocity() throws {
        let view = try makeView()
        let t0 = ProcessInfo.processInfo.systemUptime
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 20, y: 20), at: t0))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 40, y: 20), at: t0 + 0.01))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 60, y: 20), at: t0 + 0.02))
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 60, y: 20), at: t0 + 0.5))
        XCTAssertEqual(list(view, "vxs").last?.asDouble, 0)
    }

    func testAZeroThresholdReleaseWithoutDragCallsIsBeganAndEnded() throws {
        let view = try makeView(".dragThreshold(0)")
        let t0 = ProcessInfo.processInfo.systemUptime
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 20, y: 20), at: t0))
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 22, y: 20), at: t0 + 0.01))
        XCTAssertEqual(list(view, "begins").map { $0.isTruthy }, [true])
        XCTAssertEqual(view.runtime.value(of: "ends")?.asInt, 1)
    }
}
