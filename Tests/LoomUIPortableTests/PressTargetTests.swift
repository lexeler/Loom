#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class PressTargetTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Surface: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        var pulses: [String] = []

        init(_ request: LoomViewSurfaceRequest) {
            session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                        libraries: request.context.libraries, trust: request.trust)
        }

        func wear(_ theme: LoomTheme) {}
        func hit(_ point: CGPoint, _ match: (Element) -> Bool) -> (element: Element, local: CGPoint)? {
            LoomHostedDocument<LoomStillPoses>(runtime: session.runtime) { _, _ in true }.hit(point, where: match)
        }
        func pulse(_ element: Element, since: TimeInterval) { pulses.append("\(element.style.id) \(since)") }
    }

    private static let source = """
    state lit = ""
    state off = false
    VStack(alignment: .leading, spacing: 0) {
        ZStack(alignment: .trailing) {
            Rect().frame(width: 30, height: 40).onTap {}.id("child")
        }.frame(width: 120, height: 40).onTap {}.id("body")
        Rect().frame(width: 120, height: 20).onTap {}.disabled(off).windowPointerPress().id("judged")
        if lit != "" { Rect().frame(width: 120, height: 20).id(lit) }
    }
    """

    private let context = LoomUIContext(theme: .light, localize: { $0 })
    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))
    private var view: LoomView!

    override func setUpWithError() throws {
        LoomView.makeSurface = { Surface($0) }
        view = LoomView(document: try LoomCompiler.compile(Self.source), context: context, frame: CGRect(x: 10, y: 10, width: 120, height: 60), trust: .app)
        window.root.addSubview(view)
    }

    override func tearDown() { LoomView.makeSurface = nil }

    private func element(_ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }

    func testAReleaseMustBeOverTheTopmostControlOnlyWhenTheHostAsksForIt() throws {
        let body = try element("body"), child = try element("child")
        XCTAssertEqual(view.pressedHit(body, at: CGPoint(x: 89, y: 20)), CGPoint(x: 89, y: 20))
        XCTAssertEqual(view.pressedHit(body, at: CGPoint(x: 91, y: 20)), CGPoint(x: 91, y: 20))
        view.requiresTopmostPressTarget = { $0 === body }
        XCTAssertEqual(view.pressedHit(body, at: CGPoint(x: 89, y: 20)), CGPoint(x: 89, y: 20))
        XCTAssertNil(view.pressedHit(body, at: CGPoint(x: 91, y: 20)))
        XCTAssertEqual(view.pressedHit(child, at: CGPoint(x: 91, y: 20)), CGPoint(x: 1, y: 20))
        XCTAssertNil(view.pressedHit(child, at: CGPoint(x: 89, y: 20)))
    }

    func testTheHostOrTheDocumentChoosesPressesJudgedByTheWindow() throws {
        let body = try element("body"), judged = try element("judged")
        XCTAssertTrue(view.checksWindowPointer(judged))
        XCTAssertFalse(view.checksWindowPointer(body))
        view.usesWindowPointerForPressTarget = { $0 === body }
        XCTAssertTrue(view.checksWindowPointer(judged))
        XCTAssertTrue(view.checksWindowPointer(body))
    }

    func testAJudgedPressCountsOnlyWhereTheWindowFindsTheView() throws {
        let judged = try element("judged"), point = CGPoint(x: 15, y: 60)
        func local(in window: LoomViewWindow?) -> CGPoint? { view.windowPointerHit(judged, in: window, at: point)?.local }
        XCTAssertEqual(local(in: window), CGPoint(x: 5, y: 10))
        XCTAssertNil(view.windowPointerHit(judged, in: window))
        window.mouseLocationOutsideOfEventStream = point
        XCTAssertEqual(view.windowPointerHit(judged, in: window)?.cursor, point)
        XCTAssertNil(local(in: nil))
        XCTAssertNil(local(in: LoomViewWindow(size: CGSize(width: 200, height: 200))))

        let cover = LoomHostView(frame: CGRect(x: 10, y: 55, width: 10, height: 10))
        window.root.addSubview(cover)
        XCTAssertNil(local(in: window))
        XCTAssertEqual(view.pressedHit(judged, at: CGPoint(x: 5, y: 50)), CGPoint(x: 5, y: 10))
        cover.isEventLess = true
        XCTAssertNotNil(local(in: window))

        view.isHidden = true
        XCTAssertNil(local(in: window))
        view.isHidden = false
        view.runtime.set("off", .bool(true))
        view.updateNow()
        XCTAssertNil(local(in: window))
        view.runtime.set("off", .bool(false))
        view.updateNow()
        view.frame.size.height = 45
        XCTAssertNil(local(in: window))
    }

    func testTheRulesOfTheHostOutliveItsDocument() throws {
        view.preservesPointerFocus = { $0.y > 20 }
        view.requiresTopmostPressTarget = { _ in true }
        view.update(context: context, document: try LoomCompiler.compile(Self.source + "\nstate next = 1"))
        XCTAssertEqual(view.preservesPointerFocus?(CGPoint(x: 0, y: 30)), true)
        XCTAssertNil(view.pressedHit(try element("body"), at: CGPoint(x: 91, y: 20)))
    }

    func testAFocusPulseReachesAnElementThatJustCame() throws {
        view.pulseFocus(id: "row", since: 5)
        view.runtime.set("lit", .string("row"))
        view.pulseFocus(id: "row", since: 7)
        XCTAssertEqual((view.surface as? Surface)?.pulses, ["row 7.0"])
    }

    func testAPulseGoesToTheFlashAndBackOnTheSpringOfTheSlides() throws {
        for (passed, share) in [(0, 0), (0.05, 0.23223), (0.1, 0.54478), (0.25, 0.94203), (0.5, 1), (0.75, 0.94203), (0.9, 0.54478), (0.95, 0.23223)] {
            XCTAssertEqual(try XCTUnwrap(LoomRevealMotion.pulse(from: 0, at: passed)), 0.5 * share, accuracy: 0.0001, "\(passed)")
            XCTAssertEqual(try XCTUnwrap(LoomRevealMotion.pulse(from: 1, at: passed)), 1 - 0.5 * share, accuracy: 0.0001, "\(passed)")
        }
        XCTAssertEqual(LoomRevealMotion.pulse(from: 0.2, at: -3), 0.2)
        XCTAssertNil(LoomRevealMotion.pulse(from: 0, at: 1))
    }
}
#endif
