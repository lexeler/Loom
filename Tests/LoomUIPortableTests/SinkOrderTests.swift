import XCTest
import LoomCore

final class SinkOrderTests: XCTestCase {
    private func target(_ current: Int, _ prefix: String, _ owners: [String?]) -> Int? {
        LoomSinkOrder.target(from: current, prefix: prefix) { owners[$0] }
    }

    func testThePrefixStopsBeforeTheLastSeparator() {
        XCTAssertEqual(LoomSinkOrder.prefix(of: "tooltip_3"), "tooltip")
        XCTAssertEqual(LoomSinkOrder.prefix(of: "row-2_7"), "row-2")
        XCTAssertEqual(LoomSinkOrder.prefix(of: "row_2-7"), "row_2")
        XCTAssertEqual(LoomSinkOrder.prefix(of: "tooltip"), "tooltip")
        XCTAssertEqual(LoomSinkOrder.prefix(of: "_3"), "")
        XCTAssertEqual(LoomSinkOrder.prefix(of: ""), "")
    }

    func testARetiringLayerSinksBelowTheLowestLiveSibling() {
        XCTAssertEqual(target(3, "tooltip", ["title", "tooltip_1", "tooltip_2", nil]), 1)
        XCTAssertEqual(target(3, "", ["title", "tooltip_1", "tooltip_2", nil]), 0)
    }

    func testLayersWithoutAnOwnerDoNotCount() {
        XCTAssertEqual(target(2, "", [nil, "title", nil]), 1)
        XCTAssertNil(target(2, "tooltip", [nil, nil, nil]))
    }

    func testALayerAlreadyBelowItsSiblingsStays() {
        XCTAssertNil(target(0, "tooltip", [nil, "tooltip_1"]))
        XCTAssertNil(target(1, "tooltip", ["title", nil, "tooltip_1"]))
        XCTAssertNil(target(1, "tooltip", ["title", "tooltip_1"]))
    }
}
