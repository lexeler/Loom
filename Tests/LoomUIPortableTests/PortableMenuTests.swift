#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class HostEvent: LoomInputEvent {
    let eventKind: LoomEventKind
    let eventWindow: LoomHostWindow?
    let eventPhase: LoomEventPhase, eventMomentum: LoomEventPhase = []
    let eventModifiers: LoomModifierFlags
    let rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
    let timestamp = LoomHostClock.now
    let locationInWindow: CGPoint
    let eventNumber = 1, clickCount = 1
    let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
    let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = true, isARepeat = false
    let magnification: CGFloat, rotation: Float = 0
    let keyCode: UInt16
    let characters: String?
    var charactersIgnoringModifiers: String? { characters }

    init(_ kind: LoomEventKind, in window: LoomViewWindow, at point: CGPoint = .zero, key: UInt16 = 0, characters: String? = nil, modifiers: LoomModifierFlags = [], phase: LoomEventPhase = [], magnification: CGFloat = 0) {
        (eventKind, eventWindow, locationInWindow, keyCode, self.characters, eventModifiers, eventPhase, self.magnification) = (kind, window, point, key, characters, modifiers, phase, magnification)
    }
}

final class PortableMenuTests: XCTestCase {
    private static let source = """
    state items = []
    state selected = -1
    state hovered = -1
    state scrolls = false
    VStack(spacing: 0) { for item, i in items { Rect().frame(width: 160, height: 28).onTap { emit("menuPick", i) }.id("menu.\\(i)") } }.frame(width: 160)
    """
    private let window = LoomViewWindow(size: CGSize(width: 600, height: 400))
    private let owner = LoomHostView(frame: CGRect(x: 20, y: 20, width: 100, height: 40))
    private var picked: [[Int]] = [], closed = 0, held: [LoomMenuPresenter] = []

    override func setUp() {
        super.setUp()
        window.root.addSubview(owner)
    }

    override func tearDown() {
        LoomMenuPresenter.closeAll()
        super.tearDown()
    }

    private func open(_ entries: [LoomMenuEntry], at point: CGPoint = CGPoint(x: 40, y: 50)) throws -> LoomMenuPresenter {
        let document = try LoomCompiler.compile(Self.source)
        let menu = LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: .white)) { items in
            LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["items": items], trust: .app, rendersInitially: false)
        }
        menu.onPick = { [weak self] in self?.picked.append($0) }
        menu.onClose = { [weak self] in self?.closed += 1 }
        menu.show(event: HostEvent(.secondaryDown, in: window, at: point), from: owner)
        held.append(menu)
        return menu
    }

    private func key(_ code: UInt16) -> Bool { window.send(HostEvent(.keyDown, in: window, key: code)) }
    private func shown(_ menu: LoomMenuPresenter, _ level: Int = 0) -> CGRect { menu.levels[level].surface.panel.convert(menu.levels[level].surface.panel.bounds, to: nil) }
    private var three: [LoomMenuEntry] { ["Reply", "Copy", "Delete"].map { LoomMenuEntry(title: $0) } }

    func testTheMenuOpensUnderThePointerInsideTheWindow() throws {
        let menu = try open(three)
        let rect = shown(menu)
        XCTAssertEqual(rect.size, CGSize(width: max(160, LoomMenuLayout.minWidth), height: 84))
        XCTAssertEqual(rect.minY, 50, accuracy: 0.5)
        XCTAssertEqual(rect.minX, 42, accuracy: 0.5)
        let low = try open(three, at: CGPoint(x: 590, y: 395))
        XCTAssertTrue(window.root.bounds.contains(shown(low)), "\(shown(low))")
    }

    func testArrowsAndReturnPickARow() throws {
        let menu = try open(three)
        XCTAssertTrue(key(125))
        XCTAssertTrue(key(125))
        XCTAssertEqual(menu.levels[0].selected, 1)
        XCTAssertEqual(menu.levels[0].content.runtime.value(of: "selected"), .int(1))
        XCTAssertTrue(key(36))
        XCTAssertEqual(picked, [[1]])
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(key(125), "a closed menu takes no keys")
    }

    func testEscapeAndAClickOutsideClose() throws {
        _ = try open(three)
        XCTAssertTrue(key(53))
        XCTAssertEqual(closed, 1)
        _ = try open(three)
        for kind in [LoomEventKind.primaryDown, .primaryUp] { _ = window.send(HostEvent(kind, in: window, at: CGPoint(x: 500, y: 300))) }
        XCTAssertEqual(closed, 2)
        XCTAssertTrue(picked.isEmpty)
    }

    func testThePointerHighlightsARowAndAClickPicksIt() throws {
        let menu = try open(three)
        let point = CGPoint(x: shown(menu).midX, y: shown(menu).minY + 70)
        _ = window.send(HostEvent(.moved, in: window, at: point))
        XCTAssertEqual(menu.levels[0].hovered, 2)
        XCTAssertFalse(window.send(HostEvent(.primaryDown, in: window, at: point)), "the row's document gets the press")
        XCTAssertFalse(menu.isClosed)
        menu.levels[0].content.click(at: menu.levels[0].content.convert(point, from: nil))
        XCTAssertEqual(picked, [[2]])
    }

    func testASubmenuOpensBesideItsRowAndClosesWithTheMenu() throws {
        let menu = try open([LoomMenuEntry(title: "Mute", submenu: three), LoomMenuEntry(title: "Pin")])
        menu.presentSubmenu(from: menu.levels[0], row: 0)
        XCTAssertEqual(menu.levels.count, 2)
        let parent = shown(menu), child = shown(menu, 1)
        XCTAssertGreaterThan(child.minX, parent.midX)
        XCTAssertEqual(child.minY, parent.minY, accuracy: 30)
        menu.activate(menu.levels[1], row: 2, byMouse: true)
        XCTAssertEqual(picked, [[0, 2]])
        XCTAssertTrue(menu.isClosed)
    }

    func testLosingTheWindowClosesTheMenu() throws {
        _ = try open(three)
        window.isKeyWindow = false
        XCTAssertEqual(closed, 1)
        window.isKeyWindow = true
        _ = try open(three)
        LoomPortableInput.shared.isActive = false
        XCTAssertEqual(closed, 2)
        LoomPortableInput.shared.isActive = true
    }
}

