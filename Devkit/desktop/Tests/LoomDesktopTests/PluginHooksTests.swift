#if os(Linux) || os(Windows)
@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomNavigation
import LoomUI
import XCTest

final class PluginHooksTests: XCTestCase {
    private final class Probe: LoomViewPlugin {
        static var queue: [Probe] = []
        static let registered: Void = LoomPlugins.register { _, document in document.meta["plugin"]?.asString == "desktop-hooks" && !queue.isEmpty ? queue.removeFirst() : nil }

        var log: [String] = []
        var eats = Set<String>()
        var needs: LoomPluginNeeds = []
        var moves: [String: LoomTransform3D] = [:]

        func transform(for element: Element) -> LoomPluginTransform? { moves[element.style.id] }
        func hitTransform(for element: Element) -> LoomPluginTransform? { moves[element.style.id] }
        func mouseMoved(_ view: LoomView, at point: CGPoint?) { log.append(point.map { "moved \(Int($0.x)),\(Int($0.y))" } ?? "left") }
        func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool { log.append("down \(LoomPlugins.keyName(event))"); return eats.contains("key") }
        func keyUp(_ view: LoomView, event: LoomInputEvent) -> Bool { log.append("up \(LoomPlugins.keyName(event))"); return eats.contains("key") }
        func scrollWheel(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { log.append("wheel \(Int(event.scrollingDeltaY))"); return eats.contains("wheel") }
        func didScroll(_ view: LoomView, _ scroll: Element) { log.append("scrolled \(scroll.style.id) \(Int(scroll.scrollOffset.y))") }
    }

    private final class PointerShaped: LoomViewPlugin {
        static var queue: [PointerShaped] = []
        static let registered: Void = LoomPlugins.register { _, document in document.meta["plugin"]?.asString == "pointer-shaped" && !queue.isEmpty ? queue.removeFirst() : nil }

        var log: [String] = []

