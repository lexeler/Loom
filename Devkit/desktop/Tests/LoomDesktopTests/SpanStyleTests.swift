@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class SpanStyleTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    private func faces(_ text: String) throws -> [Face] {
        let size = CGSize(width: 300, height: 100)
        let screen = try Screen(document: LoomCompiler.compile("VStack { \(text) }"), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        var found: Element?
        screen.change(0) { $0.root.forEachDescendant { if $0.kind == .text { found = $0 } } }
        return screen.type.content(try XCTUnwrap(found)).spans.map(\.face)
    }

    func testAStyleTheThemeDoesNotKnowIsIgnored() throws {
        let faces = try faces("""
        Text(spans: [["text": "a"], ["text": "b", "style": "hostTitle"], ["text": "c", "style": "hostTitle", "weight": "bold"], ["text": "d", "style": "caption"]]).font(size: 24, weight: .medium)
        """)
        XCTAssertEqual(faces.map(\.size), [24, 24, 24, 11])
        XCTAssertEqual(faces.map(\.weight), ["medium", "medium", "bold", "regular"].map(Palette.weight))
    }

    func testCodeIsOnePointSmallerThanItsText() throws {
        let faces = try faces("Text(\"Run `npm i` now\").markdown(.rich).font(size: 20)")
        XCTAssertEqual(faces.map(\.size), [20, 19, 20])
        XCTAssertEqual(faces.map(\.family), [Palette.system, Palette.monospaced, Palette.system])
        XCTAssertEqual(try self.faces("Text { Span(\"a\").code(); Span(\"b\").code().fontSize(9); Span(\"c\").monospaced() }").map(\.size), [12, 9, 13])
    }

    func testAPictureKeepsItsOwnSizeAndAnEmojiFillsItsPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("page.loom"), media = folder.appendingPathComponent("media.json")
        try "Text { Span(\"#\").image(\"badge\"); Span(\"🙂\").emoji(\"smile\"); Span(\"🙂\").emoji(\"tall\") }.font(size: 16)".write(to: page, atomically: true, encoding: .utf8)
        try "{\"badge\": \"badge.png\", \"smile\": \"smile.png\", \"tall\": \"tall.png\"}".write(to: media, atomically: true, encoding: .utf8)
        let options = try Options([page.path, "--media", media.path, "--shot", folder.appendingPathComponent("shot.png").path])
        let screen = try Screen(options)
        for name in ["badge", "smile"] { _ = screen.images.picture(name) }
        let tall = screen.images.picture("tall")
        screen.images.probe = { (1, $0 == tall ? CGSize(width: 20, height: 40) : CGSize(width: 80, height: 60)) }
        var pictures: [String: CGRect] = [:]
        screen.draw { name, _, rect in pictures[name] = rect; return true }
        XCTAssertTrue(try Desktop.run(screen, options))
        XCTAssertEqual(pictures["badge"]?.size, CGSize(width: 80, height: 60))
        let face = screen.type.palette.face(FontSpec(size: 16)), metrics = screen.type.shaper.metrics(face)
        let advance = screen.type.shaper.width(of: "🙂", style: screen.type.shaper.style(face))
        let place = LoomInlineMediaFrame.rect(from: 80, to: 80 + CGFloat(advance), ascent: CGFloat(metrics.ascent), descent: CGFloat(metrics.descent)).size
        XCTAssertEqual(pictures["smile"]?.size, place)
        XCTAssertEqual(try XCTUnwrap(pictures["tall"]).width, place.width, accuracy: 2)
        XCTAssertEqual(pictures["tall"]?.height, place.height)
    }

    func testWordsAfterACustomEmojiStandWhereTheyStandAfterItsCharacter() throws {
        func width(_ spans: String) throws -> CGFloat {
            let screen = try Screen(document: LoomCompiler.compile("VStack { Text { \(spans) } }"), title: "", size: CGSize(width: 300, height: 100), state: [:])
            screen.frame(CGSize(width: 300, height: 100), scale: 1, time: 0)
            var found: Element?
            screen.change(0) { $0.root.forEachDescendant { if $0.kind == .text { found = $0 } } }
            return screen.type.measureText(try XCTUnwrap(found), maxWidth: .infinity).width
        }
        for (placeholder, look) in [("🙂", ""), ("🤡", ".fontSize(24)"), ("👩‍👩‍👧", ".fontSize(9)"), ("#", ".fontWeight(.bold)"), ("🙂", ".kerning(3)")] {
            let plain = try width("Span(\"a\"); Span(\"\(placeholder)\")\(look); Span(\" b\")")
            XCTAssertEqual(try width("Span(\"a\"); Span(\"\(placeholder)\")\(look).emoji(\"5\"); Span(\" b\")"), plain, accuracy: 1, placeholder + look)
            XCTAssertEqual(try width("Span(\"a\"); Span(\"\(placeholder)\")\(look).image(\"missing\"); Span(\" b\")"), plain, accuracy: 1, placeholder + look)
        }
    }

    func testACutLineShowsOnlyTheEmojiThatIsLeft() throws {
        func shown(_ mode: String) throws -> [String: CGRect] {
            let size = CGSize(width: 90, height: 60)
            let screen = try Screen(document: LoomCompiler.compile("""
            VStack(alignment: .leading) {
                Text { Span("🙂").emoji("first"); Span("a long line of words"); Span("🙂").emoji("last") }.lineLimit(1).truncation(.\(mode)).frame(width: 90)
            }
            """), title: "", size: size, state: [:])
            var frames: [String: CGRect] = [:]
            screen.draw { name, _, rect in frames[name] = rect; return true }
            screen.frame(size, scale: 1, time: 0)
            return frames
        }
        XCTAssertEqual(try shown("tail").keys.sorted(), ["first"])
        XCTAssertEqual(try shown("head").keys.sorted(), ["last"])
        XCTAssertEqual(try shown("middle").keys.sorted(), ["first", "last"])
        XCTAssertLessThan(try XCTUnwrap(shown("middle")["first"]).maxX, try XCTUnwrap(shown("middle")["last"]).minX)
    }

    func testALargeEmojiFillsTheHeightOfItsLine() throws {
        let size = CGSize(width: 200, height: 80)
        let screen = try Screen(document: LoomCompiler.compile("VStack { Text { Span(\"a \"); Span(\"🙂\").emoji(\"5\").fontSize(30) }.font(size: 13) }"), title: "", size: size, state: [:])
        var frame = CGRect.null
        screen.draw { _, _, rect in frame = rect; return true }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertGreaterThan(frame.height, 30)
    }

    func testADesignWinsOverMonospaced() throws {
        func family(_ style: String) throws -> String { try XCTUnwrap(faces("Text(\"1.5x\")\(style)").first).family }
        XCTAssertEqual(try family(".font(size: 13, weight: .semibold, design: .rounded).monospaced()"), Palette.rounded)
        XCTAssertEqual(try family(".font(size: 13, design: .serif).monospaced()"), Palette.serif)
        XCTAssertEqual(try family(".font(size: 13).monospaced()"), Palette.monospaced)
        XCTAssertEqual(try family(".font(size: 13, design: .monospaced)"), Palette.monospaced)
    }
}
