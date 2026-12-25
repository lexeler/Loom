import XCTest
@testable import LoomCore

final class GlassSegmentedSelectionTests: XCTestCase {
    func testSelectionFollowsTheValueButNotItsOwnRelease() {
        var selection = GlassSegmentedSelection(0)
        XCTAssertNil(selection.follow(0, isPressed: false))
        selection.release(1)
        XCTAssertNil(selection.follow(1, isPressed: false))
        XCTAssertEqual(selection.follow(0, isPressed: false)?.index, 0)
        XCTAssertNil(selection.follow(1, isPressed: true))
        XCTAssertEqual(selection.follow(1, isPressed: false)?.index, 1)
        XCTAssertNil(selection.follow(1, isPressed: false))
        var empty = GlassSegmentedSelection(nil)
        XCTAssertEqual(empty.follow(1, isPressed: false)?.animated, false)
        XCTAssertEqual(empty.follow(0, isPressed: false)?.animated, true)
    }

    func testSelectionGoesBackWhenTheDocumentRefusesARelease() {
        var selection = GlassSegmentedSelection(0)
        selection.release(2)
        XCTAssertEqual(selection.follow(0, isPressed: false)?.index, 0)
        XCTAssertNil(selection.follow(0, isPressed: false))
        selection.release(2)
        XCTAssertEqual(selection.follow(1, isPressed: false)?.index, 1)
        selection.release(2)
        XCTAssertNil(selection.follow(2, isPressed: false))
        XCTAssertNil(selection.follow(2, isPressed: false))
    }
}
