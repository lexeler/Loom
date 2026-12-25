import Foundation
@testable import LoomTools
import XCTest

final class CodeLayoutTests: XCTestCase {
    private func layout(_ text: String, columns: CGFloat = 100) -> CodeLayout { CodeLayout(CodeBuffer(text), width: columns * 10, advance: 10) }
    private func strings(_ layout: CodeLayout) -> [String] { layout.rows.map { layout.string($0.range) } }

    func testLinesWrapAfterAWordAndLongWordsBreak() {
        let wrapped = layout("one two three\nabcdefghijkl", columns: 9)
        XCTAssertEqual(strings(wrapped), ["one two ", "three", "abcdefghi", "jkl"])
        XCTAssertEqual(wrapped.rows.map(\.line), [1, 1, 2, 2])
        XCTAssertEqual(wrapped.rows.map(\.isFirst), [true, false, true, false])
        XCTAssertEqual(wrapped.height, 76)
    }

    func testEmptyLinesAndATrailingNewlineKeepTheirRows() {
        XCTAssertEqual(strings(layout("")), [""])
        XCTAssertEqual(strings(layout("a\r\n\nb\n")), ["a", "", "b", ""])
    }

    func testPointsAndCaretsAgree() {
        let code = layout("one two three\nx", columns: 9)
        XCTAssertEqual(code.caret(at: 8, line: 1), CGRect(x: 0, y: 19, width: 1, height: 19))
        XCTAssertEqual(code.offset(at: CGPoint(x: 14, y: 20)), 9)
        XCTAssertEqual(code.offset(at: CGPoint(x: 16, y: 20)), 10)
        XCTAssertEqual(code.offset(at: CGPoint(x: 500, y: 5)), 7)
        XCTAssertEqual(code.offset(at: CGPoint(x: -5, y: -5)), 0)
        XCTAssertEqual(code.offset(at: CGPoint(x: 500, y: 500)), 15)
        XCTAssertEqual(code.character(at: CGPoint(x: 16, y: 20)), 9)
        XCTAssertNil(code.character(at: CGPoint(x: 60, y: 20)))
        XCTAssertNil(code.character(at: CGPoint(x: 0, y: 57)))
    }

    func testTabsAndWideCharactersTakeTheirColumns() {
        let code = layout("\ta漢b")
        XCTAssertEqual((0...4).map { code.x(of: $0, in: 0) }, [0, 40, 50, 70, 80])
        XCTAssertEqual(code.pieces(ofRow: 0).map(\.x), [40, 50, 70])
        XCTAssertEqual(layout("  a b").pieces(ofRow: 0).map(\.range), [2..<5])
        XCTAssertEqual(code.offset(at: CGPoint(x: 62, y: 0)), 3)
    }

    func testASelectionMarksTheLineBreakItCovers() {
        let code = layout("ab\ncd")
        XCTAssertEqual(code.frames(of: NSRange(location: 1, length: 3), from: 0, to: 1),
                       [CGRect(x: 10, y: 0, width: 15, height: 19), CGRect(x: 0, y: 19, width: 10, height: 19)])
        XCTAssertEqual(code.frames(of: NSRange(location: 1, length: 3), from: 1, to: 1).count, 1)
        XCTAssertEqual(code.frames(of: NSRange(location: 1, length: 1), from: 0, to: 1, spansBreaks: false), [CGRect(x: 10, y: 0, width: 10, height: 19)])
    }
}
