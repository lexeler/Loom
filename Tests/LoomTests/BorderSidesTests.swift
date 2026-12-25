import LoomCore
import LoomGeometry
import XCTest

final class BorderSidesTests: XCTestCase {
    func testBorderSideRectsInsetVerticalEdgesBetweenTopAndBottom() {
        let sides: Value = .record([
            "top": .double(2),
            "bottom": .double(4),
            "leading": .double(3),
            "trailing": .double(5),
        ])
        let rects = Insets(borderSides: sides).borderRects(in: CGSize(width: 100, height: 40))
        XCTAssertEqual(rects, [
            CGRect(x: 0, y: 0, width: 100, height: 2),
            CGRect(x: 0, y: 36, width: 100, height: 4),
            CGRect(x: 0, y: 2, width: 3, height: 34),
            CGRect(x: 95, y: 2, width: 5, height: 34),
        ])

        let clamped = Insets(borderSides: .record(["top": .double(30), "bottom": .double(30), "leading": .double(2), "trailing": .double(-5)])).borderRects(in: CGSize(width: 50, height: 40))
        XCTAssertEqual(clamped, [
            CGRect(x: 0, y: 0, width: 50, height: 30),
            CGRect(x: 0, y: 10, width: 50, height: 30),
            CGRect(x: 0, y: 30, width: 2, height: 0),
        ])
        XCTAssertEqual(Insets(borderSides: .record(["top": .double(-4), "leading": .double(2)])).borderRects(in: CGSize(width: 50, height: 40)), [CGRect(x: 0, y: 0, width: 2, height: 40)])
        XCTAssertEqual(Insets(borderSides: .null).borderRects(in: CGSize(width: 50, height: 40)), [])
    }
}
