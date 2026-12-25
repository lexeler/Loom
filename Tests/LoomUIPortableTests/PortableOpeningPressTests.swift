#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class PortableOpeningPressTests: XCTestCase {
    private final class Surface: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        var log: [String] = []

        init(_ request: LoomViewSurfaceRequest) { session = LoomPlainSurface(request).session }
        func wear(_ theme: LoomTheme) {}
        func openingPressDidPresent() { log.append("presented") }
        func openingPressDidFinish(at point: CGPoint?) { log.append(point.map { "released \(Int($0.x)),\(Int($0.y))" } ?? "ended") }
    }

    private static let source = """
    state items = []
    VStack(spacing: 0) { for item, i in items { Rect().frame(width: 160, height: 28).onTap { emit("menuPick", i) }.id("menu.\\(i)") } }.frame(width: 160)
    """
    private let window = LoomViewWindow(size: CGSize(width: 600, height: 400)), start = CGPoint(x: 40, y: 50), beside = CGPoint(x: 500, y: 300)
    private var view: LoomView!, surface: Surface!
    private var picked: [[Int]] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        LoomView.makeSurface = { [unowned self] in
            let made = Surface($0)
            surface = made
            return made
        }
        view = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 100, height: 40)"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 20, y: 20, width: 100, height: 40), trust: .app)
        LoomView.makeSurface = nil
        window.setFrameOrigin(CGPoint(x: 700, y: 500))
        window.root.addSubview(view)
    }

    override func tearDown() {
        LoomPortableInput.shared.isActive = true
        LoomView.cancelOpeningPress()
        LoomMenuPresenter.closeAll()
        super.tearDown()
    }

    private func menu() throws -> LoomMenuPresenter {
        let document = try LoomCompiler.compile(Self.source)
        let menu = LoomMenuPresenter(entries: ["Reply", "Copy", "Delete"].map { LoomMenuEntry(title: $0) }, style: .init(backdrop: .veil, dark: false, fill: .white)) { items in
            LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["items": items], trust: .app, rendersInitially: false)
        }
        menu.onPick = { [weak self] in self?.picked.append($0) }
        return menu
    }

    private func press(_ tap: () -> Void = {}) {
        let event = HostEvent(.primaryDown, in: window, at: start)
        XCTAssertFalse(window.send(event))
        LoomPortableInput.shared.handling(event) { view.tapOnPress(tap) }
    }

    private func opened() throws -> LoomMenuPresenter {
        let menu = try menu()
        press { [unowned self] in
            guard let event = view.pressTapEvent else { return XCTFail("The tap runs inside the press") }
            menu.show(event: event, from: view)
        }
        return menu
    }

    private func row(_ index: Int, of menu: LoomMenuPresenter) throws -> CGPoint {
        let content = try XCTUnwrap(menu.levels.first).content, rect = content.rect(of: try XCTUnwrap(content.element(id: "menu.\(index)")))
        return content.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
    }

    @discardableResult
    private func send(_ kind: LoomEventKind, _ point: CGPoint) -> Bool { window.send(HostEvent(kind, in: window, at: point)) }

    func testTheReleaseOfThePressThatOpenedTheMenuChoosesTheRowUnderIt() throws {
        for index in 0..<3 {
            let menu = try opened(), item = try row(index, of: menu)
            XCTAssertTrue(send(.primaryDragged, item))
            XCTAssertEqual(picked, [])
            XCTAssertTrue(send(.primaryUp, item), "the page under the menu does not hear of the release")
            XCTAssertEqual(picked, [[index]])
            XCTAssertTrue(menu.isClosed)
            XCTAssertNil(view.pressTapEvent)
            picked = []
        }
    }

    func testAShortClickOrAReleaseBesideTheMenuKeepsItOpen() throws {
        for end in [start, CGPoint(x: 42.5, y: 50.5), beside] {
            let menu = try opened(), content = try XCTUnwrap(menu.levels.first).content
            XCTAssertEqual(content.bounds.contains(content.convert(end, from: nil)), end.x == 42.5)
            XCTAssertTrue(send(.primaryDragged, end))
            XCTAssertTrue(send(.primaryUp, end))
            XCTAssertFalse(menu.isClosed)
            for kind in [LoomEventKind.primaryDown, .primaryUp] { XCTAssertFalse(send(kind, beside)) }
            XCTAssertTrue(menu.isClosed, "a click beside the menu closes it")
        }
        XCTAssertEqual(picked, [])
    }

    func testAMenuThatOpensAfterTheTapGetsTheReleaseToo() throws {
        let menu = try menu()
        press()
        XCTAssertFalse(send(.primaryDragged, CGPoint(x: 60, y: 50)), "without a menu the page keeps the press")
        XCTAssertEqual(surface.log, [])
        menu.show(event: try XCTUnwrap(view.pressTapEvent), from: view)
        let item = try row(2, of: menu)
        XCTAssertTrue(send(.primaryUp, item))
        XCTAssertEqual(picked, [[2]])
        XCTAssertNil(view.pressTapEvent)
    }

    func testAPressWithoutAMenuLeavesItsEventsToThePage() {
        press()
        XCTAssertNotNil(view.pressTapEvent)
        XCTAssertFalse(send(.primaryDragged, beside))
        XCTAssertFalse(send(.primaryUp, beside))
        XCTAssertNil(view.pressTapEvent)
        XCTAssertEqual(surface.log, [])
    }

    func testAPressThatIsTakenAwayChoosesNothing() throws {
        let ends: [(closes: Bool, end: () -> Void)] = [(true, { LoomPortableInput.shared.isActive = false }), (false, { LoomView.cancelOpeningPress() })]
        for (closes, end) in ends {
            let menu = try opened(), item = try row(1, of: menu)
            send(.primaryDragged, item)
            end()
            XCTAssertEqual(menu.isClosed, closes)
            XCTAssertNil(view.pressTapEvent)
            XCTAssertEqual(surface.log, ["presented", "ended"])
            XCTAssertFalse(send(.primaryUp, item))
            XCTAssertEqual(picked, [])
            LoomPortableInput.shared.isActive = true
            surface.log = []
            menu.closeAll()
        }
    }

    func testTheSecondButtonDuringThePress() throws {
        let menu = try opened(), item = try row(1, of: menu)
        send(.primaryDragged, item)
        for kind in [LoomEventKind.secondaryDown, .secondaryUp] { send(kind, item) }
        XCTAssertFalse(menu.isClosed)
        XCTAssertTrue(send(.primaryUp, item))
        XCTAssertEqual(picked, [[1]])
        let other = try opened(), place = try row(1, of: other)
        send(.primaryDragged, beside)
        send(.secondaryDown, beside)
        XCTAssertTrue(other.isClosed)
        send(.secondaryUp, beside)
        XCTAssertTrue(send(.primaryUp, place))
        XCTAssertEqual(picked, [[1]], "a closed menu chooses nothing")
        XCTAssertEqual(surface.log.last, "released \(Int(place.x) - 20),\(Int(place.y) - 20)")
    }

    func testTheSurfaceHearsWhenThePressOpensSomethingAndWhereItEnds() {
        press { [unowned self] in
            LoomView.protectOpeningPress(in: LoomViewWindow(size: .zero))
            XCTAssertEqual(surface.log, [])
            LoomView.protectOpeningPress(in: window)
            XCTAssertEqual(surface.log, ["presented"])
        }
        XCTAssertTrue(send(.primaryUp, CGPoint(x: 55, y: 27)))
        XCTAssertEqual(surface.log, ["presented", "released 35,7"])
    }

    func testOnlyThePressOfThePointerIsAnOpeningPress() {
        var taps = 0
        let tap = { [unowned self] in
            taps += 1
            XCTAssertNil(view.pressTapEvent)
        }
        view.tapOnPress(tap)
        for kind in [LoomEventKind.primaryUp, .secondaryDown, .keyDown] {
            LoomPortableInput.shared.handling(HostEvent(kind, in: window, at: start)) { view.tapOnPress(tap) }
        }
        XCTAssertEqual(taps, 4)
    }
}
#endif
