import Foundation
@testable import LoomUI
import XCTest

final class WritingDirectionTests: XCTestCase {
    func testParagraphContentsLeaveOutTheLineEnd() {
        let text = "ab\ncd\r\n\nef" as NSString
        func contents(_ index: Int) -> NSRange? { LoomWritingDirection.paragraphContents(text, at: index) }
        XCTAssertEqual(contents(0), NSRange(location: 0, length: 2))
        XCTAssertEqual(contents(2), NSRange(location: 0, length: 2))
        XCTAssertEqual(contents(3), NSRange(location: 3, length: 2))
        XCTAssertEqual(contents(7), NSRange(location: 7, length: 0))
        XCTAssertEqual(contents(10), NSRange(location: 8, length: 2))
        XCTAssertNil(contents(-1))
        XCTAssertNil(contents(11))
        XCTAssertNil(LoomWritingDirection.paragraphContents("ab\n", at: 3))
        XCTAssertNil(LoomWritingDirection.paragraphContents("", at: 0))
    }

    func testAnArrowLeavesASelectionAtTheEdgeItPointsTo() {
        let selection = NSRange(location: 3, length: 4)
        XCTAssertEqual(LoomWritingDirection.edge(of: selection, right: true, rightToLeft: false), 7)
        XCTAssertEqual(LoomWritingDirection.edge(of: selection, right: false, rightToLeft: false), 3)
        XCTAssertEqual(LoomWritingDirection.edge(of: selection, right: true, rightToLeft: true), 3)
        XCTAssertEqual(LoomWritingDirection.edge(of: selection, right: false, rightToLeft: true), 7)
    }

    func testTheCaretOfAnEmptyLineStandsAtItsEdge() {
        func x(_ edge: LoomEmptyLine.Edge, width: CGFloat = 100) -> CGFloat {
            LoomEmptyLine(edge: edge, indent: 12, padding: 5, width: width).caretX(caretWidth: 2)
        }
        XCTAssertEqual(x(.left), 17)
        XCTAssertEqual(x(.right), 93)
        XCTAssertEqual(x(.center), 49)
        XCTAssertEqual(x(.right, width: 0), 5)
        XCTAssertEqual(x(.center, width: 0), 5)
    }
}
