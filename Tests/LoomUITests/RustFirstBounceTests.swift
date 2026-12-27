#if DEBUG && os(macOS)
import AppKit
import LoomCore
@testable import LoomUI
import XCTest

final class RustFirstBounceTests: XCTestCase {
    private func withList(rows: Int, opensAtEnd: Bool = false, _ body: (EventStage, Element, () -> CGFloat?) throws -> Void) throws {
        try EventStage.open(.list((0 ..< rows).map { 30 + $0 % 7 * 5 }, opensAtEnd: opensAtEnd), in: .rust) { stage in
            try body(stage, stage.element(.scroll)) { stage.view.rustPage?.firstVisibleRow()?.place }
        }
    }

    private func pull(_ stage: EventStage, _ scroll: Element, by distance: CGFloat, atEnd: Bool = false) {
        let edge = atEnd ? scroll.maxScrollOffset : 0
        stage.view.layerScrollMotion.place(scroll, edge + distance)
        stage.show()
        XCTAssertEqual(scroll.overscroll, distance)
    }

    func testAFreshListFollowsAPullAtItsTop() throws {
        try withList(rows: 300) { stage, scroll, place in
            let rest = try XCTUnwrap(place())
            for distance in [-2, -40, -182, -15, 0] as [CGFloat] {
                pull(stage, scroll, by: distance)
                XCTAssertEqual(try XCTUnwrap(place()), rest - distance, "\(distance)")
            }
        }
    }

    func testAListOpenedAtItsEndFollowsAPullThere() throws {
        try withList(rows: 300, opensAtEnd: true) { stage, scroll, place in
            XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset)
            XCTAssertGreaterThan(scroll.scrollOffset.y, 1000)
            let rest = try XCTUnwrap(place())
            for distance in [2, 40, 182, 15, 0] as [CGFloat] {
                pull(stage, scroll, by: distance, atEnd: true)
                XCTAssertEqual(try XCTUnwrap(place()), rest - distance, "\(distance)")
            }
        }
    }

    func testAListShorterThanItsWindowFollowsAPullBothWays() throws {
        try withList(rows: 3) { stage, scroll, place in
            XCTAssertEqual(scroll.maxScrollOffset, 0)
            let rest = try XCTUnwrap(place())
            for distance in [-40, 40, -7, 0] as [CGFloat] {
                pull(stage, scroll, by: distance)
                XCTAssertEqual(try XCTUnwrap(place()), rest - distance, "\(distance)")
            }
        }
    }

    func testAPullThatGoesOverIntoAScrollEndsWhereTheScrollEnds() throws {
        try withList(rows: 300) { stage, scroll, place in
            pull(stage, scroll, by: -40)
            for offset in [10, 300, 25] as [CGFloat] {
                stage.view.layerScrollMotion.place(scroll, offset)
                stage.show()
                let row = try XCTUnwrap(stage.view.rustPage?.firstVisibleRow())
                let above = (0 ..< row.index).reduce(CGFloat(0)) { $0 + CGFloat(30 + $1 % 7 * 5) }
                XCTAssertEqual(row.place, above - offset, accuracy: 0.01, "\(offset)")
            }
        }
    }
}
#endif
