@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class KeyboardAloneTests: XCTestCase {
    private enum Stop: Hashable {
        case cells, colors, disabledTap, decoration, link, optedOut

        var reason: String {
            switch self {
            case .cells: return "Tab walks the cells of a CodeField, Ctrl+Tab leaves it, as metrics.md says"
            case .colors: return "A ColorPicker is chosen by a point, no key rule exists in LoomUI either"
            case .disabledTap: return "A disabled view with onTap only explains why it is off"
            case .decoration: return "accessibility(role: \"none\") marks it as decoration, its action has another way"
            case .link: return "Links inside a text have no key rule in LoomUI either"
            case .optedOut: return "focusable(false) in the document"
            }
        }
    }

    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    private var size = CGSize(width: 480, height: 640)
    private var time = 0.0
    private var notes: [String] = []

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Log.record = { self.notes.append($0) }
    }

    override func tearDownWithError() throws {
        (Desktop.layers, Desktop.screen, Desktop.back, Log.record) = ([], nil, nil, nil)
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ source: String) throws { try source.write(to: folder.appendingPathComponent(name + ".loom"), atomically: true, encoding: .utf8) }

    private func start(_ path: String? = nil) throws {
        Desktop.screen = try Desktop.start(with: Screen(Options([path ?? folder.appendingPathComponent("page.loom").path])))
        draw()
    }

    private func draw(after seconds: Double = 0) {
        time += seconds
        frame(Float(size.width), Float(size.height), 1, time)
    }

    private func press(_ keys: String..., isRepeat: Bool = false) throws {
        for name in keys {
            let parts = name.split(separator: "+").map(String.init), code = try XCTUnwrap(Screen.keys.firstIndex(of: parts[parts.count - 1]), name)
            key(0, UInt32(code), (parts.count > 1 ? (parts[0] == "ctrl" ? 2 : 1) : 0) | (isRepeat ? 32 : 0))
            draw(after: 1)
        }
    }

    private func tap(_ id: String) throws {
        let p = try XCTUnwrap(XCTUnwrap(Desktop.holder(of: id)).tapPoint(id))
        for kind: UInt32 in 0...2 { mouse(kind, Float(p.x), Float(p.y), 0, 1, 0) }
        draw(after: 1)
    }

    private func pan(_ dx: Float) {
        if let clock = Desktop.screen?.clock, clock.uptime() != 0 {
            clock.uptime = { 0 }
            draw()
        }
        scroll(240, 400, dx, 0, true)
        draw(after: 0.01)
    }

    private var focus: String? { Desktop.reader?.focusHolder?.element.style.id }
    private func value(_ slot: String) -> Value? { Desktop.reader?.runtime.value(of: slot) }

    private func openers(_ extra: String = "") throws {
        try write("page", """
        state top = 0
        state shown = true
        state name = "Annabel"
        state time = ["hours": 9, "minutes": 30]
        \(extra)
        VStack(spacing: 0) {
            Button("First") { }.id("first")
            if shown { Button("Modal") { emit("open", "modal") }.margin(top: top).id("modal") }
            Button("Page") { emit("open", "second") }.id("page")
            Button("Hides") { shown = false; emit("open", "modal") }.id("hides")
            Button("Moves") { top = 60; emit("open", "modal") }.id("moves")
            TextField("Name", text: $name).onTap { emit("open", "modal") }.id("name").frame(width: 200, height: 30)
            TimePicker(time: time).onChange { time = newValue; emit("open", "modal") }.id("time").frame(width: 120, height: 30)
        }
        """)
        try write("modal", "meta presentation = \"modal\"\nmeta returnKey = \"done\"\non done() { emit(\"close\") }\nVStack(spacing: 0) { Button(\"One\") { }.id(\"one\"); Button(\"Next\") { emit(\"open\", \"upper\") }.id(\"next\") }")
        try write("upper", "meta presentation = \"modal\"\nButton(\"Up\") { }.id(\"up\")")
        try write("second", "VStack(spacing: 0) { Button(\"Two\") { }.id(\"two\"); Rect().fillWidth().fillHeight() }")
        try start()
    }

    func testTheFocusComesBackWhenACardOrAPageCloses() throws {
        try openers()
        for (steps, opener) in [(2, "modal"), (3, "page")] {
            try press("escape")
            for _ in 0..<steps { try press("tab") }
            XCTAssertEqual(focus, opener)
            for _ in 0..<2 {
                try press("enter")
                XCTAssertEqual(Desktop.layers.count, 2, opener)
                XCTAssertNil(focus, opener)
                try press("tab", "escape")
                XCTAssertEqual(Desktop.layers.count, 2, "The first Escape leaves the control inside")
                try press("escape")
                XCTAssertEqual(Desktop.layers.count, 1, opener)
                XCTAssertEqual(focus, opener)
                XCTAssertNotNil(Desktop.reader?.focusRing, opener)
            }
        }
        try press("tab")
        XCTAssertEqual(focus, "hides")
    }

    func testAPageThatIsOneButtonGetsItsFocusBack() throws {
        try write("page", "Button(\"Open\") { emit(\"open\", \"modal\") }.id(\"open\")")
        try write("modal", "meta presentation = \"modal\"\nRect().frame(height: 60)")
        try start()
        try press("tab", "enter")
        XCTAssertEqual(Desktop.layers.count, 2)
        try press("escape")
        XCTAssertEqual(focus, "open")
    }

    func testCardsOverEachOtherGiveTheFocusBackOneByOne() throws {
        try openers()
        try press("tab", "tab", "enter", "tab", "tab", "enter", "tab")
        XCTAssertEqual(focus, "up")
        try press("escape", "escape")
        XCTAssertEqual(focus, "next")
        try press("escape", "escape")
        XCTAssertEqual(focus, "modal")
    }

    func testAnOpenerThatMovedKeepsTheFocusAndOneThatIsGoneLeavesNone() throws {
        try openers()
        try press("tab", "tab", "tab", "tab", "tab")
        XCTAssertEqual(focus, "moves")
        let ring = try XCTUnwrap(Desktop.reader?.focusRing?.frame)
        try press("enter", "escape")
        XCTAssertEqual(focus, "moves")
        XCTAssertGreaterThan(try XCTUnwrap(Desktop.reader?.focusRing?.frame).minY, ring.minY + 20)
        try press("shift+tab", "enter")
        XCTAssertEqual(Desktop.layers.count, 2)
        try press("escape")
        XCTAssertEqual(focus, "hides")
        try press("escape", "tab", "tab")
        XCTAssertEqual(focus, "page")
        try write("page", "state shown = true\nVStack(spacing: 0) { if shown { Button(\"Gone\") { shown = false; emit(\"open\", \"modal\") }.id(\"gone\") }; Button(\"Stays\") { }.id(\"stays\") }")
        Desktop.layers = []
        try start()
        try press("tab", "enter")
        XCTAssertEqual(Desktop.layers.count, 2)
        try press("escape")
        XCTAssertNil(focus)
        try press("tab")
        XCTAssertEqual(focus, "stays")
    }

    func testAnOpenerThatWasDisabledMeanwhileGetsNoFocus() throws {
        try write("page", "state locked = false\nVStack(spacing: 0) { Button(\"Locks\") { locked = true; emit(\"open\", \"modal\") }.disabled(locked).id(\"locks\"); Button(\"Stays\") { }.id(\"stays\") }")
        try write("modal", "meta presentation = \"modal\"\nRect().frame(height: 60)")
        try start()
        try press("tab", "enter")
        XCTAssertEqual(Desktop.layers.count, 2)
        try press("escape")
        XCTAssertEqual(Desktop.layers.count, 1)
        XCTAssertNil(focus)
    }

    func testAFieldComesBackWithItsSelectionAndAPickerWithItsPart() throws {
        try openers()
        try tap("name")
        let field = try XCTUnwrap(Desktop.reader?.painter.field)
        field.edit.select(1..<4)
        try press("enter")
        XCTAssertEqual(Desktop.layers.count, 2)
        XCTAssertNil(Desktop.reader?.painter.field)
        try press("escape")
        XCTAssertEqual(focus, "name")
        XCTAssertEqual(Desktop.reader?.painter.field?.edit.selection, 1..<4)
        try press("tab", "tab")
        XCTAssertEqual(Desktop.reader?.painter.timeEntry?.index, 1)
        Desktop.reader?.type("5")
        draw(after: 1)
        XCTAssertEqual(Desktop.layers.count, 2)
        try press("escape")
        XCTAssertEqual(focus, "time")
        XCTAssertEqual(Desktop.reader?.painter.timeEntry?.index, 1)
    }

    func testACardOpenedWithTheMouseLeavesNoRing() throws {
        try openers()
        for opener in ["modal", "page"] {
            try tap(opener)
            XCTAssertEqual(Desktop.layers.count, 2)
            try press("tab", "escape", "escape")
            XCTAssertEqual(Desktop.layers.count, 1)
            XCTAssertNil(focus, opener)
            XCTAssertNil(Desktop.reader?.focusRing, opener)
        }
        try press("tab", "tab")
        XCTAssertEqual(focus, "modal")
        try tap("page")
        try press("escape")
        XCTAssertNil(focus)
    }

    func testASwipeBackGivesTheFocusBack() throws {
        try openers()
        try press("tab", "tab", "tab", "enter")
        XCTAssertEqual(Desktop.layers.count, 2)
        draw(after: 1)
        draw()
        for dx: Float in [4, 0, 30, 60, 60] { pan(dx) }
        XCTAssertTrue(Desktop.liftScroll() || Desktop.screen?.lift() == true)
        draw(after: 1)
        XCTAssertEqual(Desktop.layers.count, 1)
        XCTAssertEqual(focus, "page")
    }

    func testAHeldReturnKeyOpensACardOnce() throws {
        try openers()
        try press("tab", "tab", "enter")
        XCTAssertEqual(Desktop.layers.count, 2)
        for _ in 0..<4 {
            try press("enter", isRepeat: true)
            XCTAssertEqual(Desktop.layers.count, 1)
        }
        XCTAssertEqual(focus, "modal")
        try press("enter")
        XCTAssertEqual(Desktop.layers.count, 2)
    }

    func testTabLeavesATimePickerAtItsEnds() throws {
        try write("page", """
        state time = ["hours": 9, "minutes": 30]
        VStack(spacing: 0) {
            Button("Before") { }.id("before")
            TimePicker(time: time).id("time").frame(width: 120, height: 30)
            Button("After") { }.id("after")
        }
        """)
        try start()
        func place() -> String { (focus ?? "") + (Desktop.reader?.painter.timeEntry?.index.map(String.init) ?? "") }
        var visited: [String] = []
        for name in ["tab", "tab", "tab", "tab", "tab", "shift+tab", "shift+tab", "shift+tab", "shift+tab"] {
            try press(name)
            visited.append(place())
        }
        XCTAssertEqual(visited, ["before", "time0", "time1", "after", "before", "after", "time1", "time0", "before"])
        try press("tab", "right", "right")
        XCTAssertEqual(place(), "time0", "The arrows still go round")
    }

    func testArrowsChooseASegment() throws {
        try write("page", """
        state tab = 0
        state picks = []
        state busy = false
        VStack(spacing: 0) {
            Segments(titles: ["One", "Two", "Three"], binding: $tab).onChange(of: tab) { picks = picks + [tab] }.busy(busy).id("segments").frame(width: 300, height: 30)
            Button("Busy") { busy = true }.id("busy")
        }
        on key(name) { picks = picks + [name] }
        """)
        try start()
        try press("tab", "left", "right", "right", "right", "left", "up")
        XCTAssertEqual(value("picks"), .list([.int(1), .int(2), .int(1), .string("up")]))
        XCTAssertEqual(focus, "segments")
        try tap("busy")
        try press("tab", "right")
        XCTAssertEqual(value("tab"), .int(1))
    }

    func testArrowsFollowSegmentsFromRightToLeft() throws {
        let document = try LoomCompiler.compile("state tab = 0\nSegments(titles: [\"One\", \"Two\", \"Three\"], binding: $tab).frame(width: 300, height: 30)")
        Desktop.screen = try Desktop.start(with: Screen(document: document, title: "", size: size, state: [:], rightToLeft: true))
        draw()
        try press("tab", "left", "left")
        XCTAssertEqual(value("tab"), .int(2))
        try press("right")
        XCTAssertEqual(value("tab"), .int(1))
    }

    private func sources() throws -> [(name: String, path: String)] {
        let demo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../demo").standardizedFileURL
        let own: [(String, String)] = [
            ("settings", """
            state on = true
            state volume = 40
            state name = "Ann"
            ScrollView { VStack(spacing: 8) {
                HStack { Text("Account"); Text("Ann") }.onTap { }
                HStack { Text("Wi-Fi"); Toggle(isOn: $on) }.onTap { on = !on }
                Slider(value: $volume, min: 0, max: 100).frame(width: 200, height: 20)
                TextField("Name", text: $name).frame(width: 200, height: 30)
                for i in range(40) { HStack { Text("Row \\(i)"); Button("More") { }.frame(width: 60, height: 20) }.onTap { }.frame(height: 40) }
            } }
            """),
            ("controls", """
            state tab = 0
            state pick = 1
            state time = ["hours": 9, "minutes": 30, "seconds": 5]
            state code = ""
            state query = ""
            VStack(spacing: 8) {
                Segments(titles: ["All", "Unread"], binding: $tab).frame(width: 200, height: 30)
                StepSlider(value: pick, steps: ["S", "M", "L"]).onChange { pick = newValue }.frame(width: 200, height: 30)
                TimePicker(time: time).onChange { time = newValue }.frame(width: 160, height: 30)
                CodeField(count: 4, code: $code)
                SearchField("Search", text: $query).frame(width: 200, height: 30)
                TokenField("To", text: $query, tokens: [["id": 1, "title": "Bob"]]).frame(width: 200, height: 30)
                Image("box").checkmark("check").selected(true).onTap { }.frame(width: 20, height: 20)
                Rect().onLongPress { }.frame(width: 20, height: 20)
                ColorPicker(color: "#2481cc").frame(width: 200, height: 60)
            }
            """),
            ("list", "state picked = 0\nList(spacing: 0) { for i in range(200) { HStack { Text(\"Chat \\(i)\") }.onTap { picked = i }.frame(height: 50) } }"),
            ("pager", "state page = 0\nVStack(spacing: 0) { Button(\"Next\") { page = 1 }; Pager(selection: page) { Button(\"One\") { }; Button(\"Two\") { } }.frame(width: 300, height: 100) }"),
            ("charts", """
            VStack(spacing: 8) {
                Chart(type: .line, series: [["id": "a", "name": "Joined", "values": [1, 2, 3]]]).frame(width: 300, height: 120)
                ChartPreview(type: .line, series: [["id": "a", "name": "Joined", "values": [1, 2, 3]]], range: [0.25, 0.75]).frame(width: 300, height: 40)
                ChartLegend(series: [["id": "a", "name": "Joined", "values": [1, 2, 3]]]).frame(width: 300, height: 30)
            }
            """),
            ("texts", """
            VStack(spacing: 8) {
                Text("Read the [rules](https://example.com)").markdown().onLink { }
                Text("Tap me").onTap { }
                Text("Off").onTap { }.disabled(true)
                Text("Skipped").onTap { }.focusable(false)
                Rect().onTap { }.accessibility(role: "none").frame(width: 20, height: 20)
                ZStack { Rect().onTap { }.frame(width: 200, height: 40); Button("Over it") { } }
            }
            """),
        ]
        for (name, source) in own { try write(name, source) }
        let demos = try FileManager.default.contentsOfDirectory(at: demo, includingPropertiesForKeys: nil).filter { $0.pathExtension == "loom" }.sorted { $0.path < $1.path }
        return demos.map { ($0.lastPathComponent, $0.path) } + own.map { ($0.0, folder.appendingPathComponent($0.0 + ".loom").path) }
    }

    private func exception(_ e: Element) -> Stop? {
        if e.style.disabled { return .disabledTap }
        if e.kind == .colorPicker { return .colors }
        for view in sequence(first: e, next: \.parent) {
            if view.style.skipsTab { return .optedOut }
            if view.style.accessibilityRole == "none" { return .decoration }
        }
        return nil
    }

    func testTabReachesEveryControlThatAClickReaches() throws {
        var used: Set<Stop> = [], controls = 0
        let sources = try sources()
        XCTAssertGreaterThanOrEqual(sources.count, 15)
        for (name, path) in sources {
            Desktop.layers = []
            try start(path)
            let screen = try XCTUnwrap(Desktop.reader, name)
            var visited: [ObjectIdentifier] = [], first: ObjectIdentifier?
            for _ in 0..<2_000 {
                let inCells = screen.painter.field?.element?.kind == .codeField
                if inCells { used.insert(.cells) }
                try press(inCells ? "ctrl+tab" : "tab")
                guard let e = screen.focusHolder?.element else { break }
                let id = ObjectIdentifier(e)
                if id == first { break }
                first = first ?? id
                if visited.last != id { visited.append(id) }
            }
            XCTAssertEqual(Set(visited).count, visited.count, "\(name): Tab visits a control twice")
            var clickable: [Element] = []
            screen.runtime.root.forEachDescendant { e in
                let insideButton = sequence(first: e, next: \.parent).dropFirst().contains { $0.kind == .button && !$0.style.disabled }
                if Screen.interactive(e), !insideButton, LoomFocusTraversal.isVisible(e, in: screen.runtime, forTab: false) { clickable.append(e) }
                if e.kind == .text, e.style.onTap == nil, !e.style.markdown.isEmpty, !e.textRuns.rich.links.isEmpty { used.insert(.link) }
            }
            for e in clickable where !visited.contains(ObjectIdentifier(e)) {
                guard let reason = exception(e) else {
                    XCTFail("\(name): a click reaches \(e.kind) \"\(e.style.id)\" \(e.style.text) in \(e.frame), Tab doesn't")
                    continue
                }
                used.insert(reason)
            }
            controls += visited.count
        }
        XCTAssertGreaterThan(controls, 150)
        XCTAssertEqual(used, [.cells, .colors, .disabledTap, .decoration, .link, .optedOut], used.map(\.reason).joined(separator: "\n"))
    }
}
