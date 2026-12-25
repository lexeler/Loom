import XCTest
@testable import LoomUI

final class GPUIFlatScenePlanTests: XCTestCase {
    func testDrawnFillBudgetIncludesAlignmentAndScale() {
        let height = CGFloat(LoomBitmapPlan.ownedLimit / 64 - 1)
        let rect = CGRect(x: 0, y: 0, width: 16, height: height)
        XCTAssertTrue(LoomGPUIFlatScenePlan.canCacheDrawnFill(rect, scale: 1))
        XCTAssertFalse(LoomGPUIFlatScenePlan.canCacheDrawnFill(rect.offsetBy(dx: 0.25, dy: 0), scale: 1))
        XCTAssertFalse(LoomGPUIFlatScenePlan.canCacheDrawnFill(rect, scale: 2))
        XCTAssertFalse(LoomGPUIFlatScenePlan.canCacheDrawnFill(.zero, scale: 2))
        XCTAssertFalse(LoomGPUIFlatScenePlan.canCacheDrawnFill(.infinite, scale: 2))
        XCTAssertFalse(LoomGPUIFlatScenePlan.canCacheDrawnFill(rect, scale: .nan))
    }

    func testFillAndStrokeRadii() {
        XCTAssertTrue(LoomGPUIFlatScenePlan.canDrawFill(ellipse: false, width: 20, height: 10))
        XCTAssertTrue(LoomGPUIFlatScenePlan.canDrawFill(ellipse: true, width: 20, height: 20))
        XCTAssertFalse(LoomGPUIFlatScenePlan.canDrawFill(ellipse: true, width: 20, height: 10))
        XCTAssertEqual(LoomGPUIFlatScenePlan.clampedRadius(requested: 50, width: 20, height: 10, ellipse: false), 5)
        XCTAssertEqual(LoomGPUIFlatScenePlan.clampedRadius(requested: -4, width: 20, height: 10, ellipse: false), 0)
        XCTAssertEqual(LoomGPUIFlatScenePlan.clampedRadius(requested: 1, width: 12, height: 12, ellipse: true), 6)
        XCTAssertEqual(LoomGPUIFlatScenePlan.strokeRadius(requested: 8, width: 20, height: 20, strokeWidth: 4), 10)
        XCTAssertEqual(LoomGPUIFlatScenePlan.strokeRadius(requested: 0, width: 20, height: 20, strokeWidth: 4), 0)
    }

    func testWholeAndAlignedDrawBounds() {
        XCTAssertTrue(LoomGPUIFlatScenePlan.isWhole(minX: 1.5, minY: 2.0, width: 10.5, height: 4.0, scale: 2))
        XCTAssertFalse(LoomGPUIFlatScenePlan.isWhole(minX: 1.25, minY: 2.0, width: 10.0, height: 4.0, scale: 2))
        let aligned = LoomGPUIFlatScenePlan.alignedDrawBounds(minX: 1.2, minY: 2.6, maxX: 5.1, maxY: 6.2, scale: 2)
        XCTAssertEqual(aligned.left, 1.0, accuracy: 0.0001)
        XCTAssertEqual(aligned.top, 2.5, accuracy: 0.0001)
        XCTAssertEqual(aligned.width, 4.5, accuracy: 0.0001)
        XCTAssertEqual(aligned.height, 4.0, accuracy: 0.0001)
        XCTAssertTrue(LoomGPUIFlatScenePlan.shouldIncludeGroup(opacity: 0.25))
        XCTAssertFalse(LoomGPUIFlatScenePlan.shouldIncludeGroup(opacity: 0))
    }
}
