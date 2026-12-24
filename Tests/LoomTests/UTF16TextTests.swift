import XCTest
@testable import LoomCore

final class UTF16TextTests: XCTestCase {
    private func assertSameText(_ units: ArraySlice<UInt16>, file: StaticString = #filePath, line: UInt = #line) {
        let expected = Array(String(decoding: units, as: UTF16.self).utf8)
        if Array(String(utf16Units: units).utf8) != expected { XCTFail("\(Array(units))", file: file, line: line) }
    }

    func testEveryUnitAloneAndNextToALetter() {
        for value in 0...UInt16.max {
            assertSameText([value])
            assertSameText([0x41, value, 0x42])
        }
    }

    func testPairsAndUnpairedSurrogates() {
        for lead in stride(from: UInt16(0xD800), through: 0xDBFF, by: 11) {
            for trail in stride(from: UInt16(0xDC00), through: 0xDFFF, by: 13) {
                assertSameText([lead, trail])
                assertSameText([trail, lead])
                assertSameText([lead, lead, trail, trail])
            }
        }
        XCTAssertEqual(Array(String(utf16Units: [0xD83D, 0x41, 0xDE00]).utf8), Array("\u{FFFD}A\u{FFFD}".utf8))
    }

    func testRandomSlicesMatchTheStandardLibrary() {
        let edges: [UInt16] = [0, 0x41, 0x7F, 0x80, 0x7FF, 0x800, 0xD7FF, 0xD800, 0xDBFF, 0xDC00, 0xDFFF, 0xE000, 0xFFFD, 0xFFFF, 0xD83D, 0xDE00]
        var state: UInt64 = 5
        func next(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(limit))
        }
        for _ in 0..<20_000 {
            let units = (0..<next(12)).map { _ in next(4) == 0 ? UInt16(next(65_536)) : edges[next(edges.count)] }
            let start = next(units.count + 1)
            assertSameText(units[start..<start + next(units.count - start + 1)])
        }
    }

    func testRichMarkdownAndTextRunsKeepEveryScript() throws {
        let rich = LoomRichMarkdown.parse("**Привет** 👍🏽 [今日 `é`](https://example.org/страница) e\u{301} *שלום*")
        XCTAssertEqual(Array(rich.string.utf8), Array("Привет 👍🏽 今日 é e\u{301} שלום".utf8))
        XCTAssertEqual(rich.links.map(\.target), ["https://example.org/страница"])
        let edits = try XCTUnwrap(LoomTextEdits("Привет 👍 world", marks: [(NSRange(location: 7, length: 2), "今日 😀")]))
        XCTAssertEqual(Array(edits.text.utf8), Array("Привет 今日 😀 world".utf8))
        XCTAssertEqual(edits.ranges, [NSRange(location: 7, length: 5)])
    }
}