final class PortableDocumentModalTests: XCTestCase {
    private final class Content: LoomDocumentModalContent {
        let view: LoomPlatformView = LoomHostView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let chrome: Document
        var modalFrame = CGRect(x: 0, y: 0, width: 300, height: 200)
        var modalSize = CGSize(width: 300, height: 200)
        var modalTraits = LoomDocumentModal.Traits()
        var modalCornerRadius: CGFloat = 10
        var modalBackgroundColor: LoomColor?
        var events: [String] = []
        weak var modal: LoomDocumentModal?

        init(_ chrome: Document) { self.chrome = chrome }

        func modalChrome(bounds: CGSize) -> LoomDocumentModal.Chrome {
            .init(document: chrome, state: ["requested": LoomDocumentModal.requested(modalSize), "bw": .double(bounds.width), "bh": .double(bounds.height)], context: LoomUIContext(theme: .light, localize: { $0 }))
        }

        func modalAttach(_ modal: LoomDocumentModal?, window: LoomHostWindow) { self.modal = modal; events.append(modal == nil ? "detach" : "attach") }
        func modalLoad() { events.append("load") }
        func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void { ready(); return {} }
        func modalWillAppear() { events.append("willAppear") }
        func modalDidAppear(_ animated: Bool) { events.append("didAppear") }
        func modalWillDisappear() { events.append("willDisappear") }
        func modalDidDisappear() { events.append("didDisappear") }
        func modalMeasure(_ size: CGSize) {}
        func modalLayout(_ frame: CGRect, duration: Double?, curve: String) { view.frame = frame }
        func modalDidResize(_ size: CGSize, animated: Bool) { modalSize = size }

        func modalPerform(_ action: String, _ arguments: [Value], in modal: LoomDocumentModal) -> LoomDocumentModal.KeyResult? {
            events.append(action)
            guard action == "askEscape" else { return nil }
            modal.dismiss()
            return .invoked
        }

        func modalFirstResponder() -> LoomFocusTarget? { view }
    }

