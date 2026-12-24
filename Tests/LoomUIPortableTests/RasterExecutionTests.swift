import XCTest
@testable import LoomUI

final class RasterExecutionTests: XCTestCase {
    private enum Step: Equatable {
        case makeContext(Int, Int), scale(CGFloat, CGFloat), translate(CGFloat, CGFloat), draw, finish
    }

    private final class Probe: LoomRasterBackend {
        var steps: [Step] = []
        var allocate = true
        var output: Int? = 42

        func makeContext(width: Int, height: Int) -> Probe? {
            steps.append(.makeContext(width, height))
            return allocate ? self : nil
        }

        func scale(_ context: Probe, x: CGFloat, y: CGFloat) { context.steps.append(.scale(x, y)) }
        func translate(_ context: Probe, x: CGFloat, y: CGFloat) { context.steps.append(.translate(x, y)) }
        func finish(_ context: Probe) -> Int? {
            context.steps.append(.finish)
            return output
        }
    }

    func testCaptureFlipsInRoundedPixelsBeforeScalingContent() {
        let p = Probe()
        let size = CGSize(width: 2.25, height: 3.25)
        XCTAssertNil(p.capture(size: size, scale: 2, flipped: true, pixelLimit: 34) { _ in XCTFail() })
        XCTAssertTrue(p.steps.isEmpty)
        XCTAssertEqual(p.capture(size: size, scale: 2, flipped: true, pixelLimit: 35) { $0.steps.append(.draw) }, 42)
        XCTAssertEqual(p.steps, [.makeContext(5, 7), .scale(1, 1), .translate(0, 7), .scale(1, -1),
                                 .translate(0, 0), .scale(2, 2), .draw, .finish])
    }

    func testUnflippedOriginAndFailedFinalization() {
        let p = Probe()
        p.output = nil
        XCTAssertNil(p.image(in: CGRect(x: -3, y: 4, width: 5, height: 6), scale: 2, flipped: false) {
            $0.steps.append(.draw)
        })
        XCTAssertEqual(p.steps, [.makeContext(10, 12), .scale(2, 2), .translate(3, -4), .draw, .finish])
    }

    func testInvalidPlanAndFailedAllocationStopBeforeDrawing() {
        let p = Probe()
        let rect = CGRect(x: 0, y: 0, width: 2, height: 3)
        p.allocate = false
        XCTAssertNil(p.image(in: rect, scale: .nan, flipped: false) { _ in XCTFail() })
        XCTAssertTrue(p.steps.isEmpty)
        XCTAssertNil(p.image(in: rect, scale: 1, flipped: true) { _ in XCTFail() })
        XCTAssertEqual(p.steps, [.makeContext(2, 3)])
    }
}
