import Foundation
import LoomCore
import XCTest

final class TextUnitsTests: XCTestCase {
    func testWordIncludesMarksNumbersAndUnderscoresButStopsAtPunctuation() {
        let text: NSString = "e\u{301}_Б9+例!"
        for index in 0..<5 {
            XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF16: index), NSRange(location: 0, length: 5))
        }
        for index in 5..<text.length {
            XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF16: index), NSRange(location: index, length: 1))
        }
    }

    func testWordAtEitherHalfOfASurrogatePairUsesUTF16Offsets() {
        let text: NSString = " x🙂y\u{FFFD} "
        let word = NSRange(location: 1, length: 5)
        for index in 1...5 {
            let unit = text.substring(with: NSRange(location: index, length: 1))
            XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF16: index), unit.isEmpty ? nil : word)
        }
    }

    func testParagraphExcludesLeadingAndTrailingLineFeeds() {
        let text: NSString = "\nабзац\n"
        for index in 1...5 {
            XCTAssertEqual(LoomShownTextSelection.paragraph(in: text as String, atUTF16: index), NSRange(location: 1, length: 5))
        }
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text as String, atUTF16: 0), NSRange(location: 1, length: 0))
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text as String, atUTF16: 6), NSRange(location: 7, length: 0))
    }

    func testEmptyParagraphAfterTheFinalLineFeed() {
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: "\n", atUTF16: 0), NSRange(location: 1, length: 0))
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: "text\n", atUTF16: 5), NSRange(location: 5, length: 0))
    }

    func testParagraphStopsAtLineFeedsAndKeepsCarriageReturns() {
        let text: NSString = "a\n漢字🙂\r\nlast"
        for index in 2...6 {
            XCTAssertEqual(LoomShownTextSelection.paragraph(in: text as String, atUTF16: index), NSRange(location: 2, length: 5))
        }
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text as String, atUTF16: 7), NSRange(location: 8, length: 0))
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text as String, atUTF16: 11), NSRange(location: 8, length: 4))
    }
}
