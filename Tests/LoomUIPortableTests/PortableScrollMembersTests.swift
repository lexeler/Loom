#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableScrollMembersTests: XCTestCase {
    private static let list = """
    state rows = []
    ScrollView { LazyVStack(spacing: 0) { for row in rows key row { Rect().frame(width: 100, height: 20).id("row.\\(row)") } } }.frame(width: 100, height: 100).id("list")
    """
    private static let pages = """
    state page = 0
    state turns = 0
    Pager(selection: $page) {
        Rect().frame(width: 100, height: 100)
        Rect().frame(width: 100, height: 100)
        Rect().frame(width: 100, height: 100)
    }.onPage { turns = turns + 1 }.frame(width: 100, height: 100).id("pager")
    """
    private static let players = "HStack(spacing: 0) { for name in [\"a\", \"b\"] { Media(name).frame(width: 50, height: 20) } }"

    private let window = LoomViewWindow(size: CGSize(width: 100, height: 100))

    override func tearDown() {
        LoomPortableInput.shared.isActive = true
        super.tearDown()
    }

    private func show(_ source: String, state: [String: Value] = [:], layers: LoomHostedLayerFactory? = nil) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: state,
                            frame: CGRect(x: 0, y: 0, width: 100, height: 100), layers: layers, trust: .app)
        window.root.addSubview(view)
        return view
    }

    private func rows(_ range: Range<Int>) -> Value { .list(range.map { .int($0) }) }
    private func list(_ range: Range<Int> = 0..<200) throws -> LoomView { try show(Self.list, state: ["rows": rows(range)]) }

    func testTheMarginSetsHowManyRowsAreBuiltAhead() throws {
        func built(_ margin: CGFloat?) throws -> Int {
            let view = try list(0..<0)
            if let margin { view.lazyMargin = margin }
            view.runtime.set("rows", rows(0..<200))
            view.updateNow()
            return view.elements(where: { $0.style.id.hasPrefix("row.") }, limit: .max).count
        }
        XCTAssertEqual(try list().lazyMargin, 0.5)
        XCTAssertLessThan(try built(0), try built(nil))
        XCTAssertLessThan(try built(nil), try built(2))
    }

    private func wheel(_ dx: CGFloat, _ phase: LoomEventPhase, at time: Double) -> InputEventStub {
        let event = InputEventStub(dx: dx, phase: phase, at: time)
        (event.eventWindow, event.locationInWindow) = (window, CGPoint(x: 50, y: 50))
        return event
    }

    func testAWheelTurnsThePage() throws {
        let view = try show(Self.pages), pager = try XCTUnwrap(view.element(id: "pager"))
        XCTAssertFalse(view.pagerWheel(wheel(0, .began, at: 0)))
        let toNext: CGFloat = LoomView.isScrollInverted ? -1 : 1
        XCTAssertTrue(view.pagerWheel(wheel(30 * toNext, .changed, at: 0.01)))
        XCTAssertTrue(view.pagerWheel(wheel(40 * toNext, .changed, at: 0.02)))
        XCTAssertNotEqual(pager.pagerOffset, 0)
        XCTAssertFalse(view.pagerWheel(wheel(0, .ended, at: 0.03)))
        XCTAssertEqual(view.runtime.value(of: "page"), .int(1))
        XCTAssertEqual(pager.pagerOffset, 0)
        XCTAssertEqual(pager.scrollOffset.x, pager.pagerRest)
        XCTAssertNotEqual(view.runtime.value(of: "turns"), .int(0))
    }

    func testAWheelDoesNotTurnPastTheFirstPageOrWithoutPages() throws {
        let view = try show(Self.pages), toPrevious: CGFloat = LoomView.isScrollInverted ? 1 : -1
        _ = view.pagerWheel(wheel(0, .began, at: 0))
        XCTAssertFalse(view.pagerWheel(wheel(40 * toPrevious, .changed, at: 0.01)))
        XCTAssertFalse(try list().pagerWheel(wheel(-40, .changed, at: 0)))
    }

    func testAnUnfinishedTurnRestsWhenTheViewLeaves() throws {
        let view = try show(Self.pages), pager = try XCTUnwrap(view.element(id: "pager"))
        _ = view.pagerWheel(wheel(0, .began, at: 0))
        _ = view.pagerWheel(wheel(LoomView.isScrollInverted ? -40 : 40, .changed, at: 0.01))
        view.removeFromSuperview()
        XCTAssertEqual(pager.pagerOffset, 0)
        XCTAssertEqual(pager.scrollOffset.x, pager.pagerRest)
    }

    func testTheFirstPressOnlyWakesTheWindowWhenTheHostSaysSo() throws {
        let view = try list()
        var presses: [LoomEventKind] = []
        view.onHostPrimaryPointer = { event, _ in presses.append(event.eventKind); return true }
        view.firstMouse = { _ in false }
        LoomPortableInput.shared.isActive = false
        XCTAssertTrue(window.send(HostEvent(.primaryDown, in: window, at: CGPoint(x: 5, y: 5))))
        LoomPortableInput.shared.isActive = true
        XCTAssertTrue(window.send(HostEvent(.primaryUp, in: window, at: CGPoint(x: 5, y: 5))))
        XCTAssertEqual(presses, [])
        XCTAssertTrue(window.send(HostEvent(.primaryDown, in: window, at: CGPoint(x: 5, y: 5))))
        XCTAssertEqual(presses, [.primaryDown])
        view.firstMouse = nil
        LoomPortableInput.shared.isActive = false
        XCTAssertTrue(window.send(HostEvent(.primaryDown, in: window, at: CGPoint(x: 5, y: 5))))
        XCTAssertEqual(presses, [.primaryDown, .primaryDown])
    }

    private final class Player: LoomHostedLayer {
        let mountLayer: LoomHostLayer = SimpleLayer()
        let playsMedia = true
        var isPlaying = false
        func mount(in host: LoomHost?) {}
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
        func setPlayable(_ playable: Bool) { isPlaying = playable }
    }

    private func players(scrolledBy distance: CGFloat, at time: Double) throws -> (view: LoomView, playing: () -> [Bool]) {
        var players: [Player] = []
        let view = try show(Self.players) { _ in
            players.append(Player())
            return players.last
        }
        XCTAssertEqual(players.map(\.isPlaying), [true, true])
        view.pacesHostedStartsWhileScrolling = true
        XCTAssertTrue(view.pacesHostedStartsWhileScrolling)
        view.playsHostedLayers = false
        view.hostedPace.note(.zero, at: time)
        view.hostedPace.note(CGPoint(x: 0, y: distance), at: time + 0.01)
        view.playsHostedLayers = true
        XCTAssertEqual(players.map(\.isPlaying), [false, false])
        return (view, { players.map(\.isPlaying) })
    }

    private func pause() {
        let done = expectation(description: "time passes")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func testPlayersWaitForAFastScrollToEnd() throws {
        let fast = try players(scrolledBy: 5000, at: LoomHostMotion.now())
        pause()
        XCTAssertEqual(fast.playing(), [true, true])
    }

    func testPlayersStartDuringASlowScrollOnly() throws {
        let later = LoomHostMotion.now() + 60
        let slow = try players(scrolledBy: 0.5, at: later), fast = try players(scrolledBy: 5000, at: later)
        pause()
        XCTAssertEqual([slow.playing(), fast.playing()], [[true, true], [false, false]])
    }
}

