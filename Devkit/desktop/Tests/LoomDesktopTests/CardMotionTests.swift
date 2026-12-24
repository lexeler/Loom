@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class CardMotionTests: XCTestCase {
    private final class Panel: HostPanel {
        let opener: Screen? = nil
        let staysInBackground = true
        var painted: () -> Void = {}
        func move(_ p: CGPoint) {}
        func press(_ p: CGPoint) -> Bool { true }
        func release(_ p: CGPoint) {}
        func scroll(_ p: CGPoint, dy: Double) {}
        func type(_ text: String) {}
        func press(_ press: LoomMenuKeyPress) {}
        func fit(in size: CGSize) {}
        func finish(_ value: Value?) {}
        func paint(with painter: Painter, over root: Element, on canvas: Canvas) { painted() }
        func accessNodes(for screen: Screen) -> [Access.Node] { [] }
    }

    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    private let size = CGSize(width: 400, height: 400)
    private var time = 0.0

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        LoomStandardLibrary.reduceMotionOverride = false
    }

    override func tearDownWithError() throws {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.draw) = ([], nil, nil, nil)
        (LoomStandardLibrary.reduceMotionOverride, PressFades.areInstant) = (nil, false)
        try FileManager.default.removeItem(at: folder)
    }

    private func path(_ name: String) -> String { folder.appendingPathComponent(name + ".loom").path }

    private func write(_ name: String, _ source: String) throws { try source.write(toFile: path(name), atomically: true, encoding: .utf8) }

    private func draw(after seconds: Double = 0) {
        time += seconds
        frame(Float(size.width), Float(size.height), 1, time)
    }

    private func click(_ x: Float, _ y: Float) {
        for kind: UInt32 in 0...2 { mouse(kind, x, y, 0, 1, 0) }
    }

    private func start(_ kind: String, _ content: String = "Rect().fillWidth().fillHeight().onTap { taps = taps + 1 }") throws {
        try write("page", """
        state taps = 0
        state keys = 0
        on key(name) { keys = keys + 1 }
        on next() { emit("open", "next") }
        VStack(spacing: 0, alignment: .leading) {
            Rect().fill("#ff0000").frame(width: 60, height: 30).onTap { emit("open", "card") }
            Rect().fillWidth().fillHeight().onTap { taps = taps + 1 }
        }
        """)
        try write("card", """
        meta presentation = "\(kind)"
        meta width = 280
        meta height = 120
        state taps = 0
        state keys = 0
        on key(name) { keys = keys + 1 }
        \(content)
        """)
        Desktop.screen = try Desktop.start(with: Screen(Options([path("page")])))
        draw()
    }

    private func open(_ kind: String, _ content: String = "Rect().fillWidth().fillHeight().onTap { taps = taps + 1 }") throws -> Card {
        try start(kind, content)
        click(30, 15)
        draw()
        return try XCTUnwrap(Desktop.card)
    }

    private var page: Screen? { Desktop.layers.first?.document }

    private func count(_ name: String, _ screen: Screen?) -> Value? { screen?.runtime.value(of: name) }

    private func pose(_ name: String, _ card: Card) -> CardMotion.Pose { card.window.painter.poses[name] ?? CardMotion.Pose() }

    private func dimming(_ cards: [Card]) -> Double {
        1 - cards.reduce(1) { light, card in
            let dims = card.window.runtime.value(of: "card")?.fields?["dims"] == .bool(true)
            return light * (1 - (dims ? 0.6 * pose("dim", card).opacity * pose("whole", card).opacity : 0))
        }
    }

    private func check(_ card: Card, y: Double, opacity: Double, _ message: String, line: UInt = #line) {
        let whole = pose("whole", card), body = pose("card", card)
        XCTAssertEqual(whole.y + body.y, y, accuracy: 0.5, message, line: line)
        XCTAssertEqual(whole.opacity * body.opacity, opacity, accuracy: 0.004, message, line: line)
    }

    func testAModalRisesAndAppearsAsInLoomUI() throws {
        let card = try open("modal"), rest = card.frame
        for (after, y, opacity, dim) in [(0.0, 100.0, 0.0, 0.0), (0.05, 33.5, 0.29, 0.49), (0.05, 5.8, 0.753, 0.843), (0.05, 0.8, 0.976, 1), (0.1, 0, 1, 1)] {
            draw(after: after)
            check(card, y: y, opacity: opacity, "\(time)")
            XCTAssertEqual(pose("whole", card).opacity, dim, accuracy: 0.004, "\(time)")
            XCTAssertEqual(card.frame, rest)
        }
    }

    func testAPopoverOnlyAppears() throws {
        let card = try open("popover")
        for (after, opacity) in [(0.0, 0.0), (0.05, 0.49), (0.05, 0.843), (0.05, 1), (0.1, 1)] {
            draw(after: after)
            check(card, y: 0, opacity: opacity, "\(time)")
        }
    }

    func testBothFadeWhereTheyAre() throws {
        for kind in ["modal", "popover"] {
            let card = try open(kind)
            draw(after: 1)
            Desktop.close()
            for (after, opacity) in [(0.0, 1.0), (0.05, 0.69), (0.05, 0.427), (0.05, 0.212)] {
                draw(after: after)
                XCTAssertTrue(page?.departures.first === card, kind)
                check(card, y: 0, opacity: opacity, "\(kind) \(time)")
            }
            draw(after: 0.11)
            XCTAssertEqual(page?.departures.count, 0, kind)
        }
    }

    func testTheDocumentIsReleasedAfterTheFade() throws {
        weak var document: Screen?
        document = try open("modal").content
        draw(after: 1)
        Desktop.close()
        draw()
        XCTAssertNotNil(document)
        draw(after: 0.3)
        XCTAssertNil(document)
    }

    func testReducedMotionLeavesOnlyTheFades() throws {
        LoomStandardLibrary.reduceMotionOverride = true
        for kind in ["modal", "popover"] {
            let card = try open(kind)
            for (after, opacity) in [(0.0, 0.0), (0.05, 0.49), (0.05, 0.843), (0.05, 1)] {
                draw(after: after)
                check(card, y: 0, opacity: opacity, "\(kind) \(time)")
            }
            Desktop.close()
            draw()
            draw(after: 0.05)
            check(card, y: 0, opacity: 0.69, kind)
        }
    }

    func testFramesAreAskedForOnlyDuringTheMotion() throws {
        for (kind, duration) in [("modal", 0.25), ("popover", 0.15)] {
            let card = try open(kind)
            XCTAssertEqual(card.window.painter.wake, 1.0 / 60)
            draw(after: duration - 0.01)
            XCTAssertEqual(card.window.painter.wake, 1.0 / 60)
            draw(after: 0.02)
            XCTAssertNil(card.window.painter.wake)
            XCTAssertEqual(card.window.painter.poses, [:])
            Desktop.close()
            draw()
            draw(after: 0.24)
            XCTAssertEqual(card.window.painter.wake, 1.0 / 60)
            draw(after: 0.02)
            XCTAssertEqual(page?.departures.count, 0)
            XCTAssertNil(page?.painter.wake)
        }
    }

    func testAnOpeningCardTakesClicksAndKeysAtItsFinalPlace() throws {
        let content = "VStack(spacing: 0) { Rect().fillWidth().frame(height: 20).onTap { taps = taps + 1 }.id(\"top\")\nSpacer() }.fillWidth().fillHeight()"
        for kind in ["modal", "popover"] {
            let card = try open(kind, content)
            for after in [0, 0.02, 0.5] {
                draw(after: after)
                click(Float(card.frame.midX), Float(card.frame.minY + 10))
                if kind == "modal" { key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "down"))), 0) }
            }
            XCTAssertEqual([count("taps", card.content), count("taps", page)], [.int(3), .int(0)], kind)
            XCTAssertEqual(count("keys", card.content), .int(kind == "modal" ? 3 : 0))
        }
    }

    func testAClosingCardTakesNeitherClicksNorKeysAndItsDocumentStops() throws {
        for kind in ["modal", "popover"] {
            let card = try open(kind, "Rect().fillWidth().fillHeight().onTap { taps = taps + 1 }.onAppear { every(0.05) { keys = keys + 10 } }")
            draw(after: 1)
            let keys = count("keys", card.content)
            Desktop.close()
            for after in [0, 0.05, 0.1] {
                draw(after: after)
                XCTAssertEqual(page?.departures.count, 1)
                click(Float(card.frame.midX), Float(card.frame.midY))
                key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "down"))), 0)
            }
            XCTAssertEqual([count("taps", card.content), count("keys", card.content)], [.int(0), keys], kind)
            XCTAssertEqual([count("taps", page), count("keys", page)], [.int(3), .int(3)], kind)
        }
    }

    func testACardClosedWhileItOpensGoesOnFromWhatIsShown() throws {
        let card = try open("modal")
        draw(after: 0.05)
        Desktop.close()
        draw()
        check(card, y: 33.5, opacity: 0.29, "closed")
        draw(after: 0.05)
        XCTAssertEqual(pose("whole", card).opacity, 0.49 * 0.69, accuracy: 0.004)
        XCTAssertEqual(pose("card", card).y, 5.8, accuracy: 0.5)
    }

    func testADocumentOpenedAgainLiesAboveItsFadingCard() throws {
        for (kind, rise) in [("popover", 0.0), ("modal", 100.0)] {
            let old = try open(kind)
            draw(after: 1)
            Desktop.close()
            draw(after: 0.05)
            click(30, 15)
            draw(after: 0.05)
            let new = try XCTUnwrap(Desktop.card)
            XCTAssertFalse(new === old)
            XCTAssertEqual(page?.departures.map { $0 === old }, [true])
            XCTAssertEqual(new.window.departures.count, 0)
            check(new, y: rise, opacity: 0, kind)
            XCTAssertLessThan(pose("whole", old).opacity, 1)
            XCTAssertNil(old.window.nested["below"])
            XCTAssertEqual([old, new].map { count("covers", $0.window) }, [.bool(false), .bool(true)], kind)
            click(Float(new.frame.midX), Float(new.frame.midY))
            draw(after: 1)
            XCTAssertEqual([old, new].map { count("taps", $0.content) }, [.int(0), .int(1)], kind)
            XCTAssertEqual(page?.departures.count, 0)
            XCTAssertTrue(Desktop.card === new)
            XCTAssertTrue(new.window.nested["below"] === page)
        }
    }

    func testAPopoverReplacedByAnotherLeavesAtOnce() throws {
        for (kind, departures) in [("popover", 0), ("modal", 1)] {
            try write("next", "meta presentation = \"\(kind)\"\nRect().frame(width: 60, height: 60)")
            let old = try open("popover")
            draw(after: 1)
            XCTAssertEqual(page?.send("next"), true)
            draw()
            XCTAssertEqual(Desktop.card?.content.meta("presentation")?.asString, kind)
            XCTAssertFalse(Desktop.card === old)
            XCTAssertEqual(page?.departures.count, departures, kind)
        }
    }

    func testTwoModalsTogetherDimLikeOne() throws {
        let lower = try open("modal", "Rect().fillWidth().fillHeight().onTap { emit(\"open\", \"card\") }")
        draw(after: 1)
        click(200, 200)
        draw()
        let upper = try XCTUnwrap(Desktop.card)
        XCTAssertFalse(upper === lower)
        for after in [0, 0.03, 0.05, 0.05, 0.05] {
            draw(after: after)
            XCTAssertEqual(dimming([lower, upper]), 0.6, accuracy: 1e-6)
        }
        XCTAssertEqual(lower.window.runtime.value(of: "card")?.fields?["dims"], .bool(false))
        draw(after: 1)
        Desktop.close()
        for after in [0, 0.05, 0.1, 0.05] {
            draw(after: after)
            XCTAssertTrue(lower.window.departures.first === upper)
            XCTAssertEqual(dimming([lower, upper]), 0.6, accuracy: 1e-6)
        }
        draw(after: 0.1)
        XCTAssertEqual(lower.window.departures.count, 0)
        XCTAssertEqual(lower.window.painter.poses, [:])
    }

    func testAModalTakesTheClosingCardsAboveItAlong() throws {
        let lower = try open("modal", "Rect().fillWidth().fillHeight().onTap { emit(\"open\", \"card\") }")
        draw(after: 1)
        click(200, 200)
        draw()
        draw(after: 1)
        let upper = try XCTUnwrap(Desktop.card)
        Desktop.close()
        draw()
        draw(after: 0.05)
        Desktop.close()
        draw()
        XCTAssertEqual(page?.departures.map(ObjectIdentifier.init), [lower, upper].map(ObjectIdentifier.init))
        XCTAssertEqual(lower.window.departures.count, 0)
        XCTAssertEqual(dimming([lower, upper]), 0.6, accuracy: 1e-6)
        draw(after: 0.05)
        XCTAssertLessThan(dimming([lower, upper]), 0.6)
    }

    func testAScreenOverThePageEndsTheMotionBelow() throws {
        try write("full", "Rect().fillWidth().fillHeight()")
        let card = try open("popover", "Rect().fillWidth().fillHeight().onTap { emit(\"open\", \"full\") }")
        draw(after: 1)
        click(Float(card.frame.midX), Float(card.frame.midY))
        draw()
        XCTAssertNil(Desktop.card)
        XCTAssertEqual(page?.departures.count, 0)
    }

    func testAClosingCardKeepsItsProtection() throws {
        _ = try open("popover", "Rect().fillWidth().fillHeight().preventsCapture()")
        draw(after: 1)
        XCTAssertEqual(page?.showsGuarded, false)
        Desktop.close()
        draw()
        XCTAssertEqual(page?.showsGuarded, true)
        draw(after: 0.3)
        XCTAssertEqual(page?.showsGuarded, false)
    }

    private func picture(_ steps: [String], cards: Int, hidden: Bool = false, prepare: @escaping (Screen) -> Void = { _ in }) throws -> Data {
        let file = folder.appendingPathComponent("picture.png"), ahead = Desktop.ahead
        var shown = 0
        Desktop.draw = { _ in
            PressFades.areInstant = false
            for layer in Desktop.layers { prepare(layer.document) }
            Desktop.arrange(in: self.size, scale: 1, time: Desktop.ahead)
            shown = Desktop.screen?.departures.count ?? 0
            if hidden { Desktop.screen?.departures = [] }
            Desktop.screen?.frame(self.size, scale: 1, time: Desktop.ahead)
        }
        defer { (Desktop.draw, Desktop.ahead) = (nil, ahead) }
        let options = try Options([path("page"), "--size", "400x400"] + steps + ["--shot", file.path])
        XCTAssertTrue(try Desktop.run(Desktop.start(with: Screen(options)), options))
        XCTAssertEqual(shown, cards, steps.joined(separator: " "))
        return try Data(contentsOf: file)
    }

    func testAClosingCardPaintsOnlyItself() throws {
        func closing(_ content: String, after seconds: String, cards: Int) throws -> Data {
            try start("popover", "meta background = \"clear\"\n" + content)
            return try picture(["--click", "30,15", "--wait", "1", "--click", "390,390", "--wait", seconds], cards: cards)
        }
        let empty = try closing("Spacer()", after: "1", cards: 0), card = "Rect().fill(\"#00ff00\").fillWidth().fillHeight()"
        XCTAssertEqual(try closing("Spacer()", after: "0.05", cards: 1), empty)
        XCTAssertNotEqual(try closing(card, after: "0.05", cards: 1), empty)
        XCTAssertEqual(try closing(card, after: "1", cards: 0), empty)
    }

    func testAnEditMenuLiesAboveAClosingPopover() throws {
        LoomStandardLibrary.reduceMotionOverride = true
        let form = """
        state text = ""
        ZStack(alignment: .topLeading) {
            TextField("Text", text: $text).fillWidth().fillHeight()
            Rect().frame(width: 20, height: 20).onTap { emit("open", "small") }.id("open").offset(x: 100, y: 20)
        }.fillWidth().fillHeight()
        """
        try write("small", "meta presentation = \"popover\"\nmeta width = 40\nmeta height = 40\nmeta background = \"#00ff00\"\nSpacer()")
        for (height, menu) in [(nil, "70,10"), (120, "90,150"), (360, "90,75")] as [(Int?, String)] {
            try write("form", "meta presentation = \"modal\"\nmeta width = 360\nmeta height = \(height ?? 0)\nmeta header = false\n" + form)
            try write("page", height == nil ? form : "Rect().fillWidth().fillHeight().onTap { emit(\"open\", \"form\") }.id(\"page\")")
            let steps = (height == nil ? [] : ["--tap", "page", "--wait", "1"]) + ["--tap", "open", "--wait", "1", "--menu", menu, "--wait", "0.05"]
            XCTAssertEqual(try picture(steps, cards: 1), try picture(steps, cards: 0, hidden: true), menu)
        }
    }

    func testFloatingPinsStayAtTheirRowsBehindACardAndInIt() throws {
        let list = "ScrollView { List(spacing: 0) { for row in range(40) key row { Rect().fill(row % 2 == 0 ? \"#dddddd\" : \"#ffffff\").frame(height: 50).fillWidth() }.rowHeight(50) } }.fillWidth().fillHeight()"
        let hosts = "Media(\"list\").fillWidth().fillHeight(); Media(\"pins\").fillWidth().fillHeight()", pin = "Rect().fill(\"#c00000\").frame(height: 20).fillWidth()"
        func pins(_ places: String...) -> String { "ZStack(alignment: .topLeading) { \(places.map { pin + $0 }.joined(separator: "; ")) }.fillWidth().fillHeight()" }
        let floating = pins(".rowPin(from: 0, to: 9, line: 8)", ".rowPin(from: 10, to: 19, line: 8)"), still = pins(".offset(y: 8)", ".offset(y: 70)")
        func shot(_ steps: [String], cards: Int, _ pins: String) throws -> Data {
            var lists: [Screen] = []
            func open(_ source: String) throws -> Screen { try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:]) }
            return try picture(steps, cards: cards) { document in
                if document.embedded == nil, let rows = try? open(list), let over = try? open(pins) {
                    lists.append(rows)
                    document.embedded = { $0 == "list" ? rows : over }
                    over.pinRows(to: rows)
                }
                for rows in lists { rows.runtime.lazyForEaches.first?.verticalListPlace?.scroll.scrollOffset.y = 430 }
            }
        }
        try write("page", "ZStack(alignment: .topLeading) { \(hosts); Rect().fill(\"#0000ff\").frame(width: 60, height: 30).onTap { emit(\"open\", \"card\") }.margin(top: 300) }.fillWidth().fillHeight()")
        for kind in ["modal", "popover"] {
            try write("card", "meta presentation = \"\(kind)\"\nmeta width = 280\nmeta height = 120\nZStack(alignment: .topLeading) { \(hosts) }.fillWidth().fillHeight()")
            for (cards, waits) in [(0, ["0.05"]), (0, ["0.1"]), (0, ["1"]), (1, ["1", "0.05"]), (1, ["1", "0.1"])] {
                let steps = ["--wait", "0.1", "--click", "30,315", "--wait", waits[0]] + waits.dropFirst().flatMap { ["--click", "390,390", "--wait", $0] }
                XCTAssertEqual(try shot(steps, cards: cards, floating), try shot(steps, cards: cards, still), "\(kind) \(waits)")
            }
        }
    }

    func testAMenuOrDialogIsPaintedAfterTheClosingCards() throws {
        for kind in ["popover", "modal"] {
            let card = try open(kind), panel = Panel()
            draw(after: 1)
            Desktop.close()
            page?.present(panel)
            let turn = card.window.painter.turn
            var turns: [Int] = []
            panel.painted = { turns.append(Int(card.window.painter.turn) - Int(turn)) }
            draw()
            draw(after: 0.05)
            XCTAssertEqual(turns, [1, 2], kind)
        }
    }

    func testADialogAskedByAClosedCardIsNotPainted() throws {
        let card = try open("modal"), panel = Panel()
        draw(after: 1)
        Desktop.close()
        card.window.present(panel)
        panel.painted = { XCTFail() }
        draw()
        draw(after: 0.05)
        XCTAssertEqual(page?.departures.count, 1)
    }

    func testTheDimmingOfAClosingModalFollowsTheWindow() throws {
        let card = try open("modal")
        draw(after: 1)
        Desktop.close()
        draw()
        frame(500, 600, 1, time + 0.05)
        XCTAssertEqual(page?.departures.count, 1)
        XCTAssertEqual(card.window.painter.screen, CGSize(width: 500, height: 600))
    }

    func testAPictureAndACardOfItsOwnDoNotMove() throws {
        PressFades.areInstant = true
        for kind in ["modal", "popover"] {
            let card = try open(kind)
            XCTAssertEqual(card.window.painter.poses, [:])
            Desktop.close()
            draw()
            XCTAssertEqual(page?.departures.count, 0)
        }
        PressFades.areInstant = false
        for options in [[], ["--fixture"]] {
            Desktop.layers = []
            Desktop.screen = try Desktop.start(with: Screen(Options([path("card")] + options)))
            draw()
            XCTAssertEqual(Desktop.card?.window.painter.poses, options.isEmpty ? [:] : nil)
            XCTAssertNil(Desktop.screen?.painter.wake)
        }
    }
}
