#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class OpeningPressStageTests: XCTestCase {
    private final class Host: LoomRenderWindow {
        let id: UInt32 = 0
        var screen: Screen? { nil }
        var shown: [Screen] { [] }
        var stage: DesktopStage? { nil }
        var announcements = Announcements()
        var redraws = 0

        func perform<T>(_ work: () throws -> T) rethrows -> T { try work() }
        func retitle(_ title: String) {}
        func redraw() { redraws += 1 }
        func dragFiles(_ paths: [String], from screen: Screen, picture: () -> (FlightPicture, CGRect)?) -> Bool { false }
    }

    private final class Pane: LoomHostView, PaintedPane {
        var picture: UInt32?
        let cursor: UInt32 = 0
        var text: PaneText? { nil }
        var heard: [UInt32] = []

        func edit(_ change: PaneEdit) {}
        func place(_ frame: CGRect, clip: CGRect, in window: UInt32) {}
        func unplace() {}
        func takeFocus(step: Int32) {}
        func focusChanged(_ focused: Bool) {}
        func mouse(_ kind: UInt32, at p: CGPoint, button: UInt32, clicks: UInt32, modifiers: UInt32) { heard.append(kind) }
        func scroll(at p: CGPoint, dx: Double, dy: Double, modifiers: UInt32) {}
    }

    private static let page = """
    ZStack(alignment: .topLeading) {
        Rect().frame(width: 60, height: 40).pressScale(0.9).tapOnPress().onTap { emit("open") }
            .onPress { emit("press", pressed, x, y) }.onLongPress { emit("hold") }.id("opener")
    }.fillWidth().fillHeight()
    """
    private static let rows = """
    state items = []
    VStack(spacing: 0) { for item, i in items { Rect().frame(width: 160, height: 28).onTap { emit("menuPick", i) }.id("menu.\\(i)") } }.frame(width: 160)
    """
    private let size = CGSize(width: 400, height: 400), beside = CGPoint(x: 380, y: 380), over = CGPoint(x: 320, y: 200)
    private var window: LoomViewWindow!
    private var stage: DesktopStage!
    private var view: LoomView!
    private var menu: LoomMenuPresenter!
    private var opensMenu = true, isActive = true
    private var events: [String] = [], picked: [[Int]] = []

    override func setUp() {
        super.setUp()
        DesktopStage.install()
        Screen.isWindowActive = { [unowned self] in isActive }
    }

    override func tearDown() {
        for active in [true, false, true] { LoomPortableInput.shared.isActive = active }
        LoomMenuPresenter.closeAll()
        Desktop.endDocuments()
        Screen.isWindowActive = loom_host_active
        LoomView.makeSurface = nil
        LoomHostMotion.onNeedsFrame = nil
        (window, stage, view, menu) = (nil, nil, nil, nil)
        super.tearDown()
    }

    private func draw(after seconds: Double = 0) {
        Desktop.ahead += seconds
        frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
    }

    private func settle() {
        for _ in 0..<4 {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            draw(after: 0.5)
        }
    }

    private func open(_ source: String = OpeningPressStageTests.page) throws {
        let rows = try LoomCompiler.compile(Self.rows)
        view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 20, y: 30, width: 300, height: 300), trust: .app)
        view.onEmit = { [unowned self] name, arguments in
            events.append(([name] + arguments.map(\.text)).joined(separator: " "))
            if opensMenu, name == "open" { showMenu(rows, view.pressTapEvent ?? view.activationEvent) }
        }
        window = LoomViewWindow(size: size)
        window.setFrameOrigin(CGPoint(x: 700, y: 500))
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Loom")
        stage.show()
        settle()
    }

    private func openBesideAWebPage() throws -> Pane {
        try open()
        let pane = Pane(frame: CGRect(x: 260, y: 40, width: 120, height: 300)), picture = loom_image_create()
        window.root.addSubview(pane)
        pane.picture = picture
        addTeardownBlock { loom_image_close(picture) }
        settle()
        return pane
    }

    private func showMenu(_ rows: Document, _ event: LoomInputEvent?) {
        guard let event, let context = view?.context else { return XCTFail("The tap runs inside a press") }
        menu = LoomMenuPresenter(entries: ["Reply", "Copy", "Delete"].map { LoomMenuEntry(title: $0) }, style: .init(backdrop: .veil, dark: false, fill: .white)) { items in
            LoomView(document: rows, context: context, initialState: ["items": items], trust: .app, rendersInitially: false)
        }
        menu.onPick = { [unowned self] in picked.append($0) }
        menu.show(event: event, from: view)
    }

    private func center(_ id: String, of view: LoomView) throws -> CGPoint {
        let rect = view.rect(of: try XCTUnwrap(view.element(id: id), id))
        return view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
    }

    private func row(_ index: Int) throws -> CGPoint { try center("menu.\(index)", of: try XCTUnwrap(menu?.levels.first).content) }
    private func down(_ p: CGPoint, button: UInt32 = 0) { mouse(1, Float(p.x), Float(p.y), button, 1, 0) }
    private func hold(_ p: CGPoint) { mouse(0, Float(p.x), Float(p.y), 1, 0, 0) }
    private func up(_ p: CGPoint, button: UInt32 = 0) { mouse(2, Float(p.x), Float(p.y), button, 1, 0) }
    private func painter() throws -> Painter { try XCTUnwrap(view.surface as? Screen).painter }

    private func click(_ p: CGPoint, button: UInt32 = 0) {
        mouse(0, Float(p.x), Float(p.y), 0, 0, 0)
        down(p, button: button)
        up(p, button: button)
    }

    private func pressOpener() throws -> CGPoint {
        let start = try center("opener", of: view)
        down(start)
        settle()
        return start
    }

    func testThePressThatOpensAMenuChoosesTheItemWhereItEnds() throws {
        try open()
        for index in 0..<3 {
            (events, picked) = ([], [])
            _ = try pressOpener()
            let item = try row(index)
            hold(CGPoint(x: item.x - 20, y: item.y))
            hold(item)
            settle()
            XCTAssertEqual(picked, [])
            XCTAssertNotNil(try painter().presses.target, "the button looks pressed until the release")
            up(item)
            XCTAssertEqual(picked, [[index]])
            XCTAssertTrue(menu.isClosed)
            XCTAssertNil(try painter().presses.target)
            let end = view.convert(item, from: nil)
            XCTAssertEqual(events, ["press true 30 20", "open", "press false \(Int(end.x)) \(Int(end.y))"])
            settle()
        }
    }

    func testAShortClickOpensTheMenuAndTheNextClickChooses() throws {
        try open()
        up(try pressOpener())
        settle()
        XCTAssertFalse(menu.isClosed)
        XCTAssertEqual(picked, [])
        XCTAssertEqual(events, ["press true 30 20", "open", "press false 30 20"])
        click(try row(2))
        XCTAssertEqual(picked, [[2]])
        XCTAssertTrue(menu.isClosed)
    }

    func testAReleaseBesideTheMenuKeepsItOpenAndEndsThePressedLook() throws {
        try open("ZStack(alignment: .topLeading) { Rect().frame(width: 60, height: 40).pressScale(0.9).tapOnPress().onTap { emit(\"open\") }.id(\"opener\") }.fillWidth().fillHeight()")
        let host = Host(), shown = RenderWindows.current
        RenderWindows.current = host
        defer { RenderWindows.current = shown }
        _ = try pressOpener()
        hold(beside)
        XCTAssertNotNil(try painter().presses.target)
        host.redraws = 0
        up(beside)
        XCTAssertNil(try painter().presses.target)
        XCTAssertNil(try painter().pressed)
        XCTAssertGreaterThan(host.redraws, 0, "the button is drawn again")
        settle()
        XCTAssertFalse(menu.isClosed)
        XCTAssertEqual(picked, [])
        click(beside)
        settle()
        XCTAssertTrue(menu.isClosed)
        XCTAssertEqual(picked, [])
    }

    func testAPressThatEndsOverAWebPageEndsForTheButton() throws {
        for opens in [false, true] {
            (opensMenu, events) = (opens, [])
            let pane = try openBesideAWebPage()
            _ = try pressOpener()
            hold(over)
            XCTAssertNotNil(try painter().presses.target)
            up(over)
            XCTAssertNil(try painter().presses.target)
            XCTAssertNil(view.pressTapEvent)
            XCTAssertEqual(events.last, "press false 300 170")
            XCTAssertEqual(pane.heard, [])
            if opens { XCTAssertFalse(menu.isClosed) }
            hold(over)
            XCTAssertEqual(pane.heard, [0], "the page under the pointer hears the next moves")
        }
    }

    func testARightClickOnAWebPageDuringThePressIsAWholeClick() throws {
        let pane = try openBesideAWebPage()
        _ = try pressOpener()
        hold(over)
        down(over, button: 1)
        up(over, button: 1)
        XCTAssertEqual(pane.heard, [1, 2])
        XCTAssertTrue(menu.isClosed)
        XCTAssertNotNil(try painter().presses.target)
        up(over)
        XCTAssertNil(try painter().presses.target)
        click(beside)
        XCTAssertEqual(pane.heard, [1, 2, 3], "the page hears that the pointer left, and nothing of the click beside it")
    }

    func testAListGoesOnScrollingWhenTheViewWithTheButtonLeavesAfterTheChoice() throws {
        try open()
        let list = LoomView(document: try LoomCompiler.compile("ScrollView { Rect().frame(width: 60, height: 4000) }.fillWidth().fillHeight()"), context: view.context, frame: CGRect(x: 330, y: 0, width: 60, height: 300), trust: .app)
        window.root.addSubview(list)
        settle()
        _ = try pressOpener()
        let item = try row(1), spot = CGPoint(x: 360, y: 100)
        hold(item)
        up(item)
        XCTAssertEqual(picked, [[1]])
        settle()
        XCTAssertTrue(stage.screen.scroll(spot, dx: 0, dy: -20, precise: true))
        _ = stage.screen.lift()
        XCTAssertTrue(stage.screen.glide(spot, dx: 0, dy: -10))
        view.removeFromSuperview()
        draw()
        XCTAssertTrue(stage.screen.glide(spot, dx: 0, dy: -10))
    }

    func testAMenuThatOpensLateGetsTheRelease() throws {
        opensMenu = false
        try open("ZStack(alignment: .topLeading) { Rect().frame(width: 60, height: 40).tapOnPress().onTap { emit(\"open\") }.id(\"opener\") }.fillWidth().fillHeight().onDrag { emit(\"drag\", dx, ended) }")
        let start = try pressOpener()
        hold(CGPoint(x: start.x + 10, y: start.y))
        XCTAssertEqual(events, ["open", "drag 10 false"], "the page keeps the press until something opens")
        showMenu(try LoomCompiler.compile(Self.rows), view.pressTapEvent)
        settle()
        let item = try row(1)
        hold(item)
        up(item)
        XCTAssertEqual(picked, [[1]])
        XCTAssertEqual(events, ["open", "drag 10 false"])
        XCTAssertNil(view.pressTapEvent)
        down(beside)
        XCTAssertEqual(events, ["open", "drag 10 false"], "no drag is left over")
        up(beside)
    }

    func testAPressThatTheSystemTakesAwayChoosesNothing() throws {
        try open()
        _ = try pressOpener()
        let item = try row(1)
        hold(item)
        mouse(4, 0, 0, 0, 0, 0)
        XCTAssertNil(view.pressTapEvent)
        XCTAssertNil(try painter().presses.target)
        XCTAssertEqual(events, ["press true 30 20", "open", "press false 30 20"])
        up(item)
        XCTAssertEqual(picked, [])
        XCTAssertFalse(menu.isClosed)
        click(item)
        XCTAssertEqual(picked, [[1]])
        settle()
        _ = try pressOpener()
        hold(try row(0))
        isActive = false
        draw()
        XCTAssertTrue(menu.isClosed, "the window lost the focus")
        XCTAssertNil(view.pressTapEvent)
        XCTAssertNil(try painter().presses.target)
        isActive = true
        draw()
        up(item)
        XCTAssertEqual(picked, [[1]])
    }

    func testTheOtherButtonsOfTheMouse() throws {
        try open()
        let start = try center("opener", of: view)
        for button: UInt32 in 1...2 { click(start, button: button) }
        XCTAssertEqual(events, [], "only the first button opens")
        XCTAssertNil(view.pressTapEvent)
        _ = try pressOpener()
        let item = try row(1)
        hold(item)
        click(item, button: 1)
        XCTAssertFalse(menu.isClosed)
        up(item)
        XCTAssertEqual(picked, [[1]])
        settle()
        _ = try pressOpener()
        hold(beside)
        down(beside, button: 1)
        up(beside, button: 1)
        XCTAssertTrue(menu.isClosed)
        XCTAssertNotNil(try painter().presses.target)
        up(item)
        XCTAssertEqual(picked, [[1]])
        XCTAssertNil(try painter().presses.target)
    }

    func testAnOpenMenuEndsTheHoldAndTheMoveOfARow() throws {
        let list = """
        VStack(spacing: 0) {
            for row in ["opener", "b", "c"] key row {
                Rect().frame(width: 200, height: 40).tapOnPress().onTap { emit("open") }.onLongPress { emit("hold") }.id(row)
            }.onMove { emit("move", from, to) }
            Spacer()
        }
        """
        for opens in [false, true] {
            (opensMenu, events) = (opens, [])
            try open(list)
            let start = try center("opener", of: view)
            down(start)
            XCTAssertEqual(try painter().reorder == nil, opens)
            settle()
            XCTAssertEqual(events, opens ? ["open"] : ["open", "hold"])
            up(start)
        }
    }

    func testAPressWithoutAMenuStaysWithThePage() throws {
        opensMenu = false
        try open()
        let start = try center("opener", of: view)
        down(start)
        XCTAssertNotNil(view.pressTapEvent)
        hold(CGPoint(x: start.x + 1, y: start.y))
        settle()
        up(CGPoint(x: start.x + 5, y: start.y))
        XCTAssertEqual(events, ["press true 30 20", "open", "hold", "press false 35 20"])
        XCTAssertNil(view.pressTapEvent)
        XCTAssertNil(try painter().presses.target)
    }
}
#endif
