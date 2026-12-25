import Foundation
@testable import LoomLanguageServer
import XCTest

final class LanguageServerIndexTests: XCTestCase {
    private func position(_ line: Int, _ character: Int) -> [String: Any] {
        ["line": line, "character": character]
    }

    private func same(_ lhs: [String: Any], _ rhs: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(lhs["line"] as? Int, rhs["line"] as? Int, file: file, line: line)
        XCTAssertEqual(lhs["character"] as? Int, rhs["character"] as? Int, file: file, line: line)
    }

    private func check(_ actual: inout LoomServerText, from: [String: Any], to: [String: Any], replacement: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let before = LoomServerText(actual.text)
        guard let start = before.offset(from), let end = before.offset(to), start <= end else {
            XCTAssertFalse(actual.apply(["range": ["start": from, "end": to], "text": replacement]), file: file, line: line)
            return
        }
        let utf16 = Array(before.text.utf16)
        let expected = String(decoding: Array(utf16[..<start]) + Array(replacement.utf16) + Array(utf16[end...]), as: UTF16.self)
        XCTAssertTrue(actual.apply(["range": ["start": from, "end": to], "text": replacement]), file: file, line: line)
        XCTAssertEqual(Array(actual.text.utf16), Array(expected.utf16), file: file, line: line)
        let fresh = LoomServerText(expected)
        XCTAssertEqual(actual.count, fresh.count, file: file, line: line)
        for offset in 0...fresh.count {
            let expectedPosition = fresh.position(offset)
            same(actual.position(offset), expectedPosition, file: file, line: line)
            XCTAssertEqual(actual.offset(expectedPosition), fresh.offset(expectedPosition), file: file, line: line)
            if let number = expectedPosition["line"] as? Int, let column = expectedPosition["character"] as? Int {
                let outOfLine = position(number, column + 40)
                XCTAssertEqual(actual.offset(outOfLine), fresh.offset(outOfLine), file: file, line: line)
            }
        }
        for outOfLine in [position(-1, 0), position(0, -1), position(Int.max, 0), position(0, Int.max)] {
            XCTAssertEqual(actual.offset(outOfLine), fresh.offset(outOfLine), file: file, line: line)
        }
    }

    func testCRLFMergeAndUTF16ScalarBoundaryFallback() {
        var content = LoomServerText("a\rb\nc")
        check(&content, from: position(1, 0), to: position(1, 1), replacement: "")
        XCTAssertEqual(Array(content.text.utf16), Array("a\r\nc".utf16))
        XCTAssertEqual(content.position(3)["line"] as? Int, 1)
        check(&content, from: position(1, 0), to: position(1, 1), replacement: "🙂")
        check(&content, from: position(1, 1), to: position(1, 2), replacement: "Q")
        check(&content, from: position(0, 0), to: position(1, 0), replacement: "👩🏽‍💻\n")
    }

    func testIncrementalLineIndexMatchesARebuiltIndex() {
        var state: UInt64 = 1261
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        let pieces = ["a", "é", "e\u{301}", "🙂", "\n", "\r\n", "\r", "👩‍👧", "\"", " ", "Text",
                      "\u{FEFF}", "\u{2028}", "\u{2029}", "\0", "👩🏽‍💻", "🇷🇺", "中", "ж"]
        var actual = LoomServerText("a\rb\nc")
        for i in 0..<4_000 {
            let fresh = LoomServerText(actual.text)
            let start = next(fresh.count + 1), end = min(fresh.count, start + next(6))
            let from = fresh.position(start), to = fresh.position(end)
            let replacement = (0..<next(4)).map { _ in pieces[next(pieces.count)] }.joined()
            check(&actual, from: from, to: to, replacement: replacement)
            if actual.count > 80 || i % 111 == 0 { actual = LoomServerText("a\rb\nc") }
        }
    }
}