final class PortableMenuPanelTests: XCTestCase {
    private func panel(_ backdrop: LoomMenuPanel.Backdrop = .blur) -> LoomMenuPanel {
        LoomMenuPanel(content: LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 100)), backdrop: backdrop, fill: .white, cornerRadius: 12)
    }

    func testTheBodyAndTheBackdropArePlacedApart() {
        let menu = panel(), body = CGRect(x: 10, y: 10, width: 180, height: 80), bar = CGRect(x: 20, y: 20, width: 100, height: 30)
        XCTAssertEqual(menu.content.frame, menu.bounds)
        XCTAssertEqual(menu.materialView?.frame, menu.bounds)
        menu.bodyRect = body
        XCTAssertEqual(menu.content.frame, body)
        XCTAssertEqual(menu.materialView?.frame, body)
        menu.backdropRect = bar
        XCTAssertEqual(menu.content.frame, body)
        XCTAssertEqual(menu.materialView?.frame, bar)
        XCTAssertNil(panel(.veil).materialView)
    }

    func testHitsStopAtTheRevealedPart() {
        let menu = panel()
        menu.bodyRect = CGRect(x: 10, y: 10, width: 180, height: 80)
        menu.backdropRect = CGRect(x: 20, y: 20, width: 100, height: 30)
        XCTAssertIdentical(menu.hitTest(CGPoint(x: 150, y: 60)), menu.content)
        menu.clipsContentHitsToReveal = true
        XCTAssertIdentical(menu.hitTest(CGPoint(x: 150, y: 60)), menu)
        XCTAssertIdentical(menu.hitTest(CGPoint(x: 50, y: 30)), menu.content)
        menu.backdropRect = menu.bodyRect
        XCTAssertIdentical(menu.hitTest(CGPoint(x: 150, y: 60)), menu.content)
        XCTAssertNil(menu.hitTest(CGPoint(x: 300, y: 60)))
    }

    private func alpha(_ shadow: LoomMenuShadowLayer, _ x: CGFloat, _ y: CGFloat) throws -> Int {
        let image = try XCTUnwrap(shadow.picture), scale = shadow.contentsScale
        #if canImport(CoreGraphics)
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data, row = image.bytesPerRow
        #else
        let bytes = image.pixels, row = image.bytesPerRow
        #endif
        return Int(bytes[Int(y * scale) * row + Int(x * scale) * 4 + 3])
    }

    func testTheShadowIsDrawnOnlyOutsideTheShape() throws {
        let shadow = LoomMenuShadowLayer(radius: 4, opacity: 0.5), inset = LoomMenuShadowLayer.inset
        shadow.update(roundedRect: CGRect(x: 10, y: 20, width: 100, height: 60), cornerRadius: 12)
        XCTAssertEqual(shadow.frame, CGRect(x: 10 - inset, y: 20 - inset, width: 100 + inset * 2, height: 60 + inset * 2))
        XCTAssertEqual(try alpha(shadow, inset + 50, inset + 30), 0)
        XCTAssertEqual(try alpha(shadow, 2, 2), 0)
        let edge = try alpha(shadow, inset + 50, inset - 1), far = try alpha(shadow, inset + 50, inset - 6)
        XCTAssertGreaterThan(edge, 40)
        XCTAssertLessThan(edge, 64)
        XCTAssertLessThan(far, edge)
        let dropped = LoomMenuShadowLayer(radius: 4, opacity: 0.5, drop: 3)
        dropped.update(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 60), cornerRadius: 12)
        XCTAssertGreaterThan(try alpha(dropped, inset + 50, inset + 62), try alpha(dropped, inset + 50, inset - 2))
    }
}
#endif
