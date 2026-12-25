import Foundation
import LoomGeometry
import XCTest

final class CGVectorTests: XCTestCase {
    func testAVectorKeepsItsComponentsAndStartsAtZero() {
        var vector = CGVector(dx: 3, dy: -4)
        XCTAssertEqual([vector.dx, vector.dy], [3, -4])
        vector.dx *= 2
        XCTAssertEqual(vector, CGVector(dx: 6, dy: -4))
        XCTAssertEqual(CGVector.zero, CGVector(dx: 0, dy: 0))
        XCTAssertEqual(CGVector(dx: CGFloat(1.5), dy: 2), CGVector(dx: 1.5, dy: 2.0))
        XCTAssertNotEqual(vector, CGVector.zero)
        XCTAssertEqual(Set([CGVector(dx: 1, dy: 2), CGVector(dx: 1, dy: 2)]).count, 1)
    }
}
