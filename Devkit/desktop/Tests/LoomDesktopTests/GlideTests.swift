@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class GlideTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private let point = CGPoint(x: 100, y: 50)
    private var events: [String] = []
    private var now = 0.0

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        now = 0
        screen.clock.uptime = { [unowned self] in self.now }
        screen.emitted = { name, arguments in
            self.events.append(([name] + arguments.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func flick(_ screen: Screen, dx: Double = 0, dy: Double = 0) -> Bool {
        for _ in 0..<4 {
            now += 0.01
            _ = screen.scroll(point, dx: dx / 4, dy: dy / 4, precise: true)
        }
        return screen.lift()
    }

    private func glide(_ screen: Screen, dx: Double = 0, dy: Double = 0, steps: Int = 60) -> Int {
        for step in 1...steps {
            now += 1.0 / 60
            guard screen.glide(point, dx: dx, dy: dy) else { return step }
        }
        return steps
    }

    private func offset(_ screen: Screen, _ id: String) -> CGFloat { screen.runtime.root.find(id)?.scrollOffset.y ?? -1 }

    private let nested = """
    ScrollView { VStack(spacing: 0) {
        ScrollView { Rect().frame(width: 200, height: 250) }.id("inner").frame(width: 200, height: 100)
        Rect().frame(width: 200, height: 600)
    } }.id("outer")
    """

    func testAGlideStopsAtTheEndOfTheContent() throws {
        let screen = try open("ScrollView { Rect().frame(width: 200, height: 300) }.id(\"list\")")
        XCTAssertFalse(flick(screen, dy: -40))
        XCTAssertEqual(glide(screen, dy: -25), 3)
        XCTAssertEqual(offset(screen, "list"), 100)
        XCTAssertFalse(screen.glide(point, dx: 0, dy: 25))
        XCTAssertEqual(offset(screen, "list"), 100)
    }

    func testAGlideStaysInTheViewOfItsGesture() throws {
        let screen = try open(nested)
        XCTAssertFalse(flick(screen, dy: -100))
        XCTAssertEqual(glide(screen, dy: -20), 3)
        XCTAssertEqual(offset(screen, "inner"), 150)
        XCTAssertEqual(offset(screen, "outer"), 0)
        now += 1
        XCTAssertFalse(flick(screen, dy: -40))
        XCTAssertEqual(glide(screen, dy: -10, steps: 5), 5)
        XCTAssertEqual(offset(screen, "outer"), 90)
    }

    func testAViewThatArrivesUnderThePointerGetsNoGlide() throws {
        let screen = try open("""
        ScrollView { VStack(spacing: 0) {
            Rect().frame(width: 200, height: 100)
            Rect().frame(width: 200, height: 300).onScroll { emit("wheel", phase + "/" + momentumPhase, momentum) }
            Rect().frame(width: 200, height: 600)
        } }.id("list")
        """)
        XCTAssertFalse(flick(screen, dy: -40))
        XCTAssertEqual(glide(screen, dy: -10, steps: 10), 10)
        XCTAssertEqual(events, [])
        XCTAssertEqual(offset(screen, "list"), 140)
        now += 1
        XCTAssertFalse(flick(screen, dy: -40))
        XCTAssertEqual(glide(screen, dy: -10, steps: 2), 2)
        XCTAssertFalse(screen.glide(point, dx: 0, dy: 0))
        XCTAssertFalse(screen.glide(point, dx: 0, dy: 0))
        let fingers = ["wheel began/ false"] + Array(repeating: "wheel changed/ false", count: 3) + ["wheel ended/ false"], inertia = ["wheel /began true", "wheel /changed true", "wheel /ended true"]
        XCTAssertEqual(events, fingers + inertia)
        XCTAssertEqual(offset(screen, "list"), 140)
        events = []
        XCTAssertFalse(flick(screen, dy: -40))
        XCTAssertEqual(glide(screen, dy: -10, steps: 2), 2)
        XCTAssertFalse(flick(screen, dy: -40))
        XCTAssertEqual(events, fingers + inertia + fingers)
    }

    func testFingersThatCrossIntoTheOuterListGlideThere() throws {
        let screen = try open(nested)
        XCTAssertFalse(flick(screen, dy: -200))
        XCTAssertEqual(offset(screen, "inner"), 150)
        XCTAssertEqual(offset(screen, "outer"), 50)
        XCTAssertEqual(glide(screen, dy: -10, steps: 5), 5)
        XCTAssertEqual(offset(screen, "outer"), 100)
    }

    func testAGlideEndsWhenItsViewIsGone() throws {
        let screen = try open("""
        state gone = false
        on hide() { gone = true }
        VStack { Rect().frame(width: 200, height: 200).onScroll { emit("wheel") } }.hidden(gone)
        """)
        XCTAssertFalse(flick(screen, dy: -40))
        XCTAssertEqual(glide(screen, dy: -10, steps: 2), 2)
        XCTAssertEqual(events.count, 7)
        screen.send("hide")
        screen.frame(size, scale: 1, time: now)
        XCTAssertFalse(screen.glide(point, dx: 0, dy: -10))
        XCTAssertEqual(events.count, 7)

        let window = try open("Media(\"screen:child\").frame(width: 200, height: 200)")
        let child = try open("ScrollView { Rect().frame(width: 200, height: 900) }.id(\"inner\")")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        XCTAssertFalse(flick(window, dy: -40))
        XCTAssertEqual(glide(window, dy: -10, steps: 2), 2)
        window.embedded = { _ in nil }
        window.frame(size, scale: 1, time: now)
        XCTAssertFalse(window.glide(point, dx: 0, dy: -10))
        XCTAssertEqual(offset(child, "inner"), 60)
    }

    func testAnEmbeddedScreenKeepsItsGlide() throws {
        let window = try open("ScrollView { VStack(spacing: 0) { Media(\"screen:child\").frame(width: 200, height: 100)\nRect().frame(width: 200, height: 600) } }.id(\"outer\")")
        let child = try open("ScrollView { Rect().frame(width: 200, height: 250) }.id(\"inner\")")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        XCTAssertFalse(flick(window, dy: -100))
        XCTAssertEqual(glide(window, dy: -20), 3)
        XCTAssertEqual(offset(child, "inner"), 150)
        XCTAssertEqual(offset(window, "outer"), 0)
    }

    func testAPagerSettlesWhenTheFingersLift() throws {
        let source = """
        state page = 0
        Pager(selection: $page) { Rect()\nRect()\nRect() }.frame(width: 200, height: 200).onChange { emit("page", newValue) }
        """
        for (dx, page) in [(-30.0, ["page 1"]), (-3, []), (30, [])] {
            let screen = try open(source)
            events = []
            XCTAssertEqual(flick(screen, dx: dx), dx < 0)
            XCTAssertEqual(events, page)
            XCTAssertFalse(screen.glide(point, dx: dx, dy: 0))
            now += 1
            screen.frame(size, scale: 1, time: now)
            XCTAssertEqual(events, page)
        }
    }

    func testReducedMotionHasNoGlide() throws {
        let known = LoomStandardLibrary.reduceMotionOverride
        defer { LoomStandardLibrary.reduceMotionOverride = known }
        LoomStandardLibrary.reduceMotionOverride = true
        let screen = try open(nested)
        XCTAssertTrue(flick(screen, dy: -40))
        XCTAssertFalse(screen.glide(point, dx: 0, dy: -20))
        XCTAssertEqual(offset(screen, "inner"), 40)
    }

    func testALiftStartsTheNextGestureOnItsOwnAxis() throws {
        let screen = try open("""
        ScrollView { VStack(spacing: 0) {
            ScrollView(.horizontal, wheel: "horizontal") { Rect().frame(width: 600, height: 100) }.id("strip").frame(width: 200, height: 100)
            Rect().frame(width: 200, height: 600)
        } }
        """)
        XCTAssertFalse(flick(screen, dy: -8))
        XCTAssertFalse(flick(screen, dx: -40))
        XCTAssertEqual(screen.runtime.root.find("strip")?.scrollOffset.x, 40)
    }

    private func drag(_ screen: Screen, dx: Double, dy: Double, steps: Int, size: CGSize, scale: CGFloat) {
        for _ in 0..<steps {
            now += 0.016
            screen.scroll(point, dx: dx, dy: dy, precise: true)
            screen.frame(size, scale: scale, time: now)
        }
    }

    private let tabs = """
    state shown = true
    ScrollView { VStack(spacing: 0) {
        if shown { ScrollView(.horizontal, wheel: "horizontal") { Rect().frame(width: 300, height: 100) }.id("tabs").fillWidth().frame(height: 100) }
        Rect().frame(width: 200, height: 900)
    } }.id("list")
    """

    func testTheListTakesAGestureWhenItsTabsGoAway() throws {
        for scale in [CGFloat(1), 2] {
            let screen = try open(tabs)
            drag(screen, dx: -8, dy: 0, steps: 2, size: size, scale: scale)
            XCTAssertEqual(screen.runtime.root.find("tabs")?.scrollOffset.x, 16)
            screen.runtime.set("shown", .bool(false))
            screen.frame(size, scale: scale, time: now)
            XCTAssertNil(screen.runtime.root.find("tabs"))
            drag(screen, dx: -1, dy: -12, steps: 3, size: size, scale: scale)
            XCTAssertEqual(offset(screen, "list"), 36)
        }
    }

    func testAStretchedShortListKeepsItsGestureFromThePages() throws {
        let screen = try open("""
        Pager {
            ScrollView { Rect().frame(width: 200, height: 100) }.elastic("both").frame(width: 200, height: 200)
            Rect()
        }.id("pages").frame(width: 200, height: 200)
        """)
        for (dx, dy) in [(0, 30), (0, 30), (-2, -20), (-3, -20), (-3, -20), (-3, -2), (-4, -1), (-6, -1), (-20, -1), (-20, 0)] as [(Double, Double)] {
            drag(screen, dx: dx, dy: dy, steps: 1, size: size, scale: 1)
        }
        XCTAssertEqual(screen.runtime.root.find("pages")?.scrollOffset.x, 0)
    }

    func testTheListTakesAGestureWhenItsTabsFitAfterAResize() throws {
        let wide = CGSize(width: 320, height: 200)
        for scale in [CGFloat(1), 2] {
            let screen = try open(tabs)
            drag(screen, dx: -8, dy: 0, steps: 2, size: size, scale: scale)
            screen.frame(wide, scale: scale, time: now)
            drag(screen, dx: -1, dy: -12, steps: 3, size: wide, scale: scale)
            XCTAssertEqual(offset(screen, "list"), 36)
        }
    }
}

private extension Element {
    func find(_ id: String) -> Element? { style.id == id ? self : children.lazy.compactMap { $0.find(id) }.first }
}
