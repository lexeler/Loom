import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class HitShapeTests: XCTestCase {
    private func view(_ source: String) throws -> LoomView {
        let view = try loomView(source, width: 200, height: 200, trust: .app, encoded: true)
        let window = makeWindow(view)
        addTeardownBlock { window.close() }
        view.updateNow()
        return view
    }

    private func click(_ view: LoomView, _ p: CGPoint) throws {
        view.mouseDown(with: event(view, .leftMouseDown, p))
        view.mouseUp(with: event(view, .leftMouseUp, p))
        view.updateNow()
    }

    private let source = """
    state below = 0
    state disc = 0
    state child = 0
    state over = false
    state shape = "circle"
    ZStack(alignment: .topLeading) {
        Rect().frame(width: 200, height: 200).onTap { below += 1 }
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 10, height: 10).onTap { child += 1 }
        }.frame(width: 120, height: 100).hitShape(shape).cursor("openHand").onHover { over = hovering }.onTap { disc += 1 }.id("disc")
    }
    """

    private func value(_ view: LoomView, _ name: String) -> Value? { view.runtime.value(of: name) }

    func testTapsHoverAndCursorFollowTheInscribedCircle() throws {
        let view = try view(source)
        for point in [CGPoint(x: 60, y: 50), CGPoint(x: 60, y: 2), CGPoint(x: 12, y: 50), CGPoint(x: 94, y: 84)] { try click(view, point) }
        XCTAssertEqual(value(view, "disc"), .int(4))
        for point in [CGPoint(x: 8, y: 50), CGPoint(x: 97, y: 88), CGPoint(x: 115, y: 95)] { try click(view, point) }
        XCTAssertEqual(value(view, "disc"), .int(4))
        XCTAssertEqual(value(view, "below"), .int(3))
        try click(view, CGPoint(x: 5, y: 5))
        XCTAssertEqual(value(view, "child"), .int(1), "a child keeps its own hit area")
        view.mouseMoved(with: event(view, .mouseMoved, CGPoint(x: 60, y: 50)))
        XCTAssertEqual(value(view, "over"), .bool(true))
        view.mouseMoved(with: event(view, .mouseMoved, CGPoint(x: 115, y: 95)))
        XCTAssertEqual(value(view, "over"), .bool(false))
        let cursor: (Element) -> Bool = { !$0.style.cursor.isEmpty }
        XCTAssertNotNil(view.hit(view.runtime.root, CGPoint(x: 60, y: 50), cursor))
        XCTAssertNil(view.hit(view.runtime.root, CGPoint(x: 115, y: 95), cursor))
        view.runtime.set("shape", "rect")
        view.updateNow()
        try click(view, CGPoint(x: 115, y: 95))
        XCTAssertEqual(value(view, "disc"), .int(5))
    }

    func testAPosedViewIsRoundInItsOwnSpace() throws {
        let view = try view("""
        state taps = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 40).scale(2).offset(x: 60, y: 60).hitShape("circle").onTap { taps += 1 }
        }.frame(width: 200, height: 200)
        """)
        try click(view, CGPoint(x: 80, y: 44))
        try click(view, CGPoint(x: 106, y: 106))
        XCTAssertEqual(value(view, "taps"), .int(2))
        try click(view, CGPoint(x: 114, y: 114))
        XCTAssertEqual(value(view, "taps"), .int(2))
    }

    private final class StripeLayer: LoomHostedHitShape {
        let layer = CALayer()
        var taken: ClosedRange<CGFloat> = 40 ... 60
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
        func takesPointer(at point: CGPoint) -> Bool { taken.contains(point.x) }
    }

    func testAHostedLayerShapesItsMediaHitArea() throws {
        let stripe = StripeLayer()
        let view = try view("""
        state below = 0
        state pressed = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 200, height: 200).onTap { below += 1 }
            Media("stripe").frame(width: 200, height: 200).margin(leading: 20).onTap { pressed += 10 }
        }
        """)
        view.hostedLayers = { $0.style.image == "stripe" ? stripe : nil }
        view.updateNow()
        try click(view, CGPoint(x: 70, y: 100))
        XCTAssertEqual(value(view, "pressed"), .int(10))
        XCTAssertEqual(value(view, "below"), .int(0))
        try click(view, CGPoint(x: 50, y: 100))
        try click(view, CGPoint(x: 150, y: 100))
        XCTAssertEqual(value(view, "below"), .int(2))
        stripe.taken = 100 ... 140
        try click(view, CGPoint(x: 150, y: 100))
        XCTAssertEqual(value(view, "pressed"), .int(20))
        XCTAssertEqual(value(view, "below"), .int(2))
    }

    func testOnlyTheNamedShapesCompile() {
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().hitShape(\"oval\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().hitShape()"))
        XCTAssertNoThrow(try LoomCompiler.compile("state on = true\nRect().hitShape(on ? \"circle\" : \"rect\")"))
    }
}
