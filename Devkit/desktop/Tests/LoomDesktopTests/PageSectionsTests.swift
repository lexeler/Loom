import CLoomHost
import LoomCore
@testable import LoomDesktop
import XCTest

final class PageSectionsTests: XCTestCase {
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    private var size = CGSize(width: 480, height: 640)
    private var time = 0.0
    private var notes: [String] = []

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Log.record = { self.notes.append($0) }
        let retitle = Desktop.retitle
        Desktop.retitle = { _ in }
        addTeardownBlock { Desktop.retitle = retitle }
        LoomStandardLibrary.reduceMotionOverride = false
        try write("page", "title \"Chats\"\nRect().frame(width: 60, height: 30).onTap { emit(\"open\", \"tabs\") }.id(\"open\")")
        try write("list", """
        state name = ""
        state clicks = 0
        state calls = []
        on appear() { calls = calls + ["appear"] }
        on reappear() { calls = calls + ["reappear"] }
        on disappear() { calls = calls + ["disappear"] }
        ScrollView {
            List(spacing: 0) { for i in range(0, 60) key i { Rect().frame(height: 40).fillWidth().onTap { clicks = clicks + 1 }.id("row-" + i) } }
        }
        """)
        try write("form", """
        state name = ""
        state text = ""
        VStack(spacing: 0, alignment: .leading) {
            TextField(text: $text).frame(width: 200, height: 30).id("field")
            Rect().frame(width: 60, height: 30).onTap { emit("open", "next") }.id("next")
            Rect().frame(width: 60, height: 30).onTap { emit("close") }.id("close")
        }
        """)
        try write("next", "title \"Next\"\nRect().fillWidth().fillHeight()")
    }

    override func tearDownWithError() throws {
        Desktop.finishTurn()
        _ = Desktop.liftScroll()
        (Desktop.layers, Desktop.screen, Desktop.back, Log.record) = ([], nil, nil, nil)
        LoomStandardLibrary.reduceMotionOverride = nil
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ source: String) throws {
        try source.write(to: folder.appendingPathComponent(name + ".loom"), atomically: true, encoding: .utf8)
    }

    private static let three = #"[["screen": "list", "name": "a"], ["screen": "list", "name": "b"], ["screen": "form", "name": "c"]]"#

    private func open(titles: String = #"["One", "Two", "Three"]"#, screens: String = three, selected: Int = 0, more: String = "", body: String = "Spacer()") throws -> Page {
        try write("tabs", """
        title "Tabs"
        meta sections = "tabs"
        meta sectionScreens = \(screens)
        state tabs = ["titles": \(titles), "selected": \(selected), "label": "Kinds"]
        state calls = []
        on section(index) { calls = calls + [index] }
        \(more)
        \(body)
        """)
        Desktop.screen = try Desktop.start(with: Screen(Options([folder.appendingPathComponent("page.loom").path])))
        draw()
        try tap("open")
        rest()
        return try XCTUnwrap(Desktop.layers.last?.page)
    }

    private func draw(after seconds: Double = 0) {
        time += seconds
        frame(Float(size.width), Float(size.height), 1, time)
    }

    private func rest() {
        draw(after: 0.5)
        draw(after: 0.5)
        draw()
    }

    private func click(_ p: CGPoint) {
        for kind: UInt32 in 0...2 { mouse(kind, Float(p.x), Float(p.y), 0, 1, 0) }
        draw()
    }

    private func tap(_ id: String) throws { click(try XCTUnwrap(Desktop.holder(of: id)).tapPoint(id)) }

    private func press(_ name: String, _ modifiers: UInt32 = 0) throws {
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name), name)), modifiers)
        rest()
    }

    private func pan(_ dx: Float, _ dy: Float = 0, at p: CGPoint = CGPoint(x: 240, y: 400)) {
        if let clock = Desktop.screen?.clock, clock.uptime() != 0 {
            clock.uptime = { 0 }
            draw()
        }
        scroll(Float(p.x), Float(p.y), dx, dy, true)
        draw(after: 0.01)
    }

    private func lift() {
        _ = Desktop.liftScroll() || Desktop.screen?.lift() == true
        rest()
    }

    private func pick(_ index: Int, in page: Page) throws {
        let control = try XCTUnwrap(page.window.elementFrame("navigation.sections")), count = CGFloat(try XCTUnwrap(page.sections?.titles.count))
        click(CGPoint(x: control.minX + control.width * (CGFloat(index) + 0.5) / count, y: control.midY))
        rest()
    }

    private func sections(_ page: Page) throws -> PageSections { try XCTUnwrap(page.sections) }
    private func calls(_ screen: Screen?) -> [Value] { screen?.runtime.value(of: "calls")?.asList ?? [] }
    private func slot(_ page: Page) -> Int? { page.content.runtime.value(of: "tabs")?.fields?["selected"]?.asInt }
    private func offset(_ screen: Screen?) -> CGFloat? { screen.flatMap { $0.fitList(in: size, inset: PageBar.inset, scale: 1, time: time).list?.scrollOffset.y } }
    private func isDrawn(_ screen: Screen?, on page: Page) -> Bool { page.window.nestedScreens.contains { $0 === screen } }

    func testTheTitlesStandInTheBarInPlaceOfTheTitle() throws {
        let page = try open()
        let control = try XCTUnwrap(page.window.elementFrame("navigation.sections"))
        XCTAssertNil(page.window.elementFrame("navigation.title"))
        XCTAssertEqual(control.midX, 240, accuracy: 1)
        XCTAssertEqual(control.midY, PageBar.height / 2, accuracy: 1)
        XCTAssertEqual(try sections(page).screens.map { $0?.runtime.value(of: "name")?.asString }, ["a", "b", "c"])
        XCTAssertTrue(isDrawn(try sections(page).screens[0], on: page))
        XCTAssertFalse(isDrawn(try sections(page).screens[1], on: page))
        XCTAssertEqual(calls(page.content), [])
        XCTAssertEqual(calls(try sections(page).screens[0]), [.string("appear")])
    }

    func testAClickOpensASectionAndTellsTheDocument() throws {
        let page = try open(), sections = try sections(page)
        try pick(1, in: page)
        XCTAssertEqual(slot(page), 1)
        XCTAssertEqual(calls(page.content), [.int(1)])
        XCTAssertTrue(isDrawn(sections.screens[1], on: page))
        XCTAssertFalse(isDrawn(sections.screens[0], on: page))
        XCTAssertEqual(calls(sections.screens[0]), [.string("appear"), .string("disappear")])
        XCTAssertEqual(calls(sections.screens[1]), [.string("appear")])
        try pick(1, in: page)
        XCTAssertEqual(calls(page.content), [.int(1)])
        click(CGPoint(x: 240, y: 400))
        XCTAssertEqual(sections.screens[1]?.runtime.value(of: "clicks"), .int(1))
        XCTAssertEqual(sections.screens[0]?.runtime.value(of: "clicks"), .int(0))
        try pick(0, in: page)
        XCTAssertEqual(calls(sections.screens[0]).last, .string("reappear"))
    }

    func testEachSectionKeepsItsStateAndScrollPosition() throws {
        let page = try open(), sections = try sections(page)
        click(CGPoint(x: 240, y: 400))
        pan(0, -300)
        lift()
        let first = try XCTUnwrap(offset(sections.screens[0]))
        XCTAssertGreaterThan(first, 100)
        try pick(1, in: page)
        XCTAssertEqual(offset(sections.screens[1]), 0)
        pan(0, -120)
        lift()
        let second = try XCTUnwrap(offset(sections.screens[1]))
        try pick(0, in: page)
        XCTAssertEqual(offset(sections.screens[0]), first)
        XCTAssertEqual(sections.screens[0]?.runtime.value(of: "clicks"), .int(1))
        try pick(1, in: page)
        XCTAssertEqual(offset(sections.screens[1]), second)
    }

    func testTabGoesRoundAndShiftTabTheSameWayAsOnTheMac() throws {
        let page = try open()
        try press("tab")
        XCTAssertEqual(slot(page), 1)
        try press("tab", 1)
        XCTAssertEqual(slot(page), 2)
        try tap("field")
        try press("tab")
        XCTAssertEqual(slot(page), 0)
        XCTAssertEqual(calls(page.content), [.int(1), .int(2), .int(0)])
        try press("tab", 2)
        XCTAssertEqual(slot(page), 0)
    }

    func testASwipeTurnsToTheNextSection() throws {
        let page = try open(), sections = try sections(page)
        for _ in 0..<6 { pan(-50) }
        XCTAssertEqual(slot(page), 0)
        XCTAssertTrue(isDrawn(sections.screens[0], on: page) && isDrawn(sections.screens[1], on: page))
        let place = try XCTUnwrap(page.window.runtime.value(of: "place")?.asDouble)
        XCTAssertTrue((0.3..<1).contains(place), "\(place)")
        lift()
        XCTAssertEqual(slot(page), 1)
        XCTAssertEqual(calls(page.content), [.int(1)])
        XCTAssertFalse(isDrawn(sections.screens[0], on: page))
        XCTAssertTrue(Desktop.layers.count == 2)
    }

    func testAShortOrCancelledSwipeReturns() throws {
        let page = try open(), sections = try sections(page)
        for _ in 0..<3 { pan(-10) }
        draw(after: 0.3)
        lift()
        XCTAssertEqual(slot(page), 0)
        for _ in 0..<6 { pan(-50) }
        page.window.cancelScroll()
        rest()
        XCTAssertEqual(slot(page), 0)
        XCTAssertEqual(page.window.runtime.value(of: "place")?.asDouble, 0)
        XCTAssertEqual(calls(page.content), [])
        XCTAssertFalse(isDrawn(sections.screens[1], on: page))
        XCTAssertEqual(calls(sections.screens[1]), [])
    }

    func testOnlyTheFirstSectionSwipesBack() throws {
        let page = try open(selected: 1)
        for _ in 0..<6 { pan(50) }
        lift()
        XCTAssertEqual(slot(page), 0)
        XCTAssertEqual(Desktop.layers.count, 2)
        for _ in 0..<6 { pan(60) }
        lift()
        XCTAssertEqual(Desktop.layers.count, 1)
    }

    func testPagingTurnedOffLeavesTheClickAndTab() throws {
        let page = try open(selected: 1, more: "meta sectionsPaging = \"paging\"\nstate paging = false")
        for dx: Float in [-60, 60] {
            for _ in 0..<6 { pan(dx) }
            lift()
            XCTAssertEqual(slot(page), 1)
        }
        XCTAssertEqual(Desktop.layers.count, 2)
        try press("tab")
        XCTAssertEqual(slot(page), 2)
        try pick(0, in: page)
        XCTAssertEqual(slot(page), 0)
        page.content.runtime.set("paging", .bool(true))
        for _ in 0..<6 { pan(-60) }
        lift()
        XCTAssertEqual(slot(page), 1)
    }

    func testTheDocumentSwitchesTheSectionItself() throws {
        let page = try open(more: "on go(index) { tabs.selected = index }"), sections = try sections(page)
        page.content.send("go", [.int(2)])
        rest()
        XCTAssertTrue(isDrawn(sections.screens[2], on: page))
        XCTAssertEqual(calls(page.content), [])
        page.content.send("go", [.int(99)])
        rest()
        XCTAssertEqual(sections.selected, 2)
    }

    func testOneTitleAndNoTitles() throws {
        let page = try open(titles: #"["Only"]"#, screens: #"[["screen": "list"]]"#)
        XCTAssertNotNil(page.window.elementFrame("navigation.sections"))
        try press("tab")
        XCTAssertEqual(calls(page.content), [])
        for _ in 0..<6 { pan(60) }
        lift()
        XCTAssertEqual(Desktop.layers.count, 1)
        let late = try open(titles: "[]", more: "on load() { tabs.titles = [\"One\", \"Two\", \"Three\"] }")
        XCTAssertNil(late.window.elementFrame("navigation.sections"))
        XCTAssertEqual(calls(try sections(late).screens[0]), [])
        late.content.send("load")
        rest()
        XCTAssertNotNil(late.window.elementFrame("navigation.sections"))
        XCTAssertEqual(calls(try sections(late).screens[0]), [.string("appear")])
    }

    func testADocumentWithoutATitleIsNotReached() throws {
        let page = try open(titles: #"["One", "Two"]"#)
        try press("tab")
        try press("tab")
        XCTAssertEqual(slot(page), 0)
        XCTAssertEqual(calls(page.content), [.int(1), .int(0)])
        try press("tab")
        for _ in 0..<6 { pan(-50) }
        lift()
        XCTAssertEqual(slot(page), 1)
        XCTAssertEqual(calls(page.content), [.int(1), .int(0), .int(1)])
        XCTAssertEqual(calls(try sections(page).screens[2]), [])
    }

    func testManyTitlesScrollBetweenTheButtons() throws {
        let names = (0..<30).map { "\"Section \($0)\"" }.joined(separator: ", "), screens = (0..<30).map { "[\"screen\": \"list\", \"name\": \"\($0)\"]" }.joined(separator: ", ")
        let page = try open(titles: "[\(names)]", screens: "[\(screens)]", more: "meta done = \"Done\"\non done() { calls = calls + [\"done\"] }\non go(index) { tabs.selected = index }")
        let control = try XCTUnwrap(page.window.elementFrame("navigation.sections")), back = try XCTUnwrap(page.window.elementFrame("navigation.back"))
        let done = try XCTUnwrap(page.window.elementFrame("navigation.action.done"))
        XCTAssertGreaterThanOrEqual(control.minX, back.maxX)
        XCTAssertLessThanOrEqual(control.maxX, done.minX)
        page.content.send("go", [.int(29)])
        rest()
        XCTAssertTrue(isDrawn(try sections(page).screens[29], on: page))
        try press("tab")
        XCTAssertEqual(slot(page), 0)
        try tap("navigation.action.done")
        try press("enter")
        XCTAssertEqual(calls(page.content), [.int(0), .string("done"), .string("done")])
        try tap("navigation.back")
        rest()
        XCTAssertEqual(Desktop.layers.count, 1)
    }

    func testAMissingDocumentLeavesItsSectionEmpty() throws {
        let page = try open(screens: #"[["screen": "list"], ["screen": "nothing"], ["screen": "form"]]"#), sections = try sections(page)
        XCTAssertEqual(notes.filter { $0.contains("nothing") }.count, 1, "\(notes)")
        try press("tab")
        XCTAssertEqual(slot(page), 1)
        XCTAssertNil(sections.screen)
        try press("tab")
        XCTAssertTrue(isDrawn(sections.screens[2], on: page))
    }

    func testASectionOpensAndClosesPages() throws {
        let page = try open(selected: 2)
        try tap("next")
        rest()
        XCTAssertEqual(Desktop.layers.count, 3)
        try press("escape")
        XCTAssertEqual(Desktop.layers.count, 2)
        XCTAssertTrue(isDrawn(try sections(page).screens[2], on: page))
        try tap("close")
        rest()
        XCTAssertEqual(Desktop.layers.count, 1)
    }

    func testALeavingPageTellsItsSection() throws {
        let page = try open(), first = try sections(page).screens[0]
        try tap("navigation.back")
        rest()
        XCTAssertEqual(calls(first), [.string("appear"), .string("disappear")])
    }

    func testTheBodyShowsBelowTheSections() throws {
        let page = try open(more: "meta sectionsBottom = \"bottom\"\nstate bottom = 0", body: "VStack { Spacer(); Rect().frame(height: 50).fillWidth().onTap { calls = calls + [\"bar\"] }.id(\"panel\") }.fillWidth().fillHeight()")
        click(CGPoint(x: 240, y: 620))
        XCTAssertEqual(calls(page.content), [])
        page.content.runtime.set("bottom", .int(50))
        rest()
        click(CGPoint(x: 240, y: 620))
        XCTAssertEqual(calls(page.content), [.string("bar")])
    }

    func testRightToLeftSectionsComeFromTheOtherSide() throws {
        try "{\"direction\": \"rtl\"}".write(to: folder.appendingPathComponent("tabs.mock.json"), atomically: true, encoding: .utf8)
        let page = try open()
        XCTAssertTrue(page.window.rightToLeft)
        for _ in 0..<6 { pan(50) }
        lift()
        XCTAssertEqual(slot(page), 1)
        for _ in 0..<6 { pan(-50) }
        lift()
        XCTAssertEqual(slot(page), 0)
        XCTAssertEqual(Desktop.layers.count, 2)
    }

    func testAScreenReaderFindsTheTitlesAndOnlyTheSelectedSection() throws {
        try write("words", "state name = \"\"\nText(\"Words of \" + name)")
        let page = try open(screens: #"[["screen": "words", "name": "a"], ["screen": "words", "name": "b"]]"#, body: "Text(\"Covered body\")")
        func labels() -> [String] { page.window.accessNodes().map(\.label) }
        XCTAssertEqual(Set(["One", "Two", "Three", "Words of a"]).subtracting(labels()), [])
        XCTAssertFalse(labels().contains("Words of b") || labels().contains("Covered body"), "\(labels())")
        try press("tab")
        XCTAssertTrue(labels().contains("Words of b"))
        XCTAssertFalse(labels().contains("Words of a"))
    }

    func testAPageSetsItsTitlesWhenItAppears() throws {
        try write("tabs", """
        title "Statistics"
        meta sections = "tabs"
        meta sectionScreens = visible()
        state extra = true
        state calls = []
        state tabs = ["titles": ["One"], "selected": 0, "label": "Kinds"]
        func visible() = filter([
            ["screen": "list", "title": "One", "name": "a", "shown": true],
            ["screen": "list", "title": "Two", "name": "b", "shown": extra],
            ["screen": "list", "title": "Three", "name": "c", "shown": !extra]
        ], section => section.shown)
        on appear() { tabs.titles = map(visible(), "title"); calls = calls + ["appear"] }
        on disappear() { calls = calls + ["disappear"] }
        Spacer()
        """)
        Desktop.screen = try Desktop.start(with: Screen(Options([folder.appendingPathComponent("page.loom").path])))
        draw()
        try tap("open")
        rest()
        let page = try XCTUnwrap(Desktop.layers.last?.page)
        XCTAssertEqual(try sections(page).titles, ["One", "Two"])
        XCTAssertEqual(try sections(page).screens.count, 2)
        XCTAssertEqual(calls(page.content), [.string("appear")])
        try pick(1, in: page)
        XCTAssertTrue(isDrawn(try sections(page).screens[1], on: page))
        try tap("navigation.back")
        rest()
        XCTAssertEqual(calls(page.content), [.string("appear"), .string("disappear")])
    }

    func testAFrameLaysOutNoHiddenSection() throws {
        let page = try open(), sections = try sections(page)
        for screen in sections.screens { screen?.runtime.set("name", .string("changed")) }
        rest()
        XCTAssertEqual(sections.screens.map { $0?.runtime.hasPendingChanges }, [false, true, true])
        pan(-50)
        pan(-50)
        draw()
        XCTAssertEqual(sections.screens.map { $0?.runtime.hasPendingChanges }, [false, false, true])
        lift()
        for screen in sections.screens { screen?.runtime.set("name", .string("again")) }
        rest()
        XCTAssertEqual(sections.screens.map { $0?.runtime.hasPendingChanges }, [true, false, true])
    }

    func testAFieldLosesTheKeyboardWithItsSection() throws {
        let page = try open(selected: 2), form = try XCTUnwrap(try sections(page).screens[2])
        try tap("field")
        XCTAssertTrue(form.editing && form.hasKeyboard())
        try press("tab")
        XCTAssertEqual(slot(page), 0)
        XCTAssertFalse(form.editing || form.hasKeyboard())
        XCTAssertTrue(try XCTUnwrap(sections(page).screens[0]).hasKeyboard())
        page.content.runtime.set("tabs", .record(["titles": .list(["One", "Two", "Three"].map(Value.string)), "selected": .int(2)]))
        rest()
        XCTAssertFalse(form.editing)
        try tap("field")
        XCTAssertTrue(form.editing && form.hasKeyboard())
    }

    func testTabStaysWithTextThatIsBeingComposed() throws {
        let page = try open(selected: 2), form = try XCTUnwrap(try sections(page).screens[2])
        try tap("field")
        form.painter.field?.edit.mark(nil, with: "ni", selected: 2..<2)
        XCTAssertTrue(page.window.keepsShortcuts)
        try press("tab")
        XCTAssertEqual(slot(page), 2)
        form.painter.field?.edit.unmark()
        try press("tab")
        XCTAssertEqual(slot(page), 0)
    }

    func testTurningInTheMiddleOfASwipe() throws {
        for turnsByKey in [true, false] {
            let page = try open(more: "on go(index) { tabs.selected = index }"), sections = try sections(page)
            for _ in 0..<5 { pan(-50) }
            if turnsByKey { try press("tab") } else { page.content.send("go", [.int(2)]) }
            rest()
            lift()
            let selected = turnsByKey ? 1 : 2
            XCTAssertEqual(slot(page), selected)
            XCTAssertEqual(calls(page.content), turnsByKey ? [.int(1)] : [])
            XCTAssertEqual(page.window.runtime.value(of: "section")?.asInt, selected)
            XCTAssertEqual(page.window.runtime.value(of: "place")?.asDouble, Double(selected))
            XCTAssertEqual(sections.screens.map { isDrawn($0, on: page) }, [0, 1, 2].map { $0 == selected }, "\(turnsByKey) \(selected)")
        }
    }

    func testADocumentWithoutSectionScreensHasNoBarOfItsOwn() throws {
        try write("page", "title \"Alone\"\nmeta sections = \"tabs\"\nstate tabs = [\"titles\": [\"One\"], \"selected\": 0]\nRect().frame(width: 60, height: 30)")
        Desktop.screen = try Desktop.start(with: Screen(Options([folder.appendingPathComponent("page.loom").path])))
        draw()
        XCTAssertNil(Desktop.layers.last?.page)
    }

    func testSectionsWithoutDocumentsKeepTheTitle() throws {
        let page = try open(screens: "[]")
        XCTAssertNil(page.sections)
        XCTAssertNotNil(page.window.elementFrame("navigation.title"))
    }
}
