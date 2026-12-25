@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ScrollBarTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []
    private var time = 0.0

    private static let rows = """
    VStack(spacing: 0) {
        for row in range(25) key row {
            Rect().frame(width: 200, height: 40).onTap { emit("tap", row) }.onHover { emit("hover", row, hovering) }.onPress { emit("press", row) }.onDrag { emit("drag", row) }
        }.onMove { emit("move", from, to) }
    }
    """

    private func open(_ source: String, rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        events = []
        time = 0
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func list(_ modifiers: String = "") -> String { "ScrollView { \(Self.rows) }.fillWidth().fillHeight()\(modifiers)" }

    private func scroll(_ screen: Screen) throws -> Element {
        try XCTUnwrap(screen.hit(CGPoint(x: 100, y: 100)) { $0.kind == .scroll }?.element)
    }

    private func press(_ screen: Screen, _ x: Double, _ y: Double, modifiers: UInt32 = 0) { screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: modifiers) }
    private func drag(_ screen: Screen, _ x: Double, _ y: Double) { screen.move(CGPoint(x: x, y: y), held: true) }
    private func hover(_ screen: Screen, _ x: Double, _ y: Double) { screen.move(CGPoint(x: x, y: y), held: false) }
    private func release(_ screen: Screen, _ x: Double, _ y: Double) { screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0) }

    private func step(_ screen: Screen, _ seconds: Double = 1) {
        time += seconds
        screen.frame(size, scale: 1, time: time)
    }

    func testTheBarShowsWhileThePointerIsAtTheEdge() throws {
        let screen = try open(list()), scroll = try scroll(screen)
        hover(screen, 187, 100)
        XCTAssertNil(screen.bar.shown)
        XCTAssertEqual(events, ["hover 2 true"])
        hover(screen, 189, 100)
        step(screen, 10)
        XCTAssertTrue(screen.bar.shown === scroll)
        XCTAssertEqual(events, ["hover 2 true", "hover 2 false"])
        hover(screen, 100, 100)
        XCTAssertNil(screen.bar.shown)
        hover(screen, 195, 100)
        screen.exit()
        XCTAssertNil(screen.bar.shown)
    }

    func testTheKnobScrollsInProportionAlsoOutsideTheTrack() throws {
        let screen = try open(list()), scroll = try scroll(screen)
        XCTAssertEqual(ScrollBar.Track(scroll)?.knob, CGRect(x: 195, y: 0, width: 3, height: 40))
        press(screen, 195, 10)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        drag(screen, 195, 90)
        XCTAssertEqual(scroll.scrollOffset.y, 400, accuracy: 0.01)
        step(screen)
        XCTAssertEqual(scroll.scrollOffset.y, 400, accuracy: 0.01)
        drag(screen, 20, 50)
        XCTAssertEqual(scroll.scrollOffset.y, 200, accuracy: 0.01)
        screen.exit()
        drag(screen, 400, 900)
        XCTAssertEqual(scroll.scrollOffset.y, 800, accuracy: 0.01)
        XCTAssertTrue(screen.bar.shown === scroll)
        drag(screen, 100, 90)
        release(screen, 100, 90)
        XCTAssertNil(screen.bar.shown)
        XCTAssertEqual(events, ["hover 12 true"])
        drag(screen, 100, 160)
        step(screen)
        XCTAssertEqual(scroll.scrollOffset.y, 400, accuracy: 0.01)
    }

    func testAClickOnTheTrackPagesTowardsThePointer() throws {
        let screen = try open(list()), scroll = try scroll(screen)
        for offset in [176, 352] {
            press(screen, 195, 190)
            drag(screen, 195, 100)
            release(screen, 195, 190)
            step(screen)
            XCTAssertEqual(scroll.scrollOffset.y, CGFloat(offset))
        }
        for offset in [176, 0, 0] {
            press(screen, 195, 1)
            release(screen, 195, 1)
            step(screen)
            XCTAssertEqual(scroll.scrollOffset.y, CGFloat(offset))
        }
        press(screen, 195, 100, modifiers: 4)
        XCTAssertEqual(scroll.scrollOffset.y, 400, accuracy: 0.01)
        XCTAssertEqual(events, [])
    }

    func testAHiddenBarLeavesTheWholeWidthToTheRows() throws {
        for source in [list(".scrollIndicators(false)"), "ScrollView { Rect().frame(width: 200, height: 40).onTap { emit(\"tap\", 0) } }.fillWidth().fillHeight()"] {
            let screen = try open(source)
            hover(screen, 195, 20)
            XCTAssertNil(screen.bar.shown)
            press(screen, 195, 20)
            release(screen, 195, 20)
            XCTAssertEqual(events.last, "tap 0")
        }
    }

    func testInsetsShortenTheTrack() throws {
        let screen = try open(list(".scrollerInsets(top: 60, bottom: 36)")), scroll = try scroll(screen)
        XCTAssertEqual(ScrollBar.Track(scroll)?.knob, CGRect(x: 195, y: 60, width: 3, height: 24))
        press(screen, 195, 20)
        release(screen, 195, 20)
        XCTAssertEqual(events.last, "tap 0")
        press(screen, 195, 72)
        drag(screen, 195, 112)
        XCTAssertEqual(scroll.scrollOffset.y, 400, accuracy: 0.01)
    }

    func testTheBarStaysOnTheRightInARightToLeftScreen() throws {
        let screen = try open(list(), rightToLeft: true), scroll = try scroll(screen)
        press(screen, 5, 20)
        release(screen, 5, 20)
        XCTAssertEqual(events.last, "tap 0")
        press(screen, 195, 10)
        drag(screen, 195, 90)
        XCTAssertEqual(scroll.scrollOffset.y, 400, accuracy: 0.01)
    }

    func testTheKnobStaysUnderThePointerWhileALazyListGrows() throws {
        let screen = try open("""
        ScrollView { List(spacing: 0) { for row in range(400) key row { Rect().frame(width: 200, height: row < 40 ? 20 : 20 + row % 7 * 15) } } }.fillWidth().fillHeight()
        """)
        let scroll = try scroll(screen), before = scroll.contentSize.height
        press(screen, 195, 8)
        let start = try XCTUnwrap(ScrollBar.Track(scroll)), grab = (8 - start.knob.minY) / start.knob.height
        for y in stride(from: 20.0, through: 180, by: 20) {
            drag(screen, 195, y)
            for _ in 0..<4 { step(screen, 0.02) }
            let knob = try XCTUnwrap(ScrollBar.Track(scroll)).knob
            XCTAssertEqual(knob.minY + knob.height * grab, CGFloat(y), accuracy: 0.5)
        }
        XCTAssertNotEqual(scroll.contentSize.height, before)
        drag(screen, 195, 300)
        for _ in 0..<4 { step(screen, 0.02) }
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 0.5)
    }

    func testALostButtonOrAMissingViewEndsTheDrag() throws {
        let screen = try open("state shown = true\nif shown { \(list()) } else { Rect().fillWidth().fillHeight().onTap { emit(\"below\") } }")
        let scroll = try scroll(screen)
        press(screen, 195, 10)
        drag(screen, 195, 90)
        hover(screen, 100, 90)
        XCTAssertFalse(screen.bar.isPressed)
        drag(screen, 195, 160)
        XCTAssertEqual(scroll.scrollOffset.y, 400, accuracy: 0.01)
        release(screen, 195, 160)
        press(screen, 195, 90)
        XCTAssertNotNil(screen.bar.held)
        screen.show(["shown": .bool(false)])
        step(screen)
        XCTAssertNil(screen.bar.held)
        drag(screen, 195, 20)
        release(screen, 195, 20)
        XCTAssertEqual(scroll.scrollOffset.y, 400, accuracy: 0.01)
        XCTAssertFalse(events.contains("below"))
        press(screen, 195, 20)
        release(screen, 195, 20)
        XCTAssertEqual(events.last, "below")
    }

    func testAScrollAfterAPauseShowsTheIndicator() throws {
        let screen = try open(list()), scroll = try scroll(screen)
        var now = 0.0
        screen.clock.uptime = { now }
        func frame() {
            screen.frame(size, scale: 1, time: now)
        }
        frame()
        XCTAssertEqual(screen.indicator(scroll), 0)
        let steps: [() -> Void] = [{ screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: -20, precise: false) }, { screen.key("pagedown", modifiers: 0) }]
        for scrolls in steps {
            now += 5
            scrolls()
            frame()
            XCTAssertEqual(screen.indicator(scroll), 1)
            now += 1.15
            frame()
            XCTAssertEqual(screen.indicator(scroll), 0.5, accuracy: 0.001)
            now += 1
            frame()
            XCTAssertEqual(screen.indicator(scroll), 0)
        }
    }

    func testTheKnobShrinksWhileTheEdgeIsStretched() throws {
        let screen = try open(list()), scroll = try scroll(screen)
        screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: 40, precise: true)
        XCTAssertLessThan(scroll.scrollOffset.y, 0)
        let knob = try XCTUnwrap(ScrollBar.Track(scroll)).knob
        XCTAssertEqual(knob.height, 40 + scroll.scrollOffset.y, accuracy: 0.01)
        XCTAssertEqual(knob.minY, 0)
    }

    func testAViewAboveTheBarKeepsThePress() throws {
        let screen = try open("""
        ZStack(alignment: .topLeading) {
            \(list())
            VStack(spacing: 0) { Rect().frame(width: 200, height: 40).onTap { emit("above") }; Spacer() }.fillWidth().fillHeight()
        }
        """)
        let scroll = try scroll(screen)
        press(screen, 195, 12)
        release(screen, 195, 12)
        XCTAssertEqual(events.last, "above")
        press(screen, 195, 150)
        XCTAssertEqual(scroll.scrollOffset.y, 176)
    }

    func testAPressElsewhereKeepsThePointerOverTheBar() throws {
        prepareDesktopText()
        let screen = try open("ScrollView { Text(\"\(String(repeating: "word ", count: 400))\").selectable() }.fillWidth().fillHeight()")
        let scroll = try scroll(screen)
        press(screen, 20, 10)
        drag(screen, 195, 60)
        XCTAssertNil(screen.bar.shown)
        XCTAssertNotNil(screen.selectedText)
        release(screen, 195, 60)
        let selected = screen.selectedText
        press(screen, 195, 12)
        drag(screen, 100, 60)
        release(screen, 100, 60)
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
        XCTAssertEqual(screen.selectedText, selected)
    }

    func testTheBarOfAnEmbeddedScreenAndTheOneAroundIt() throws {
        let window = try open("HStack(spacing: 0) { Media(\"screen:child\").frame(width: 100, height: 200); ScrollView { Media(\"screen:other\").frame(width: 100, height: 1000) }.frame(width: 100, height: 200) }")
        let child = try open("ScrollView { Rect().frame(width: 100, height: 1000).onTap { emit(\"tap\") } }.fillWidth().fillHeight()")
        let other = try open("Rect().fillWidth().fillHeight().onTap { emit(\"other\") }")
        window.embedded = { $0 == "screen:child" ? child : $0 == "screen:other" ? other : nil }
        step(window)
        press(window, 95, 10)
        drag(window, 150, 90)
        XCTAssertNotNil(child.bar.held)
        hover(window, 150, 90)
        XCTAssertNil(child.bar.held)
        press(window, 195, 10)
        drag(window, 50, 90)
        release(window, 50, 90)
        let outer = try XCTUnwrap(window.hit(CGPoint(x: 150, y: 100)) { $0.kind == .scroll }?.element)
        XCTAssertEqual(outer.scrollOffset.y, 400, accuracy: 0.01)
        XCTAssertEqual(events, [])
    }

    func testTheBarOfAnEmbeddedScreenKeepsTheFocusAroundIt() throws {
        let window = try open("""
        state note = ""
        VStack(spacing: 0) {
            TextField("Note", text: $note).frame(width: 200, height: 40).onFocus { emit("focus", focused) }
            Media("screen:child").frame(width: 200, height: 160)
        }
        """)
        let child = try open(list())
        window.embedded = { $0 == "screen:child" ? child : nil }
        step(window)
        press(window, 100, 20)
        release(window, 100, 20)
        press(window, 195, 60)
        drag(window, 195, 120)
        XCTAssertNotNil(child.bar.held)
        release(window, 195, 120)
        XCTAssertEqual(events, ["focus true"])
    }

    func testFilesDroppedOnTheBarReachTheScreenBelow() throws {
        let window = try open("ScrollView { Media(\"screen:child\").frame(width: 200, height: 1000) }.fillWidth().fillHeight()")
        let child = try open("Rect().fillWidth().fillHeight().onDrop { emit(\"drop\", files.count) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        step(window)
        window.files = ["/tmp/a.png"]
        XCTAssertTrue(window.dropFiles(at: CGPoint(x: 195, y: 100)))
        XCTAssertEqual(events, ["drop 1"])
    }
}
