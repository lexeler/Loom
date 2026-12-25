@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class PointerLockTests: XCTestCase {
    private final class Mouse {
        var moves: [CGSize] = []
        var locks = 0
        var unlocks = 0
        var isLocked = false
        var isRefused = false

        var capture: PointerCapture {
            PointerCapture(lock: { [unowned self] in
                guard !isRefused else { return false }
                (locks, isLocked) = (locks + 1, true)
                return true
            }, isLocked: { [unowned self] in isLocked }, move: { [unowned self] in moves.isEmpty ? .zero : moves.removeFirst() }, unlock: { [unowned self] in (unlocks, isLocked) = (unlocks + 1, false) })
        }
    }

    private let size = CGSize(width: 200, height: 200), mouse = Mouse()
    private var events: [String] = []

    override func setUp() {
        PointerLock.capture = mouse.capture
    }

    override func tearDown() {
        PointerLock.current?.release()
        PointerLock.capture = .system
        PointerLock.hint = "Press Esc to exit"
        PointerLock.scale = 1
        Desktop.screen = nil
    }

    private let game = """
    state off = false
    state shown = true
    state look = [0, 0]
    on key(k) { emit("key", k) }
    VStack(spacing: 0) {
        if shown {
            Rect().frame(width: 200, height: 150)
                .onLook { look = [look[0] + dx, look[1] + dy]; emit("look", dx, dy, locked) }
                .onTap { emit("tap") }
                .disabled(off)
        }
        Rect().frame(width: 200, height: 50).onTap { emit("other") }.onMenu { emit("menu") }
    }
    """

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.painter.isActive = { true }
        screen.emitted = { [unowned self] name, arguments in
            events.append(([name] + arguments.map(\.text)).joined(separator: " "))
            return true
        }
        Desktop.screen = screen
        draw(0)
        return screen
    }

    private func draw(_ time: Double, scale: Float = 1) { frame(200, 200, scale, time) }

    private func click(_ x: Float, _ y: Float, button: UInt32 = 0, modifiers: UInt32 = 0) { for kind: UInt32 in 0...2 { LoomDesktop.mouse(kind, x, y, kind == 0 ? 0 : button, 1, modifiers) } }

    private func press(_ name: String, modifiers: UInt32 = 0) throws { key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name), name)), modifiers) }

    func testAnotherWindowKeepsTheLockAndClosingItsWindowEndsIt() throws {
        let window = HostWindow(id: 7), other = HostWindow(id: 8)
        try window.perform {
            _ = try open(game)
            click(100, 75)
        }
        XCTAssertTrue(mouse.isLocked)
        _ = take()
        try other.perform {
            _ = try open(game)
            draw(0.1, scale: 2)
            try press("escape")
        }
        XCTAssertTrue(mouse.isLocked)
        XCTAssertNotNil(PointerLock.current)
        PointerLock.end(in: other)
        XCTAssertTrue(mouse.isLocked)
        PointerLock.end(in: window)
        XCTAssertFalse(mouse.isLocked)
        XCTAssertNil(PointerLock.current)
    }

    private func take() -> [String] {
        defer { events = [] }
        return events
    }

    private func lock(_ source: String? = nil) throws -> Screen {
        let screen = try open(source ?? game)
        click(50, 50)
        XCTAssertNotNil(PointerLock.current)
        XCTAssertEqual(take(), ["look 0 0 true"])
        return screen
    }

    func testTheMouseTurnsTheViewOncePerFrame() throws {
        let screen = try lock()
        XCTAssertEqual(mouse.locks, 1)
        mouse.moves = [CGSize(width: 30, height: -8), CGSize(width: 10, height: 2)]
        for _ in 0..<2 { LoomDesktop.mouse(0, 100, 100, 0, 1, 0) }
        XCTAssertEqual(take(), [])
        draw(0.1, scale: 2)
        XCTAssertEqual(take(), ["look 20 -3 true"])
        draw(0.2, scale: 2)
        XCTAssertEqual(take(), [])
        mouse.moves = [CGSize(width: 3, height: 0)]
        draw(0.3)
        XCTAssertEqual(take(), ["look 3 0 true"])
        XCTAssertEqual(screen.runtime.value(of: "look")?.asList?.first?.asDouble, 23)
    }

    func testClicksLandWhereTheLockBegan() throws {
        _ = try lock()
        click(100, 180)
        XCTAssertEqual(take(), ["tap"])
        XCTAssertNotNil(PointerLock.current)
        LoomDesktop.mouse(3, 0, 0, 0, 0, 0)
        XCTAssertNotNil(PointerLock.current)
    }

    func testEscapeReleasesAndStillReachesTheDocument() throws {
        _ = try lock()
        try press("left")
        XCTAssertEqual(take(), ["key left"])
        mouse.moves = [CGSize(width: 4, height: 6)]
        LoomDesktop.mouse(0, 100, 100, 0, 1, 0)
        try press("escape")
        XCTAssertEqual(take(), ["look 4 6 false", "key escape"])
        XCTAssertEqual(mouse.unlocks, 1)
        click(100, 180)
        XCTAssertEqual(take(), ["other"])
    }

    func testTheLastMoveArrivesInPointsOfTheScreen() throws {
        let screen = try lock()
        draw(0.1, scale: 2)
        mouse.moves = [CGSize(width: 20, height: 0), CGSize(width: 0, height: 6)]
        LoomDesktop.mouse(0, 100, 100, 0, 1, 0)
        try press("escape")
        XCTAssertEqual(take(), ["look 10 3 false", "key escape"])
        XCTAssertEqual(screen.runtime.value(of: "look")?.asList?.first?.asDouble, 10)
    }

    func testInputAfterALostLockGoesWhereItPoints() throws {
        _ = try lock()
        mouse.isLocked = false
        click(100, 180)
        XCTAssertEqual(take(), ["look 0 0 false", "other"])
        XCTAssertNil(PointerLock.current)
    }

    func testARightClickAndASystemShortcutRelease() throws {
        _ = try lock()
        click(100, 180, button: 1)
        XCTAssertEqual(take(), ["look 0 0 false"])
        XCTAssertNil(PointerLock.current)
        click(50, 50)
        XCTAssertEqual(take(), ["look 0 0 true"])
        try press("left", modifiers: 2 | 16)
        XCTAssertNotNil(PointerLock.current)
        _ = take()
        try press("left", modifiers: 8)
        XCTAssertNil(PointerLock.current)
        XCTAssertEqual(take().first, "look 0 0 false")
    }

    func testTheLockEndsWithItsWindowItsViewAndItsPage() throws {
        let changes: [(Screen) throws -> Void] = [
            { _ in self.mouse.isLocked = false }, { $0.runtime.set("off", true) }, { _ in Desktop.screen = try Screen(document: LoomCompiler.compile("Rect()"), title: "", size: self.size, state: [:]) }
        ]
        for (index, change) in changes.enumerated() {
            let screen = try lock()
            try change(screen)
            draw(0.1)
            XCTAssertNil(PointerLock.current, "\(index)")
            XCTAssertFalse(mouse.isLocked)
            XCTAssertEqual(take(), ["look 0 0 false"], "\(index)")
        }
        let screen = try lock()
        screen.runtime.set("shown", false)
        draw(0.1)
        XCTAssertNil(PointerLock.current)
        XCTAssertFalse(mouse.isLocked)
        XCTAssertEqual(take(), [])
    }

    func testOnlyAPlainClickOnTheViewLocks() throws {
        let screen = try open(game)
        for modifiers: UInt32 in [2, 4, 8] { click(50, 50, modifiers: modifiers) }
        click(100, 180)
        screen.painter.isActive = { false }
        click(50, 50)
        screen.painter.isActive = { true }
        PointerLock.hint = nil
        click(50, 50)
        PointerLock.hint = "Esc"
        mouse.isRefused = true
        click(50, 50)
        XCTAssertEqual(mouse.locks, 0)
        XCTAssertFalse(take().contains { $0.hasPrefix("look") })
        mouse.isRefused = false
        click(50, 50, modifiers: 1)
        XCTAssertEqual(mouse.locks, 1)
    }

    func testAControlAboveTheViewTakesTheClick() throws {
        _ = try open("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 200, height: 200).onLook { emit("look", dx, dy, locked) }
            Button("Menu").frame(width: 80, height: 40).onTap { emit("button") }
        }
        """)
        click(20, 20)
        XCTAssertEqual(take(), ["button"])
        XCTAssertNil(PointerLock.current)
        click(150, 150)
        XCTAssertNotNil(PointerLock.current)
    }

    func testTheWheelOnlyReachesTheGame() throws {
        let screen = try lock("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 200, height: 150).onLook { emit("look", dx, dy, locked) }.onScroll { emit("wheel", dy) }
                Rect().frame(width: 200, height: 900)
            }
        }.frame(width: 200, height: 200)
        """)
        scroll(100, 180, 0, -40, true)
        draw(0.1)
        XCTAssertEqual(take(), ["wheel -40"])
        XCTAssertEqual(screen.hit(CGPoint(x: 100, y: 190), { $0.kind == .scroll })?.element.scrollOffset.y, 0)
        try press("escape")
        LoomDesktop.mouse(0, 100, 190, 0, 1, 0)
        scroll(100, 190, 0, -40, true)
        draw(0.2)
        XCTAssertEqual(screen.hit(CGPoint(x: 100, y: 190), { $0.kind == .scroll })?.element.scrollOffset.y, 40)
    }

    func testALockedPointerTurnsTheViewItWasLockedOver() throws {
        _ = try lock("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 100).onLook { emit("look", dx, dy, locked) }.onRotate { emit("turn", degrees, x, y) }
            Rect().frame(width: 200, height: 100).onRotate { emit("other") }
        }
        """)
        PointerLock.active?.twist(by: 4, .began)
        PointerLock.active?.twist(by: -2, .changed)
        XCTAssertEqual(take(), ["turn 4 50 50", "turn -2 50 50"])
    }

    func testANestedScreenLocksAtItsOwnPlace() throws {
        let parent = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 100); Media(\"game\").frame(width: 200, height: 100) }")
        let child = try Screen(document: LoomCompiler.compile("Rect().frame(width: 200, height: 100).onLook { emit(\"look\", dx, dy, locked) }.onTap { emit(\"tap\") }"), title: "", size: size, state: [:])
        child.painter.isActive = { true }
        child.emitted = parent.emitted
        parent.embedded = { $0 == "game" ? child : nil }
        draw(0.1)
        click(50, 150)
        XCTAssertEqual(take(), ["look 0 0 true"])
        click(10, 10)
        XCTAssertEqual(take(), ["tap"])
        parent.embedded = { _ in nil }
        draw(0.2)
        draw(0.3)
        XCTAssertNil(PointerLock.current)
        XCTAssertFalse(mouse.isLocked)
    }

    func testTheNoticeFadesInWaitsAndLeaves() throws {
        let screen = try lock(), start = screen.clock.now
        func wake(_ elapsed: Double) -> Double? { PointerLock.paintHint(on: screen, Canvas(), at: start + elapsed) }
        XCTAssertEqual(wake(0.1), 1.0 / 60)
        XCTAssertEqual(try XCTUnwrap(wake(1)), 1.5, accuracy: 0.001)
        XCTAssertEqual(wake(2.6), 1.0 / 60)
        XCTAssertNil(wake(2.9))
        PointerLock.current?.release()
        XCTAssertNil(wake(1))
    }
}
