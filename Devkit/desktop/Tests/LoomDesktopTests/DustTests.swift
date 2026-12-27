@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class DustTests: DesktopTextTestCase {
    func testDustCoversOnlyWhatTheWindowShows() {
        let line = CGRect(x: 10, y: 10, width: 80, height: 16), below = CGRect(x: 10, y: 300, width: 80, height: 16)
        XCTAssertEqual(Dust([line, below], on: Canvas(), in: CGRect(x: 0, y: 0, width: 100, height: 100)).patches.map(\.rect), [line.insetBy(dx: 2, dy: 2)])
        var canvas = Canvas()
        canvas.t = Affine.translation(0, 500)
        XCTAssertEqual(Dust([line, below], on: canvas, in: CGRect(x: 0, y: 500, width: 100, height: 100)).patches.map(\.rect), [line.insetBy(dx: 2, dy: 2)])
    }

    override var size: CGSize { CGSize(width: 300, height: 100) }
    private let middle = CGPoint(x: 150, y: 50)

    private func spoiler(_ text: String, state: String = "", parent: String = "", above: String = "") throws -> Screen {
        let source = """
        \(state)
        ZStack {
        VStack {
            \(text).font(size: 40).frame(width: 300, height: 100).textAlign(.center)
                .onTextAction { emit("action", phase, id) }.onLink { emit("link", url) }
        }\(parent)
        \(above)
        }
        """
        let screen = try make(source)
        screen.type.rects = { _, _, _ in [CGRect(x: 100, y: -50, width: 100, height: 101)] }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    func testAClickRevealsASpoilerOnce() throws {
        let screen = try spoiler("Text { Span(\"MMMM\").spoiler() }")
        let beside = CGPoint(x: 50, y: 50)
        screen.click(beside)
        screen.click(middle, to: beside)
        XCTAssertEqual(events, [])
        screen.click(middle)
        XCTAssertEqual(events, ["action reveal spoiler"])
        screen.frame(size, scale: 1, time: 1)
        screen.click(middle)
        XCTAssertEqual(events, ["action reveal spoiler"])
    }

    func testAHiddenLinkOpensOnlyAfterItIsRevealed() throws {
        let screen = try spoiler("Text { Span(\"MMMM\").link(\"https://example.com\").spoiler() }")
        screen.click(middle)
        XCTAssertEqual(events, ["action reveal spoiler"])
        screen.frame(size, scale: 1, time: 1)
        screen.click(middle)
        XCTAssertEqual(events, ["action reveal spoiler", "link https://example.com"])
    }

    func testASpoilerUnderATapAreaIsRevealedBeforeTheAreaIsTapped() throws {
        let area = "Rect().background(\"clear\").frame(width: 300, height: 100).onTap { emit(\"card\") }"
        let screen = try spoiler("Text { Span(\"MMMM\").spoiler() }", above: area)
        screen.click(middle)
        XCTAssertEqual(events, ["action reveal spoiler"])
        screen.frame(size, scale: 1, time: 1)
        screen.click(middle)
        screen.click(CGPoint(x: 50, y: 50))
        XCTAssertEqual(events, ["action reveal spoiler", "card", "card"])
    }

    func testReleasingOverASpoilerDoesNotOpenTheLinkAboveIt() throws {
        let screen = try spoiler("Text { Span(\"Terms\").link(\"terms\"); Span(\"Hidden\").spoiler() }")
        screen.type.rects = { block, mark, _ in
            let boundary = 50 - max(0, ((100 - block.size.height) / 2).rounded())
            return [CGRect(x: 100, y: mark.spoiler ? boundary : boundary - 10, width: 100, height: 10)]
        }
        let above = CGPoint(x: 150, y: 49.5), below = CGPoint(x: 150, y: 50.5)
        screen.click(above, to: below)
        XCTAssertEqual(events, [])
        screen.click(above)
        screen.click(below)
        XCTAssertEqual(events, ["link terms", "action reveal spoiler"])
    }

    func testAHoldOnAHiddenLinkDoesNotReachTheParent() throws {
        let screen = try spoiler("Text { Span(\"MMMM\").link(\"terms\").spoiler() }", parent: ".onLongPress { emit(\"hold\") }")
        XCTAssertEqual(screen.holdDelay(CGPoint(x: 50, y: 50)), 0.35)
        XCTAssertNil(screen.holdDelay(middle))
        screen.hold(middle)
        XCTAssertEqual(events, [])
        screen.click(middle)
        XCTAssertEqual(events, ["action reveal spoiler"])
    }

    func testALinkConcealedDuringAPressNeedsANewClickToReveal() throws {
        let screen = try spoiler("Text(message).markdown(.rich)", state: "state message = \"[MMMM](https://example.com)\"")
        screen.click(middle)
        XCTAssertEqual(events, ["link https://example.com"])
        events = []

        screen.down(middle, button: 0, clicks: 1, modifiers: 0)
        screen.change(0) { $0.set("message", .string("||[MMMM](https://example.com)||")) }
        screen.frame(size, scale: 1, time: 1)
        screen.up(middle, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, [])
        events = []

        screen.click(middle)
        XCTAssertEqual(events, ["action reveal spoiler"])
        screen.frame(size, scale: 1, time: 2)
        screen.click(middle)
        XCTAssertEqual(events, ["action reveal spoiler", "link https://example.com"])
    }

    func testReplacingTextConcealsTheReturningSpoiler() throws {
        for (replacement, shown) in [("||NNNN||", [0.0]), ("NNNN", []), ("MMMM", []), ("M||MM||M", [0.0])] {
            let screen = try spoiler("Text(message).markdown(.rich).id(\"label\")", state: "state message = \"||MMMM||\"")
            let text = try element(screen, "label")
            screen.click(middle)
            screen.frame(size, scale: 1, time: 1)
            XCTAssertEqual(screen.type.content(text).marks.first?.shown, 1)

            screen.change(0) { $0.set("message", .string(replacement)) }
            screen.frame(size, scale: 1, time: 2)
            XCTAssertTrue(text === find(screen, "label"))
            XCTAssertEqual(text.style.rawText, replacement)
            XCTAssertEqual(screen.type.content(text).marks.map(\.shown), shown, replacement)

            screen.change(0) { $0.set("message", .string("||MMMM||")) }
            screen.frame(size, scale: 1, time: 3)
            XCTAssertEqual(screen.type.content(text).marks.first?.shown, 0, replacement)
            screen.click(middle)
            XCTAssertEqual(events, ["action reveal spoiler", "action reveal spoiler"], replacement)
        }
    }

    private func textRuntime(_ source: String) throws -> (LoomRuntime, Element, Typesetter) {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if $0.kind == .text { found = $0 } }
        return (runtime, try XCTUnwrap(found), try typesetter())
    }

    func testMeasuringTextDoesNotRetireThePaintedSpoiler() throws {
        let (runtime, text, type) = try textRuntime("state message = \"||MMMM MMMM MMMM||\"\nVStack { Text(message).markdown(.rich) }")
        type.spoilers.reveal(text)
        type.spoilers.time = Spoilers.duration
        XCTAssertEqual(type.content(text, drawing: true).marks.map(\.shown), [1])

        runtime.set("message", .string("||NNNN||"))
        _ = runtime.flush()
        XCTAssertEqual(text.textRuns.string, "NNNN")
        _ = type.measureText(text, maxWidth: 60)
        runtime.set("message", .string("||MMMM MMMM MMMM||"))
        _ = runtime.flush()

        _ = type.measureText(text, maxWidth: 30)
        XCTAssertEqual(type.content(text, drawing: true).marks.map(\.shown), [1])
    }

    func testReplacingAnAttachmentConcealsTheNewImage() throws {
        let screen = try open("state asset = \"icon.one\"\nVStack { Text { Span(\"MMMM\").image(asset).spoiler() }.id(\"label\") }")
        let text = try element(screen, "label")
        screen.type.spoilers.reveal(text)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(screen.type.content(text).marks.first?.shown, 1)

        screen.change(0) { $0.set("asset", .string("icon.two")) }
        screen.frame(size, scale: 1, time: 2)
        let mark = try XCTUnwrap(screen.type.content(text).marks.first)
        XCTAssertEqual(mark.image, "icon.two")
        XCTAssertEqual(mark.shown, 0)
    }

    func testHiddenTextHasNoInkUntilItIsRevealed() throws {
        let (_, label, type) = try textRuntime("VStack { Text { Span(\"Code \"); Span(\"1234\").background(.red).spoiler() } }")
        XCTAssertEqual(type.content(label).spans.map(\.ink.a), [1, 0])
        XCTAssertEqual(type.content(label).backgrounds.map(\.color.a), [0])
        type.spoilers.reveal(label)
        type.spoilers.time = Spoilers.duration
        XCTAssertEqual(type.content(label).spans.map(\.ink.a), [1, 1])
        XCTAssertEqual(type.content(label).backgrounds.map(\.color.a), [1])
    }
}
