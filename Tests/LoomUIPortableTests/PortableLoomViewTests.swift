#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableLoomViewTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Surface: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        var events: [String] = []

        init(_ request: LoomViewSurfaceRequest) {
            session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                        libraries: request.context.libraries, trust: request.trust)
        }

        func wear(_ theme: LoomTheme) {}
        func focusInput(_ element: Element) -> Bool { events.append("focus \(element.style.id)"); return true }
        func showInputCaptureHint() { events.append("hint") }
        func releasePointerLock() { events.append("release") }
        func scroll(_ event: LoomInputEvent, at point: CGPoint) -> Bool { events.append("scroll \(Int(point.x)) \(Int(point.y))"); return true }
        func snapshot(scale: CGFloat) -> LoomPixelImage? { LoomPixelImage(width: Int(scale), height: 1, bytesPerRow: Int(scale) * 4, pixels: [UInt8](repeating: 0, count: Int(scale) * 4)) }
    }

    private static let source = """
    state name = ""
    state keys = 0
    on key(name) { keys = keys + 1 }
    VStack(alignment: .leading, spacing: 0) {
        Rect().frame(width: 100, height: 20).onTap { emit("tapped") }.id("button")
        TextField(text: $name).frame(width: 100, height: 20).id("field")
        Rect().frame(width: 100, height: 20).id("plain")
    }
    """

    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))
    private var view: LoomView!
    private var surface: Surface { view.surface as! Surface }

    override func setUpWithError() throws {
        LoomView.makeSurface = { Surface($0) }
        view = LoomView(document: try LoomCompiler.compile(Self.source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 10, y: 10, width: 100, height: 60), trust: .app)
        window.root.addSubview(view)
    }

    override func tearDown() { LoomView.makeSurface = nil }

    private func hit(_ x: CGFloat, _ y: CGFloat) -> LoomHostView? { window.root.hitTest(CGPoint(x: x + 10, y: y + 10)) }

    func testElementsAreFoundWhereTheyAreDrawn() throws {
        let button = try XCTUnwrap(view.element(id: "button")), field = try XCTUnwrap(view.element(id: "field"))
        XCTAssertEqual(view.absoluteFrame(field), CGRect(x: 0, y: 20, width: 100, height: 20))
        XCTAssertEqual(view.renderedFrame(field), view.absoluteFrame(field))
        XCTAssertIdentical(view.interactiveElement(at: CGPoint(x: 5, y: 5)), button)
        XCTAssertNil(view.interactiveElement(at: CGPoint(x: 5, y: 50)))
        XCTAssertEqual(view.elements { !$0.style.id.isEmpty }.map(\.style.id), ["button", "field", "plain"])
        XCTAssertEqual(view.elements(where: { !$0.style.id.isEmpty }, limit: 1).count, 1)
        XCTAssertTrue(view.hasControl(at: CGPoint(x: 5, y: 5)))
        XCTAssertFalse(view.hasControl(at: CGPoint(x: 5, y: 50)))
        XCTAssertTrue(view.click(at: CGPoint(x: 5, y: 5)))
        XCTAssertIdentical(view.activeElement, button)
    }

    func testHitsFollowTheClaimsOfTheHost() {
        XCTAssertIdentical(hit(5, 50), view)
        view.passesThroughNonInteractive = true
        XCTAssertIdentical(hit(5, 5), view)
        XCTAssertIdentical(hit(5, 50), window.root)
        view.claimsUnhandledHit = { $0.y > 45 }
        XCTAssertIdentical(hit(5, 50), view)
        view.allowsHitTest = { _ in false }
        XCTAssertIdentical(hit(5, 5), window.root)
        view.allowsHitTest = nil
        let child = LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        view.passesThroughNonInteractive = false
        view.addSubview(child)
        XCTAssertIdentical(hit(5, 5), child)
        view.claimsHitBeforeSubviews = { $0.y < 10 }
        XCTAssertIdentical(hit(5, 5), view)
        XCTAssertIdentical(hit(5, 15), child)
    }

    func testAPassedKeyIsNotTaken() {
        XCTAssertTrue(view.handleTaking("key", [.string("a")]))
        XCTAssertFalse(view.handleTaking("missing"))
        view.passEvent()
        XCTAssertTrue(view.handleTaking("key", [.string("b")]))
        XCTAssertEqual(view.runtime.value(of: "keys"), .int(2))
    }

    func testPresentationChangesUpdateOnce() {
        var updates = 0
        view.onUpdate = { XCTAssertGreaterThanOrEqual($0.lastLayout, 0); updates += 1 }
        view.performPresentationUpdate {
            view.update(theme: LoomUIContext(theme: .dark, localize: { $0 }))
            view.updateNow()
        }
        XCTAssertEqual(updates, 1)
        XCTAssertTrue(view.theme.isDark)
        view.performPresentationUpdate {}
        XCTAssertEqual(updates, 1)
        view.needsLayout = true
        XCTAssertTrue(view.hasPendingUpdate)
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(updates, 2)
        XCTAssertFalse(view.needsLayout)
    }

    func testFocusReachesTheFieldAndTheHost() throws {
        var focused: [Bool] = []
        view.onKeyboardFocus = { focused.append($0) }
        XCTAssertTrue(window.makeFirstResponder(view))
        XCTAssertTrue(view.focusField(id: "field"))
        XCTAssertEqual(focused, [true, false])
        XCTAssertEqual(surface.events, ["focus field"])
        XCTAssertFalse(view.focusField(id: "plain"))
        let input = try XCTUnwrap(view.firstTextInputResponder() as? LoomViewInput)
        XCTAssertEqual(input.element?.style.id, "field")
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertEqual(focused, [true, false])
    }

    func testAnAnchorFollowsItsRegionOnTheScreen() throws {
        window.origin = CGPoint(x: 1000, y: 500)
        let button = try XCTUnwrap(view.element(id: "field"))
        let anchor = InteractionContentAnchor { [view] in view.map { .init(view: $0, rect: $0.rect(of: button)) } }
        XCTAssertEqual(anchor.resolve()?.screenFrame, CGRect(x: 1010, y: 530, width: 100, height: 20))
        XCTAssertEqual(anchor.resolve()?.frame(in: view), CGRect(x: 0, y: 20, width: 100, height: 20))
        XCTAssertEqual(InteractionContentAnchor(view: view).resolve()?.screenFrame.size, CGSize(width: 100, height: 60))
        view.removeFromSuperview()
        XCTAssertNil(anchor.resolve())
        XCTAssertFalse(anchor.isAttached)
        LoomModalMorphContext.withRegion({ .init(view: self.view, rect: .zero) }) { XCTAssertIdentical(LoomModalMorphContext.currentRegion?()?.view, view) }
        XCTAssertNil(LoomModalMorphContext.currentRegion)
    }

    func testANativeSlotIsMadeByItsFactory() {
        LoomNativeSlots.register("test.slot") { (width: CGFloat) in LoomViewSlot(LoomHostView(frame: CGRect(x: 0, y: 0, width: width, height: 1))) }
        XCTAssertEqual(LoomNativeSlots.slot("test.slot", CGFloat(7))?.nativeHost.frame.width, 7)
        XCTAssertNil(LoomNativeSlots.slot("test.slot", "text"))
    }

    func testAnInteractionViewStaysOverItsElement() throws {
        let view = try XCTUnwrap(view.interactionView(id: "field"))
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 20, width: 100, height: 20))
        XCTAssertIdentical(self.view.interactionView(id: "field"), view)
        XCTAssertIdentical(hit(5, 25), self.view)
        XCTAssertNil(self.view.interactionView(id: "missing"))
        view.removeFromSuperview()
        XCTAssertNotIdentical(self.view.interactionView(id: "field"), view)
    }

    func testAForwardedWheelAndAPictureComeFromTheSurface() {
        let event = InputEventStub()
        event.locationInWindow = CGPoint(x: 15, y: 35)
        view.scrollWheel(with: event)
        XCTAssertEqual(surface.events, ["scroll 5 25"])
        XCTAssertEqual(view.snapshotImage(scale: 2)?.width, 2)
        XCTAssertFalse(view.isAccessibilityHidden)
        view.hideFromAccessibility()
        XCTAssertTrue(view.isAccessibilityHidden)
    }

    func testPlaybackAndTheCaptureHintReachTheSurface() {
        view.inputCaptureHint = "Press Esc"
        XCTAssertEqual(surface.inputCaptureHint, "Press Esc")
        view.showInputCaptureHint()
        view.setPlaybackActive(false)
        view.setPlaybackActive(false)
        view.setPlaybackActive(true)
        XCTAssertEqual(surface.events, ["hint", "release"])
        XCTAssertTrue(view.playbackActive)
    }
}
#endif