    private static let chrome = """
    state requested = nil
    state bw = 0
    state bh = 0
    state footer = nil
    state moves = nil
    state morphing = false
    state full = false
    state blur = false
    state dimAlpha = 0.3
    state blurShown = true
    on present(steps, layer) { moves = ["n": 1, "done": "chrome", "chrome": ["duration": 0.2, "opacity": [0, 1]]] }
    on dismiss(kind, layer) { moves = ["n": 2, "done": "chrome", "chrome": ["duration": 0.2, "opacity": [1, 0]]] }
    ZStack {
        Spacer().fillWidth().fillHeight().onTap { emit("background", x, y) }.id("modal.dim")
        ZStack(alignment: .topLeading) {
            Spacer().frame(width: requested[0], height: requested[1]).id("modal.page")
            Media("modal:content").frame(width: requested[0], height: requested[1]).id("modal.content")
        }.id("modal.container")
    }.frame(width: bw, height: bh)
    """
    private static var clock = max(LoomHostClock.now, LoomHostMotion.latest)
    private let window = LoomViewWindow(size: CGSize(width: 800, height: 600))
    private var content: Content!

    override func setUpWithError() throws {
        content = Content(try LoomCompiler.compile(Self.chrome))
        Self.clock = max(Self.clock, LoomHostMotion.latest)
        LoomHostMotion.now = { Self.clock }
    }

    override func tearDown() {
        for modal in LoomDocumentModal.presented { modal.dismiss(.noneDelayed(duration: 0)) }
        wait(5)
        LoomHostMotion.now = { LoomHostClock.now }
        super.tearDown()
    }

    private func wait(_ seconds: Double) {
        Self.clock += seconds
        LoomHostMotion.advance(to: Self.clock)
    }

    private func present(animated: Bool = true) -> LoomDocumentModal {
        let modal = LoomDocumentModal(content: content, window: window, animated: animated)
        modal.show()
        return modal
    }

    func testAModalOpensCentredFadesInAndTakesFocus() {
        let modal = present()
        XCTAssertTrue(LoomDocumentModal.presented.contains { $0 === modal })
        XCTAssertTrue(modal.isPresented(in: window))
        XCTAssertEqual(modal.rootView.containerFrame, CGRect(x: 250, y: 200, width: 300, height: 200))
        XCTAssertEqual(content.view.convert(content.view.bounds, to: nil), CGRect(x: 250, y: 200, width: 300, height: 200))
        XCTAssertTrue(window.focusTarget === content.view)
        XCTAssertLessThan(modal.rootView.shownOpacity, 0.1)
        XCTAssertFalse(content.events.contains("didAppear"))
        wait(1)
        XCTAssertEqual(modal.rootView.shownOpacity, 1)
        XCTAssertTrue(content.events.contains("didAppear"))
    }

    func testEscapeClosesTheTopModalOnly() throws {
        let below = present(animated: false)
        let first = content!
        content = Content(try LoomCompiler.compile(Self.chrome))
        let top = present(animated: false)
        XCTAssertTrue(window.send(HostEvent(.keyDown, in: window, key: 53)))
        XCTAssertTrue(top.isClosing)
        XCTAssertFalse(below.isClosing)
        wait(1)
        XCTAssertNil(content.view.window)
        XCTAssertEqual(content.events.suffix(3), ["willDisappear", "didDisappear", "detach"])
        XCTAssertNotNil(first.view.window)
        XCTAssertEqual(LoomDocumentModal.presented.count, 1)
    }

    func testAModalResizesAndFollowsItsWindow() {
        let modal = present(animated: false)
        modal.resize(to: CGSize(width: 400, height: 300), animated: false)
        XCTAssertEqual(content.view.convert(content.view.bounds, to: nil), CGRect(x: 200, y: 150, width: 400, height: 300))
        window.root.frame.size = CGSize(width: 1000, height: 700)
        XCTAssertEqual(modal.rootView.containerFrame, CGRect(x: 300, y: 200, width: 400, height: 300))
    }

    func testTheContentIsInFrontOfTheBackdropAndTheRestReachesIt() {
        let modal = present(animated: false)
        XCTAssertTrue(window.root.hitTest(CGPoint(x: 400, y: 300)) === content.view)
        XCTAssertTrue(window.root.hitTest(CGPoint(x: 20, y: 20)) === modal.rootView.loomView)
        modal.rootView.loomView.click(at: CGPoint(x: 20, y: 20))
        XCTAssertTrue(content.events.contains { $0.lowercased().contains("background") }, "\(content.events)")
    }
}
#endif
