#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class PortableNativeHitTests: XCTestCase {
    private let window = LoomViewWindow(size: CGSize(width: 200, height: 150))
    private let point = CGPoint(x: 25, y: 35)

    private func mount(_ top: LoomViewSlot, over bottom: LoomViewSlot? = nil) throws -> LoomView {
        let doc = try LoomCompiler.compile("""
        ZStack {
            Media("bottom").frame(width: 100, height: 60)
            Media("top").frame(width: 100, height: 60).id("top")
        }
        """)
        let view = LoomView(document: doc, frame: CGRect(x: 20, y: 30, width: 100, height: 60),
                            media: { element, _ in element.style.image == "top" ? top : bottom }, trust: .app)
        window.root.addSubview(view)
        return view
    }

    func testDecliningAPressDoesNotKeepItsWindowAlive() throws {
        let doc = try LoomCompiler.compile("Text(\"press\")")
        weak var owner: LoomViewWindow?
        do {
            let window = LoomViewWindow(size: self.window.root.bounds.size)
            owner = window
            let view = LoomView(document: doc, frame: window.root.bounds)
            window.root.addSubview(view)
            XCTAssertIdentical(window.root.hitTest(point), view)
            XCTAssertFalse(window.send(HostEvent(.secondaryDown, in: window, at: point)))
            XCTAssertNil(view.menuEvent)
            XCTAssertNil(view.activationEvent)
        }
        XCTAssertNil(owner)
    }

    func testNestedPressRestoresTheMenuEventOnlyUntilTheHandlerReturns() throws {
        let slot = LoomViewSlot(LoomHostView())
        slot.hitPolicy = .none
        let view = try mount(slot)
        view.onHostPrimaryPointer = { [unowned view] event, _ in
            XCTAssertIdentical(view.activationEvent, event)
            XCTAssertNil(view.menuEvent)
            return true
        }
        view.onHostSecondaryPointer = { [unowned view, unowned window] event, _ in
            XCTAssertIdentical(view.menuEvent, event)
            XCTAssertTrue(window.send(HostEvent(.primaryDown, in: window, at: event.locationInWindow)))
            XCTAssertIdentical(view.menuEvent, event)
            XCTAssertIdentical(view.activationEvent, event)
            return true
        }
        XCTAssertTrue(window.send(HostEvent(.secondaryDown, in: window, at: point)))
        XCTAssertNil(view.menuEvent)
        XCTAssertNil(view.activationEvent)
        XCTAssertTrue(window.send(HostEvent(.primaryUp, in: window, at: point)))
        XCTAssertNil(view.activationEvent)
    }

    func testOnlyTheAllowedPartsOfTheSlotTakeAPress() throws {
        let host = LoomHostView(), button = LoomHostView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        host.addSubview(button)
        let slot = LoomViewSlot(host)
        let view = try mount(slot)
        let background = CGPoint(x: 60, y: 50)
        XCTAssertIdentical(window.root.hitTest(background), host)
        slot.hitPolicy = .subviews
        XCTAssertIdentical(window.root.hitTest(background), view)
        XCTAssertIdentical(window.root.hitTest(point), button)

        slot.hitPolicy = .none
        XCTAssertIdentical(window.root.hitTest(point), view)
        var presses: [CGPoint] = []
        view.onHostPrimaryPointer = { _, local in presses.append(local); return true }
        XCTAssertTrue(window.send(HostEvent(.primaryDown, in: window, at: point)))
        XCTAssertEqual(presses, [CGPoint(x: 5, y: 5)])
        slot.hitPolicy = .view
        XCTAssertIdentical(window.root.hitTest(point), button)
        XCTAssertFalse(window.send(HostEvent(.primaryDown, in: window, at: point)))
        XCTAssertEqual(presses.count, 1)
    }

    func testAnElementAboveTheNativesTakesThePressBeforeThem() throws {
        let doc = try LoomCompiler.compile("""
        state raised = false
        ZStack(alignment: .topLeading) {
            Media("low").frame(width: 100, height: 60)
            Rect().frame(width: 10, height: 60).offset(x: 40).onDrag { emit("drag") }.aboveNatives()
            if raised { Media("high").frame(width: 100, height: 60).aboveNatives() }
        }
        """)
        let low = LoomHostView(), high = LoomHostView()
        let view = LoomView(document: doc, frame: CGRect(x: 20, y: 30, width: 100, height: 60), media: { element, _ in LoomViewSlot(element.style.image == "low" ? low : high) }, trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        XCTAssertIdentical(window.root.hitTest(CGPoint(x: 30, y: 50)), low)
        XCTAssertIdentical(window.root.hitTest(CGPoint(x: 65, y: 50)), view)
        XCTAssertIdentical(window.root.hitTest(CGPoint(x: 75, y: 50)), low)
        view.runtime.set("raised", .bool(true))
        view.updateNow()
        XCTAssertIdentical(window.root.hitTest(CGPoint(x: 65, y: 50)), high)
    }

    func testContentOverMediaInAScrollTakesThePressBeforeIt() throws {
        func page(_ label: String) throws -> (LoomView, LoomHostView, LoomHostView) {
            let doc = try LoomCompiler.compile("""
            ZStack(alignment: .topLeading) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack(alignment: .topLeading) {
                            Media("film").frame(width: 100, height: 60)
                            \(label)
                        }
                        Rect().frame(width: 100, height: 100)
                    }
                }.id("page").frame(width: 100, height: 60)
                Media("bar").frame(width: 100, height: 10)
            }
            """)
            let film = LoomHostView(), bar = LoomHostView()
            let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 100, height: 60), media: { element, _ in LoomViewSlot(element.style.image == "film" ? film : bar) }, trust: .app)
            window.root.subviews.forEach { $0.removeFromSuperview() }
            window.root.addSubview(view)
            view.updateNow()
            return (view, film, bar)
        }
        func hit(_ x: CGFloat, _ y: CGFloat) -> LoomHostView? { window.root.hitTest(CGPoint(x: x, y: y)) }
        let label = "Rect().frame(width: 20, height: 30)"
        let (view, film, bar) = try page(label)
        view.mediaFollowsScroll = true
        XCTAssertIdentical(hit(5, 20), film)
        view.liftsContentOverMedia = true
        XCTAssertIdentical(hit(5, 20), view)
        XCTAssertIdentical(hit(5, 5), bar)
        XCTAssertIdentical(hit(40, 20), film)
        view.scroll(id: "page", toOffset: 15, animated: false)
        view.updateNow()
        XCTAssertIdentical(hit(5, 12), view)
        XCTAssertIdentical(hit(5, 20), film)
        view.mediaFollowsScroll = false
        XCTAssertIdentical(hit(5, 12), film)

        let (other, video, _) = try page(label + ".aboveNatives()")
        XCTAssertIdentical(hit(5, 20), video)
        other.aboveNativesInScrolls = true
        XCTAssertIdentical(hit(5, 20), other)
        XCTAssertIdentical(hit(40, 20), video)
        other.aboveNativesInScrolls = false
        XCTAssertIdentical(hit(5, 20), video)
    }

    func testPassingSlotsRevealLowerViewsAndReleaseRestoresOrdinaryHits() throws {
        let upper = LoomHostView(), lower = LoomHostView()
        let top = LoomViewSlot(upper), bottom = LoomViewSlot(lower)
        let view = try mount(top, over: bottom)
        XCTAssertIdentical(window.root.hitTest(point), upper)
        top.hitPolicy = .none
        XCTAssertIdentical(window.root.hitTest(point), lower)
        bottom.hitPolicy = .subviews
        XCTAssertIdentical(window.root.hitTest(point), view)
        view.passesThroughUnpainted = true
        XCTAssertIdentical(window.root.hitTest(point), window.root)
        XCTAssertIdentical(view.releaseNative(for: try XCTUnwrap(view.element(id: "top"))), upper)
        XCTAssertIdentical(window.root.hitTest(point), upper)
    }

    func testRedirectsRespectBothTheSlotAndTheTarget() throws {
        let scroll = ScrollView(frame: .zero), lower = LoomHostView(), other = LoomHostView()
        let top = LoomViewSlot(scroll), bottom = LoomViewSlot(lower)
        let view = try mount(top, over: bottom)
        bottom.hitPolicy = .none
        scroll.hitTestRedirect = { _, _ in lower }
        XCTAssertIdentical(window.root.hitTest(point), view)
        top.hitPolicy = .subviews
        XCTAssertIdentical(window.root.hitTest(point), view)
        scroll.hitTestRedirect = { _, _ in other }
        XCTAssertIdentical(window.root.hitTest(point), view)
        top.hitPolicy = .view
        XCTAssertIdentical(window.root.hitTest(point), other)
        let child = LoomHostView()
        scroll.contentView.addSubview(child)
        scroll.hitTestRedirect = { _, _ in child }
        top.hitPolicy = .subviews
        XCTAssertIdentical(window.root.hitTest(point), child)
    }

    private func wheel() -> Bool {
        let event = InputEventStub(dy: -10)
        event.eventWindow = window
        event.locationInWindow = point
        return window.send(event)
    }

    func testNestedScrollViewRespectsTheSlotAndViewsAboveIt() throws {
        let host = LoomHostView(), scroll = ScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        scroll.documentView = LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 200))
        host.addSubview(scroll)
        let slot = LoomViewSlot(host)
        let view = try mount(slot)
        var received = 0
        view.onHostScrollWheel = { _ in received += 1; return true }
        slot.hitPolicy = .none
        XCTAssertTrue(wheel())
        XCTAssertEqual(received, 1)
        XCTAssertEqual(scroll.offset.y, 0)
        slot.hitPolicy = .subviews
        XCTAssertTrue(wheel())
        XCTAssertEqual(scroll.offset.y, 10)
        slot.hitPolicy = .view
        XCTAssertTrue(wheel())
        XCTAssertEqual(scroll.offset.y, 20)
        window.root.addSubview(LoomHostView(frame: view.frame))
        XCTAssertFalse(wheel())
        XCTAssertEqual(scroll.offset.y, 20)
        XCTAssertEqual(received, 1)
    }

    func testWheelUsesWindowCoordinatesAndFollowsARedirectOutsideTheTargetFrame() throws {
        let source = ScrollView(frame: .zero)
        source.documentView = LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 200))
        let view = try mount(LoomViewSlot(source))
        XCTAssertTrue(wheel())
        XCTAssertEqual(source.offset.y, 10)

        let target = ScrollView(frame: CGRect(x: 60, y: 0, width: 30, height: 60))
        target.documentView = LoomHostView(frame: CGRect(x: 0, y: 0, width: 30, height: 200))
        view.addSubview(target)
        source.hitTestRedirect = { _, _ in target }
        XCTAssertTrue(wheel())
        XCTAssertEqual(target.offset.y, 10)
        XCTAssertEqual(source.offset.y, 10)
    }
}
#endif
