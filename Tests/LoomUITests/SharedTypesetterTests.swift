import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SharedTypesetterTests: XCTestCase {
    private let sentence = "Words, numbers 1 234 and قريب من المحطة 日本語 go on until the line is full. "

    private func system() -> TextSystem {
        let system = TextSystem(theme: .light)
        system.sharedBoxes = nil
        return system
    }

    private func key(_ text: String, limit: Int = 0) -> TextKey {
        TextKey(text: text, font: FontSpec(size: 14), lineLimit: limit, align: .start, strike: false, underline: false)
    }

    private func streamed(_ text: String) -> TextKey {
        var key = key("")
        key.spans = .list([.record(["text": .string(text)])])
        return key
    }

    private func assertSame(_ box: TextBox, _ expected: TextBox, line: UInt = #line) {
        XCTAssertEqual(box.size, expected.size, line: line)
        XCTAssertEqual(box.origins, expected.origins, line: line)
        XCTAssertEqual(box.truncated, expected.truncated, line: line)
        XCTAssertEqual(box.lines.map(\.characterRange), expected.lines.map(\.characterRange), line: line)
        XCTAssertEqual(box.drawnGlyphs, expected.drawnGlyphs, line: line)
        XCTAssertEqual(box.drawnPositions, expected.drawnPositions, line: line)
    }

    func testALongTextIsTypesetOnceForItsWidths() throws {
        let kept = system()
        let long = key(String(repeating: sentence, count: 30))
        XCTAssertGreaterThan(long.text.utf16.count, 1_024)
        for width: CGFloat in [420, 300, 361] {
            assertSame(try XCTUnwrap(kept.layout(long, width: width, generation: nil)), try XCTUnwrap(system().layout(long, width: width, generation: nil)))
        }
        XCTAssertEqual(kept.typesetterMisses, 1)
    }

    func testTextsWithTheSameLabelShareATypesetter() throws {
        let kept = system()
        for (limit, width) in [(2, 330), (4, 196), (0, 250)] as [(Int, CGFloat)] {
            let key = key(String(repeating: sentence, count: 3), limit: limit)
            assertSame(try XCTUnwrap(kept.layout(key, width: width, generation: nil)), try XCTUnwrap(system().layout(key, width: width, generation: nil)))
        }
        XCTAssertEqual(kept.typesetterMisses, 1)
    }

    func testALongTextIsTypesetAgainWhenItChanges() throws {
        let kept = system()
        for text in [String(repeating: sentence, count: 30), "A" + String(repeating: sentence, count: 30)] {
            assertSame(try XCTUnwrap(kept.layout(key(text), width: 300, generation: nil)), try XCTUnwrap(system().layout(key(text), width: 300, generation: nil)))
        }
        XCTAssertEqual(kept.typesetterMisses, 2)
    }

    func testAStreamedTailIsTypesetOnceForItsWidths() throws {
        let kept = system()
        let text = String(repeating: "Words and numbers go on until the line is full. ", count: 40)
        for width: CGFloat in [420, 300] { _ = try XCTUnwrap(kept.layout(streamed(text), width: width, generation: nil)) }
        XCTAssertEqual(kept.typesetterMisses, 1)
        for length in [1_300, 1_340, 1_420, 1_500] {
            let before = kept.typesetterMisses
            let key = streamed(String(text.prefix(length)))
            for width: CGFloat in [420, 300] {
                assertSame(try XCTUnwrap(kept.layout(key, width: width, generation: nil)), try XCTUnwrap(system().layout(key, width: width, generation: nil)))
            }
            XCTAssertLessThanOrEqual(kept.typesetterMisses - before, 2)
        }
    }

    func testAShorterTailIsNotTakenForAnEarlierStart() throws {
        let kept = system()
        let text = String(repeating: "Words and numbers go on until the line is full. ", count: 40)
        _ = try XCTUnwrap(kept.layout(streamed(String(text.prefix(1_500))), width: 420, generation: nil))
        let grown = streamed(String(text.prefix(1_540)))
        _ = try XCTUnwrap(kept.layout(grown, width: 420, generation: nil))
        assertSame(try XCTUnwrap(kept.layout(grown, width: 220, generation: nil)), try XCTUnwrap(system().layout(grown, width: 220, generation: nil)))
        XCTAssertEqual(kept.typesetterMisses, 3)
    }

    func testATailIsTypesetWithoutTheTextBeforeIt() throws {
        let text = String(repeating: "Words and numbers go on until the line is full. ", count: 200)
        for length in [700, 1_500, 9_000] {
            let kept = system()
            _ = try XCTUnwrap(kept.layout(streamed(String(text.prefix(length))), width: 300, generation: nil))
            let last = try XCTUnwrap(kept.layout(streamed(String(text.prefix(length + 40))), width: 300, generation: nil)?.lines.last)
            let shaped = CTLineGetStringRange(last)
            XCTAssertEqual(NSMaxRange(last.characterRange), length + 40)
            XCTAssertLessThan(shaped.location + shaped.length, 450)
        }
    }

    func testAShortStreamedTextKeepsItsFirstLinesAtAnotherWidth() throws {
        let text = String(repeating: "Words and numbers go on until the line is full. ", count: 22)
        for (length, step) in [(400, 12), (700, 40), (980, 44)] {
            let kept = system()
            _ = try XCTUnwrap(kept.layout(streamed(String(text.prefix(length))), width: 300, generation: nil))
            let grown = streamed(String(text.prefix(length + step)))
            for width: CGFloat in [300, 420, 220, .greatestFiniteMagnitude] {
                assertSame(try XCTUnwrap(kept.layout(grown, width: width, generation: nil)), try XCTUnwrap(system().layout(grown, width: width, generation: nil)))
            }
            XCTAssertEqual(kept.typesetterMisses, 3)
        }
    }

    func testWarmingLeavesOutTheTextThatIsBeingMeasured() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        Text(spans: [["text": "#", "image": "spark"], ["text": " with enough words after it to wrap over a few lines"]])
        """))
        var warm: (() -> Void)?
        var theme = LoomTheme.light
        theme.images = { _ in
            warm?()
            return nil
        }
        let text = TextSystem(theme: theme)
        text.sharedBoxes = nil
        let size = text.measureText(runtime.root, maxWidth: 120)
        let key = try XCTUnwrap(runtime.root.textLayout as? TextBox).key
        for (width, layouts) in [(120, 1), (90, 2)] as [(CGFloat, Int)] {
            text.reset()
            runtime.root.textLayout = nil
            let before = text.layouts
            warm = {
                warm = nil
                text.warmWrapped([(key, width)], generation: text.currentGeneration)
            }
            XCTAssertEqual(text.measureText(runtime.root, maxWidth: 120), size)
            XCTAssertEqual(text.layouts - before, layouts)
        }
        text.reset()
        text.warmWrapped([(key, 120)], generation: text.currentGeneration)
        let before = text.layouts
        runtime.root.textLayout = nil
        XCTAssertEqual(text.measureText(runtime.root, maxWidth: 120), size)
        XCTAssertEqual(text.layouts, before)
    }
}
