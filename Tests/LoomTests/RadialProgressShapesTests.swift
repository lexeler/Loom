import LoomGeometry
import XCTest

final class RadialProgressShapesTests: XCTestCase {
    private func assertEqual(_ a: LoomPoint, _ x: CGFloat, _ y: CGFloat, line: UInt = #line) {
        XCTAssertEqual(a.x, x, accuracy: 0.000001, line: line)
        XCTAssertEqual(a.y, y, accuracy: 0.000001, line: line)
    }

    func testCheckmarkUsesTheSmallShapeBelowThirtySixPoints() {
        let small = RadialProgressCheckmark(diameter: 35.9)
        assertEqual(small.start, 10.95, 18.95)
        assertEqual(small.corner, 15.45, 23.45)
        assertEqual(small.tip, 25.5, 12.395)
        let large = RadialProgressCheckmark(diameter: 36)
        assertEqual(large.start, 8, 19)
        assertEqual(large.corner, 15, 26)
        assertEqual(large.tip, 30.075, 9.92)
    }

    func testCheckmarkIsThinnerOnlyAtThirtyTwoPoints() {
        XCTAssertEqual(RadialProgressCheckmark(diameter: 32).lineWidth, 2)
        XCTAssertEqual(RadialProgressCheckmark(diameter: 32.05).lineWidth, 2)
        XCTAssertEqual(RadialProgressCheckmark(diameter: 32.2).lineWidth, 2.5)
        XCTAssertEqual(RadialProgressCheckmark(diameter: 20).lineWidth, 2.5)
    }

    func testPlayShapeShrinksBelowFortyPoints() {
        XCTAssertEqual(RadialProgressPlayShape.scale(diameter: 40), 1)
        XCTAssertEqual(RadialProgressPlayShape.scale(diameter: 50), 1)
        XCTAssertEqual(RadialProgressPlayShape.scale(diameter: 30), 0.6, accuracy: 0.000001)
        assertEqual(RadialProgressPlayShape.origin(diameter: 40), 14, 11)
        assertEqual(RadialProgressPlayShape.origin(diameter: 30), 9, 6)
    }

    func testPlayShapeIsClosed() {
        XCTAssertEqual(RadialProgressPlayShape.steps.count, 6)
        guard case let .line(to: end)? = RadialProgressPlayShape.steps.last else { return XCTFail("no closing line") }
        XCTAssertEqual(end, RadialProgressPlayShape.start)
    }

    func testIconFrameRoundsBeforeAddingTheOffset() {
        XCTAssertEqual(RadialProgressGlyphGeometry.iconFrame(diameter: 40, size: CGSize(width: 15, height: 18), offset: CGPoint(x: 0.5, y: -1)), CGRect(x: 13.5, y: 10, width: 15, height: 18))
        XCTAssertEqual(RadialProgressGlyphGeometry.iconFrame(diameter: 20, size: CGSize(width: 24, height: 20), offset: .zero), CGRect(x: -2, y: 0, width: 24, height: 20))
    }

    func testTheRingStandsOnAWholePixel() {
        XCTAssertEqual(RadialProgressGlyphGeometry.ringCenter(diameter: 21, scale: 1), LoomPoint(x: 10.5, y: 10))
        XCTAssertEqual(RadialProgressGlyphGeometry.ringCenter(diameter: 21, scale: 2), LoomPoint(x: 10.5, y: 10.5))
    }

    func testArrowKeepsItsHeadOnTheStemAxis() {
        let arrow = RadialProgressGlyphGeometry.arrow(diameter: 50)
        assertEqual(arrow.stem.from, 25, 17)
        assertEqual(arrow.stem.to, 25, 34)
        assertEqual(arrow.first.from, 17.5, 27.5)
        assertEqual(arrow.first.to, 25, 35)
        assertEqual(arrow.second.from, 32.5, 27.5)
        XCTAssertEqual(arrow.lineWidth, 2)
        XCTAssertEqual(RadialProgressGlyphGeometry.arrow(diameter: 23.9).lineWidth, 1.3)
    }
}
