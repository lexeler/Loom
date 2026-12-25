#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class StopMotionTests: XCTestCase {
    private var view: LoomView!
    private var screen: Screen!

    private func load(_ views: String) throws {
        let previous = (LoomStandardLibrary.reduceMotionOverride, LoomView.makeSurface)
        addTeardownBlock { (LoomStandardLibrary.reduceMotionOverride, LoomView.makeSurface) = previous }
        LoomStandardLibrary.reduceMotionOverride = false
        DesktopStage.install()
        let source = "state on = false\nZStack(alignment: .topLeading) { \(views) }.fillWidth().fillHeight()"
        view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        screen = try XCTUnwrap(view.surface as? Screen)
        screen.clock.uptime = { 1 }
        draw(0)
    }

    private func draw(_ time: Double) { screen.frame(view.frame.size, scale: 1, time: time) }

    private func set(_ on: Bool, at time: Double) {
        view.runtime.set("on", .bool(on))
        draw(time)
    }

    private func element(_ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }

    private func shown(_ id: String) throws -> Shown { screen.painter.shown(try element(id)).look }

    private func moving(_ id: String) -> String {
        "Rect().fill(\"#ff0000\").frame(width: on ? 100 : 40, height: 40).offset(x: on ? 100 : 0).animation(\"linear\", duration: 1).id(\"\(id)\")"
    }

    func testTheStoppedElementStandsAtItsPlaceInTheNextFrameAndTheOthersGoOn() throws {
        try load(moving("glass") + "\n" + moving("other"))
        set(true, at: 1)
        draw(1.5)
        XCTAssertEqual(try shown("glass").frame.width, 70, accuracy: 0.01)
        XCTAssertEqual(try shown("glass").turn.x, 50, accuracy: 0.01)
        view.removeLayerAnimations(id: "glass")
        draw(1.6)
        XCTAssertEqual(try shown("glass").frame.width, 100, accuracy: 0.01)
        XCTAssertEqual(try shown("glass").turn.x, 100, accuracy: 0.01)
        XCTAssertEqual(try shown("other").frame.width, 76, accuracy: 0.01)
        XCTAssertEqual(try shown("other").turn.x, 60, accuracy: 0.01)
        draw(1.8)
        XCTAssertEqual(try shown("glass").turn.x, 100, accuracy: 0.01)
        XCTAssertEqual(try shown("other").turn.x, 80, accuracy: 0.01)
    }

    func testAChangeMadeJustBeforeTheCallIsShownAtOnce() throws {
        try load(moving("glass"))
        view.runtime.set("on", .bool(true))
        view.removeLayerAnimations(id: "glass")
        draw(1)
        XCTAssertEqual(try shown("glass").frame.width, 100, accuracy: 0.01)
        XCTAssertEqual(try shown("glass").turn.x, 100, accuracy: 0.01)
    }

    func testALaterChangeAnimatesAgain() throws {
        try load(moving("glass"))
        view.removeLayerAnimations(id: "glass")
        draw(0.5)
        set(true, at: 1)
        draw(1.5)
        XCTAssertEqual(try shown("glass").turn.x, 50, accuracy: 0.01)
        view.removeLayerAnimations(id: "glass")
        draw(1.6)
        set(false, at: 3)
        draw(3.5)
        XCTAssertEqual(try shown("glass").turn.x, 50, accuracy: 0.01)
    }

    func testStoppedKeyframesDoNotStartOver() throws {
        try load(##"Rect().fill("#ff0000").frame(width: 40, height: 40).keyframes(opacity: [0, 1], duration: 1, curve: "linear", repeat: true).id("glass")"##)
        draw(0.5)
        XCTAssertEqual(try shown("glass").opacity, 0.5, accuracy: 0.01)
        view.removeLayerAnimations(id: "glass")
        for time in [0.6, 0.9, 1.4] {
            draw(time)
            XCTAssertEqual(try shown("glass").opacity, 1, accuracy: 0.01, "\(time)")
        }
    }

    func testOnlyTheElementItselfStopsAsOnTheMac() throws {
        try load("ZStack(alignment: .topLeading) { \(moving("inner")) }.frame(width: 200, height: 100).offset(y: on ? 100 : 0).animation(\"linear\", duration: 1).id(\"glass\")")
        set(true, at: 1)
        draw(1.5)
        view.removeLayerAnimations(id: "glass")
        draw(1.6)
        XCTAssertEqual(try shown("glass").turn.y, 100, accuracy: 0.01)
        XCTAssertEqual(try shown("inner").turn.x, 60, accuracy: 0.01)
    }

    func testAnEnteringElementIsShownWhole() throws {
        try load(##"if on { Rect().fill("#ff0000").frame(width: 40, height: 40).transition("fade/1/linear|fade/1/linear").id("glass") }"##)
        set(true, at: 1)
        draw(1.5)
        XCTAssertEqual(try XCTUnwrap(screen.painter.transitions.pose(element("glass"))).opacity, 0.5, accuracy: 0.01)
        view.removeLayerAnimations(id: "glass")
        draw(1.6)
        XCTAssertNil(screen.painter.transitions.pose(try element("glass")))
    }

    func testAnUnknownNameChangesNothing() throws {
        try load(moving("glass"))
        set(true, at: 1)
        view.removeLayerAnimations(id: "missing")
        draw(1.5)
        XCTAssertEqual(try shown("glass").turn.x, 50, accuracy: 0.01)
    }
}
#endif
