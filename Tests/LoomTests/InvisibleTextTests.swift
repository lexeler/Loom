import Foundation
import XCTest
@testable import LoomCore

final class InvisibleTextTests: XCTestCase {
    private let font = LoomFont.systemFont(ofSize: 20)

    private func lines(_ text: String) throws -> LoomStackedLines {
        try XCTUnwrap(LoomStackedLines(LoomClusterText([.init(text, style: LoomClusterStyle(font: font))], shaper: LoomEstimatedTextShaper()), maxWidth: 400), text)
    }

    private func name(_ text: String) -> String { text.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ") }

    func testInvisibleTextHasALineWithoutWidth() throws {
        for text in ["\u{3164}", "\u{200B}", "\u{2060}", "\u{FEFF}", "\u{200E}", "\u{200B}\u{200B}", "\u{3164}\u{3164}"] {
            let made = try lines(text)
            XCTAssertEqual(made.size.width, 0, name(text))
            XCTAssertEqual(made.lines.count, 1, name(text))
            XCTAssertGreaterThan(made.size.height, 0, name(text))
        }
    }

    func testALineOfSpacesAndInvisibleCharactersHasNoWidth() throws {
        for text in [" \u{3164}", " \u{200B}", "  \u{FEFF}", " \u{2060}\u{200E}"] {
            XCTAssertEqual(try lines(text).size.width, try lines(" ").size.width, name(text))
            XCTAssertEqual(try lines(text).size.width, 0, name(text))
        }
    }

    func testVisibleTextKeepsItsWidthBesideInvisibleCharacters() throws {
        for (text, same) in [("a\u{200B}b", "ab"), ("\u{FEFF}Ann", "Ann"), ("한\u{3164}국", "한국")] { XCTAssertEqual(try lines(text).size, try lines(same).size, name(text)) }
        for text in ["👨‍👩‍👧", "❤️", "1️⃣", "\u{1100}\u{1161}\u{11A8}", "\u{115F}\u{1161}", "\u{1100}\u{1160}", "e\u{301}"] {
            XCTAssertGreaterThan(try lines(text).size.width, 0, name(text))
        }
        XCTAssertEqual(try lines("👨‍👩‍👧").size.width, font.pointSize)
    }
}
