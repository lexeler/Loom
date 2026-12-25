#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableSlotFadeTests: XCTestCase {
    private var now = 0.0
    private let window = LoomViewWindow(size: CGSize(width: 300, height: 300))
    private let page = LoomHostView(frame: .zero), child = LoomHostView(frame: CGRect(x: 0, y: 0, width: 160, height: 120))
    private lazy var slot = LoomViewSlot(page)

    override func setUp() {
        super.setUp()
        now = max(LoomHostClock.now, LoomHostMotion.latest)
        LoomHostMotion.now = { [unowned self] in self.now }
        page.addSubview(child)
    }

    override func tearDown() {
        window.root.subviews.forEach { $0.removeFromSuperview() }
        pass(1000)
        LoomHostMotion.now = { LoomHostClock.now }
        super.tearDown()
    }

    private func pass(_ seconds: Double) {
        now += seconds
        LoomHostMotion.advance(to: now)
    }

    private func stops(_ top: Double, _ bottom: Double) -> Value { .list([.double(top), .double(bottom)]) }

    private func screen(_ stops: Value, duration: Double = 0.2) throws -> LoomView {
        let source = """
        state stops = nil
        state duration = 0
        Media("slot").frame(width: 160, height: 120).mask(stops == nil ? nil : ["verticalFade": stops, "duration": duration, "curve": "linear"]).id("slot")
        """
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["stops": stops, "duration": .double(duration)],
                            frame: window.root.bounds, trust: .app, rendersInitially: false)
        view.media = { [slot] _, _ in slot }
        window.root.addSubview(view)
        view.updateNow()
        return view
    }

    private func set(_ view: LoomView, _ stops: Value) {
        view.runtime.set("stops", stops)
        view.updateNow()
    }

    private func check(_ expected: [Double], _ message: String = "", line: UInt = #line) {
        let shown = child.shownMask?.fade ?? []
        XCTAssertEqual(shown.count, expected.count, message, line: line)
        for (shown, expected) in zip(shown, expected) { XCTAssertEqual(shown, expected, accuracy: 1e-6, message, line: line) }
    }

    func testAFadeFollowsTheDocumentAndTheSizeOfTheChild() throws {
        let view = try screen(stops(0.25, 0.75)), element = try XCTUnwrap(view.element(id: "slot"))
        XCTAssertEqual(child.shownMask, LoomShownMask(frame: child.bounds, radius: 0, isInverted: false, fade: [0, 0.25, 0.75, 1]), "the first stops are there at once")
        child.frame.size = CGSize(width: 100, height: 90)
        slot.applySlot(element)
        XCTAssertEqual(child.shownMask?.frame, CGRect(x: 0, y: 0, width: 100, height: 90))
        set(view, .null)
        XCTAssertNil(child.layer?.mask)
        let other = SimpleLayer()
        child.layer?.mask = other
        slot.applySlot(element)
        XCTAssertTrue(child.layer?.mask === other, "another mask of the child stays")
    }

    func testAChangeMovesFromTheStopsThatAreShown() throws {
        let view = try screen(stops(0, 1)), element = try XCTUnwrap(view.element(id: "slot"))
        XCTAssertNil(child.shownMask, "nothing is hidden")
        set(view, stops(0.5, 1))
        XCTAssertNil(child.shownMask, "the move starts from the open slot")
        pass(0.05)
        slot.applySlot(element)
        pass(0.05)
        check([0, 0.25, 1, 1], "an update in between doesn't start the move again")
        set(view, stops(0, 0.5))
        check([0, 0.25, 1, 1], "the next move starts where the last one is")
        pass(0.1)
        check([0, 0.125, 0.75, 1])
        pass(0.1)
        check([0, 0, 0.5, 1])
    }

    func testAChangeWithoutADurationIsImmediate() throws {
        let view = try screen(stops(0, 1), duration: 0)
        set(view, stops(0.5, 1))
        check([0, 0.5, 1, 1])
        set(view, stops(0, 1))
        XCTAssertNil(child.shownMask)
    }

    func testASlotWithoutAFadeLeavesItsChildAlone() throws {
        let view = try screen(.null)
        XCTAssertFalse(child.wantsLayer)
        child.removeFromSuperview()
        set(view, stops(0.5, 1))
        slot.applySlot(try XCTUnwrap(view.element(id: "slot")))
        XCTAssertFalse(child.wantsLayer, "a view that left the slot")
    }

    func testAHostedLayerIsOnlyMaskedWhileItsFadeHidesSomething() throws {
        let layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 160, height: 120)), view = LoomLayerView(layer)
        child.removeFromSuperview()
        page.addSubview(view)
        let screen = try screen(stops(0, 1), duration: 0)
        XCTAssertNotNil(layer.mask)
        XCTAssertNil(layer.shownMask)
        XCTAssertFalse(layer.needsFlattening, "an open slot costs no picture")
        set(screen, stops(0, 0.5))
        XCTAssertEqual(layer.shownMask?.fade, [0, 0, 0.5, 1])
        XCTAssertTrue(layer.needsFlattening)
    }

    func testTheContentOfASheetFadesAndMovesWithItsDocument() throws {
        let source = """
        state fade = [0, 1]
        state high = 100
        ZStack {
            Media("modal:content").frame(width: 160, height: high).mask(["verticalFade": fade, "duration": 0.2, "curve": "linear"]).id("modal.content")
        }.frame(width: 300, height: 300).id("modal.container")
        """
        let sheet = LoomDocumentModalView(frame: window.root.bounds, chrome: .init(document: try LoomCompiler.compile(source), state: ["fade": stops(0.1, 0.9)], context: LoomUIContext(theme: .light, localize: { $0 })))
        window.root.addSubview(sheet)
        sheet.contentView.addSubview(child)
        XCTAssertNil(child.shownMask)
        sheet.refreshContent()
        check([0, 0.1, 0.9, 1], "the content came after the first update")
        XCTAssertEqual(child.shownMask?.frame, child.bounds)
        sheet.set(["fade": stops(0.5, 0.75)])
        pass(0.2)
        check([0, 0.5, 0.75, 1])
        XCTAssertEqual(sheet.contentView.frame, CGRect(x: 70, y: 100, width: 160, height: 100))
        sheet.set(["high": .int(200)], animation: (0.2, LoomCurve(kind: .timing("linear"), duration: 0.2, delay: 0)))
        XCTAssertEqual(sheet.contentView.frame, CGRect(x: 70, y: 50, width: 160, height: 200))
        XCTAssertEqual(sheet.contentView.shownFrame.minY, 100, accuracy: 0.01)
        pass(0.1)
        XCTAssertEqual(sheet.contentView.shownFrame.minY, 75, accuracy: 0.01, "the content moves with the sheet")
    }
}
#endif