        func pressed(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { log.append("pressed"); return false }
        func scrolled(_ view: LoomView) { log.append("scrolled") }
        func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
        func mouseMoved(_ view: LoomView, at point: CGPoint?) { log.append(point == nil ? "hover ends" : "hover") }
        func didRender(_ view: LoomView) {}
        func didScroll(_ view: LoomView, _ scroll: Element) { log.append("didScroll") }
        func windowChanged(_ view: LoomView) {}
        func detach(_ view: LoomView) {}
        var blocksScrollFastPath: Bool { false }
        func transform(for element: Element) -> CATransform3D? { nil }
        func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { pressed(view, at: point, event: event) }
        func scrollWheel(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool {
            scrolled(view)
            return false
        }
    }

    private static let list = """
    meta plugin = "desktop-hooks"
    state pressed = ""
    on key(name) { pressed = name }
    ScrollView { VStack(spacing: 0) { for i in range(40) key i { Rect().fillWidth().frame(height: 50) } } }.id("feed").fillWidth().fillHeight()
    """

    private static let shapes = """
    meta plugin = "desktop-hooks"
    ZStack(alignment: .topLeading) {
        Rect().fill("#ff0000").frame(width: 40, height: 40).margin(leading: 0, top: 0).id("a")
        Rect().fill("#00ff00").frame(width: 40, height: 40).margin(leading: 50, top: 0).id("b").onTap { emit("b") }
    }.fillWidth().fillHeight()
    """

    private var window: LoomViewWindow!
    private var stage: DesktopStage!
    private let size = CGSize(width: 400, height: 600)

    override func setUp() {
        super.setUp()
        _ = Probe.registered
        _ = PointerShaped.registered
        DesktopStage.install()
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        (Probe.queue, PointerShaped.queue) = ([], [])
        (window, stage) = (nil, nil)
        super.tearDown()
    }

    private func show(_ source: String, _ probe: Probe, frame: CGRect = CGRect(x: 20, y: 20, width: 200, height: 300)) throws -> LoomView {
        Probe.queue = [probe]
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: frame, trust: .app)
        window = LoomViewWindow(size: size)
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Hooks")
        stage.show()
        settle()
        return view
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

    private func press(_ name: String) throws {
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name))), 0)
        draw()
    }

    func testAPluginHearsTheMovesOfThePointerInsideItsViewAndOneLeaveWhenItGoes() throws {
        let probe = Probe()
        _ = try show(Self.list, probe)
        mouse(0, 100, 100, 0, 1, 0)
        mouse(0, 110, 120, 0, 1, 0)
        mouse(0, 300, 500, 0, 1, 0)
        mouse(0, 310, 510, 0, 1, 0)
        XCTAssertEqual(probe.log, ["moved 80,80", "moved 90,100", "left"])
        mouse(0, 50, 60, 0, 1, 0)
        mouse(3, 50, 60, 0, 0, 0)
        mouse(3, 50, 60, 0, 0, 0)
        XCTAssertEqual(probe.log.suffix(2), ["moved 30,40", "left"])
        mouse(0, 100, 100, 1, 1, 0)
        XCTAssertEqual(probe.log.count, 5)
    }

    func testAKeyThatAPluginTakesNeverReachesTheDocumentAndOneItLeavesDoes() throws {
        let probe = Probe()
        let view = try show(Self.list, probe)
        probe.eats = ["key"]
        try press("left")
        XCTAssertEqual(view.runtime.value(of: "pressed"), .string(""))
        XCTAssertTrue(stage.pluginsTakeKey("right", modifiers: 0, down: false))
        probe.eats = []
        try press("right")
        XCTAssertEqual(view.runtime.value(of: "pressed"), .string("right"))
        XCTAssertFalse(stage.pluginsTakeKey("up", modifiers: 0, down: false))
        XCTAssertEqual(probe.log, ["down left", "up right", "down right", "up up"])
    }

    func testAPluginLeavesTheKeysOfATextEditorAlone() throws {
        prepareDesktopText()
        let probe = Probe()
        probe.eats = ["key"]
        let view = try show(Self.shapes, probe)
        let editor = LoomTypesetEditor()
        editor.attach(to: view)
        for kind: UInt32 in 1...2 { mouse(kind, 60, 200, 0, 1, 0) }
        settle()
        XCTAssertTrue(stage.isTyping)
        editor.insert("one", replacing: NSRange(location: NSNotFound, length: 0))
        try press("backspace")
        XCTAssertEqual(editor.string, "on")
        XCTAssertFalse(probe.log.contains { $0.hasPrefix("down") })
        XCTAssertTrue(stage.pluginsTakeKey("backspace", modifiers: 0, down: false))
    }

    func testAnOpenMenuTakesTheKeysBeforeAPlugin() throws {
        let probe = Probe()
        probe.eats = ["key"]
        let view = try show(Self.list, probe)
        let surface = try XCTUnwrap(view.surface as? Screen)
        let rows = ["One", "Two"].enumerated().map { Value.record(["id": .int($0), "title": .string($1)]) }
        XCTAssertTrue(surface.showMenu(rows, covering: CGRect(x: 10, y: 10, width: 100, height: 20)) { _ in })
        try press("down")
        XCTAssertEqual(probe.log, [])
        try XCTUnwrap(stage.screen.hostMenu).finish(nil)
        draw()
        try press("down")
        XCTAssertEqual(probe.log, ["down down"])
    }

    func testTheWheelGoesToThePluginFirstAndAScrollIsOnlyHeardWhenTheListMoves() throws {
        let probe = Probe()
        let view = try show(Self.list, probe)
        let feed = try XCTUnwrap(view.scrollElement(id: "feed"))
        probe.eats = ["wheel"]
        for _ in 0..<3 {
            scroll(100, 100, 0, -20, true)
            draw(after: 0.01)
        }
        XCTAssertEqual(feed.scrollOffset.y, 0)
        XCTAssertEqual(probe.log, ["wheel -20", "wheel -20", "wheel -20"])
        scroll(500, 500, 0, -20, true)
        XCTAssertEqual(probe.log.count, 3)
        probe.eats = []
        for _ in 0..<3 {
            scroll(100, 100, 0, -20, true)
            draw(after: 0.01)
        }
        _ = stage.endScroll(.ended)
        XCTAssertGreaterThan(feed.scrollOffset.y, 0)
        let heard = probe.log.filter { $0.hasPrefix("scrolled") }
        XCTAssertFalse(heard.isEmpty)
        XCTAssertEqual(heard.last, "scrolled feed \(Int(feed.scrollOffset.y))")
        XCTAssertEqual(Set(heard).count, heard.count)
    }

    private static let cover = "Rect().fill(\"#ffffff\").fillWidth().fillHeight()"

    private func loom(_ source: String) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 20, y: 20, width: 200, height: 100), trust: .app)
    }

    func testAViewThatCoversAPluginKeepsTheWheelAndThePointer() throws {
        let probe = Probe()
        probe.eats = ["wheel"]
        _ = try show(Self.list, probe)
        window.root.addSubview(try loom(Self.cover))
        settle()
        scroll(100, 60, 0, -20, true)
        scroll(100, 60, 0, -3, false)
        mouse(0, 100, 60, 0, 1, 0)
        XCTAssertEqual(probe.log, [])
        scroll(100, 200, 0, -20, true)
        mouse(0, 100, 200, 0, 1, 0)
        XCTAssertEqual(probe.log, ["wheel -20", "moved 80,180"])
        mouse(0, 100, 60, 0, 1, 0)
        XCTAssertEqual(probe.log.last, "left")
    }

    func testAListInsideAViewWithAPluginScrollsBeforeThePlugin() throws {
        let probe = Probe()
        probe.eats = ["wheel"]
        let outer = try show(Self.shapes, probe), inner = try loom(Self.list.replacingOccurrences(of: "desktop-hooks", with: "none"))
        outer.addSubview(inner)
        settle()
        scroll(100, 100, 0, -20, true)
        XCTAssertEqual(probe.log, [])
        inner.reload(context: LoomUIContext(theme: .light, localize: { $0 }), document: try LoomCompiler.compile(Self.cover))
        settle()
        _ = stage.endScroll(.ended)
        scroll(100, 100, 0, -20, true)
        XCTAssertEqual(probe.log, ["wheel -20"])
    }

    func testAPopoverKeepsTheWheelThePointerAndEscapeFromAPlugin() throws {
        let probe = Probe()
        probe.eats = ["wheel", "key"]
        _ = try show(Self.list, probe)
        func open(_ presentation: String) throws {
            try Desktop.show(try Screen(document: LoomCompiler.compile("meta presentation = \"\(presentation)\"\nmeta width = 120\nmeta height = 100\n" + Self.cover), title: "", size: size, state: [:]), from: stage.screen)
            settle()
        }
        try open("popover")
        let card = try XCTUnwrap(Desktop.card), x = Float(card.frame.midX), y = Float(card.frame.midY)
        scroll(x, y, 0, -20, true)
        mouse(0, x, y, 0, 1, 0)
        XCTAssertEqual(probe.log, [])
        try press("left")
        XCTAssertEqual(probe.log, ["down left"])
        try press("escape")
        XCTAssertEqual(probe.log, ["down left"])
        XCTAssertNil(Desktop.card)
        try press("escape")
        XCTAssertEqual(probe.log, ["down left", "down escape"])
        probe.log = []
        try open("modal")
        scroll(100, 100, 0, -20, true)
        mouse(0, 100, 100, 0, 1, 0)
        try press("left")
        XCTAssertEqual(probe.log, [])
    }

    func testAPluginHearsATypedLetterAsAKeyUnlessTextIsEdited() throws {
        prepareDesktopText()
        let probe = Probe()
        let view = try show(Self.shapes, probe)
        XCTAssertFalse(pluginTakesText(0, "w", session: 0))
        XCTAssertFalse(stage.pluginsTakeKey("w", modifiers: 0, down: false))
        XCTAssertEqual(probe.log, ["down w", "up w"])
        probe.eats = ["key"]
        XCTAssertTrue(pluginTakesText(0, "W", session: 0))
        XCTAssertTrue(pluginTakesText(Screen.repeatedText, "w", session: 0))
        for (kind, text) in [(0, "ab"), (1, "w"), (0, "")] as [(UInt32, String)] { XCTAssertFalse(pluginTakesText(kind, text, session: 0)) }
        XCTAssertFalse(pluginTakesText(0, "w", session: 7))
        XCTAssertEqual(probe.log.count, 4)
        let editor = LoomTypesetEditor()
        editor.attach(to: view)
        for kind: UInt32 in 1...2 { mouse(kind, 60, 200, 0, 1, 0) }
        settle()
        XCTAssertTrue(stage.isTyping)
        XCTAssertFalse(pluginTakesText(0, "w", session: 0))
        XCTAssertEqual(probe.log.count, 4)
    }

    func testAMonitorThatTakesTheInputOfAFocusedViewComesBeforeAPlugin() throws {
        let probe = Probe()
        probe.eats = ["key", "wheel"]
        let view = try show(Self.list, probe)
        window.makeFirstResponder(view)
        settle()
        XCTAssertTrue(window.focusTarget === view)
        var takes = true, heard = 0
        let monitor = LoomPortableInput.shared.monitor([.keyDown, .keyUp, .scroll]) { _ in
            heard += 1
            return takes
        }
        defer { monitor.cancel() }
        func send() throws {
            try press("left")
            keyUp("left")
            scroll(100, 100, 0, -3, false)
        }
        try send()
        XCTAssertEqual(heard, 3)
        XCTAssertEqual(probe.log, [])
        takes = false
        try send()
        XCTAssertEqual(heard, 6)
        XCTAssertEqual(probe.log, ["down left", "up left", "wheel -3"])
    }

    private final class Page: LoomHostView, PaintedPane {
        var picture: UInt32?
        let cursor: UInt32 = 0
        var text: PaneText? = PaneText(caret: CGRect(x: 0, y: 0, width: 1, height: 16), fontSize: 12, ink: Ink(0, 0, 0, 1), paper: Ink(1, 1, 1, 1), isSecret: false, composed: "")
        var edits: [PaneEdit] = []
        func edit(_ change: PaneEdit) { edits.append(change) }
        func place(_: CGRect, clip _: CGRect, in _: UInt32) {}
        func unplace() {}
        func takeFocus(step _: Int32) {}
        func focusChanged(_: Bool) {}
        func mouse(_: UInt32, at _: CGPoint, button _: UInt32, clicks _: UInt32, modifiers _: UInt32) {}
        func scroll(at _: CGPoint, dx _: Double, dy _: Double, modifiers _: UInt32) {}
    }

    func testAPaneThatHasTheFocusKeepsItsKeysFromAPlugin() throws {
        let probe = Probe(), page = Page(frame: CGRect(x: 230, y: 20, width: 100, height: 100))
        probe.eats = ["key"]
        _ = try show(Self.list, probe)
        window.root.addSubview(page)
        settle()
        window.makeFirstResponder(page)
        settle()
        for down in [true, false] { XCTAssertFalse(stage.pluginsTakeKey("w", modifiers: 0, down: down)) }
        XCTAssertFalse(pluginTakesText(0, "w", session: 0))
        try press("left")
        XCTAssertTrue(stage.publishText(on: stage.screen))
        XCTAssertTrue(stage.takesText(0, session: Screen.nextSession() - 1, text: "w"))
        XCTAssertEqual(page.edits, [.insert("w")])
        XCTAssertEqual(probe.log, [])
        window.makeFirstResponder(nil)
        settle()
        try press("left")
        XCTAssertEqual(probe.log, ["down left"])
    }

    func testTheHandlersOfTheWindowComeBeforeAPlugin() throws {
        let probe = Probe()
        _ = try show(Self.list, probe)
        var takes = true, heard: [LoomEventKind] = []
        func answer(_ event: LoomInputEvent) -> KeyHandlerResult {
            heard.append(event.eventKind)
            return takes ? .invoked : .rejected
        }
        window.router.setKey(try XCTUnwrap(LoomKeyNames.code(of: "tab")), with: self, priority: .low, answer)
        window.router.setPointer(.scroll, with: self, priority: .low, answer)
        let tab = UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "tab")))
        key(0, tab, 18)
        scroll(100, 100, 0, -20, true)
        XCTAssertEqual(heard, [.keyDown, .scroll])
        XCTAssertEqual(probe.log, [])
        takes = false
        probe.eats = ["key", "wheel"]
        key(0, tab, 18)
        scroll(100, 100, 0, -20, true)
        XCTAssertEqual(heard, [.keyDown, .scroll, .keyDown, .scroll])
        XCTAssertEqual(probe.log, ["down tab", "wheel -20"])
    }

    func testAnOpenMenuKeepsTheWheelAndThePointerFromAPlugin() throws {
        let probe = Probe()
        probe.eats = ["wheel"]
        let view = try show(Self.list, probe), rows = [Value.record(["id": .int(0), "title": .string("One")])]
        XCTAssertTrue(try XCTUnwrap(view.surface as? Screen).showMenu(rows, covering: CGRect(x: 10, y: 10, width: 100, height: 20)) { _ in })
        scroll(100, 250, 0, -20, true)
        mouse(0, 100, 250, 0, 1, 0)
        XCTAssertEqual(probe.log, [])
        try XCTUnwrap(stage.screen.hostMenu).finish(nil)
        draw()
        scroll(100, 250, 0, -20, true)
        mouse(0, 100, 250, 0, 1, 0)
        XCTAssertEqual(probe.log, ["wheel -20", "moved 80,230"])
    }

    func testAPluginWrittenLikeThePointerPluginOfTheAppGetsItsHooks() throws {
        let plugin = PointerShaped()
        PointerShaped.queue = [plugin]
        let view = LoomView(document: try LoomCompiler.compile(Self.list.replacingOccurrences(of: "desktop-hooks", with: "pointer-shaped")), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 20, y: 20, width: 200, height: 300), trust: .app)
        window = LoomViewWindow(size: size)
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Pointer")
        stage.show()
        settle()
        mouse(0, 100, 100, 0, 1, 0)
        mouse(0, 300, 500, 0, 1, 0)
        scroll(100, 100, 0, -20, true)
        draw(after: 0.01)
        _ = stage.endScroll(.ended)
        XCTAssertEqual(plugin.log.prefix(4), ["hover", "hover ends", "scrolled", "didScroll"])
    }

    func testAMouseWheelWithNoPreciseDeltasAlsoGoesToThePlugin() throws {
        let probe = Probe()
        _ = try show(Self.list, probe)
        scroll(100, 100, 0, -3, false)
        XCTAssertEqual(probe.log, ["wheel -3"])
    }

    func testAViewMovedByAPluginIsDrawnAndClickedWhereItWent() throws {
        for scale in [1, 2] {
            let probe = Probe()
            probe.needs = [.transforms, .hitMapping]
            probe.moves = ["b": LoomPluginLayerPose.scale(x: 1, y: 1, movedBy: CGPoint(x: 0, y: 60))]
            let view = try show(Self.shapes, probe, frame: CGRect(x: 0, y: 0, width: 140, height: 120))
            var emitted: [String] = []
            view.onEmit = { name, _ in emitted.append(name) }
            let image = try XCTUnwrap(view.snapshotImage(scale: CGFloat(scale)))
            func pixel(_ x: Int, _ y: Int) -> [UInt8] {
                let start: Int = y * scale * image.bytesPerRow + x * scale * 4
                return Array(image.pixels[start ..< start + 4])
            }
            XCTAssertTrue(pixel(70, 80)[1] > 200 && pixel(70, 80)[0] < 60 && pixel(70, 80)[2] < 60 && pixel(70, 80)[3] == 255)
            XCTAssertEqual(pixel(70, 20)[3], 0)
            for point in [CGPoint(x: 70, y: 20), CGPoint(x: 70, y: 80)] {
                for kind: UInt32 in 0...2 { mouse(kind, Float(point.x), Float(point.y), 0, 1, 0) }
                draw()
            }
            XCTAssertEqual(emitted, ["b"], "\(scale)")
        }
    }
}
#endif
