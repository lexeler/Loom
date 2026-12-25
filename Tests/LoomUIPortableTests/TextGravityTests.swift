import Foundation
import LoomCore
import XCTest

final class TextGravityTests: XCTestCase {
    func testOnlyALeadingOrTrailingTextInAWiderViewKeepsToItsSide() {
        func gravity(_ align: Align, _ width: CGFloat, _ inset: Insets = Insets()) -> LoomTextGravity { LoomTextGravity(align, text: 40, in: width, inset: inset) }
        XCTAssertEqual([42, 42.9, 43, 200].map { gravity(.start, $0) }, [.center, .center, .left, .left])
        XCTAssertEqual([42, 42.9, 43, 200].map { gravity(.end, $0) }, [.center, .center, .right, .right])
        for align in [Align.center, .stretch] { XCTAssertEqual([40, 43, 200].map { gravity(align, $0) }, [.center, .center, .center]) }
        let inset = Insets(leading: 10, trailing: 30)
        XCTAssertEqual([gravity(.start, 53, inset), gravity(.start, 79, inset), gravity(.start, 80, inset)], [.center, .center, .left])
        XCTAssertEqual([gravity(.end, 72, inset), gravity(.end, 79, inset), gravity(.end, 80, inset)], [.center, .center, .right])
    }

    func testAViewOfAnotherSizeIsHeldByItsGravity() {
        let view = CGSize(width: 200, height: 40), shown = CGSize(width: 60, height: 20)
        XCTAssertEqual(LoomTextGravity.center.origin(of: view, in: shown), CGPoint(x: -70, y: -10))
        XCTAssertEqual(LoomTextGravity.left.origin(of: view, in: shown), CGPoint(x: 0, y: -10))
        XCTAssertEqual(LoomTextGravity.right.origin(of: view, in: shown), CGPoint(x: -140, y: -10))
        XCTAssertEqual(LoomTextGravity.center.origin(of: view, in: view), .zero)
    }
}
