import CLoomHost
import LoomCore
@testable import LoomDesktop
@_spi(LoomDesktop) import LoomNavigation
import XCTest

final class PageTests: XCTestCase {
    private static var paint: (() -> Void)?
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    private var size = CGSize(width: 480, height: 640)
    private var time = 0.0
    private var notes: [String] = []
    private var titles: [String] = []

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Log.record = { self.notes.append($0) }
        let retitle = Desktop.retitle
        Desktop.retitle = { self.titles.append($0) }
        let lift = Screen.reportsLift
        Screen.reportsLift = true
        addTeardownBlock { (Desktop.retitle, Screen.reportsLift) = (retitle, lift) }
        LoomStandardLibrary.reduceMotionOverride = false
        try write("page", """
        title "Chats"
        state clicks = 0
        state scrolls = 0
        VStack(spacing: 0, alignment: .leading) {
            Rect().frame(width: 60, height: 30).onTap { emit("open", "next") }.id("open")
            Rect().fillWidth().fillHeight().onTap { clicks = clicks + 1 }.onScroll { scrolls = scrolls + 1 }.id("rest")
        }
        """)
    }

    override func tearDownWithError() throws {
        Desktop.finishTurn()
        _ = Desktop.liftScroll()
        (Desktop.layers, Desktop.screen, Desktop.back, Log.record) = ([], nil, nil, nil)
        LoomStandardLibrary.reduceMotionOverride = nil
        try FileManager.default.removeItem(at: folder)
    }

    private func path(_ name: String) -> String { folder.appendingPathComponent(name + ".loom").path }

    private func write(_ name: String, _ source: String) throws { try source.write(toFile: path(name), atomically: true, encoding: .utf8) }

    private func start(_ name: String = "page", _ options: [String] = []) throws {
        Desktop.screen = try Desktop.start(with: Screen(Options([path(name)] + options)))
        draw()
    }

    private func open(_ source: String, rests: Bool = true, options: [String] = []) throws -> Page {
        try write("next", source)
        try start("page", options)
        try tap("open")
        if rests { rest() }
        return try XCTUnwrap(Desktop.layers.last?.page)
    }

    private func draw(after seconds: Double = 0) {
        time += seconds
        frame(Float(size.width), Float(size.height), 1, time)
    }

    private func rest() {
        draw(after: 0.5)
        draw()
    }

    private func click(_ p: CGPoint) {
        for kind: UInt32 in 0...2 { mouse(kind, Float(p.x), Float(p.y), 0, 1, 0) }
        draw()
    }

    private func tap(_ id: String) throws { click(try XCTUnwrap(Desktop.holder(of: id)).tapPoint(id)) }

    private func press(_ name: String) throws {
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name), name)), 0)
        draw()
    }

    private func pan(_ dx: Float, _ dy: Float = 0, at p: CGPoint = CGPoint(x: 240, y: 400)) {
        if let clock = Desktop.screen?.clock, clock.uptime() != 0 {
            clock.uptime = { 0 }
            draw()
        }
        scroll(Float(p.x), Float(p.y), dx, dy, true)
        draw(after: 0.01)
    }

    private func lift() -> Bool {
        defer { draw() }
        return Desktop.liftScroll() || Desktop.screen?.lift() == true
    }

    private func look(_ page: Page, _ key: String) -> Value? { page.window.runtime.value(of: "page")?.fields?[key] }

    private func actions(_ page: Page) -> [[String: Value]] { look(page, "bar")?.fields?["actions"]?.asList?.compactMap(\.fields) ?? [] }

    private func value(_ slot: String) -> Value? { Desktop.layers.last?.document.runtime.value(of: slot) }

    private func x(_ screen: Screen) -> CGFloat {
        var shown = screen, x = Double(screen.placement.apply(.zero).x)
        while let parent = shown.parent, let slot = parent.nested.first(where: { $0.value === shown })?.key {
            x += parent.painter.poses[slot == "content" ? "page" : slot]?.x ?? 0
            shown = parent
        }
        return CGFloat(x)
    }

    private var below: Screen { Desktop.layers[0].document }

    func testAPushedPageHasABarAndCoversThePageBelow() throws {
        let page = try open("title \"Profile\"\nstate opened = true\nRect().fillWidth().fillHeight().id(\"body\")")
        XCTAssertEqual(look(page, "bar"), .record(["back": .record(["kind": .string("back"), "label": .string("Back")]), "title": .string("Profile"), "status": .string(""), "actions": .list([])]))
        XCTAssertEqual(page.content.viewport, CGSize(width: 480, height: 576))
        XCTAssertEqual(page.content.placement.apply(.zero), CGPoint(x: 0, y: 64))
        XCTAssertFalse(page.isMoving)
        XCTAssertNil(page.window.painter.wake)
        XCTAssertFalse(page.window.nestedScreens.contains { $0 === below })
        click(CGPoint(x: 240, y: 400))
        scroll(240, 400, 0, -20, true)
        XCTAssertEqual([below.runtime.value(of: "clicks"), below.runtime.value(of: "scrolls")], [.int(0), .int(0)])
        try tap("navigation.back")
        rest()
        XCTAssertTrue(Desktop.screen === below)
        XCTAssertEqual(below.placement.apply(.zero), .zero)
        XCTAssertEqual(titles.first, "Profile")
        XCTAssertEqual(Set(titles.dropFirst()), ["Chats"])
        click(CGPoint(x: 240, y: 400))
        XCTAssertEqual(value("clicks"), .int(1))
    }

    func testPushAndPopMoveBothPagesAndStop() throws {
        let page = try open("title \"Next\"\nRect().fillWidth().fillHeight()", rests: false), push = LoomPageTurn(isPush: true, width: 480, duration: 0.4)
        var start = time
        func check(_ turn: LoomPageTurn, at elapsed: Double, line: UInt = #line) {
            draw(after: start + elapsed - time)
            let frame = turn.frame(at: elapsed)
            XCTAssertEqual(x(page.content), frame.upperX, accuracy: 0.001, line: line)
            XCTAssertEqual(x(below), frame.lowerX, accuracy: 0.001, line: line)
            XCTAssertEqual(page.window.painter.poses["backdrop"]?.opacity ?? -1, frame.backdrop, accuracy: 0.0001, line: line)
        }
        XCTAssertEqual(x(page.content), 480)
        for elapsed in [0.05, 0.1, 0.2, 0.3] { check(push, at: elapsed) }
        XCTAssertTrue(page.isMoving)
        try press("escape")
        XCTAssertEqual(Desktop.layers.count, 2)
        rest()
        XCTAssertFalse(page.isMoving)
        XCTAssertEqual(x(page.content), 0)
        XCTAssertEqual(look(page, "moves"), .bool(false))
        try press("escape")
        XCTAssertEqual(Desktop.layers.count, 1)
        XCTAssertTrue(Desktop.screen === page.window)
        start = time
        let pop = LoomPageTurn(isPush: false, width: 480, duration: 0.4)
        for elapsed in [0.05, 0.1, 0.2, 0.3] { check(pop, at: elapsed) }
        rest()
        XCTAssertTrue(Desktop.screen === below)
        XCTAssertNil(below.painter.wake)
    }

    func testAPageThatClosesOnItsWayInTurnsRound() throws {
        let page = try open("on leave() { emit(\"close\") }\nRect().fillWidth().fillHeight()", rests: false)
        draw(after: 0.05)
        let shown = x(page.content)
        XCTAssertGreaterThan(shown, 1)
        page.content.send("leave")
        draw()
        XCTAssertEqual(x(page.content), shown, accuracy: 0.001)
        draw(after: 0.05)
        XCTAssertGreaterThan(x(page.content), shown)
        rest()
        XCTAssertTrue(Desktop.screen === below)
    }

    private func capture(_ paint: @escaping () -> Void) throws -> URL {
        let file = folder.appendingPathComponent("frame.png")
        Self.paint = paint
        defer { Self.paint = nil }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 1, { _, _, _, _ in PageTests.paint?() }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return file
    }

    private func colors(after seconds: Double, at places: [CGFloat]) throws -> [[UInt8]] {
        var step = seconds, read = false
        let picture = try loom_image_open(capture {
            self.draw(after: step)
            step = 0
        }.path), width = Int(size.width), count = width * Int(size.height) * 4
        defer { loom_image_close(picture) }
        var bgra = [UInt8](repeating: 0, count: count)
        _ = try capture { if !read { read = loom_image_copy(picture, &bgra, count) } }
        XCTAssertTrue(read)
        return places.map { Array(bgra[((400 * width + Int($0)) * 4)...].prefix(3)) }
    }

    func testBothPagesAreDrawnWhereTheyMove() throws {
        try write("page", """
        ZStack(alignment: .topLeading) {
            Rect().fill("#ff0000").fillWidth().fillHeight()
            Rect().fill("#00ff00").frame(width: 60, height: 640).margin(leading: 190)
            Rect().frame(width: 60, height: 30).onTap { emit("open", "next") }.id("open")
        }.fillWidth().fillHeight()
        """)
        try write("next", "title \"Next\"\nRect().fill(\"#0000ff\").fillWidth().fillHeight()")
        let red: [UInt8] = [0, 0, 255], green: [UInt8] = [0, 255, 0], blue: [UInt8] = [255, 0, 0]
        try start()
        try tap("open")
        for isPush in [true, false] {
            if !isPush {
                rest()
                try press("escape")
            }
            let frame = LoomPageTurn(isPush: isPush, width: 480, duration: 0.4).frame(at: 0.1), mark = 190 + frame.lowerX
            XCTAssertLessThan(mark + 70, frame.upperX)
            let shown = try colors(after: 0.1, at: [mark - 5, mark + 5, mark + 55, mark + 65, frame.upperX - 5, frame.upperX + 5, 475])
            XCTAssertEqual(shown, [red, green, green, red, red, blue, blue], "\(isPush)")
        }
    }

    func testThePageBelowTakesClicksWhileTheUpperOneLeaves() throws {
        let page = try open("state clicks = 0\nRect().fillWidth().fillHeight().onTap { clicks = clicks + 1 }", rests: false)
        draw(after: 0.02)
        XCTAssertGreaterThan(x(page.content), 5)
        click(CGPoint(x: 5, y: 600))
        XCTAssertEqual([below, page.content].map { $0.runtime.value(of: "clicks") }, [.int(0), .int(1)])
        rest()
        try press("escape")
        draw(after: 0.1)
        XCTAssertLessThan(x(page.content), 470)
        click(CGPoint(x: 5, y: 600))
        click(CGPoint(x: 470, y: 600))
        XCTAssertEqual([below, page.content].map { $0.runtime.value(of: "clicks") }, [.int(2), .int(1)])
    }

    func testReducedMotionMovesNothing() throws {
        LoomStandardLibrary.reduceMotionOverride = true
        let page = try open("Rect().fillWidth().fillHeight()", rests: false)
        XCTAssertFalse(page.isMoving)
        XCTAssertEqual(x(page.content), 0)
        XCTAssertNil(page.window.painter.wake)
        try press("escape")
        XCTAssertTrue(Desktop.screen === below)
        XCTAssertEqual(x(below), 0)
    }

    func testDoneFollowsItsSlotsAndReturnRunsIt() throws {
        let page = try open("""
        title "Name"
        meta done = "Done"
        meta doneState = "save"
        state save = nil
        state name = ""
        state runs = 0
        on done() { runs = runs + 1 }
        on set(value) { save = value }
        VStack { TextField("Name", text: $name).id("field").frame(width: 200, height: 30) }
        """)
        func set(_ state: [String: Value]) {
            page.content.send("set", [.record(LoomRecord(pairs: state.map { ($0.key, $0.value) }))])
            draw()
        }
        XCTAssertEqual(actions(page).map { $0["title"] }, [.string("Done")])
        try tap("navigation.action.done")
        XCTAssertEqual(value("runs"), .int(1))
        try press("enter")
        XCTAssertEqual(value("runs"), .int(2))
        try tap("field")
        try press("enter")
        XCTAssertEqual(value("runs"), .int(3))
        set(["title": .string("Save"), "enabled": .bool(false)])
        XCTAssertEqual(actions(page).map { [$0["title"], $0["enabled"]] }, [[.string("Save"), .bool(false)]])
        try tap("navigation.action.done")
        try press("enter")
        set(["loading": .bool(true)])
        XCTAssertEqual(actions(page).map { [$0["title"], $0["enabled"], $0["loading"]] }, [[.string("Save"), .bool(false), .bool(true)]])
        try press("enter")
        set(["hidden": .bool(true)])
        XCTAssertTrue(actions(page).isEmpty)
        try press("enter")
        XCTAssertEqual(value("runs"), .int(3))
        set([:])
        XCTAssertEqual(actions(page).map { [$0["title"], $0["enabled"]] }, [[.string("Done"), .bool(true)]])
        try press("enter")
        XCTAssertEqual(value("runs"), .int(4))
    }

    func testDoneEnabledIsASlot() throws {
        let page = try open("meta done = \"Done\"\nmeta doneEnabled = \"ready\"\nstate ready = false\nstate runs = 0\non done() { runs = runs + 1 }\non finish() { ready = true }\nSpacer()")
        try press("enter")
        XCTAssertEqual(value("runs"), .int(0))
        page.content.send("finish")
        draw()
        try tap("navigation.action.done")
        XCTAssertEqual(value("runs"), .int(1))
    }

    func testTheRightButtonShowsItsMenuBelowItself() throws {
        try write("prelude", "")
        try """
        [{"name": "ui", "summary": "Host", "functions": [
          {"name": "menu", "summary": "Menu", "kind": "action", "access": "user", "parameters": ["event", "items", "hoverEvent", "options"], "parameterTypes": ["string", "[any]", "string", "record"], "optional": 2}
        ]}]
        """.write(to: folder.appendingPathComponent("TelegramLibraries.json"), atomically: true, encoding: .utf8)
        let page = try open("""
        import ui
        meta rightButton = "more"
        state more = ["image": "icon.more", "label": "More"]
        state picked = ""
        on rightButton() { ui.menu("pick", [["id": "a", "title": "A"], ["id": "b", "title": "B"]]) }
        on pick(id) { picked = id }
        Spacer()
        """, options: ["--prelude", path("prelude")])
        XCTAssertEqual(actions(page).map { [$0["image"], $0["label"]] }, [[.string("icon.more"), .string("More")]])
        try tap("navigation.action.rightButton")
        let menu = try XCTUnwrap(page.window.hostMenu), frame = try XCTUnwrap(menu.levels.first?.frame)
        let button = try XCTUnwrap(page.window.elementFrame("navigation.action.rightButton"))
        XCTAssertEqual([frame.minY, frame.maxX], [button.maxY, button.maxX])
        click(CGPoint(x: menu.levels[0].frame(of: 1).midX, y: menu.levels[0].frame(of: 1).midY))
        for _ in 0..<3 {
            let turn = expectation(description: "main queue")
            DispatchQueue.main.async { turn.fulfill() }
            wait(for: [turn], timeout: 10)
        }
        XCTAssertEqual(value("picked"), .string("b"))
        XCTAssertNil(page.content.menuButton)
    }

    func testBarButtonsComeInOrderAndReplaceDone() throws {
        let page = try open("""
        meta done = "Done"
        meta barButtons = "bar"
        state editing = false
        state log = ""
        state bar = []
        on set(list) { bar = list }
        on barButton(id) { log = log + id }
        Spacer()
        """)
        XCTAssertTrue(actions(page).isEmpty)
        func item(_ fields: [(String, Value)]) -> Value { .record(LoomRecord(pairs: fields)) }
        page.content.send("set", [.list([item([("id", .string("s")), ("image", .string("icon.search"))]), item([("id", .string("h")), ("title", .string("Hidden")), ("hidden", .bool(true))]),
                                         item([("id", .string("m")), ("title", .string("Menu")), ("menu", .bool(true))]), item([("id", .string("e")), ("title", .string("Edit")), ("enabled", .bool(false))])])])
        draw()
        XCTAssertEqual(actions(page).map { $0["id"] }, [.string("s"), .string("m"), .string("e")])
        try tap("navigation.action.s")
        try tap("navigation.action.e")
        let menu = try XCTUnwrap(page.window.elementFrame("navigation.action.m"))
        for kind: UInt32 in 0...1 { mouse(kind, Float(menu.midX), Float(menu.midY), 0, 1, 0) }
        XCTAssertEqual(value("log"), .string("sm"))
        mouse(2, Float(menu.midX), Float(menu.midY), 0, 1, 0)
        XCTAssertEqual(value("log"), .string("sm"))
    }

    func testAPopoverOfABarButtonHangsFromIt() throws {
        try write("popover", "meta presentation = \"popover\"\nmeta width = 100\nmeta height = 80\nSpacer()")
        let page = try open("meta done = \"Done\"\non done() { emit(\"open\", \"popover\") }\nRect().fillWidth().fillHeight().onTap {}")
        try tap("navigation.action.done")
        let button = try XCTUnwrap(page.window.elementFrame("navigation.action.done"))
        XCTAssertEqual(Desktop.card?.frame.minY, button.maxY + 4)
        draw()
        XCTAssertNotNil(Desktop.card)
        try press("escape")
        XCTAssertNil(Desktop.card)
        XCTAssertEqual(Desktop.layers.count, 2)
    }

    func testAListScrollsUnderTheBar() throws {
        let page = try open("title \"Rows\"\nScrollView { VStack(spacing: 0) { for i in range(0, 40) { Rect().frame(height: 30).fillWidth().id(\"row \\(i)\") } } }")
        XCTAssertEqual(page.content.viewport, size)
        XCTAssertEqual(page.content.elementFrame("row 0")?.minY, 50)
        XCTAssertEqual(look(page, "edge"), .bool(false))
        pan(0, -20)
        draw()
        XCTAssertEqual(page.content.elementFrame("row 0")?.minY, 30)
        XCTAssertEqual(look(page, "edge"), .bool(true))
    }

    func testTheBarFollowsTheSelectedListInAPager() throws {
        let page = try open("""
        state tab = 0
        Pager(selection: $tab) {
            ScrollView { Rect().fillWidth().frame(height: 1000).id("first") }
            ScrollView {
                List(spacing: 0) {
                    for i in range(0, 25) key i { Rect().fillWidth().frame(height: 40).id("row \\(i)") }
                }
            }
            Rect().fillWidth().fillHeight()
        }.fillWidth().fillHeight()
        """)
        for _ in 0..<4 { pan(-75) }
        XCTAssertEqual(page.content.elementFrame("first")?.minY, 50)
        XCTAssertEqual(page.content.elementFrame("row 0")?.minY, 50)
        _ = lift()
        rest()
        XCTAssertEqual(page.content.runtime.value(of: "tab"), .int(1))
        XCTAssertEqual(page.content.elementFrame("row 0")?.minY, 50)
        pan(0, -20)
        draw()
        XCTAssertEqual(page.content.elementFrame("row 0")?.minY, 30)
        XCTAssertEqual(look(page, "edge"), .bool(true))
        _ = lift()
        func switchTo(_ index: Int) {
            page.content.change(0) { $0.set("tab", .int(index)) }
            draw()
            rest()
        }
        switchTo(2)
        XCTAssertEqual(page.content.placement.apply(.zero).y, 64)
        XCTAssertEqual(look(page, "edge"), .bool(false))
        switchTo(1)
        XCTAssertEqual(page.content.elementFrame("row 0")?.minY, 30)
        try press("end")
        rest()
        XCTAssertEqual(page.content.elementFrame("row 24")?.maxY, size.height)
        switchTo(2)
        switchTo(1)
        XCTAssertEqual(page.content.elementFrame("row 24")?.maxY, size.height)
    }

    func testASwipeFollowsTheFingersAndGoesBack() throws {
        let page = try open("Rect().fillWidth().fillHeight()")
        for dx: Float in [4, 0, 30, 60, 60] { pan(dx) }
        XCTAssertEqual(x(page.content), 150)
        XCTAssertEqual(x(below), -110)
        XCTAssertTrue(lift())
        XCTAssertEqual(Desktop.layers.count, 1)
        XCTAssertEqual(x(page.content), 150)
        rest()
        XCTAssertTrue(Desktop.screen === below)
        XCTAssertFalse(lift())
    }

    func testAShortSwipeReturns() throws {
        let page = try open("Rect().fillWidth().fillHeight()")
        for dx: Float in [4, 0, 30, 30] { pan(dx) }
        draw(after: 1)
        pan(0.5)
        XCTAssertEqual(x(page.content), 60.5)
        XCTAssertTrue(lift())
        draw(after: 0.1)
        XCTAssertTrue((1..<60).contains(x(page.content)))
        rest()
        XCTAssertFalse(page.isMoving)
        XCTAssertEqual(Desktop.layers.count, 2)
        XCTAssertEqual(page.window.painter.poses, [:])
    }

    func testOnlyAHorizontalGestureOverNothingThatSwipesGoesBack() throws {
        let page = try open("""
        VStack(spacing: 0) {
            ScrollView(.horizontal) { HStack(spacing: 0) { for i in range(0, 20) { Rect().frame(width: 60, height: 100) } } }.fillWidth().frame(height: 100)
            Rect().fillWidth().fillHeight()
        }
        """)
        for (first, p) in [((Float(0), Float(5)), CGPoint(x: 240, y: 400)), ((-5, 0), CGPoint(x: 240, y: 400)), ((5, 0), CGPoint(x: 240, y: 100))] {
            pan(first.0, first.1, at: p)
            for _ in 0..<4 { pan(60, at: p) }
            XCTAssertFalse(page.isMoving)
            _ = lift()
        }
        XCTAssertEqual(Desktop.layers.count, 2)
        for _ in 0..<6 { pan(60) }
        XCTAssertTrue(page.isMoving)
        _ = lift()
        XCTAssertEqual(Desktop.layers.count, 1)
    }

    func testADocumentStartedByItselfHasABarOnlyForItsButtons() throws {
        try start()
        XCTAssertNil(Desktop.layers[0].page)
        XCTAssertTrue(Desktop.screen === Desktop.layers[0].document)
        try write("alone", "title \"Name\"\nmeta done = \"Done\"\nstate runs = 0\non done() { runs = runs + 1 }\nSpacer()")
        try start("alone")
        let page = try XCTUnwrap(Desktop.layers[0].page)
        XCTAssertEqual(look(page, "bar")?.fields?["back"], nil)
        XCTAssertFalse(page.isMoving)
        try tap("navigation.action.done")
        XCTAssertEqual(value("runs"), .int(1))
        try press("escape")
        XCTAssertEqual(Desktop.layers.count, 1)
        let fixture = try Screen(Options([path("alone"), "--fixture"]))
        XCTAssertTrue(try Desktop.start(with: fixture) === fixture)
    }

    func testAShotShowsAPageAtRest() throws {
        try write("next", "title \"Next\"\nmeta done = \"Done\"\nstate runs = 0\non done() { runs = runs + 1 }\nRect().fill(runs > 0 ? \"#00ff00\" : \"#ff0000\").fillWidth().fillHeight()")
        func shot(_ steps: String...) throws -> Data {
            let picture = folder.appendingPathComponent("picture.png"), options = try Options([path("page"), "--tap", "open"] + steps + ["--shot", picture.path]), ahead = Desktop.ahead
            defer { Desktop.ahead = ahead }
            XCTAssertTrue(try Desktop.run(Desktop.start(with: Screen(options)), options))
            return try Data(contentsOf: picture)
        }
        let opened = try shot()
        XCTAssertEqual(opened, try shot("--wait", "1"))
        XCTAssertNotEqual(opened, try shot("--tap", "navigation.action.done"))
        XCTAssertEqual(try shot("--tap", "navigation.back"), try shot("--key", "escape"))
    }

    func testARightToLeftPageComesFromTheOtherSide() throws {
        try "{\"direction\": \"rtl\"}".write(to: folder.appendingPathComponent("next.mock.json"), atomically: true, encoding: .utf8)
        let page = try open("Rect().fillWidth().fillHeight()", rests: false)
        XCTAssertEqual(x(page.content), -480)
        rest()
        XCTAssertGreaterThan(try XCTUnwrap(page.window.elementFrame("navigation.back")).minX, 400)
        for dx: Float in [-4, 0, -30] { pan(dx) }
        XCTAssertEqual(x(page.content), -30)
        _ = lift()
    }

    func testAPageThatClosesUnderTheFingersLeavesTheOthersAlone() throws {
        try write("last", "on leave() { emit(\"close\") }\nRect().fillWidth().fillHeight()")
        let middle = try open("Rect().fillWidth().fillHeight().onTap { emit(\"open\", \"last\") }.id(\"more\")")
        try tap("more")
        rest()
        let last = try XCTUnwrap(Desktop.layers.last?.page)
        for dx: Float in [4, 0, 30] { pan(dx) }
        last.content.send("leave")
        draw()
        XCTAssertEqual(x(last.content), 30, accuracy: 0.001)
        for _ in 0..<50 { pan(30) }
        XCTAssertFalse(Desktop.isTurning)
        XCTAssertFalse(middle.isMoving)
        XCTAssertEqual(x(middle.content), 0)
        _ = lift()
        XCTAssertEqual(Desktop.layers.count, 2)
    }

    func testPagesStackAndEachReturnsToTheOneBelow() throws {
        try write("last", "title \"Last\"\nRect().fillWidth().fillHeight()")
        let middle = try open("title \"Middle\"\nRect().fillWidth().fillHeight().onTap { emit(\"open\", \"last\") }.id(\"more\")", rests: false)
        draw(after: 0.05)
        click(CGPoint(x: 470, y: 400))
        draw(after: 0.05)
        XCTAssertEqual(Desktop.layers.count, 3)
        XCTAssertTrue(middle.isMoving)
        rest()
        XCTAssertFalse(Desktop.isTurning)
        XCTAssertFalse(try XCTUnwrap(Desktop.screen).nestedScreens.contains { $0 === middle.window })
        try press("escape")
        rest()
        XCTAssertTrue(Desktop.screen === middle.window)
        XCTAssertFalse(middle.isMoving)
        XCTAssertFalse(middle.window.nestedScreens.contains { $0 === below })
        XCTAssertEqual(x(middle.content), 0)
        try press("escape")
        rest()
        XCTAssertTrue(Desktop.screen === below)
        XCTAssertEqual(titles.last, "Chats")
    }

    func testAMissingOrLongTitleLeavesTheButtonsAlone() throws {
        let image = folder.appendingPathComponent("fonts.png")
        XCTAssertTrue(loom_host_capture(image.path, 96, 96, 1, { _, _, _, _ in }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        let buttons = "meta barButtons = \"bar\"\nstate bar = [[\"id\": \"a\", \"title\": \"Select all\"], [\"id\": \"b\", \"title\": \"Archive\"]]\nSpacer()"
        var page = try open(buttons)
        XCTAssertEqual(look(page, "bar")?.fields?["title"], .string(""))
        page = try open("title \"Name\"\n" + buttons)
        let middle = try XCTUnwrap(page.window.elementFrame("navigation.title"))
        XCTAssertEqual(middle.midX, 240, accuracy: 1)
        let trailing = 490 - (try XCTUnwrap(page.window.elementFrame("navigation.action.a")).minX)
        size.width = 2 * trailing + middle.width - 20
        draw()
        draw()
        let aside = try XCTUnwrap(page.window.elementFrame("navigation.title"))
        XCTAssertEqual(aside.width, middle.width)
        XCTAssertEqual(aside.maxX, size.width - trailing, accuracy: 1)
        size.width = 62 + trailing + 40
        page = try open("title \"A title that is far too long for a narrow window\"\n" + buttons)
        let back = try XCTUnwrap(page.window.elementFrame("navigation.back")), title = try XCTUnwrap(page.window.elementFrame("navigation.title"))
        let first = try XCTUnwrap(page.window.elementFrame("navigation.action.a")), second = try XCTUnwrap(page.window.elementFrame("navigation.action.b"))
        XCTAssertEqual(back.minX, 12)
        XCTAssertEqual(second.maxX, size.width - 12)
        XCTAssertEqual(second.minX - first.maxX, 10)
        XCTAssertLessThanOrEqual(title.width, 41)
        XCTAssertGreaterThan(title.width, 20)
        XCTAssertGreaterThanOrEqual(title.minX, back.maxX + 10)
        XCTAssertLessThanOrEqual(title.maxX, first.minX - 9)
        XCTAssertEqual(title.height, middle.height)
    }

    func testAModalOverAPageLeavesItInPlace() throws {
        try write("modal", "meta presentation = \"modal\"\nmeta height = 100\nSpacer()")
        let page = try open("title \"Name\"\nRect().fillWidth().fillHeight().onTap { emit(\"open\", \"modal\") }.id(\"body\")")
        try tap("body")
        XCTAssertNotNil(Desktop.card)
        XCTAssertFalse(page.isMoving)
        XCTAssertEqual(page.content.placement.apply(.zero), CGPoint(x: 0, y: 64))
        for _ in 0..<4 { pan(60) }
        XCTAssertFalse(page.isMoving)
        _ = lift()
        try press("escape")
        XCTAssertNil(Desktop.card)
        XCTAssertTrue(Desktop.screen === page.window)
        try press("escape")
        rest()
        XCTAssertTrue(Desktop.screen === below)
    }

    func testAClearPageStandsOnTheBackgroundOfTheWindow() throws {
        let page = try open("meta background = \"clear\"\nSpacer()")
        XCTAssertEqual(look(page, "surface"), Card.hex(page.content.ink("background")))
        XCTAssertFalse(page.window.nestedScreens.contains { $0 === below })
    }

    func testAPageMayCloseAndOpenAnotherAtOnce() throws {
        try write("last", "title \"Last\"\nSpacer()")
        _ = try open("on swap() { emit(\"close\")\n emit(\"open\", \"last\") }\nSpacer()")
        Desktop.document?.send("swap")
        rest()
        XCTAssertEqual(Desktop.layers.map(\.document.title), ["Chats", "Last"])
        XCTAssertNil(Desktop.leaving)
        XCTAssertTrue(Desktop.screen === Desktop.layers[1].page?.window)
    }

    func testAScreenOfTheListOpensWithoutABackButton() throws {
        try write("next", "title \"Next\"\nSpacer()")
        try write("done", "title \"Edit\"\nmeta done = \"Done\"\nSpacer()")
        try start()
        try Desktop.show(Screen(Options([path("next")])), from: below, asPage: false)
        draw()
        XCTAssertNil(Desktop.layers[1].page)
        XCTAssertEqual(Desktop.screen?.viewport, size)
        try press("escape")
        XCTAssertTrue(Desktop.screen === below)
        try Desktop.show(Screen(Options([path("done")])), from: below, asPage: false)
        draw()
        let page = try XCTUnwrap(Desktop.layers[1].page)
        XCTAssertFalse(page.isMoving)
        XCTAssertNil(look(page, "bar")?.fields?["back"])
        try press("escape")
        XCTAssertTrue(Desktop.screen === below)
    }

    func testAClosingModalFadesOverThePageAndAPopoverLeavesWithIt() throws {
        try write("modal", "meta presentation = \"modal\"\nmeta height = 100\nSpacer()")
        try write("popover", "meta presentation = \"popover\"\nmeta width = 100\nmeta height = 80\nSpacer()")
        let page = try open("""
        VStack(spacing: 0) {
            Rect().fillWidth().frame(height: 60).onTap { emit("open", "modal") }.id("modal")
            Rect().fillWidth().frame(height: 60).onTap { emit("open", "popover") }.id("popover")
        }
        """)
        try tap("modal")
        rest()
        try press("escape")
        XCTAssertEqual(page.window.departures.count, 1)
        XCTAssertEqual(page.content.placement.apply(.zero), CGPoint(x: 0, y: 64))
        rest()
        XCTAssertTrue(page.window.departures.isEmpty)
        try tap("popover")
        rest()
        XCTAssertNotNil(Desktop.card)
        Desktop.close(page.content)
        draw()
        XCTAssertTrue(Desktop.leaving === page)
        XCTAssertEqual(page.window.departures.count, 1)
        XCTAssertTrue(below.departures.isEmpty)
        rest()
        XCTAssertNil(Desktop.leaving)
        XCTAssertTrue(Desktop.screen === below)
        XCTAssertNil(below.parent)
    }

    func testAPageCoversAModalThatOpensItOnlyAtRest() throws {
        try write("modal", "meta presentation = \"modal\"\nmeta height = 100\nRect().fillWidth().fillHeight().onTap { emit(\"open\", \"next\") }.id(\"more\")")
        try write("next", "title \"Next\"\nSpacer()")
        try write("page", "Rect().fillWidth().fillHeight().onTap { emit(\"open\", \"modal\") }.id(\"open\")")
        try start()
        try tap("open")
        rest()
        let modal = try XCTUnwrap(Desktop.card)
        try tap("more")
        let page = try XCTUnwrap(Desktop.layers.last?.page)
        draw(after: 0.1)
        XCTAssertTrue(page.window.nestedScreens.contains { $0 === modal.window })
        rest()
        XCTAssertFalse(page.window.nestedScreens.contains { $0 === modal.window })
        try press("escape")
        rest()
        XCTAssertTrue(Desktop.card === modal)
        XCTAssertEqual(Desktop.layers.count, 2)
    }

    private func openWithAFlight() throws -> Page {
        try write("page", """
        ZStack(alignment: .topLeading) {
            Rect().fill("#ff0000").frame(width: 50, height: 40).margin(leading: 30, top: 20)
                .flightSource("photo").onTap { emit("launchFlight", "photo"); emit("open", "next") }.id("open")
        }.fillWidth().fillHeight()
        """)
        return try open("""
        title "Next"
        state seen = nil
        ZStack(alignment: .topLeading) {
            Rect().fill("#0000ff").frame(width: 50, height: 40).margin(leading: 200, top: 100)
                .flightTarget("photo", hold: 0.6).onFlight { seen = landing }
        }.fillWidth().fillHeight()
        """, rests: false)
    }

    func testAViewFliesIntoAnOpeningPageAtItsFinalPlace() throws {
        let page = try openWithAFlight()
        XCTAssertTrue(page.isMoving)
        XCTAssertTrue(page.content.isFlightLanding("photo"))
        let landing = try XCTUnwrap(page.content.runtime.value(of: "seen")?.fields)
        XCTAssertEqual(["x", "y"].map { landing[$0]?.asDouble }, [30 - 200, 20 - 164] as [Double?])
        draw(after: 0.1)
        XCTAssertGreaterThan(x(page.content), 0)
        XCTAssertTrue(page.content.isFlightLanding("photo"))
        draw(after: 0.6)
        draw()
        XCTAssertFalse(page.content.isFlightLanding("photo"))
        XCTAssertFalse(page.isMoving)
        XCTAssertNotEqual(page.window.flights?.isIdle, false)
    }

    func testAPageThatLeavesTakesTheViewInTheAirAlong() throws {
        let page = try openWithAFlight()
        draw(after: 0.45)
        XCTAssertFalse(page.isMoving)
        XCTAssertTrue(page.content.isFlightLanding("photo"))
        try press("escape")
        XCTAssertTrue(Desktop.leaving === page)
        XCTAssertFalse(page.content.isFlightLanding("photo"))
        rest()
        XCTAssertTrue(Desktop.screen === below)
        XCTAssertNotEqual(below.flights?.isIdle, false)
    }

    func testEachWindowTurnsItsOwnPages() throws {
        try write("next", "title \"Next\"\nSpacer()")
        try start()
        let other = try Desktop.openWindow(Screen(Options([path("page")])))
        addTeardownBlock {
            other.perform { (Desktop.layers, Desktop.screen, Desktop.back) = ([], nil, nil) }
            Desktop.windows[other.id] = nil
            Desktop.window = Desktop.main
        }
        other.perform { draw() }
        try tap("open")
        draw(after: 0.05)
        XCTAssertTrue(Desktop.isTurning)
        XCTAssertEqual([Desktop.layers.count, other.layers.count], [2, 1])
        try other.perform {
            XCTAssertFalse(Desktop.isTurning)
            try tap("open")
            rest()
            XCTAssertEqual(Desktop.layers.last?.page?.isMoving, false)
        }
        rest()
        try press("escape")
        draw(after: 0.05)
        XCTAssertNotNil(Desktop.leaving)
        XCTAssertNil(other.leaving)
        XCTAssertEqual([Desktop.layers.count, other.layers.count], [1, 2])
        rest()
        XCTAssertNil(Desktop.leaving)
        XCTAssertTrue(other.screen === other.layers.last?.page?.window)
    }

    private final class Trace {
        weak var page: Page?
        weak var window: Screen?
        weak var content: Screen?

        init(_ page: Page?) { (self.page, window, content) = (page, page?.window, page?.content) }

        var isGone: Bool { page == nil && window == nil && content == nil }
    }

    private func depth(_ screen: Screen?) -> Int {
        var screen = screen, count = 0
        while let shown = screen {
            count += 1
            screen = shown.nested["below"]
        }
        return count
    }

    func testAThousandPagesInOneFrameNeedNoDeepStackAndGoAway() throws {
        try write("page", "on go() { emit(\"open\", \"next\") }\nSpacer()")
        try write("next", "title \"Next\"\nmeta done = \"Done\"\nSpacer()")
        try start()
        let done = expectation(description: "thread")
        let thread = Thread {
            for _ in 0..<1000 { self.below.send("go") }
            let traces = Desktop.layers.dropFirst().map { Trace($0.page) }
            XCTAssertEqual(traces.count, 1000)
            XCTAssertEqual(Desktop.layers.filter { $0.page?.isMoving == true }.count, 1)
            self.draw()
            XCTAssertEqual(self.depth(Desktop.screen), 2)
            self.rest()
            XCTAssertEqual(self.depth(Desktop.screen), 1)
            for _ in 0..<1000 { XCTAssertTrue(Desktop.close()) }
            self.draw()
            XCTAssertLessThanOrEqual(self.depth(Desktop.screen), 2)
            self.rest()
            XCTAssertTrue(Desktop.screen === self.below)
            XCTAssertEqual(traces.filter { !$0.isGone }.count, 0)
            done.fulfill()
        }
        thread.stackSize = 2 << 20
        thread.start()
        wait(for: [done], timeout: 300)
    }

    func testPagesOpenedFrameByFrameKeepTwoMovingAndNoLinksToTheRest() throws {
        try write("page", "on go() { emit(\"open\", \"next\") }\nSpacer()")
        try write("next", "title \"Next\"\nSpacer()")
        try start()
        for _ in 0..<40 {
            below.send("go")
            draw(after: 1.0 / 60)
            XCTAssertLessThanOrEqual(Desktop.layers.filter { $0.page?.isMoving == true }.count, 2)
            XCTAssertLessThanOrEqual(depth(Desktop.screen), 3)
        }
        rest()
        XCTAssertTrue(Desktop.layers.allSatisfy { $0.screen.nested["below"] == nil })
        try press("escape")
        rest()
        XCTAssertFalse(Desktop.isTurning)
        XCTAssertEqual(x(try XCTUnwrap(Desktop.document)), 0)
    }

    func testAWindowThatChangesItsWidthEndsTheMotion() throws {
        let page = try open("Rect().fillWidth().fillHeight()", rests: false)
        draw(after: 0.05)
        XCTAssertTrue(page.isMoving)
        size.width = 900
        draw(after: 0.01)
        XCTAssertFalse(page.isMoving)
        XCTAssertEqual(x(page.content), 0)
        try press("escape")
        draw(after: 0.05)
        XCTAssertTrue(Desktop.leaving === page)
        size.width = 480
        draw(after: 0.01)
        XCTAssertNil(Desktop.leaving)
        XCTAssertTrue(Desktop.screen === below)
        XCTAssertEqual(x(below), 0)
    }

    func testAPageCoveredBeforeItsFirstFrameIsAtRestWhenItReturns() throws {
        try write("page", "on go() { emit(\"open\", \"next\") }\nSpacer()")
        try write("next", "title \"Next\"\nSpacer()")
        try start()
        below.send("go")
        below.send("go")
        let first = try XCTUnwrap(Desktop.layers[1].page)
        XCTAssertFalse(first.isMoving)
        rest()
        rest()
        try press("escape")
        rest()
        XCTAssertTrue(Desktop.screen === first.window)
        XCTAssertFalse(first.isMoving)
        XCTAssertEqual(x(first.content), 0)
    }

    private func search(_ body: String = "", pass: Bool = false) throws -> Page {
        try write("prelude", "")
        try """
        [{"name": "ui", "summary": "Host", "functions": [{"name": "pass", "summary": "Pass", "kind": "action", "access": "user"}]}]
        """.write(to: folder.appendingPathComponent("TelegramLibraries.json"), atomically: true, encoding: .utf8)
        return try open((pass ? "import ui\n" : "") + """
        title "People"
        meta search = "searching"
        meta barButtons = "bar"
        state searching = false
        state query = ""
        state log = []
        state clicks = 0
        state bar = [["id": "search", "title": "Search"]]
        on barButton(id) { searching = !searching }
        on search(text) { query = text; log = log + [text] }
        \(body)
        VStack(spacing: 0) {
            for name in filter(["Anna", "Boris", "Clara"], n => contains(lower(n), lower(query))) key name { Text(name).frame(height: 60).fillWidth().onTap { clicks = clicks + 1 }.id(name) }
            Text("Six people were removed").selectable().id("total")
            Spacer()
        }.fillWidth()
        """, options: pass ? ["--prelude", path("prelude")] : [])
    }

    private func toggleSearch() throws {
        try tap("navigation.action.search")
        rest()
    }

    private func type(_ text: String) {
        Desktop.screen?.type(text)
        draw()
    }

    private var log: Value? { value("log") }

    func testTheSearchOfAPageRunsWhileTheUserTypesAndEscapeEndsIt() throws {
        let page = try search()
        XCTAssertFalse(page.window.hasElement("navigation.search"))
        try toggleSearch()
        XCTAssertEqual(page.window.elementFrame("navigation.search.band"), CGRect(x: 0, y: 64, width: 480, height: 50))
        XCTAssertTrue(page.window.editing)
        XCTAssertEqual(page.window.accessNodes().filter { $0.element.style.id.hasPrefix("navigation.search") }.map(\.label), ["Search", "Close"])
        XCTAssertEqual(log, .list([]))
        type("a")
        type("n")
        XCTAssertEqual(log, .list([.string("a"), .string("an")]))
        XCTAssertEqual(["Anna", "Boris", "Clara"].map(page.content.hasElement), [true, false, false])
        try press("escape")
        XCTAssertEqual([value("searching"), value("query")], [.bool(false), .string("")])
        rest()
        XCTAssertFalse(page.window.hasElement("navigation.search"))
        XCTAssertFalse(page.window.editing)
        XCTAssertTrue(page.content.hasElement("Boris"))
        XCTAssertEqual(Desktop.layers.count, 2)
        try toggleSearch()
        XCTAssertEqual(page.window.text("navigation.search"), "")
        try press("escape")
        rest()
        try press("escape")
        XCTAssertEqual(Desktop.layers.count, 1)
    }

    func testTheSearchBandSlidesUnderTheBar() throws {
        let page = try search(), curve = LoomTimingCurve(.named("easeOut"))
        func offset() -> Double? { page.window.painter.poses["navigation.search.band"]?.y }
        try tap("navigation.action.search")
        XCTAssertEqual(offset() ?? 0, -50, accuracy: 0.001)
        draw(after: 0.1)
        let half = -50 * (1 - curve.value(at: 0.5))
        XCTAssertEqual(offset() ?? 0, half, accuracy: 0.001)
        try tap("navigation.action.search")
        XCTAssertEqual(offset() ?? 0, half, accuracy: 0.001)
        draw(after: 0.1)
        XCTAssertEqual(offset() ?? 0, half - (50 + half) * curve.value(at: 0.5), accuracy: 0.001)
        draw(after: 0.11)
        XCTAssertEqual(page.window.painter.poses, [:])
        XCTAssertFalse(page.window.hasElement("navigation.search"))
        LoomStandardLibrary.reduceMotionOverride = true
        try tap("navigation.action.search")
        XCTAssertTrue(page.window.hasElement("navigation.search"))
        XCTAssertNil(offset())
    }

    func testTheEndOfASearchClearsTheQueryOnce() throws {
        let page = try search()
        try toggleSearch()
        type("b")
        try toggleSearch()
        XCTAssertEqual(log, .list([.string("b"), .string("")]))
        try toggleSearch()
        XCTAssertEqual(page.window.text("navigation.search"), "")
        try tap("navigation.search.cancel")
        rest()
        XCTAssertEqual(value("searching"), .bool(false))
        XCTAssertEqual(log, .list([.string("b"), .string(""), .string("")]))
        try toggleSearch()
        try toggleSearch()
        XCTAssertEqual(log?.asList?.count, 3)
    }

    func testSelectedTextKeepsTheKeyboardFromTheSearch() throws {
        let page = try search()
        try toggleSearch()
        XCTAssertTrue(page.window.editing)
        _ = try capture {
            self.draw()
            guard let text = page.content.elementFrame("total") else { return }
            for kind: UInt32 in 1...2 { mouse(kind, Float(text.minX + 2), Float(64 + text.midY), 0, 2, 0) }
            self.draw()
        }
        XCTAssertEqual(page.window.selectedText, "Six")
        XCTAssertFalse(page.window.editing)
        click(CGPoint(x: 240, y: 600))
        draw()
        XCTAssertNil(page.window.selectedText)
        XCTAssertTrue(page.window.editing)
    }

    func testTheSearchTakesTheKeyboardWhenItOpens() throws {
        for selects in [false, true] {
            let page = try search("on key(name) { if name == \"search\" { searching = !searching } else { ui.pass() } }", pass: true)
            if selects {
                _ = try capture {
                    self.draw()
                    guard let text = page.content.elementFrame("total") else { return }
                    for kind: UInt32 in 1...2 { mouse(kind, Float(text.minX + 2), Float(64 + text.midY), 0, 2, 0) }
                    self.draw()
                }
                XCTAssertEqual(page.window.selectedText, "Six")
            } else {
                try press("tab")
            }
            key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "f"))), 18)
            rest()
            type("a")
            XCTAssertTrue(page.window.editing)
            XCTAssertEqual(value("query"), .string("a"))
        }
    }

    func testTheSearchKeepsTheKeyboardOfItsPage() throws {
        try write("card", "meta presentation = \"modal\"\nstate note = \"\"\nTextField(\"Note\", text: $note).id(\"note\")")
        let page = try search("on show() { emit(\"open\", \"card\") }")
        try toggleSearch()
        click(CGPoint(x: 240, y: 84))
        XCTAssertEqual(value("clicks"), .int(0))
        click(CGPoint(x: 240, y: 160))
        draw()
        XCTAssertEqual(value("clicks"), .int(1))
        type("a")
        XCTAssertEqual(value("query"), .string("a"))
        page.content.send("show")
        rest()
        XCTAssertFalse(page.window.editing)
        try tap("note")
        type("x")
        XCTAssertEqual(value("note"), .string("x"))
        XCTAssertTrue(Desktop.close())
        rest()
        type("n")
        XCTAssertEqual(value("query"), .string("an"))
        try press("tab")
        XCTAssertFalse(page.window.editing)
        XCTAssertEqual(page.content.focused?.style.id, "Anna")
        try press("escape")
        XCTAssertNil(page.content.focused)
        XCTAssertTrue(page.window.editing)
        XCTAssertEqual(value("searching"), .bool(true))
        try tap("navigation.back")
        XCTAssertFalse(page.window.editing)
        rest()
        XCTAssertTrue(Desktop.screen === below)
    }

    func testThePageTakesKeysOfItsSearchFirst() throws {
        let page = try search("""
        meta returnKey = "send"
        state keys = ""
        on send() { keys = keys + "sent " }
        on key(name) { if name == "search" { searching = !searching } else if name == "up" || name == "escape" && query == "ab" { keys = keys + name + " " } else { ui.pass() } }
        """, pass: true)
        func control(_ letter: String) throws {
            key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: letter))), 18)
            rest()
        }
        try control("f")
        XCTAssertTrue(page.window.editing)
        type("abc")
        for name in ["up", "backspace", "enter", "escape"] { try press(name) }
        XCTAssertEqual([value("query"), value("keys")], [.string("ab"), .string("up sent escape ")])
        try control("f")
        XCTAssertFalse(page.window.editing)
        XCTAssertEqual(value("query"), .string(""))
    }

    func testAPageThatCannotPassKeysLeavesTheEditingKeysToItsSearch() throws {
        _ = try search("state keys = \"\"\non key(name) { keys = keys + name }")
        try toggleSearch()
        type("ab")
        for name in ["backspace", "left", "down", "escape"] { try press(name) }
        XCTAssertEqual([value("keys"), value("searching")], [.string("down"), .bool(false)])
        XCTAssertEqual(log, .list([.string("ab"), .string("a"), .string("")]))
    }

    func testAPageThatOpensInItsSearchShowsItAtOnce() throws {
        try write("alone", "title \"Name\"\nmeta search = \"searching\"\nstate searching = true\nstate query = \"\"\non search(text) { query = text }\nSpacer()")
        try start("alone")
        let page = try XCTUnwrap(Desktop.layers[0].page)
        XCTAssertTrue(page.window.editing)
        XCTAssertEqual(page.window.painter.poses, [:])
        type("q")
        XCTAssertEqual(value("query"), .string("q"))
        try press("escape")
        XCTAssertEqual(value("searching"), .bool(false))
    }
}
