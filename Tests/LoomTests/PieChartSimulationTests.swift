import XCTest
import LoomCore

final class PieChartSimulationTests: XCTestCase {
    func testEaseInOutEndpointsAndSnap() {
        XCTAssertEqual(LoomPieChartSimulation.easeInOut(0), 0, accuracy: 0.0001)
        XCTAssertEqual(LoomPieChartSimulation.easeInOut(0.5), 0.5, accuracy: 0.01)
        XCTAssertEqual(LoomPieChartSimulation.easeInOut(0.99), 1.0, accuracy: 0.0001)
        XCTAssertEqual(LoomPieChartSimulation.easeInOut(1), 1.0, accuracy: 0.0001)
    }

    func testSimulateAdvancesSelectionAndRadius() {
        let result = LoomPieChartSimulation.simulate([0, 0], [0, 0], selected: 0, step: 0.5)
        XCTAssertGreaterThan(result.count, 1)
        XCTAssertEqual(result.selection[0], 0)
        XCTAssertEqual(result.selection[2], 0.5, accuracy: 0.0001)
        XCTAssertEqual(result.radius[3], 0.5, accuracy: 0.0001)
        let last = (result.count - 1) * 2
        XCTAssertEqual(result.selection[last], 1.0, accuracy: 0.0001)
        XCTAssertEqual(result.selection[last + 1], 0.0, accuracy: 0.0001)
        XCTAssertEqual(result.radius[last], 0.0, accuracy: 0.0001)
        XCTAssertEqual(result.radius[last + 1], 1.0, accuracy: 0.0001)
    }
}
