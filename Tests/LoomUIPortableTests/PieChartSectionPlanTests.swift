import XCTest
@testable import LoomUI

final class PieChartSectionPlanTests: XCTestCase {
    func testParticlesAndCaches() {
        XCTAssertEqual(PieChartSectionPlan.replicatorAngle(instances: 8), .pi / 4, accuracy: 1e-6)
        XCTAssertEqual(PieChartSectionPlan.replicatorAngle(instances: 0), 0)
        XCTAssertEqual(PieChartSectionPlan.particleScale(0), 1)
        XCTAssertEqual(PieChartSectionPlan.particleScale(2), 2)
        XCTAssertEqual(PieChartSectionPlan.particleSize(pixelWidth: 40, pixelHeight: 20, imageScale: 2), CGSize(width: 20, height: 10))
        XCTAssertEqual(PieChartSectionPlan.particleSize(pixelWidth: 40, pixelHeight: 20, imageScale: 0.5), CGSize(width: 40, height: 20))
        XCTAssertEqual(PieChartSectionPlan.fontCacheLimit, 64)
        XCTAssertEqual(PieChartSectionPlan.labelCacheLimit, 256)
    }
}
