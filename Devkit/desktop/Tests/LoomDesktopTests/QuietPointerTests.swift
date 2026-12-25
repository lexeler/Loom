@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomUI
import XCTest

final class QuietPointerTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { _, _ in true }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func asks(_ screen: Screen, _ x: Double, _ y: Double) -> Bool {
        screen.move(CGPoint(x: x, y: y), held: false)
        return screen.awaitsFrame
    }

    private func check(_ source: String, inside: (Double, Double), again: (Double, Double), outside: (Double, Double), follows: Bool = false, line: UInt = #line) throws {
        let screen = try open(source)
        _ = asks(screen, outside.0, outside.1)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertFalse(asks(screen, outside.0 + 1, outside.1), "outside", line: line)
        XCTAssertTrue(asks(screen, inside.0, inside.1), "entering", line: line)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(asks(screen, again.0, again.1), follows, "inside", line: line)
        screen.frame(size, scale: 1, time: 3)
        XCTAssertTrue(asks(screen, outside.0, outside.1), "leaving", line: line)
        screen.frame(size, scale: 1, time: 4)
        XCTAssertFalse(asks(screen, outside.0, outside.1 + 1), "outside again", line: line)
    }

    private func half(_ view: String) -> String {
        "state position = 0\nVStack(spacing: 0) { \(view); Rect().frame(width: 200, height: 100) }"
    }

    func testAPlainViewAsksForOneFrameAtMost() throws {
        let screen = try open("VStack { Text(\"Title\"); Rect().frame(width: 200, height: 100).onTap { emit(\"tap\") } }")
        _ = asks(screen, 20, 20)
        screen.frame(size, scale: 1, time: 1)
        for i in 0..<100 { XCTAssertFalse(asks(screen, 20 + Double(i), 20 + Double(i % 7)), "\(i)") }
    }

    func testViewsWithAHoverLookAskWhenThePointerEntersAndLeaves() throws {
        try check(half("Rect().frame(width: 200, height: 100).hoverColor(.red)"), inside: (20, 20), again: (90, 70), outside: (20, 150))
        try check(half("Button { Text(\"Title\").hoverTint(\"#FF0000\") }.frame(width: 200, height: 100).onTap {}"), inside: (20, 20), again: (90, 70), outside: (20, 150))
        try check(half("Rect().frame(width: 200, height: 100).cursor(\"pointer\")"), inside: (20, 20), again: (90, 70), outside: (20, 150))
    }

    func testAViewAboveNativesKeepsTheArrowOverTheFieldUnderIt() throws {
        for (modifier, changes) in [("", true), (".aboveNatives()", false)] {
            let screen = try open(half("ZStack { SearchField(\"Find\").frame(width: 200, height: 100); Rect().fill(\"#336699\").frame(width: 200, height: 100)\(modifier) }"))
            _ = asks(screen, 20, 150)
            screen.frame(size, scale: 1, time: 1)
            XCTAssertEqual(asks(screen, 100, 50), changes, modifier)
        }
    }

    private func cursor(_ source: String, _ x: Double = 20, _ y: Double = 20) throws -> UInt32 {
        let screen = try open(half(source))
        screen.move(CGPoint(x: x, y: y), held: false)
        screen.frame(size, scale: 1, time: 1)
        return (screen.shownCursor ?? nil) ?? CursorName.kind("")
    }

    func testAButtonShowsTheHandOnlyWhenTheAppAsksForIt() throws {
        let old = LoomView.buttonPointer
        defer { LoomView.buttonPointer = old }
        let row = "Rect().frame(width: 200, height: 100).onTap { emit(\"tap\") }", hand = CursorName.kind("pointingHand"), arrow = CursorName.kind("")
        LoomView.buttonPointer = false
        XCTAssertEqual(try cursor(row), arrow)
        XCTAssertEqual(try cursor("\(row).cursor(\"pointer\")"), hand)
        LoomView.buttonPointer = true
        XCTAssertEqual(try cursor(row), hand)
        XCTAssertEqual(try cursor(row, 20, 150), arrow)
        XCTAssertEqual(try cursor("Button { Text(\"Title\") }.frame(width: 200, height: 100).onTap {}"), hand)
        XCTAssertEqual(try cursor("\(row).disabled(true)"), arrow)
        XCTAssertEqual(try cursor("\(row).accessibility(\"Row\", role: \"none\")"), arrow)
        XCTAssertEqual(try cursor("\(row).cursor(\"crosshair\")"), CursorName.kind("crosshair"))
        XCTAssertEqual(try cursor("ZStack { Rect().frame(width: 200, height: 100).cursor(\"crosshair\"); \(row) }"), hand)
        XCTAssertEqual(try cursor("ZStack { \(row); Rect().frame(width: 200, height: 100).cursor(\"crosshair\") }"), CursorName.kind("crosshair"))
    }

    func testAViewThatFollowsThePointerAsksForEveryMove() throws {
        let screen = try open(half("ZStack { Rect().frame(width: 100, height: 100).pointerTransform(reference: \"card\", translation: 10) }.frame(width: 200, height: 100).id(\"card\")"))
        for i in 0..<5 {
            XCTAssertTrue(asks(screen, 20 + Double(i), 20))
            screen.frame(size, scale: 1, time: Double(i + 1))
        }
    }

    func testAChartAsksForEveryMoveOverIt() throws {
        let days = "[1704067200.0, 1704153600.0, 1704240000.0]", series = "[[\"id\": \"y\", \"name\": \"Joined\", \"color\": \"#34C759\", \"values\": [1.0, 2.0, 3.0]]]"
        let chart = "Chart(type: .line, series: \(series), x: \(days))"
        try check(half("\(chart).frame(width: 200, height: 100)"), inside: (60, 40), again: (90, 40), outside: (20, 150), follows: true)
        let pair = "\(chart).frame(width: 100, height: 100)"
        try check(half("HStack(spacing: 0) { \(pair); \(pair) }"), inside: (50, 40), again: (150, 40), outside: (20, 150), follows: true)
    }

    func testATooltipAsksWhenItStartsWaitingAndWhileItIsShown() throws {
        let screen = try open(half("Rect().frame(width: 200, height: 100).tooltip(\"Tip\")"))
        _ = asks(screen, 20, 150)
        screen.frame(size, scale: 1, time: 0.05)
        XCTAssertTrue(asks(screen, 20, 20))
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertFalse(asks(screen, 25, 20))
        screen.frame(size, scale: 1, time: 1.5)
        XCTAssertNotNil(screen.tooltip)
        XCTAssertFalse(asks(screen, 30, 20))
        screen.frame(size, scale: 1, time: 1.6)
        XCTAssertTrue(asks(screen, 30, 150))
        XCTAssertNil(screen.tooltip)
        screen.frame(size, scale: 1, time: 1.7)
        XCTAssertFalse(asks(screen, 40, 150))
    }

    func testTheScrollBarAsksWhenItShowsAndHides() throws {
        let source = "ScrollView { VStack(spacing: 0) { Rect().frame(width: 200, height: 800) } }.frame(width: 200, height: 200)"
        try check(source, inside: (195, 20), again: (195, 90), outside: (20, 150))
    }

    func testAPressedViewAsksUntilItIsReleased() throws {
        let screen = try open(half("Rect().frame(width: 200, height: 100).onTap { emit(\"tap\") }.pressColor(.red)")), p = CGPoint(x: 20, y: 20)
        _ = asks(screen, 20, 20)
        screen.down(p, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertNotNil(screen.painter.pressed)
        screen.move(CGPoint(x: 21, y: 20), held: false)
        XCTAssertNil(screen.painter.pressed)
    }

    func testHandlersOfThePointerAskForAFrame() throws {
        for (view, everyMove) in [("Rect().frame(width: 200, height: 100).onHover { emit(\"hover\", hovering) }", false),
                                  ("Rect().frame(width: 200, height: 100).onHover { emit(\"hover\", x, y) }", true),
                                  ("Slider(position, min: 0, max: 100, lineWidth: 3).linear([\"live\": false]).frame(width: 200, height: 100).onScrub { emit(\"scrub\", phase, value) }", true)] {
            try check(half(view), inside: (20, 50), again: (90, 50), outside: (20, 150), follows: everyMove)
        }
    }

    func testAMoveWithAHeldButtonAlwaysAsks() throws {
        let screen = try open(half("Rect().frame(width: 200, height: 100)"))
        _ = asks(screen, 20, 20)
        screen.frame(size, scale: 1, time: 1)
        screen.down(CGPoint(x: 20, y: 20), button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 2)
        screen.move(CGPoint(x: 21, y: 20), held: true)
        XCTAssertTrue(screen.awaitsFrame)
    }

    func testAnEmbeddedScreenAsksForItself() throws {
        let window = try open("VStack(spacing: 0) { Media(\"screen:child\").frame(width: 200, height: 100); Rect().frame(width: 200, height: 100) }")
        let child = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 50).hoverColor(.red); Rect().frame(width: 200, height: 50) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 20, y: 150), held: false)
        window.frame(size, scale: 1, time: 1)
        window.move(CGPoint(x: 20, y: 75), held: false)
        XCTAssertTrue(child.awaitsFrame)
        window.frame(size, scale: 1, time: 2)
        window.move(CGPoint(x: 25, y: 75), held: false)
        XCTAssertFalse(child.awaitsFrame)
        window.move(CGPoint(x: 25, y: 25), held: false)
        XCTAssertTrue(child.awaitsFrame)
        window.frame(size, scale: 1, time: 3)
        window.move(CGPoint(x: 25, y: 150), held: false)
        XCTAssertTrue(window.awaitsFrame)
        XCTAssertNil(child.painter.hoverColored)
    }
}
