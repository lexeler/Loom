@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class TextInFrameTests: XCTestCase {
    private static let inset = 40

    private func shot(_ body: String, then change: (Screen) -> Void = { _ in }) throws -> Data {
        let source = "state word = \"one\"\nstate on = true\nZStack(alignment: .topLeading) { \(body) }.font(size: 14).color(\"#000000\").padding(\(Self.inset)).fillWidth().fillHeight().background(\"#ffffff\")"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 640, height: 240), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        change(screen)
        XCTAssertTrue(try Desktop.run(screen, Options(["text.loom", "--scale", "2", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func drawn(_ picture: Data) throws -> CGRect? {
        let picture = try XCTUnwrap(TestPNG.decode(picture))
        var left = Int.max, top = Int.max, right = 0, bottom = 0
        for y in 0..<picture.height {
            for x in 0..<picture.width where picture.rgb(x, y) != (255, 255, 255) {
                (left, right, top, bottom) = (min(left, x), max(right, x + 1), min(top, y), max(bottom, y + 1))
            }
        }
        guard left < right else { return nil }
        let inset = CGFloat(Self.inset)
        return CGRect(x: CGFloat(left) / 2 - inset, y: CGFloat(top) / 2 - inset, width: CGFloat(right - left) / 2, height: CGFloat(bottom - top) / 2)
    }

    func testATextWithoutWidthOrHeightIsNotDrawn() throws {
        let rich = "Text { Span(\"Zero \"); Span(\"red\").background(.red) }", quote = "Text(spans: [[\"text\": \"Zero\", \"quote\": [\"id\": \"q\"]]])"
        for text in ["Text(\"Zero\")", "Text(\"Zero\").lineLimit(1)", "Text(\"Zero\").underline().strikethrough()", rich, quote] {
            XCTAssertNotNil(try drawn(shot(text)), text)
            for frame in [".frame(width: 0)", ".frame(height: 0)", ".frame(maxWidth: 0)", ".frame(width: 0, height: 0)", ".frame(width: 60, height: 0)"] {
                XCTAssertNil(try drawn(shot(text + frame)), text + frame)
            }
        }
    }

    func testAToggleDoesNotDrawATitleItHasNoRoomFor() throws {
        XCTAssertEqual(try shot("Toggle(\"Title\", isOn: $on)"), try shot("Toggle(\"\", isOn: $on)"))
    }

    func testLinesBelowTheFrameAreCutAtTheMarginOfLoomUI() throws {
        let words = "Text(\"one two three four five six seven eight nine ten\")"
        let whole = try XCTUnwrap(TestPNG.decode(shot(words + ".frame(width: 100)"))), cut = try XCTUnwrap(TestPNG.decode(shot(words + ".frame(width: 100, height: 16)")))
        let bottom = (Self.inset + 16 + 3) * 2
        var below = 0, left = 0
        for y in 0..<whole.height {
            for x in 0..<whole.width {
                if y < bottom {
                    if whole.rgb(x, y) != cut.rgb(x, y) { return XCTFail("\(x) \(y)") }
                } else {
                    if cut.rgb(x, y) != (255, 255, 255) { left += 1 }
                    if whole.rgb(x, y) != (255, 255, 255) { below += 1 }
                }
            }
        }
        XCTAssertGreaterThan(below, 0)
        XCTAssertEqual(left, 0)
    }

    func testAWideLetterIsCutAtTheSides() throws {
        for modifiers in ["", ".textAlign(.center)", ".textAlign(.trailing)"] {
            let ink = try XCTUnwrap(drawn(shot("Text(\"W\").font(size: 40).frame(width: 10)" + modifiers)))
            XCTAssertGreaterThanOrEqual(ink.minX, -2, modifiers)
            XCTAssertLessThanOrEqual(ink.maxX, 12, modifiers)
        }
    }

    func testATextThatFitsKeepsEveryPixel() throws {
        let texts = ["Text(\"ÅẾgjpqy, Ấ\")", "Text(\"fjord off\").italic().font(size: 60)", "Text(\"a 👩‍👩‍👧‍👦 b 🇺🇳\")", "Text(\"tall ÅẾgj\\nlines\").lineHeight(points: 8)",
                     "Text { Span(\"See \"); Span(\"Hiking club\").pill(.red) }", "Text { Span(\"big\").font(size: 40).background(.red); Span(\" small\") }.lineHeight(points: 16)",
                     "Text(spans: [[\"text\": \"One line\", \"background\": \"red\", \"block\": true]])", "Text(\"under\").underline()"]
        for text in texts {
            XCTAssertEqual(try shot("Text(\"\"); ZStack { \(text) }.offset(x: 20, y: 20)"), try shot("Text(\"\"); ZStack { \(text).padding(60) }.offset(x: -40, y: -40)"), text)
        }
    }

    func testTheMarginGrowsWithTallLettersAndBackgrounds() throws {
        func ink(_ text: String) throws -> CGRect { try XCTUnwrap(drawn(shot(text + ".frame(width: 60, height: 10)"))) }
        XCTAssertLessThanOrEqual(try ink("Text(\"one two three four five\")").maxY, 13)
        XCTAssertLessThan(try ink("Text(\"ÅÅ one two three four\").font(size: 24).lineHeight(points: 11)").minY, -3)
        XCTAssertGreaterThan(try ink("Text { Span(\"big big big\").font(size: 24).background(.red) }.lineHeight(points: 11)").maxY, 13)
    }

    func testACounterDrawsOutsideItsFrameAsInLoomUI() throws {
        XCTAssertNotNil(try drawn(shot("Text(\"128\").counter().frame(width: 0)")))
        XCTAssertEqual(try shot("Text(\"1234567\").counter().frame(width: 20)"), try shot("Text(\"1234567\").counter()"))
    }

    func testAShadowFallsOutsideTheCut() throws {
        let words = "Text(\"one two three four five six\").frame(width: 60, height: 16)", ink = try XCTUnwrap(drawn(shot(words + ".shadow(color: .red, radius: 2, x: 0, y: 12)")))
        XCTAssertGreaterThan(ink.maxY, 20)
    }

    func testASelectionIsCutWithItsText() throws {
        let words = "Text(\"one two three four five six\").selectable().id(\"text\").frame(width: 60, height: 16)"
        func selected(_ frame: String) throws -> Data {
            try shot("Text(\"one two three four five six\").selectable().id(\"text\")" + frame) { screen in
                screen.frame(CGSize(width: 640, height: 240), scale: 2, time: 0)
                guard let text = screen.element(withId: "text") else { return XCTFail() }
                screen.painter.selection = TextSelection(text, "one two three four five six", 0..<27)
            }
        }
        let picture = try selected(".frame(width: 60, height: 16)")
        XCTAssertNotEqual(picture, try shot(words))
        XCTAssertLessThanOrEqual(try XCTUnwrap(drawn(picture)).maxY, 19)
        XCTAssertGreaterThan(try XCTUnwrap(drawn(selected(".frame(width: 60)"))).maxY, 19)
    }
}
