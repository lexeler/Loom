#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomNavigation
import LoomUI
import XCTest

final class OutsideGlassPressTests: XCTestCase {
    private struct Call: Equatable {
        let id: String
        let transform: LoomTransform3D?
        let motion: LoomGlassPressMotion

        init(_ id: String, _ transform: LoomTransform3D?, _ motion: LoomGlassPressMotion) {
            (self.id, self.transform, self.motion) = (id, transform, motion)
        }
    }

    private let size = CGSize(width: 240, height: 120)
    private var stage: DesktopStage?
    private var drawsFrames = false
    private var time = 0.0
    private var calls: [Call] = []

    override func setUp() {
        super.setUp()
        drawsFrames = Desktop.drawsFrames
        DesktopStage.install()
        Desktop.drawsFrames = true
        let origin = LoomHostClock.now
        LoomHostMotion.now = { [unowned self] in origin + time }
        GlassClock.override = { [unowned self] in time }
    }

    override func tearDown() {
        stage = nil
        Desktop.drawsFrames = drawsFrames
        LoomView.makeSurface = nil
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        GlassClock.override = nil
        super.tearDown()
    }

    private func view(_ content: String, in window: LoomViewWindow) throws -> LoomView {
        let source = "ZStack(alignment: .topLeading) { \(content) }.fillWidth().fillHeight()"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, trust: .app)
        window.root.addSubview(view)
        return view
    }

    private func show(_ window: LoomViewWindow) throws -> Screen {
        let stage = try DesktopStage(window, title: "Outside glass press"), screen = stage.embed()
        self.stage = stage
        for view in window.root.subviews { try XCTUnwrap((view as? LoomView)?.surface as? Screen).clock.uptime = { 0 } }
        screen.clock.uptime = { 0 }
        for _ in 0 ..< 2 { screen.frame(size, scale: 1, time: 0) }
        return screen
    }

    private func open(_ content: String) throws -> Screen {
        let window = LoomViewWindow(size: size), view = try view(content, in: window)
        view.externalGlassPress = { [unowned self] element, transform, motion in
            calls.append(Call(element.style.id, transform, motion))
            return true
        }
        _ = try show(window)
        return try XCTUnwrap(view.surface as? Screen)
    }

    private func stretch(_ x: Double = 0, _ y: Double = 0) -> LoomTransform3D {
        LoomView.glassPressTransform(size: CGSize(width: 40, height: 40), stretch: CGPoint(x: x, y: y))
    }

    private func down(_ screen: Screen, _ x: Double, _ y: Double) { screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0) }
    private func up(_ screen: Screen, _ x: Double, _ y: Double) { screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0) }

    func testAPressOutsideGlassReachesTheHostAndFollowsThePointer() throws {
        let screen = try open("""
        Rect().frame(width: 40, height: 40).margin(leading: 10, top: 10).id("attach").onTap { }
        ZStack { Rect().frame(width: 20, height: 20).onTap { } }.frame(width: 60, height: 40).margin(leading: 100, top: 10).glass(interactive: true)
        """)
        down(screen, 20, 20)
        screen.move(CGPoint(x: 32, y: 20), held: true)
        screen.move(CGPoint(x: 20, y: 90), held: true)
        up(screen, 20, 90)
        XCTAssertEqual(calls, [Call("attach", stretch(), .liftOn), Call("attach", stretch(12), .immediate), Call("attach", stretch(0, 70), .immediate), Call("attach", nil, .liftOff)])
        down(screen, 130, 30)
        up(screen, 130, 30)
        XCTAssertEqual(calls.count, 4)
    }

    func testAToggleOrADragKeepsTheGlassLiftedAndSegmentsDoNotPressIt() throws {
        let requested = GlassSetting.requested
        GlassSetting.requested = .flat
        defer { GlassSetting.requested = requested }
        let screen = try open("""
        Toggle(value: false).onChange { emit("on", newValue) }.frame(width: 44, height: 24).margin(leading: 10, top: 10).id("toggle")
        Rect().frame(width: 40, height: 40).margin(leading: 100, top: 10).id("pulled").onTap { }.onDrag { emit("drag") }
        Segments(titles: ["One", "Two"], selected: 0).frame(width: 80, height: 30).margin(leading: 150, top: 70)
        """)
        down(screen, 20, 20)
        screen.move(CGPoint(x: 32, y: 20), held: true)
        up(screen, 32, 20)
        XCTAssertEqual(calls.map(\.motion), [.liftOn, .liftOff])
        calls = []
        down(screen, 120, 30)
        for x in [122.0, 150, 160] { screen.move(CGPoint(x: x, y: 30), held: true) }
        up(screen, 160, 30)
        XCTAssertEqual(calls, [Call("pulled", stretch(), .liftOn), Call("pulled", stretch(2), .immediate), Call("pulled", nil, .liftOff)])
        calls = []
        down(screen, 170, 85)
        up(screen, 170, 85)
        XCTAssertEqual(calls, [])
    }

    func testAReleaseThatGotLostEndsThePress() throws {
        let screen = try open("Rect().frame(width: 40, height: 40).margin(leading: 10, top: 10).id(\"attach\").onTap { }")
        down(screen, 20, 20)
        screen.move(CGPoint(x: 20, y: 20), held: false)
        screen.move(CGPoint(x: 25, y: 20), held: false)
        XCTAssertEqual(calls, [Call("attach", stretch(), .liftOn), Call("attach", nil, .liftOff)])
    }

    func testTheGlassOfAnotherViewSwellsWithThePress() throws {
        let window = LoomViewWindow(size: size)
        let composer = try view("Rect().frame(width: 64, height: 44).margin(leading: 120, top: 10).glass(interactive: true).id(\"slot\")", in: window)
        let button = try view("Rect().frame(width: 40, height: 40).margin(leading: 10, top: 10).onTap { }", in: window)
        button.externalGlassPress = { [unowned composer] _, transform, motion in composer.pressGlass(id: "slot", transform: transform, motion: motion) }
        let screen = try show(window), pressed = try XCTUnwrap(button.surface as? Screen)
        func width(at seconds: Double) throws -> CGFloat {
            time = seconds
            screen.frame(size, scale: 1, time: seconds)
            return try XCTUnwrap(composer.hostedGlassFrame(id: "slot")).width
        }
        XCTAssertEqual(try width(at: 0.1), 64, accuracy: 0.001)
        down(pressed, 20, 20)
        _ = try width(at: 0.1)
        XCTAssertEqual(try width(at: 2), 64 * 1.1, accuracy: 0.01)
        up(pressed, 20, 20)
        _ = try width(at: 2)
        XCTAssertEqual(try width(at: 5), 64, accuracy: 0.001)
        down(pressed, 20, 20)
        XCTAssertEqual(try width(at: 7), 64 * 1.1, accuracy: 0.01)
        screen.settlePress()
        let returning = try width(at: 7.05)
        XCTAssertGreaterThan(returning, 65)
        XCTAssertLessThan(returning, 64 * 1.1)
        XCTAssertEqual(try width(at: 10), 64, accuracy: 0.001)
        XCTAssertTrue(composer.pressGlass(id: "slot", transform: stretch(), motion: .immediate))
        XCTAssertEqual(try width(at: 10), 64 * 1.1, accuracy: 0.01)
        screen.settlePress()
        XCTAssertEqual(try width(at: 10), 64, accuracy: 0.001)
    }
}
#endif
