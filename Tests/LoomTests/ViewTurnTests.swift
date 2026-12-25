import Foundation
@testable import LoomGeometry
import XCTest

final class ViewTurnTests: XCTestCase {
    private let center = CGPoint(x: 30, y: 30)

    func testWholeTurnsAndBrokenAnglesAreNoTurn() {
        XCTAssertTrue([0, 360, -720, .nan, .infinity].allSatisfy { LoomViewTurn($0) == nil })
    }

    func testQuarterTurnsAreExactAndComeBack() throws {
        let point = CGPoint(x: 40, y: 50)
        for (degrees, place) in [(90, CGPoint(x: 10, y: 40)), (180, CGPoint(x: 20, y: 10)), (-90, CGPoint(x: 50, y: 20)), (450, CGPoint(x: 10, y: 40))] {
            let turn = try XCTUnwrap(LoomViewTurn(CGFloat(degrees)))
            XCTAssertEqual(turn.apply(point, around: center), place)
            XCTAssertEqual(turn.undo(place, around: center), point)
            XCTAssertEqual(point.applying(turn.transform(around: center)), place)
        }
    }

    func testAClipIsTheBoxAroundTheTurnedOne() throws {
        let clip = CGRect(x: 10, y: 20, width: 40, height: 20)
        XCTAssertEqual(try XCTUnwrap(LoomViewTurn(90)).undo(clip, around: center), CGRect(x: 20, y: 10, width: 20, height: 40))
        let slanted = try XCTUnwrap(LoomViewTurn(45)).undo(clip, around: center)
        XCTAssertEqual(slanted.width, 60 * 0.5.squareRoot(), accuracy: 0.001)
        XCTAssertEqual(slanted.midX, 30, accuracy: 0.001)
        XCTAssertTrue(try XCTUnwrap(LoomViewTurn(90)).undo(CGRect.null, around: center).isNull)
    }
}
