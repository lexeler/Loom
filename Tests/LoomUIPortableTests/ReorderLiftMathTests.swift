import Foundation
@testable import LoomUI
import XCTest

final class ReorderLiftMathTests: XCTestCase {
    func testDisplacementAndShiftedOrigin() {
        let offset = ReorderLiftMath.displacement(from: CGPoint(x: 40, y: 120), to: CGPoint(x: 15, y: 90))
        XCTAssertEqual(offset, CGPoint(x: 25, y: 30))
        XCTAssertEqual(ReorderLiftMath.shiftedOrigin(CGPoint(x: 100, y: 200), by: offset), CGPoint(x: 75, y: 170))
    }

    func testUnionSlotRectReturnsNilForEmptyAndCoversAllFrames() {
        XCTAssertNil(ReorderLiftMath.unionSlotRect([]))
        let union = ReorderLiftMath.unionSlotRect([
            CGRect(x: 10, y: 20, width: 30, height: 10),
            CGRect(x: 25, y: 5, width: 40, height: 50)
        ])
        XCTAssertEqual(union, CGRect(x: 10, y: 5, width: 55, height: 50))
    }
}
