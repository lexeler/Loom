@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class WindowInputTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []

    private func open(_ source: String, _ name: String = "") throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("""
        on windowInput(kind, dx, dy, phase, precise, over, momentum) { emit("input", kind, dx, dy, phase, precise, over, momentum) }
        \(source)
        """), title: "", size: size, state: [:])
        screen.emitted = { event, arguments in
            self.events.append(((name.isEmpty ? [] : [name]) + (event == "input" ? [] : [event]) + arguments.map(\.text)).joined(separator: " "))
            return true
        }
        return screen
    }

    private func press(_ screen: Screen, _ x: Double, _ y: Double, _ button: UInt32) {
        screen.down(CGPoint(x: x, y: y), button: button, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: x, y: y), button: button, clicks: 1, modifiers: 0)
    }

    func testWheelsAndClicksArriveBeforeTheirViewsGetThem() throws {
        let screen = try open("""
        ScrollView { VStack(spacing: 0) {
            Rect().frame(width: 200, height: 100).onTap { emit("tap") }.onMenu { emit("menu") }
            Rect().frame(width: 200, height: 900)
        } }.fillWidth().fillHeight()
        """)
        screen.frame(size, scale: 1, time: 0)
        press(screen, 50, 50, 0)
        press(screen, 50, 50, 1)
        press(screen, 50, 50, 2)
        XCTAssertEqual(events, ["press 0 0  false true false", "tap", "menu 0 0  false true false", "menu"])
        events = []
        screen.scroll(CGPoint(x: 50, y: 50), dx: 0, dy: -20, precise: true)
        screen.scroll(CGPoint(x: 50, y: 50), dx: 0, dy: -40, precise: false)
        XCTAssertTrue(screen.glide(CGPoint(x: 50, y: 50), dx: 0, dy: -10))
        XCTAssertEqual(events, ["scroll 0 -20 began true true false", "scroll 0 -1  false true false", "scroll 0 -10  true true true"])
        XCTAssertEqual(screen.hit(CGPoint(x: 50, y: 50)) { $0.kind == .scroll }?.element.scrollOffset.y, 70)
    }

    func testAnEmbeddedScreenHearsTheWholeWindow() throws {
        let window = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 100); Media(\"screen:child\").frame(width: 200, height: 100) }", "window")
        let child = try open("Rect().fillWidth().fillHeight()", "child")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        press(window, 50, 50, 0)
        press(window, 50, 150, 0)
        XCTAssertEqual(events, ["window press 0 0  false true false", "child press 0 0  false false false", "window press 0 0  false true false", "child press 0 0  false true false"])
    }
}
