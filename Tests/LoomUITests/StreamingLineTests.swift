import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class StreamingLineTests: XCTestCase {
    private func render(_ system: TextSystem, _ body: String, _ tail: String, width: CGFloat = 340, weight: String = "semibold") throws -> TextBox {
        system.sharedBoxes = nil
        var key = TextKey(text: "", font: FontSpec(size: 14), lineLimit: 0, align: .start, strike: false, underline: false)
        key.markdown = "rich"
        key.spans = .list([.record(["text": .string(body), "weight": .string(weight)]), .record(["text": .string(tail)])])
        return try XCTUnwrap(system.layout(key, width: width, generation: nil))
    }

    func testReusesOnlyStableLines() throws {
        let system = TextSystem(theme: .light)
        let body = String(repeating: "Hello привет 日本語 👍🏽 عندما نلتقي test ", count: 100)
        var last = try render(system, body, "first")
        for tail in ["some much longer text here", "x", "👩‍💻 e\u{301}", "مرحبا"] {
            let box = try render(system, body, tail)
            XCTAssertTrue(box.lines[0] === last.lines[0])
            compare(box, try render(TextSystem(theme: .light), body, tail))
            last = box
        }
        compare(try render(system, body, "end", weight: "regular"), try render(TextSystem(theme: .light), body, "end", weight: "regular"))
        compare(try render(system, body, "end", width: 321), try render(TextSystem(theme: .light), body, "end", width: 321))
    }

    func testAlternatingWidths() throws {
        let system = TextSystem(theme: .light)
        let body = String(repeating: "Some longer text 日本語 abc مرحبا ", count: 60)
        let first = try render(system, body, "first", width: 356)
        let second = try render(system, body, "first", width: 354)
        for (width, original) in [(CGFloat(356), first), (CGFloat(354), second)] {
            let next = try render(system, body, "next", width: width)
            XCTAssertTrue(original.lines[0] === next.lines[0])
            compare(next, try render(TextSystem(theme: .light), body, "next", width: width))
        }
    }

    func testChangingTailMatchesFullLayout() throws {
        let system = TextSystem(theme: .light)
        let unit = "Some text привет 👍🏽 日本語 hello مرحبا (12) 👩‍💻 hello "
        let body = String(repeating: unit, count: 40)
        let suffix = String(repeating: unit, count: 5)
        for n in Array(stride(from: 0, to: suffix.count, by: 9)) + [23, 140, 0] {
            let tail = String(suffix.prefix(n))
            compare(try render(system, body, tail), try render(TextSystem(theme: .light), body, tail))
        }
        let edited = "Changed " + body.dropFirst(8)
        compare(try render(system, edited, "end"), try render(TextSystem(theme: .light), edited, "end"))
    }

    func testKeepsTheLinesOfEarlierParagraphs() throws {
        let system = TextSystem(theme: .light)
        let body = String(repeating: "Some longer text \n", count: 100)
        let first = try render(system, body, "first")
        let next = try render(system, body, "next")
        XCTAssertTrue(first.lines[0] === next.lines[0])
        compare(next, try render(TextSystem(theme: .light), body, "next"))
    }

    func testBypassesDirectionChanges() throws {
        for separator in ["\u{2029}", "\u{2067}"] {
            let system = TextSystem(theme: .light)
            let body = String(repeating: "Some longer text " + separator, count: 100)
            let first = try render(system, body, "first")
            let next = try render(system, body, "next")
            XCTAssertFalse(first.lines[0] === next.lines[0])
            compare(next, try render(TextSystem(theme: .light), body, "next"))
        }
    }

    func testItalicSpansKeepTheirOwnFonts() throws {
        let italic: Value = .record(["text": .string("plain "), "italic": .bool(true)])
        let heavy: Value = .record(["text": .string("heavy "), "italic": .bool(true), "weight": .string("semibold")])
        let code: Value = .record(["text": .string("code "), "italic": .bool(true), "code": .bool(true)])
        let spans = [italic, heavy, italic, code, code, heavy, italic]
        let together = try fontNames(spans)
        let apart = try spans.flatMap { try fontNames([$0]) }
        XCTAssertEqual(together, apart)
        XCTAssertEqual(Set(together).count, 3)
    }

    private func fontNames(_ spans: [Value]) throws -> [String] {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        var key = TextKey(text: "", font: FontSpec(size: 14), lineLimit: 0, align: .start, strike: false, underline: false)
        key.markdown = "rich"
        key.spans = .list(spans)
        let box = try XCTUnwrap(system.layout(key, width: 2_000, generation: nil))
        let line = try XCTUnwrap(box.lines.first)
        var names: [String] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            let name = "\(CTFontCopyPostScriptName(font)) \(CTFontGetSize(font))"
            let range = CTRunGetStringRange(run)
            for i in range.location..<range.location + range.length where box.string.character(at: i) == 32 {
                names.append(name)
            }
        }
        return names
    }

    private func compare(_ box: TextBox, _ full: TextBox) {
        XCTAssertEqual(box.size, full.size)
        XCTAssertEqual(box.origins, full.origins)
        XCTAssertEqual(box.lines.count, full.lines.count)
        for (a, b) in zip(box.lines, full.lines) {
            XCTAssertEqual(CTLineGetGlyphCount(a), CTLineGetGlyphCount(b))
            let range = b.characterRange
            for i in [range.location, range.location + range.length / 2, NSMaxRange(range)] {
                XCTAssertEqual(a.caret(at: i), b.caret(at: i))
            }
            XCTAssertEqual(a.characterRange, range)
            XCTAssertEqual(CTLineGetTypographicBounds(a, nil, nil, nil), CTLineGetTypographicBounds(b, nil, nil, nil))
        }
    }
}
