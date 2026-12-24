#if os(Linux) || os(Windows)
@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class DesktopStageTests: XCTestCase {
    private final class Page: LoomScreenHost {
        let document: LoomView
        var events: [String] = []

        init(_ name: String, _ document: Document, _ context: LoomUIContext, state: [String: Value] = [:]) {
            self.document = LoomView(document: document, context: context, initialState: state, trust: .app, rendersInitially: false)
            super.init()
            barTitle = name
            didSetReady = true
        }

        override func defaultInitializer() -> LoomPlatformView {
            document.frame = _frameRect
            return document
        }

        override var enableBack: Bool { true }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); events.append("shown") }
        override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); events.append("hidden") }
    }

    private final class Pane: LoomHostView, PlacedPane {
        var places: [String] = []
        func place(_ frame: CGRect, clip: CGRect, in window: UInt32) { places.append([frame, clip].map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" }.joined(separator: " in ")) }
        func unplace() { places.append("gone") }
        var steps: [Int32] = []
        func takeFocus(step: Int32) {
            window?.makeFirstResponder(self)
            steps.append(step)
        }
    }

    func testAPaneGetsTheKeysAndAPressBesideItEndsThat() throws {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 100)), pane = Pane(frame: CGRect(x: 10, y: 10, width: 50, height: 50))
        let stage = try DesktopStage(window, title: "Panes")
        XCTAssertFalse(stage.takesKey("tab", modifiers: 0))
        window.root.addSubview(pane)
        stage.arrange(in: CGSize(width: 200, height: 100), scale: 1, time: 0)
        XCTAssertFalse(stage.takesKey("tab", modifiers: 2))
        XCTAssertTrue(stage.takesKey("tab", modifiers: 0))
        XCTAssertTrue(window.focusTarget === pane)
        _ = stage.takesMouse(0, CGPoint(x: 150, y: 50), button: 0)
        XCTAssertTrue(window.focusTarget === pane)
        _ = stage.takesMouse(1, CGPoint(x: 150, y: 50), button: 0)
        XCTAssertNil(window.focusTarget)
        stage.follow(active: true)
        XCTAssertTrue(stage.takesKey("tab", modifiers: 1))
        stage.follow(active: true)
        stage.follow(active: false)
        stage.follow(active: true)
        XCTAssertEqual(pane.steps, [1, -1, 0])
        pane.isHidden = true
        window.makeFirstResponder(nil)
        stage.arrange(in: CGSize(width: 200, height: 100), scale: 1, time: 0)
        XCTAssertFalse(stage.takesKey("tab", modifiers: 0))
    }

    func testAnUntrustedViewStopsAtTheElementLimitOfItsContext() throws {
        var limited = context(.standard)
        limited.maximumElements = 64
        let document = try LoomCompiler.compile("VStack { for i in range(500) key i { Rect() } }")
        let runtime = LoomView(document: document, context: limited, frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .untrusted).runtime
        XCTAssertNotNil(runtime.exceeded)
        XCTAssertLessThanOrEqual(runtime.liveElements, 64)
    }

    func testAPaneFollowsItsPlaceInPixelsUntilItLeaves() throws {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 100)), box = LoomHostView(frame: CGRect(x: 10, y: 20, width: 100, height: 50))
        let pane = Pane(frame: CGRect(x: 0, y: -10, width: 100, height: 80))
        window.root.addSubview(box)
        box.addSubview(pane)
        var stage: DesktopStage? = try DesktopStage(window, title: "Panes")
        func arrange() { stage?.arrange(in: CGSize(width: 200, height: 100), scale: 2, time: 0) }
        arrange()
        XCTAssertEqual(pane.places, ["20,20 200x160 in 20,40 200x100"])
        box.isHidden = true
        arrange()
        arrange()
        XCTAssertEqual(pane.places.count, 2)
        XCTAssertEqual(pane.places.last, "gone")
        box.isHidden = false
        arrange()
        stage = nil
        XCTAssertEqual(pane.places.suffix(2), ["20,20 200x160 in 20,40 200x100", "gone"])
    }

    private static let bar = """
    state bar = nil
    state center = 0
    state trailing = 0
    state trailingWidth = 0
    state blurEnabled = false
    state barLeading = 0
    HStack { Rect().fill(.accent).frame(width: 40, height: 40).onTap { emit("navigationBack") }.id("back") Text(bar == nil ? "" : bar.title).id("title") }.frame(height: 50)
    """
    private static let list = """
    import pages
    state picked = ""
    VStack(spacing: 0, alignment: .leading) {
        Rect().fill(.background).frame(width: 200, height: 60)
        for name in ["first", "second"] key name {
            Rect().fill(.accent).frame(width: 300, height: 44).onTap { pages.open(name) }.id(name)
        }
    }
    """
    private static let detail = "VStack { Rect().fill(\"#ff0000\").fillWidth().fillHeight().id(\"body\") }"

    private var window: LoomViewWindow!
    private var navigation: LoomNavigationHost!
    private var stage: DesktopStage!
    private var size = CGSize(width: 400, height: 600)

    override func setUp() {
        super.setUp()
        DesktopStage.install()
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        NavigationBarStyle.skinned = nil
        (window, navigation, stage) = (nil, nil, nil)
        super.tearDown()
    }

    private func start(_ root: Page) throws {
        let bar = try LoomCompiler.compile(Self.bar)
        NavigationBarStyle.skinned = { _, _ in bar }
        window = LoomViewWindow(size: size)
        navigation = LoomNavigationHost(root, window)
        navigation._frameRect = window.root.bounds
        navigation.view.autoresizingMask = [.width, .height]
        window.root.addSubview(navigation.view)
        navigation.viewDidAppear(false)
        stage = try DesktopStage(window, title: "Stage")
        stage.show()
        settle()
    }

    private func draw(after seconds: Double = 0) {
        Desktop.ahead += seconds
        frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
    }

    private func settle() {
        for _ in 0..<4 {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            draw(after: 0.5)
        }
    }

    private func click(_ id: String, in view: LoomView) throws {
        let rect = view.rect(of: try XCTUnwrap(view.element(id: id), id))
        let p = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        for kind: UInt32 in 0...2 { mouse(kind, Float(p.x), Float(p.y), 0, 1, 0) }
        draw()
    }

    private func context(_ libraries: LoomLibraries) -> LoomUIContext {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        return context
    }

    private func startList() throws -> Page {
        let libraries = LoomLibraries.standard.merged(with: LoomLibraries())
        libraries.declare(LoomLibrary(name: "pages", summary: "Pages", functions: [LoomFunction("pages.open", ["name"], kind: .action, access: .app, summary: "Opens a page")]))
        let context = context(libraries)
        libraries.implementAction("pages.open") { [weak self] arguments, _ in
            guard let self, let page = try? LoomCompiler.compile(Self.detail) else { return }
            self.navigation.push(Page(arguments.first?.asString ?? "", page, context))
        }
        let root = Page("Chats", try LoomCompiler.compile(Self.list, libraries: libraries), context)
        try start(root)
        return root
    }

    private final class Card: LoomDocumentModalContent {
        let document: LoomView
        let chrome: Document
        var view: LoomPlatformView { document }
        var modalFrame = CGRect(x: 0, y: 0, width: 200, height: 120)
        var modalSize = CGSize(width: 200, height: 120)
        let modalTraits = LoomDocumentModal.Traits(), modalCornerRadius: CGFloat = 10, modalBackgroundColor: LoomColor? = nil

        init(_ document: LoomView, _ chrome: Document) {
            (self.document, self.chrome) = (document, chrome)
            document.frame = modalFrame
        }
        func modalChrome(bounds: CGSize) -> LoomDocumentModal.Chrome {
            .init(document: chrome, state: ["requested": LoomDocumentModal.requested(modalSize), "bw": .double(bounds.width), "bh": .double(bounds.height)], context: document.context)
        }
        func modalAttach(_ modal: LoomDocumentModal?, window: LoomHostWindow) {}
        func modalLoad() {}
        func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void { ready(); return {} }
        func modalWillAppear() {}
        func modalDidAppear(_ animated: Bool) {}
        func modalWillDisappear() {}
        func modalDidDisappear() {}
        func modalMeasure(_ size: CGSize) {}
        func modalLayout(_ frame: CGRect, duration: Double?, curve: String) { document.frame = frame }
        func modalDidResize(_ size: CGSize, animated: Bool) {}
        func modalPerform(_ action: String, _ arguments: [Value], in modal: LoomDocumentModal) -> LoomDocumentModal.KeyResult? {
            guard action == "askEscape" else { return nil }
            modal.dismiss()
            return .invoked
        }
        func modalFirstResponder() -> LoomFocusTarget? { document }
    }

    private static let chrome = """
    state requested = nil
    state bw = 0
    state bh = 0
    state moves = nil
    on present(steps, layer) { moves = ["done": "chrome", "chrome": ["duration": 0.2, "opacity": [0, 1]]] }
    on dismiss(kind, layer) { moves = ["done": "chrome", "chrome": ["duration": 0.2, "opacity": [1, 0]]] }
    ZStack {
        Rect().fill("#00000050").fillWidth().fillHeight().onTap { emit("background", x, y) }.id("dim")
        ZStack(alignment: .topLeading) {
            Spacer().frame(width: requested[0], height: requested[1]).id("modal.page")
            Media("modal:content").frame(width: requested[0], height: requested[1]).id("modal.content")
        }.id("modal.container")
    }.frame(width: bw, height: bh)
    """

    func testAModalCoversThePageTakesClicksAndClosesWithEscape() throws {
        let root = try startList()
        var picked = 0
        let button = LoomView(document: try LoomCompiler.compile("ZStack { Rect().frame(width: 100, height: 40).onTap { emit(\"ok\") }.id(\"ok\") }.fillWidth().fillHeight()"), context: root.document.context, trust: .app, rendersInitially: false)
        button.onEmit = { name, _ in if name == "ok" { picked += 1 } }
        let modal = LoomDocumentModal(content: Card(button, try LoomCompiler.compile(Self.chrome)), window: window)
        modal.show()
        settle()
        XCTAssertTrue(stage.screen.nestedScreens.contains { $0 === button.surface })
        try click("ok", in: button)
        XCTAssertEqual(picked, 1)
        try click("second", in: root.document)
        XCTAssertTrue(navigation.controller === root, "the page under the modal gets no clicks")
        XCTAssertTrue(stage.takesKey("escape", modifiers: 0))
        settle()
        XCTAssertFalse(stage.screen.nestedScreens.contains { $0 === button.surface })
        XCTAssertTrue(modal.isClosing)
        XCTAssertNil(button.window)
    }

    func testAMenuIsDrawnOverThePageAndPicksWithTheMouse() throws {
        let root = try startList()
        let rows = try LoomCompiler.compile("""
        state items = []
        state selected = -1
        state hovered = -1
        state scrolls = false
        VStack(spacing: 0) { for item, i in items { Rect().frame(width: 160, height: 28).onTap { emit("menuPick", i) }.id("menu.\\(i)") } }.frame(width: 160)
        """)
        let context = root.document.context
        var picked: [[Int]] = [], content: LoomView?
        let menu = LoomMenuPresenter(entries: ["Reply", "Copy"].map { LoomMenuEntry(title: $0) }, style: .init(backdrop: .veil, dark: false, fill: .white)) { items in
            let view = LoomView(document: rows, context: context, initialState: ["items": items], trust: .app, rendersInitially: false)
            content = view
            return view
        }
        menu.onPick = { picked.append($0) }
        root.document.onHostSecondaryPointer = { event, _ in menu.show(event: event, from: root.document); return true }
        mouse(1, 60, 200, 1, 1, 0)
        settle()
        let view = try XCTUnwrap(content)
        XCTAssertTrue(stage.screen.nestedScreens.contains { $0 === view.surface })
        try click("menu.1", in: view)
        XCTAssertEqual(picked, [[1]])
        settle()
        XCTAssertFalse(stage.screen.nestedScreens.contains { $0 === view.surface })
    }

    func testEveryKeyReachesTheHandlersOfTheWindowWithItsModifiers() throws {
        _ = try startList()
        var seen: [String] = []
        let owner = NSObject()
        for (name, code) in [("w", UInt16(13)), ("tab", 48), ("escape", 53)] {
            LoomView.windowBridge.setKeyHandler(window, owner, code, .supreme, nil) { event in seen.append("\(name) \(event.eventModifiers.rawValue >> 17) \(event.characters ?? "-")"); return .invoked }
        }
        XCTAssertTrue(stage.takesKey("w", modifiers: 2))
        XCTAssertTrue(stage.takesKey("tab", modifiers: 1))
        XCTAssertTrue(stage.takesKey("escape", modifiers: 0))
        XCTAssertFalse(stage.takesKey("q", modifiers: 2))
        XCTAssertEqual(seen, ["w 2 w", "tab 1 -", "escape 0 -"])
    }

    func testAClickOpensAPageThatSlidesInAndTheBarGoesBack() throws {
        let root = try startList()
        XCTAssertTrue(root.document.surface is Screen)
        try click("second", in: root.document)
        let next = try XCTUnwrap(navigation.controller as? Page)
        XCTAssertEqual(next.barTitle, "second")
        draw(after: 0.05)
        let x = try XCTUnwrap(next.page?.view.shownFrame.minX)
        XCTAssertGreaterThan(x, 0)
        XCTAssertLessThan(x, 400)
        XCTAssertTrue(stage.screen.nestedScreens.contains { $0 === next.document.surface })
        XCTAssertTrue(stage.screen.nestedScreens.contains { $0 === root.document.surface })
        settle()
        XCTAssertFalse(stage.screen.nestedScreens.contains { $0 === root.document.surface })
        XCTAssertEqual(root.events, ["shown", "hidden"])
        try click("back", in: try XCTUnwrap(next.navigationBarSurface))
        settle()
        XCTAssertTrue(navigation.controller === root)
        XCTAssertFalse(stage.screen.nestedScreens.contains { $0 === next.document.surface })
        XCTAssertEqual(next.events, ["shown", "hidden"])
    }

    func testEscapeAndASwipeGoBackAndAShortSwipeDoesNot() throws {
        let root = try startList()
        try click("first", in: root.document)
        settle()
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "escape"))), 0)
        settle()
        XCTAssertTrue(navigation.controller === root)

        try click("first", in: root.document)
        settle()
        let page = navigation.controller
        for dx in [5, 20, 20] as [Float] { scroll(200, 300, dx, 0, true); draw(after: 0.05) }
        draw(after: 0.3)
        _ = stage.endScroll(.ended)
        settle()
        XCTAssertTrue(navigation.controller === page)
        for dx in [5, 120, 120] as [Float] { scroll(200, 300, dx, 0, true); draw(after: 0.05) }
        _ = stage.endScroll(.ended)
        settle()
        XCTAssertTrue(navigation.controller === root)
    }

    private func shown(_ key: String) -> [LoomRecord] {
        guard case let .list(items)? = stage.screen.runtime.value(of: "views") else { return [] }
        return items.compactMap { item in
            guard case let .record(record) = item, record[key] != .string("") else { return nil }
            return record
        }
    }

    private func show(_ view: LoomHostView) throws {
        window = LoomViewWindow(size: size)
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Loom")
        stage.show()
        settle()
    }

    func testALayerDrawsItsPictureInsideItsClip() throws {
        let parent = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 40, height: 40)), child = SimpleLayer(frame: CGRect(x: 30, y: 10, width: 20, height: 20))
        parent.masksToBounds = true
        parent.addSublayer(child)
        child.contents = LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: [UInt8](repeating: 128, count: 16))
        child.opacity = 0.5
        let view = LoomLayerView(parent)
        view.frame = CGRect(x: 100, y: 200, width: 40, height: 40)
        try show(view)
        let drawn = shown("picture")
        XCTAssertEqual(drawn.count, 1)
        XCTAssertEqual(drawn.first?["x"], .double(130))
        XCTAssertEqual(drawn.first?["y"], .double(210))
        XCTAssertEqual(drawn.first?["clipWidth"], .double(10))
        XCTAssertEqual(drawn.first?["pictureWidth"], .double(20))
        XCTAssertEqual(drawn.first?["opacity"], .double(0.5))
        child.isHidden = true
        draw()
        XCTAssertTrue(shown("picture").isEmpty)
    }

    private final class Pictures: LoomImageSource {
        var asked: [String] = []
        var deliver: ((LoomPixelImage?, Bool) -> Void)?
        func handles(_ name: String) -> Bool { name.hasPrefix("peer:") }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            asked.append("\(name) \(Int(size.width))")
            deliver = update
            return LoomImageRequest {}
        }
    }

    func testAHostedDocumentGetsPicturesFromItsHostOnce() throws {
        let pictures = Pictures()
        let view = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 40, height: 40)"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 40, height: 40), images: pictures, trust: .app)
        try show(view)
        let surface = try XCTUnwrap(view.surface as? Screen), size = CGSize(width: 20, height: 20)
        XCTAssertNil(surface.images.host?("other", size))
        XCTAssertNil(surface.images.host?("peer:1", size))
        XCTAssertNil(surface.images.host?("peer:1", size))
        XCTAssertEqual(pictures.asked, ["peer:1 20"])
        pictures.deliver?(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [1, 2, 3, 255]), false)
        XCTAssertNotNil(surface.images.host?("peer:1", size))
        for _ in 0..<121 { stage.arrange(in: self.size, scale: 1, time: 0) }
        XCTAssertNil(surface.images.host?("peer:1", size))
        XCTAssertEqual(pictures.asked.count, 2)
    }

    func testAHostedTextKeepsTheLayoutOfItsHost() throws {
        let registry = LoomHostText(limit: 1, keepsTextForRegistration: true), font = LoomFont.systemFont(ofSize: 10)
        let shaper = LoomTextShapers.current
        LoomTextShapers.current = LoomEstimatedTextShaper()
        defer { LoomTextShapers.current = shaper }
        var revealed = 0
        let label = LoomCoreTextBackend.Label("open the secret", font: font, color: .black), line = try XCTUnwrap(label.layout(width: 1000))
        let layout = try XCTUnwrap(label.hostLayout(lines: line.lines, origins: line.origins, size: CGSize(width: 90, height: 33), lineHeight: line.lineHeight, paletteIdentity: 0,
                                                    fills: [(CGRect(x: 0, y: 0, width: 5, height: 5), .black)], spoilers: [(NSRange(location: 9, length: 6), CGRect(x: 50, y: 0, width: 40, height: 33))],
                                                    onSpoilerReveal: { revealed += 1 }))
            .withLinks([(NSRange(location: 0, length: 4), "loom:open")], paletteIdentity: 0).withFixedColors()
        func spans() -> Value { LoomHostText.spans(id: "label", generation: registry.register("label", layout), text: "open the secret") }
        let source = "state text = nil\nVStack { Text(spans: text).id(\"label\") }"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["text": spans()],
                            frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app, hostTextRegistry: registry)
        try show(view)
        let element = try XCTUnwrap(view.element(id: "label")), screen = try XCTUnwrap(view.surface as? Screen)
        XCTAssertEqual(element.frame.size, CGSize(width: 90, height: 33))
        let text = try XCTUnwrap(screen.type.hosted(element))
        XCTAssertEqual(text.pieces.map(\.span.text), ["open the "])
        XCTAssertEqual(text.fills.count, 1)
        XCTAssertEqual(screen.type.links(element).map(\.target), ["loom:open"])
        XCTAssertEqual(screen.type.marks(element, at: CGPoint(x: 3, y: 6), slop: 2).compactMap(\.link), ["loom:open"])
        XCTAssertEqual(screen.type.marks(element, at: CGPoint(x: 60, y: 6)).map(\.spoiler), [true])
        text.reveal?()
        XCTAssertEqual(revealed, 1)
        registry.removeAll()
        XCTAssertNil(screen.type.hosted(element))
        let stranger = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: ["text": spans()],
                                frame: CGRect(x: 0, y: 0, width: 200, height: 100), hostTextRegistry: registry)
        XCTAssertNil(stranger.hostText(spans()))
    }

    func testAHostScrollsItsDocumentAndHearsAboutIt() throws {
        let source = "VStack(spacing: 0) { Scroll { Rect().frame(width: 40, height: 400) }.frame(width: 40, height: 40).id(\"list\") }"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 40, height: 40), trust: .app)
        try show(view)
        var offsets: [CGFloat] = [], ended: [Bool] = []
        let id = view.addScrollObserver { offsets.append($0.scrollOffset.y) }, scroll = try XCTUnwrap(view.firstScroll())
        func arrange() { stage.arrange(in: size, scale: 1, time: 0) }
        arrange()
        XCTAssertTrue(view.scroll(id: "list", toOffset: 50, animated: false) { ended.append($0) })
        arrange()
        XCTAssertEqual(offsets, [50])
        let now = LoomHostMotion.now
        var time = now()
        LoomHostMotion.now = { time }
        defer { LoomHostMotion.now = now }
        view.scroll(scroll, toOffset: 1000, animated: true, duration: 1, timing: .named("linear")) { ended.append($0) }
        time += 0.5
        arrange()
        XCTAssertEqual(scroll.scrollOffset.y, 205, accuracy: 0.01)
        scroll.scrollOffset.y = 100
        arrange()
        XCTAssertEqual(ended, [true, false])
        view.scroll(scroll, toOffset: 1000, animated: true, duration: 1) { ended.append($0) }
        time += 2
        arrange()
        XCTAssertEqual(scroll.scrollOffset.y, 360)
        XCTAssertEqual(ended, [true, false, true])
        view.removeScrollObserver(id)
        let heard = offsets.count
        view.scroll(scroll, by: -10)
        arrange()
        XCTAssertEqual(offsets.count, heard)
    }

    func testAHostHidesAnElementAndSizesItsMedia() throws {
        let source = "VStack(spacing: 0) { Media(\"card\").id(\"card\") }"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app)
        view.mediaMeasure = { _, width in CGSize(width: width / 2, height: 30) }
        try show(view)
        XCTAssertEqual(view.element(id: "card")?.frame.size, CGSize(width: 100, height: 30))
        XCTAssertEqual(view.visibleRect, CGRect(x: 0, y: 0, width: 200, height: 100))
        view.setInteractionHidden(true, id: "card")
        stage.arrange(in: size, scale: 1, time: 0)
        view.setInteractionHidden(false, id: "card")
        stage.arrange(in: size, scale: 1, time: 0)
    }

    func testAFocusedFieldIsKnownToTheWindow() throws {
        let source = "state name = \"\"\nVStack { TextField(text: $name).frame(width: 40, height: 20).id(\"name\") }"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 40, height: 20), trust: .app)
        try show(view)
        XCTAssertTrue(view.hasTextInput)
        XCTAssertFalse(view.hasEnteredText)
        XCTAssertNil(view.focusedFieldId)
        let field = try XCTUnwrap(view.element(id: "name")), screen = try XCTUnwrap(view.surface as? Screen)
        XCTAssertTrue(screen.focus(field, selectAll: false))
        XCTAssertEqual(view.focusedFieldId, "name")
        XCTAssertTrue(view.window?.makeFirstResponder(nil) == true)
        XCTAssertNil(view.focusedFieldId)
        XCTAssertTrue(view.focusField(id: "name"))
        XCTAssertEqual(view.focusedFieldId, "name")
    }

    func testAHostedDocumentKeepsTheLimitsOfItsHost() throws {
        let view = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 40, height: 40)"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        XCTAssertNil((view.surface as? Screen)?.effectBudget)
        view.effectBudget = .plugin
        XCTAssertEqual((view.surface as? Screen)?.effectBudget, .plugin)
    }

    func testAHostedDocumentLeavesThePointerToItsHost() throws {
        let view = LoomView(document: try LoomCompiler.compile("Rect().frame(width: 40, height: 40)"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 100, y: 100, width: 40, height: 40), trust: .app)
        var points: [CGPoint] = [], wheels = 0
        view.onHostPrimaryPointer = { event, point in
            points.append(point)
            return event.eventKind == .primaryDown
        }
        view.onHostScrollWheel = { _ in
            wheels += 1
            return true
        }
        try show(view)
        XCTAssertTrue(stage.takesMouse(1, CGPoint(x: 110, y: 120), button: 0))
        XCTAssertFalse(stage.takesMouse(2, CGPoint(x: 110, y: 120), button: 0))
        XCTAssertFalse(stage.takesMouse(1, CGPoint(x: 10, y: 10), button: 0))
        XCTAssertEqual(points, [CGPoint(x: 10, y: 20), CGPoint(x: 10, y: 20)])
        XCTAssertTrue(stage.takesScroll(CGPoint(x: 110, y: 120), dx: 0, dy: 5))
        XCTAssertEqual(wheels, 1)
    }

    func testAHostDecidesWhetherItsDocumentTakesKeys() throws {
        let source = "state keys = 0\non key(name) { keys = keys + 1 }\nRect().frame(width: 40, height: 40)"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 40, height: 40), trust: .app)
        try show(view)
        let surface = try XCTUnwrap(view.surface as? Screen)
        XCTAssertTrue(surface.takes("enter", modifiers: 0))
        view.routesKeys = false
        draw()
        XCTAssertFalse(surface.takes("enter", modifiers: 0))
        XCTAssertEqual(view.runtime.value(of: "keys"), .int(1))
        view.inputCaptureHint = "Press Esc"
        view.showInputCaptureHint()
        XCTAssertEqual(surface.inputCaptureHint, "Press Esc")
        XCTAssertNotNil(surface.captureHintStart)
    }

    private func iconView(_ theme: LoomTheme, _ body: String) throws -> (view: LoomView, screen: Screen) {
        Desktop.drawsFrames = true
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = .standard
        let view = LoomView(document: try LoomCompiler.compile(body), context: context, frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        return (view, try XCTUnwrap(view.surface as? Screen))
    }

    func testAnIconOfTheThemeIsDrawnFromItsPixelsAndFollowsTheTheme() throws {
        func theme(_ level: UInt8) -> LoomTheme {
            var theme = LoomTheme.light
            theme.imageScale = 2
            theme.images = { name in
                name == "icon.test" ? LoomPixelImage(width: 4, height: 6, bytesPerRow: 20, pixels: (0..<6).flatMap { _ in [UInt8](repeating: level, count: 16) + [1, 2, 3, 4] }) : nil
            }
            return theme
        }
        func pixels(_ screen: Screen) throws -> [UInt8] {
            guard case let .bitmap(id, scale)? = screen.images.art("icon.test") else { throw Failure("the icon has no picture") }
            XCTAssertEqual(scale, 2)
            var bytes = [UInt8](repeating: 0, count: 4 * 6 * 4)
            XCTAssertTrue(loom_image_copy(id, &bytes, bytes.count))
            return bytes
        }
        let (view, screen) = try iconView(theme(255), "HStack { Image(\"icon.test\").id(\"icon\") }")
        XCTAssertEqual(screen.images.size("icon.test"), CGSize(width: 2, height: 3))
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "icon"))).size, CGSize(width: 2, height: 3))
        XCTAssertEqual(try pixels(screen), [UInt8](repeating: 255, count: 96))
        XCTAssertFalse(screen.images.takesInk("icon.test"))
        XCTAssertNil(screen.images.art("icon.other"))
        view.theme = theme(128)
        XCTAssertEqual(try pixels(screen), [UInt8](repeating: 128, count: 96))
    }

    func testAThemeImageGoesBeforeTheIconSetAndTheIconSetTakesInk() throws {
        let vector = try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\"><path d=\"M2 2h20v20H2z\"/></svg>").vector
        let icons = LoomIconSet(table: try LoomVectorTable(bytes: LoomVectorTable.encode([("both", vector), ("packed", vector)])))
        var theme = LoomTheme.light
        theme.icons = icons
        theme.images = { $0 == "both" ? LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 255, 255]) : nil }
        let images = try iconView(theme, "HStack { Image(\"packed\") }").screen.images
        guard case .bitmap? = images.art("both"), case .vector? = images.art("packed") else { return XCTFail("the order is wrong") }
        XCTAssertFalse(images.takesInk("both"))
        XCTAssertTrue(images.takesInk("packed"))
        XCTAssertEqual(images.size("packed"), CGSize(width: 24, height: 24))
    }

    func testAnIconTheAppTintsItselfIsRasterizedForTheTheme() throws {
        let vector = try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"4\" height=\"2\" viewBox=\"0 0 4 2\"><path d=\"M0 0h2v2H0z\" fill=\"#ffffff\"/></svg>").vector
        var theme = LoomTheme.light
        theme.imageScale = 2
        theme.images = { name in LoomImage(vector: vector)?.precomposed(LoomTheme.rgb(name == "red" ? 0xff0000 : 0x0000ff), scale: 2) }
        let images = try iconView(theme, "HStack { Image(\"red\") Image(\"blue\") }").screen.images
        for (name, ink) in [("red", [0, 0, 255, 255]), ("blue", [255, 0, 0, 255])] as [(String, [UInt8])] {
            guard case let .bitmap(id, _)? = images.art(name) else { return XCTFail(name) }
            XCTAssertEqual(images.size(name), CGSize(width: 4, height: 2))
            var bytes = [UInt8](repeating: 9, count: 8 * 4 * 4)
            XCTAssertTrue(loom_image_copy(id, &bytes, bytes.count))
            let row = (0..<4).flatMap { _ in ink } + [UInt8](repeating: 0, count: 16)
            XCTAssertEqual(bytes, (0..<4).flatMap { _ in row }, name)
        }
    }

    func testASearchFieldGivesItsIconsTheSizeOfTheThemesPictures() throws {
        func place(_ theme: LoomTheme) throws -> (icon: CGRect, clear: CGRect) {
            let (view, screen) = try iconView(theme, "state query = \"a\"\nSearchField(\"Find\", text: $query).frame(width: 200, height: 30).id(\"search\")")
            let e = try XCTUnwrap(view.element(id: "search")), search = try XCTUnwrap(FieldLayout(e, screen.type, field: nil, texts: screen.painter.texts).search)
            return (try XCTUnwrap(search.icon), try XCTUnwrap(search.clear(scale: 2)))
        }
        let glyphs = try place(.light)
        var theme = LoomTheme.light
        theme.imageScale = 2
        theme.images = { name in
            let side = name == "icon.searchField" ? 24 : name == "icon.searchClear" ? 20 : 0
            return side == 0 ? nil : LoomPixelImage(width: side, height: side, bytesPerRow: side * 4, pixels: [UInt8](repeating: 255, count: side * side * 4))
        }
        let pictures = try place(theme)
        XCTAssertEqual(glyphs.icon.size, CGSize(width: 20, height: 20))
        XCTAssertEqual(glyphs.clear.size, CGSize(width: 16, height: 16))
        XCTAssertEqual(pictures.icon.size, CGSize(width: 12, height: 12))
        XCTAssertEqual(pictures.clear.size, CGSize(width: 10, height: 10))
        XCTAssertEqual(pictures.icon.midY, glyphs.icon.midY)
    }

    func testAPageKeepsItsOwnNightThemeInTheWindow() throws {
        var night = context(.standard)
        night.theme = .dark
        let page = Page("Night", try LoomCompiler.compile("VStack { Text(\"Hello\") }"), night)
        try start(page)
        let screen = try XCTUnwrap(page.document.surface as? Screen)
        XCTAssertTrue(screen.painter.palette.isDark)
        XCTAssertEqual(screen.painter.palette.ink(ColorRef(string: "background"), "text"), Ink(LoomColor.loomSRGB(red: 0x1c / 255, green: 0x1c / 255, blue: 0x1e / 255, alpha: 1)))
    }

    func testAViewWaitsForTheRendererBeforeItMeasuresText() throws {
        let drew = Desktop.drawsFrames
        defer { Desktop.drawsFrames = drew }
        Desktop.drawsFrames = false
        let view = LoomView(document: try LoomCompiler.compile("Text(\"Hello\").id(\"text\")"), context: context(.standard), frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        XCTAssertTrue(view.hasPendingUpdate)
        view.updateNow()
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "text"))), .zero)
        Desktop.drawsFrames = true
        view.updateIfPending()
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertGreaterThan(view.rect(of: try XCTUnwrap(view.element(id: "text"))).height, 0)
    }

    func testAResizedWindowLaysOutThePage() throws {
        let root = try startList()
        size = CGSize(width: 700, height: 500)
        settle()
        XCTAssertEqual(root.document.frame.width, 700)
        XCTAssertEqual((root.document.surface as? Screen)?.viewport.width, 700)
    }

    func testTheSettingsScreenOfTelegramOpensThePeerPage() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardizedFileURL
        let prelude = folder.appendingPathComponent("assets/prelude/prelude.loom")
        guard FileManager.default.fileExists(atPath: prelude.path) else { throw XCTSkip("assets come from a Telegram checkout") }
        size = CGSize(width: 420, height: 1200)
        let shared = try Prelude.cached(prelude)
        func document(_ name: String) throws -> Document { try Screen.compile(folder.appendingPathComponent("fixtures/\(name).loom"), prelude: shared) }
        func values(_ name: String, _ scenario: String?) throws -> [String: Value] { try Scenario(folder.appendingPathComponent("fixtures/\(name).mock.json"), name: scenario).state }
        let context = context(shared.libraries), profile = try document("peer.info.page"), person = try values("peer.info.page", "user")
        var opened: [String] = []
        shared.libraries.implementAction("settingsRoot.openScreen") { [weak self] arguments, _ in
            opened.append(arguments.first?.asString ?? "")
            self?.navigation.push(Page("Info", profile, context, state: person))
        }
        let settings = Page("Settings", try document("settings.root"), context, state: try values("settings.root", nil))
        try start(settings)
        XCTAssertGreaterThan(settings.document.runtime.root.children.count, 0)
        try click("general", in: settings.document)
        XCTAssertEqual(opened, ["settings.general"])
        let info = try XCTUnwrap(navigation.controller as? Page)
        settle()
        XCTAssertTrue(stage.screen.nestedScreens.contains { $0 === info.document.surface })
        Desktop.back.map { _ = $0() }
        settle()
        XCTAssertTrue(navigation.controller === settings)
        XCTAssertEqual(info.events, ["shown", "hidden"])
    }
}
#endif
