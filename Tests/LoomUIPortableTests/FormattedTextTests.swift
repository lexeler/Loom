#if LOOM_PORTABLE
import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class FormattedTextTests: XCTestCase {
    private let fields: [NSAttributedString.Key: Any] = [.font: LoomFont.systemFont(ofSize: 15), .foregroundColor: LoomColor.black]

    private func flow(_ text: String, width: CGFloat = 300) -> LoomFormattedText { LoomFormattedText(NSAttributedString(string: text, attributes: fields), width: width) }

    private func lines(_ flow: LoomFormattedText) -> [LoomFormattedText.Line] {
        var found: [LoomFormattedText.Line] = []
        flow.visitLines { found.append($0); return true }
        return found
    }

    func testLinesKeepTheirParagraphAndStandUnderEachOther() throws {
        let flow = flow("one two three four five six seven\nend", width: 90), lines = lines(flow)
        XCTAssertGreaterThan(lines.count, 3)
        XCTAssertEqual(Set(lines.map(\.paragraph)), [0, 34])
        XCTAssertEqual(lines.map(\.range.length).reduce(0, +), 37)
        for (upper, lower) in zip(lines, lines.dropFirst()) {
            XCTAssertLessThan(upper.frame.minY, lower.frame.minY)
            XCTAssertTrue((upper.frame.minY...upper.frame.maxY).contains(upper.baseline))
        }
        XCTAssertEqual(flow.height, try XCTUnwrap(lines.last).frame.maxY, accuracy: 0.5)
        var visits = 0
        flow.visitLines { _ in visits += 1; return false }
        XCTAssertEqual(visits, 1)
        flow.width = 600
        XCTAssertEqual(self.lines(flow).count, 2)
    }

    func testTheCaretStandsBeforeAndAfterTheLetters() throws {
        let flow = flow("ab\ncd\n")
        let carets = (0...6).compactMap { flow.segments(of: NSRange(location: $0, length: 0)).first }
        XCTAssertEqual(carets.count, 7)
        XCTAssertEqual(carets.map(\.width), Array(repeating: 0, count: 7))
        XCTAssertEqual(carets[0].minX, 0, accuracy: 0.5)
        XCTAssertLessThan(carets[0].minX, carets[1].minX)
        XCTAssertLessThan(carets[1].minX, carets[2].minX)
        XCTAssertEqual(carets[3].minX, 0, accuracy: 0.5)
        XCTAssertLessThan(carets[2].minY, carets[3].minY)
        XCTAssertLessThan(carets[5].minY, carets[6].minY)
        let letter = try XCTUnwrap(flow.segments(of: NSRange(location: 1, length: 1)).first)
        XCTAssertEqual(letter.minX, carets[1].minX, accuracy: 0.5)
        XCTAssertEqual(letter.maxX, carets[2].minX, accuracy: 0.5)
    }

    func testAnEmptyFlowHasALineForTheCaret() throws {
        let caret = try XCTUnwrap(flow("").segments(of: NSRange(location: 0, length: 0)).first)
        XCTAssertGreaterThan(caret.height, 0)
        XCTAssertEqual(flow("").segments(of: NSRange(location: 4, length: 2)), [])
    }

    func testAPointFindsTheNearestPlaceBetweenLetters() throws {
        let flow = flow("ab"), letter = try XCTUnwrap(flow.segments(of: NSRange(location: 0, length: 1)).first)
        XCTAssertEqual(flow.index(at: CGPoint(x: letter.minX + 1, y: letter.midY)), 0)
        XCTAssertEqual(flow.index(at: CGPoint(x: letter.maxX - 1, y: letter.midY)), 1)
        XCTAssertEqual(flow.index(at: CGPoint(x: 280, y: letter.midY)), 2)
    }

    func testThePaintHoldsTheLinesAtTheirPlace() throws {
        guard case let .text(text) = flow("one\ntwo").paint(at: CGPoint(x: 7, y: 9)), case let .lines(layout?, pictures, point) = text.storage else { return XCTFail() }
        XCTAssertEqual(point, CGPoint(x: 7, y: 9))
        XCTAssertEqual(layout.lines.count, 2)
        XCTAssertTrue(pictures.isEmpty)
        guard case let .group(empty) = flow("").paint(at: .zero) else { return XCTFail() }
        XCTAssertTrue(empty.isEmpty)
    }

    func testAnAttachmentTakesTheRoomItsFontAsksFor() throws {
        let picture = LoomTextInlineAttachment(payload: "duck", picture: nil) { fields in
            let font = LoomFont.attribute(fields[.font]) ?? .systemFont(ofSize: 1)
            return CGRect(x: 0, y: -4, width: font.pointSize * 2, height: font.pointSize * 2)
        }
        let text = NSMutableAttributedString(string: "a\u{FFFC}b", attributes: fields)
        text.addAttribute(.attachment, value: picture, range: NSRange(location: 1, length: 1))
        let flow = LoomFormattedText(text, width: 300), rect = try XCTUnwrap(flow.segments(of: NSRange(location: 1, length: 1)).first)
        XCTAssertEqual(rect.width, 30, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(flow.height, 30)
    }

    #if !canImport(ObjectiveC)
    func testAnEditOfTheTextIsLaidOutAndReported() {
        let flow = flow("one")
        var edits = 0
        flow.onEdit = { edits += 1 }
        let height = flow.height
        flow.text.setAttributedString(NSAttributedString(string: "one\ntwo", attributes: fields))
        XCTAssertGreaterThan(edits, 0)
        XCTAssertGreaterThan(flow.height, height)
        XCTAssertEqual(lines(flow).count, 2)
    }
    #endif
}
#endif
