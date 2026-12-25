@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class PointerPerspectiveTests: XCTestCase {
    private let size = CGSize(width: 240, height: 160)
    private let tilt = ".transform(matrix: [1, 0, 0, -0.004, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])"
    private var events: [[Double]] = []

    override class func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    private func open(_ body: String, states: String = "") throws -> Screen {
        events = []
        let screen = try Screen(document: LoomCompiler.compile("\(states)\nZStack {\n\(body)\n}.fillWidth().fillHeight()"), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        screen.emitted = { _, args in
            self.events.append(args.compactMap(\.asDouble))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func drawn(_ x: Double, _ y: Double) -> CGPoint {
        let across = x - 50, down = y - 30, depth = 1 - 0.004 * across
        return CGPoint(x: 120 + across / depth, y: 80 + down / depth)
    }

    private func click(_ screen: Screen, _ p: CGPoint) {
        screen.move(p, held: false)
        screen.down(p, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
        screen.up(p, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
    }

    func testAClickLandsOnTheViewAsItIsDrawn() throws {
        let screen = try open("Rect().fill(\"red\").frame(width: 100, height: 60).onTap { emit(\"tap\", x, y) }\(tilt)")
        for (x, y) in [(1.0, 1.0), (1, 59), (50, 30), (99, 1), (99, 59), (80, 20)] {
            events = []
            click(screen, drawn(x, y))
            XCTAssertEqual(events.count, 1, "\(x) \(y)")
            XCTAssertEqual(events.first?[0] ?? -1, x, accuracy: 0.01)
            XCTAssertEqual(events.first?[1] ?? -1, y, accuracy: 0.01)
        }
        events = []
        for (x, y) in [(-2.0, 30.0), (102, 30), (2, -2), (2, 62), (98, -2), (98, 62)] { click(screen, drawn(x, y)) }
        XCTAssertEqual(events, [])
    }

    func testAViewInsideATiltedCardGetsItsOwnPoint() throws {
        let screen = try open("""
        ZStack(alignment: .topLeading) {
        Rect().fill("red").frame(width: 30, height: 20).offset(x: 60, y: 30).onTap { emit("tap", x, y) }.onPress { emit("press", x, y) }
        }.frame(width: 100, height: 60)\(tilt)
        """)
        click(screen, drawn(85, 45))
        XCTAssertEqual(events.count, 3)
        for event in events {
            XCTAssertEqual(event[0], 25, accuracy: 0.01)
            XCTAssertEqual(event[1], 15, accuracy: 0.01)
        }
    }

    func testASliderOnATiltedCardTakesTheValueUnderThePointer() throws {
        func value(_ look: String, _ p: CGPoint) throws -> Double {
            let screen = try open("Slider(value: $level, min: 0, max: 1).frame(width: 100, height: 60)\(look)", states: "state level = 0.5")
            click(screen, p)
            return try XCTUnwrap(screen.runtime.value(of: "level")?.asDouble)
        }
        for x in [10.0, 25, 70, 90] {
            let flat = try value("", CGPoint(x: 70 + x, y: 80))
            XCTAssertNotEqual(flat, 0.5)
            XCTAssertEqual(try value(tilt, drawn(x, 30)), flat, accuracy: 0.001, "\(x)")
        }
    }

    func testABusyListDoesNotScroll() throws {
        for (look, offset) in [("", 40.0), (".busy(true)", 0)] {
            let screen = try open("ScrollView(offset: $top) {\nRect().fill(\"red\").frame(width: 60, height: 400)\n}.frame(width: 100, height: 60)\(look)", states: "state top = 0.0")
            screen.move(CGPoint(x: 120, y: 80), held: false)
            _ = screen.scroll(CGPoint(x: 120, y: 80), dx: 0, dy: -40, precise: true)
            screen.frame(size, scale: 1, time: 0)
            XCTAssertEqual(screen.runtime.value(of: "top")?.asDouble, offset, look)
        }
    }
}
