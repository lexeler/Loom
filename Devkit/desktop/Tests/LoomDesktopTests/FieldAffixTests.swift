@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class FieldAffixTests: XCTestCase {
    private let size = CGSize(width: 300, height: 120)
    private let botName = #".prefix("@").suffix(name == "" ? "" : "bot")"#

    override func setUp() { prepareDesktopText() }

    private struct Opened {
        let screen: Screen
        let field: Field
        let element: Element

        var layout: FieldLayout { FieldLayout(element, screen.type, field: field, texts: screen.painter.texts) }
        var name: String? { screen.runtime.value(of: "name")?.asString }

        func click(_ x: CGFloat, clicks: Int = 1) {
            let p = screen.window(element).apply(CGPoint(x: x, y: element.frame.height / 2))
            screen.down(p, button: 0, clicks: clicks, modifiers: 0)
            screen.up(p, button: 0, clicks: clicks, modifiers: 0)
        }

        func press(_ keys: String...) { for key in keys { screen.key(key, modifiers: 0) } }
    }

    private func open(_ modifiers: String, name: String = "", width: Int = 200, rightToLeft: Bool = false) throws -> Opened {
        let source = """
        state name = "\(name)"
        VStack(alignment: .leading) { TextField("Name of the bot", text: $name)\(modifiers).id("name").frame(width: \(width)) }
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "name"))
        screen.frame(size, scale: 1, time: 0)
        let field = try XCTUnwrap(screen.painter.field)
        return Opened(screen: screen, field: field, element: try XCTUnwrap(field.element))
    }

    private func width(_ text: String, in opened: Opened) -> Double {
        Double(opened.screen.type.line(text, TokenList.face(opened.element, opened.screen.type.palette), Ink(0, 0, 0)).size.width)
    }

    func testThePrefixAndTheSuffixStandAroundTheText() throws {
        let opened = try open(botName, name: "news")
        let layout = opened.layout, start = Double(layout.area.minX)
        XCTAssertEqual(Double(layout.block.size.width), width("@newsbot", in: opened), accuracy: 1)
        XCTAssertEqual(Double(layout.caret(0).minX), start + width("@", in: opened), accuracy: 1)
        XCTAssertEqual(Double(layout.caret(4).minX), start + width("@news", in: opened), accuracy: 1)
        let selected = try XCTUnwrap(layout.rects(0..<4).first)
        XCTAssertEqual(selected.minX, layout.caret(0).minX, accuracy: 1)
        XCTAssertEqual(selected.maxX, layout.caret(4).minX, accuracy: 1)
        XCTAssertEqual(opened.name, "news")
    }

    func testTheFieldPaintsThePrefixLikeTheTextAndTheSuffixLikeAHint() throws {
        func shot(_ modifiers: String, _ text: String) throws -> Data {
            try PaintStage("state name = \"\(text)\"\nVStack { TextField(\"Name\", text: $name)\(modifiers).fillWidth() }", CGSize(width: 160, height: 40)).shot()
        }
        XCTAssertEqual(try shot(#".prefix("@")"#, "news"), try shot("", "@news"))
        let suffixed = try shot(#".suffix("bot")"#, "news")
        XCTAssertNotEqual(suffixed, try shot("", "news"))
        XCTAssertNotEqual(suffixed, try shot("", "newsbot"))
        XCTAssertNotEqual(suffixed, try shot(#".suffix("bot").tint(.red)"#, "news"))
        XCTAssertEqual(try shot("", "news"), try shot(#".tint(.red)"#, "news"))
    }

    func testAPrefixTakesThePlaceOfThePlaceholder() throws {
        let opened = try open(#".prefix("t.me/")"#)
        XCTAssertEqual(Double(opened.layout.block.size.width), width("t.me/", in: opened), accuracy: 1)
        XCTAssertEqual(Double(opened.layout.caret(0).minX), Double(opened.layout.area.minX) + width("t.me/", in: opened), accuracy: 1)
        let plain = try open(#".suffix("bot")"#)
        XCTAssertEqual(Double(plain.layout.block.size.width), width("Name of the bot", in: plain), accuracy: 1)
    }

    func testClicksAndKeysStayInTheText() throws {
        let opened = try open(botName, name: "news")
        let layout = opened.layout, start = layout.area.minX
        opened.click(start + 1)
        XCTAssertEqual(opened.field.edit.selection, 0..<0)
        opened.press("left", "home")
        XCTAssertEqual(opened.field.edit.selection, 0..<0)
        opened.press("backspace")
        XCTAssertEqual(opened.name, "news")
        opened.click(start + layout.block.size.width + 20)
        XCTAssertEqual(opened.field.edit.selection, 4..<4)
        opened.press("right", "delete")
        XCTAssertEqual(opened.name, "news")
        opened.click(layout.caret(2).minX, clicks: 2)
        XCTAssertEqual(opened.field.edit.selected, "news")
        opened.press("right")
        XCTAssertEqual(opened.field.edit.selection, 4..<4)
        opened.screen.key("a", modifiers: 16)
        XCTAssertEqual(opened.field.edit.selected, "news")
        opened.screen.type("cat")
        opened.screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(opened.name, "cat")
        XCTAssertEqual(Double(opened.layout.block.size.width), width("@catbot", in: opened), accuracy: 1)
    }

    func testTheLimitCountsOnlyTheText() throws {
        let opened = try open(#".prefix("t.me/").suffix("bot").limit(4)"#)
        for letter in ["n", "e", "w", "s", "x"] { opened.screen.type(letter) }
        XCTAssertEqual(opened.name, "news")
    }

    func testALongTextShowsThePrefixAtItsStartAndTheSuffixAtItsEnd() throws {
        let opened = try open(botName, name: "a_long_name_for_a_field", width: 90)
        func shown() -> ClosedRange<Double> {
            opened.screen.frame(size, scale: 1, time: 0)
            let left = opened.field.shift
            return left...left + Double(opened.layout.area.width)
        }
        let end = width("@a_long_name_for_a_fieldbot", in: opened)
        XCTAssertGreaterThan(end, Double(opened.layout.area.width))
        opened.press("end")
        XCTAssertTrue(shown().contains(end))
        opened.press("home")
        XCTAssertEqual(shown().lowerBound, 0)
        XCTAssertLessThanOrEqual(opened.layout.caret(0).maxX, opened.layout.area.maxX)
    }

    func testAPrefixWiderThanTheFieldLeavesTheCaretInView() throws {
        let opened = try open(#".prefix("https://t.me/addemoji/")"#, name: "news", width: 70)
        for key in ["home", "end"] {
            opened.press(key)
            let layout = opened.layout, caret = layout.caret(opened.field.edit.caret)
            XCTAssertGreaterThanOrEqual(caret.minX, layout.area.minX - 1, key)
            XCTAssertLessThanOrEqual(caret.maxX, layout.area.maxX + 1, key)
        }
    }

    func testAFieldOfSeveralLinesWrapsItsPrefixWithTheText() throws {
        let opened = try open(#".prefix("https://example.com/").lineLimit(4)"#, name: "one two three four five six", width: 120)
        let layout = opened.layout
        XCTAssertGreaterThan(layout.block.lines, 2)
        XCTAssertEqual(Double(opened.element.frame.height), Double(layout.block.lines) * layout.block.height + 12, accuracy: 0.5)
        var caret = opened.field.edit.length
        XCTAssertEqual(layout.edge(caret, end: true).offset, caret)
        for _ in 0..<layout.block.lines { caret = layout.step(caret, lines: -1).offset }
        XCTAssertEqual(caret, 0)
        XCTAssertEqual(layout.edge(0, end: false).offset, 0)
    }

    func testAPasswordAndALineBreakKeepTheTextOnItsLine() throws {
        let secret = try open(#".prefix("@").suffix("bot").secure()"#, name: "news")
        XCTAssertEqual(secret.layout.block.end(0), "••••".utf8.count)
        XCTAssertEqual(secret.layout.dots.count, 4)
        let broken = try open(#".prefix("a\nb").suffix("c\nd")"#, name: "news")
        XCTAssertEqual(Double(broken.layout.block.size.width), width("a bnewsc d", in: broken), accuracy: 1)
    }

    func testTheAffixesFollowARightToLeftText() throws {
        let opened = try open(#".prefix("@").suffix("!")"#, name: "שלום", rightToLeft: true)
        let layout = opened.layout
        XCTAssertGreaterThan(layout.caret(0).minX, layout.caret(4).minX)
        XCTAssertLessThan(Double(layout.caret(0).minX), Double(layout.area.maxX) - width("@", in: opened) + 2)
        opened.click(layout.area.maxX - 1)
        XCTAssertEqual(opened.field.edit.caret, 0)
    }
}
