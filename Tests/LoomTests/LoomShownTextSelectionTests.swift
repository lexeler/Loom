import Foundation
import LoomCore
import XCTest

final class LoomShownTextSelectionTests: XCTestCase {
    func testCommonWordRulesAgreeAtEveryEncodedPosition() {
        for word in ["e\u{301}_Б9", "hello", "שלום", "!"] {
            let text = "before " + word + " after"
            let utf16 = NSRange(location: 7, length: word.utf16.count)
            let utf8 = 7..<7 + word.utf8.count
            for index in utf16.location..<NSMaxRange(utf16) {
                XCTAssertEqual(LoomShownTextSelection.word(in: text as NSString, atUTF16: index), utf16, word)
            }
            for index in utf8 {
                XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF8: index), utf8, word)
            }
            XCTAssertEqual(LoomShownTextSelection.copy(in: text as NSString, utf16: utf16), word)
            XCTAssertEqual(LoomShownTextSelection.copy(in: text, utf8: utf8), word)
        }
    }

    func testASCIIWordBoundariesMatchFoundation() throws {
        let alphanumerics = CharacterSet.alphanumerics
        for unit in UInt16(0)..<0x80 {
            let scalar = try XCTUnwrap(Unicode.Scalar(unit))
            let text = "a" + String(scalar) + "b"
            let isWord = "_'.".unicodeScalars.contains(scalar) || alphanumerics.contains(scalar)
            XCTAssertEqual(LoomShownTextSelection.word(in: text as NSString, atUTF16: 1), isWord ? NSRange(location: 0, length: 3) : NSRange(location: 1, length: 1), String(unit))
            XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF8: 1), isWord ? 0..<3 : 1..<2, String(unit))
        }
    }

    func testAMarkInsideAWordKeepsItWhole() {
        for word in ["don't", "It\u{2019}s", "3.14", "1,234.5", "example.com", "l\u{2019}e\u{301}t\u{e9}", "e\u{301}'a"] {
            let text = "(" + word + ")."
            for offset in 1..<1 + word.utf16.count {
                XCTAssertEqual(LoomShownTextSelection.word(in: text as NSString, atUTF16: offset), NSRange(location: 1, length: word.utf16.count), "\(word) \(offset)")
            }
            for offset in 1..<1 + word.utf8.count {
                XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF8: offset), 1..<1 + word.utf8.count, "\(word) \(offset)")
            }
        }
    }

    func testAMarkBesideAWordIsNotPartOfIt() {
        for (text, offset, wanted) in [("one,two", 1, 0..<3), ("one,two", 3, 3..<4), ("'three'", 3, 1..<6), ("'three'", 6, 6..<7), ("Wait...", 5, 5..<6), ("a.1", 1, 1..<2)] {
            XCTAssertEqual(LoomShownTextSelection.word(in: text as NSString, atUTF16: offset), NSRange(wanted), text)
            XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF8: offset), wanted, text)
        }
    }

    func testDesktopWordSnapAndOutOfBounds() {
        let text = "one,👩‍👧,two."
        let emoji = 4..<4 + "👩‍👧".utf8.count
        for offset in emoji {
            XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF8: offset), emoji)
        }
        XCTAssertEqual(LoomShownTextSelection.word(in: text, atUTF8: 3), 3..<4)
        XCTAssertEqual(LoomShownTextSelection.word(in: " x🙂y\u{FFFD} ", atUTF8: 3), 1..<10)
        XCTAssertNil(LoomShownTextSelection.word(in: text as NSString, atUTF16: text.utf16.count))
        XCTAssertNil(LoomShownTextSelection.word(in: text as NSString, atUTF16: -1))
        XCTAssertNil(LoomShownTextSelection.word(in: "", atUTF16: 0))
        XCTAssertEqual(LoomShownTextSelection.word(in: "hello", atUTF8: Int.max), 5..<5)
        XCTAssertEqual(LoomShownTextSelection.word(in: "", atUTF8: 3), 0..<0)
    }

    func testParagraphUsesTheSameLFBoundaryInBothEncodings() {
        let middle = "漢🙂\r"
        let text = "\n" + middle + "\nlast\n"
        let unitRange = NSRange(location: 1, length: middle.utf16.count)
        let byteRange = 1..<1 + middle.utf8.count
        for i in unitRange.location..<NSMaxRange(unitRange) {
            XCTAssertEqual(LoomShownTextSelection.paragraph(in: text, atUTF16: i), unitRange)
        }
        for i in byteRange {
            XCTAssertEqual(LoomShownTextSelection.paragraph(in: text, atUTF8: i), byteRange)
        }
        XCTAssertEqual(LoomShownTextSelection.copy(in: text as NSString, utf16: unitRange), middle)
        XCTAssertEqual(LoomShownTextSelection.copy(in: text, utf8: byteRange), middle)
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text, atUTF16: 0), NSRange(location: 1, length: 0))
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text, atUTF8: 0), 1..<1)
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text, atUTF16: NSMaxRange(unitRange)), NSRange(location: NSMaxRange(unitRange) + 1, length: 0))
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text, atUTF8: byteRange.upperBound), byteRange.upperBound + 1..<byteRange.upperBound + 1)
        let end = text.utf8.count
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: text, atUTF8: end), end..<end)
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: "", atUTF16: Int.max), NSRange(location: 0, length: 0))
        XCTAssertEqual(LoomShownTextSelection.paragraph(in: "a\u{2028}b", atUTF8: 2), 0..<5)
    }

    func testCopyRejectsInvalidOffsetsAndSplitScalarsWithoutRounding() {
        let text = "a🙂e\u{301}\r\nz"
        XCTAssertEqual(LoomShownTextSelection.copy(in: text, utf8: 1..<5), "🙂")
        XCTAssertEqual(LoomShownTextSelection.copy(in: text as NSString, utf16: NSRange(location: 1, length: 2)), "🙂")
        XCTAssertEqual(LoomShownTextSelection.copy(in: text, utf8: 6..<8), "\u{301}")
        XCTAssertEqual(LoomShownTextSelection.copy(in: text as NSString, utf16: NSRange(location: 4, length: 1)), "\u{301}")
        XCTAssertNil(LoomShownTextSelection.copy(in: text, utf8: 2..<5))
        XCTAssertNil(LoomShownTextSelection.copy(in: text, utf8: 1..<4))
        XCTAssertNil(LoomShownTextSelection.copy(in: text, utf8: -1..<2))
        XCTAssertNil(LoomShownTextSelection.copy(in: text, utf8: 0..<Int.max))
        XCTAssertNil(LoomShownTextSelection.copy(in: text as NSString, utf16: NSRange(location: 2, length: 1)))
        XCTAssertNil(LoomShownTextSelection.copy(in: text as NSString, utf16: NSRange(location: 1, length: 1)))
        XCTAssertNil(LoomShownTextSelection.copy(in: text as NSString, utf16: NSRange(location: NSNotFound, length: 0)))
        XCTAssertNil(LoomShownTextSelection.copy(in: text as NSString, utf16: NSRange(location: 2, length: Int.max)))
        XCTAssertEqual(LoomShownTextSelection.copy(in: text, utf8: 5..<5), "")
        XCTAssertEqual(LoomShownTextSelection.copy(in: "", utf16: NSRange(location: 0, length: 0)), "")
    }
}
