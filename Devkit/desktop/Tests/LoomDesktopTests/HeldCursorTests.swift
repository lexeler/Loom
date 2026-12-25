@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class HeldCursorTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private let resize = CursorName.kind("resizeLeftRight"), hand = CursorName.kind("pointingHand"), arrow = CursorName.kind(""), beam = CursorName.kind("iBeam")
    private var time = 0.0

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { _, _ in true }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func shown(_ screen: Screen) -> UInt32? {
        time += 1
        screen.frame(size, scale: 1, time: time)
        return (screen.shownCursor ?? nil) ?? arrow
    }

    private func move(_ screen: Screen, _ x: Double, _ y: Double, held: Bool) -> UInt32? {
        screen.move(CGPoint(x: x, y: y), held: held)
        return shown(screen)
    }

    private func handle() throws -> Screen {
        try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 50).cursor("resizeLeftRight").onDrag {}
            Rect().frame(width: 200, height: 50).cursor("pointingHand").onTap {}
            Rect().frame(width: 200, height: 100)
        }
        """)
    }

    func testADraggedHandleKeepsItsPointerUntilTheButtonGoesUp() throws {
        let screen = try handle()
        XCTAssertEqual(move(screen, 20, 20, held: false), resize)
        screen.down(CGPoint(x: 20, y: 20), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(move(screen, 20, 70, held: true), resize)
        XCTAssertEqual(move(screen, 20, 150, held: true), resize)
        screen.exit()
        XCTAssertEqual(move(screen, 20, 70, held: true), resize)
        screen.up(CGPoint(x: 20, y: 70), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(shown(screen), hand)
        XCTAssertEqual(move(screen, 20, 150, held: false), arrow)
    }

    func testAPressBesideAHandleKeepsTheArrowOverIt() throws {
        let screen = try handle()
        XCTAssertEqual(move(screen, 20, 150, held: false), arrow)
        screen.down(CGPoint(x: 20, y: 150), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(move(screen, 20, 70, held: true), arrow)
        XCTAssertEqual(move(screen, 20, 20, held: true), arrow)
        XCTAssertEqual(move(screen, 20, 20, held: false), resize)
    }

    func testAPressThatIsTakenAwayFreesThePointer() throws {
        let screen = try handle()
        screen.down(CGPoint(x: 20, y: 20), button: 0, clicks: 1, modifiers: 0)
        screen.settlePress()
        screen.move(CGPoint(x: 20, y: 70), held: true)
        XCTAssertEqual(shown(screen), hand)
    }

    func testASelectionDraggedOffItsTextKeepsTheTextPointer() throws {
        prepareDesktopText()
        let screen = try open("""
        VStack(spacing: 0) {
            Text("Selectable words in a row").frame(width: 200, height: 50).selectable()
            Rect().frame(width: 200, height: 50).cursor("pointingHand").onTap {}
            Rect().frame(width: 200, height: 100)
        }
        """)
        let text = stride(from: 2.0, to: 50.0, by: 2).first { move(screen, 90, $0, held: false) == beam }
        let y = try XCTUnwrap(text)
        screen.down(CGPoint(x: 90, y: y), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(move(screen, 120, 70, held: true), beam)
        XCTAssertEqual(move(screen, 120, 150, held: true), beam)
        screen.up(CGPoint(x: 120, y: 150), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(shown(screen), arrow)
    }

    func testAHostedScreenKeepsThePointerOfItsHandle() throws {
        let window = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 40).cursor(\"pointingHand\"); Media(\"screen:child\").frame(width: 200, height: 160) }")
        let child = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 50).cursor(\"resizeLeftRight\").onDrag {}; Rect().frame(width: 200, height: 110) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        _ = shown(window)
        window.move(CGPoint(x: 20, y: 60), held: false)
        _ = shown(window)
        XCTAssertEqual(child.shownCursor, resize)
        window.down(CGPoint(x: 20, y: 60), button: 0, clicks: 1, modifiers: 0)
        window.move(CGPoint(x: 20, y: 20), held: true)
        _ = shown(window)
        XCTAssertEqual(child.shownCursor, resize)
        window.up(CGPoint(x: 20, y: 20), button: 0, clicks: 1, modifiers: 0)
        window.move(CGPoint(x: 20, y: 20), held: false)
        _ = shown(window)
        XCTAssertEqual(window.shownCursor, hand)
    }
}
