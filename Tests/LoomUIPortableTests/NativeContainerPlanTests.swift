import XCTest
import LoomGeometry
@testable import LoomUI

final class NativeContainerPlanTests: XCTestCase {
    func testContainerPlanRules() {
        XCTAssertEqual(LoomNativeContainerPlan.mirrorScale(scaleX: -1, scaleY: 2), CGPoint(x: -1, y: 1))
        XCTAssertEqual(LoomNativeContainerPlan.mirrorScale(scaleX: 1, scaleY: -0.5), CGPoint(x: 1, y: -1))
        XCTAssertTrue(LoomNativeContainerPlan.shouldAnimateCornerRadius(current: 4, next: 8, animated: true, animationDuration: 0.2))
        XCTAssertFalse(LoomNativeContainerPlan.shouldAnimateCornerRadius(current: 8, next: 8, animated: true, animationDuration: 0.2))
        XCTAssertFalse(LoomNativeContainerPlan.shouldAnimateCornerRadius(current: 4, next: 8, animated: false, animationDuration: 0.2))
        XCTAssertFalse(LoomNativeContainerPlan.shouldAnimateCornerRadius(current: 4, next: 8, animated: true, animationDuration: 0))
    }
}
