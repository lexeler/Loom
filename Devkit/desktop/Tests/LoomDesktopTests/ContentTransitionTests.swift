@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class ContentTransitionTests: XCTestCase {
    private final class Stage {
        let session: LoomLayoutSession
        let painter: Painter
        private let images: Images

        init(_ source: String) throws {
            let document = try LoomCompiler.compile(source), images = try Images(icons: nil, media: nil)
            let type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            type.edges = { _, bytes in bytes.map { Double($0) * 10 } }
            self.images = images
            session = LoomLayoutSession(document: document, measurer: type, trust: .app, visibleRowsOnly: true)
            painter = Painter(type: type, images: images, document: document)
            painter.changingNodes = document.contentTransitionNodes
        }

        func paint(at time: Double) -> Double? {
            painter.type.sweep()
            let root = session.layout(in: CGSize(width: 200, height: 100))
            painter.time = time
            return painter.paint(root, size: CGSize(width: 200, height: 100), background: .clear)
        }

        func set(_ name: String, _ value: Value) { session.runtime.set(name, value) }

        func shown() throws -> ShownContent {
            var found: ShownContent?
            session.runtime.root.forEachDescendant { found = found ?? ($0.renderObject as? Look)?.changes }
            return try XCTUnwrap(found)
        }
    }

    func testACounterRollsOnlyItsChangedDigitAndThenRests() throws {
        let stage = try Stage("state n = 128\nVStack { Text(\"\\(n)\").counter() }")
        XCTAssertNil(stage.paint(at: 0))
        XCTAssertNil(stage.paint(at: 1))
        XCTAssertEqual(stage.painter.contentSteps, 0)
        stage.set("n", 129)
        XCTAssertEqual(try XCTUnwrap(stage.paint(at: 2)), 1.0 / 60, accuracy: 1e-9)
        XCTAssertNotNil(stage.paint(at: 2.2))
        let glyphs = try XCTUnwrap(stage.shown().roll).glyphs(at: 2.2)
        XCTAssertEqual(glyphs.filter { $0.pose != .rest }.map(\.text), ["8", "9"])
        XCTAssertGreaterThan(glyphs[glyphs.count - 1].pose.offset, 0)
        XCTAssertNil(stage.paint(at: 2.5))
        XCTAssertNil(try stage.shown().roll)
        let steps = stage.painter.contentSteps
        for frame in 0..<100 { XCTAssertNil(stage.paint(at: 3 + Double(frame) / 60)) }
        XCTAssertEqual(stage.painter.contentSteps, steps)
    }

    func testACounterStaysOnOneWholeLine() throws {
        prepareDesktopText()
        func size(_ modifiers: String, width: Int = 40) throws -> CGSize {
            let stage = try Stage("ZStack { VStack { Text(\"1234 5678 9012 3456\")\(modifiers) }.frame(width: \(width)) }")
            XCTAssertNil(stage.paint(at: 0))
            var text: Element?
            stage.session.runtime.root.forEachDescendant { if $0.kind == .text { text = $0 } }
            let placed = stage.painter.type.placed(try XCTUnwrap(text))
            XCTAssertEqual(placed.string, "1234 5678 9012 3456")
            return placed.block.size
        }
        let line = try size(".counter()", width: 200)
        for modifiers in [".counter()", ".counter().lineLimit(1)", ".counter().lineLimit(3)"] {
            XCTAssertEqual(try size(modifiers), line, modifiers)
        }
        XCTAssertGreaterThan(try size("").height, line.height)
    }

    func testAnEmptyCounterIsEmpty() throws {
        let stage = try Stage("VStack { Text(\"\").counter() }")
        XCTAssertNil(stage.paint(at: 0))
        var text: Element?
        stage.session.runtime.root.forEachDescendant { if $0.kind == .text { text = $0 } }
        XCTAssertEqual(stage.painter.type.placed(try XCTUnwrap(text)).string, "")
        let screen = try Screen(document: LoomCompiler.compile("VStack { Text(\"\").counter() }"), title: "", size: CGSize(width: 200, height: 100), state: [:])
        screen.frame(CGSize(width: 200, height: 100), scale: 1, time: 0)
        XCTAssertEqual(screen.accessNodes().count, 0)
    }

    func testAChangeDuringASwapStartsAgainFromTheLastText() throws {
        let stage = try Stage("state text = \"one\"\nVStack { Text(text).contentTransition(\"fade\") }")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("text", "two")
        XCTAssertNotNil(stage.paint(at: 1))
        XCTAssertNotNil(stage.paint(at: 1.1))
        XCTAssertEqual(try stage.shown().swap?.old.placed.string, "one")
        stage.set("text", "three")
        XCTAssertNotNil(stage.paint(at: 1.1))
        XCTAssertEqual(try stage.shown().swap?.old.placed.string, "two")
        XCTAssertEqual(try stage.shown().swap?.progress(at: 1.1), 0)
        XCTAssertNotNil(stage.paint(at: 1.3))
        XCTAssertNil(stage.paint(at: 1.4))
        XCTAssertNil(try stage.shown().swap)
    }

    func testAConditionalTransitionKnowsTheTextShownBeforeIt() throws {
        let stage = try Stage("state text = \"one\"\nstate moves = false\nVStack { Text(text).contentTransition(moves ? \"push\" : \"\") }")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("text", "two")
        XCTAssertNil(stage.paint(at: 1))
        stage.set("text", "three")
        stage.set("moves", true)
        XCTAssertNotNil(stage.paint(at: 2))
        XCTAssertEqual(try stage.shown().swap?.old.placed.string, "two")
    }

    func testAStreamKeepsTheSharedWordsAndRevealsTheRest() throws {
        prepareDesktopText()
        let stage = try Stage("state text = \"Reading a very long file\"\nVStack(align: .start) { Text(text).contentTransition(\"stream\") }.fillWidth()")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("text", "Reading the web")
        XCTAssertNotNil(stage.paint(at: 1))
        let stream = try XCTUnwrap(stage.shown().stream), left = try XCTUnwrap(stream.old).placed.origin.x
        XCTAssertNil(try stage.shown().swap)
        XCTAssertEqual(stream.old?.placed.string, "Reading a very long file")
        XCTAssertEqual(try XCTUnwrap(stream.old).suffix.minX, left + 80)
        XCTAssertEqual(stream.visiblePrefix(at: 1.1), left + 80)
        let canvas = Canvas(), before = stream.strips(at: 1.1, on: canvas)
        XCTAssertEqual(before.count, 1)
        XCTAssertEqual(before.first?.area.right, Double(left) + 80)
        let during = stream.strips(at: 1.3, on: canvas)
        XCTAssertEqual(during.first?.alpha, 1)
        XCTAssertGreaterThan(try XCTUnwrap(during.first).area.right, Double(left) + 80)
        XCTAssertTrue(zip(during, during.dropFirst()).allSatisfy { $0.alpha > $1.alpha && $0.area.right == $1.area.left })
        XCTAssertNil(stage.paint(at: 2))
        XCTAssertNil(try stage.shown().stream)
    }

    func testAnInterruptedStreamGoesOnFromWhatIsShown() throws {
        prepareDesktopText()
        let stage = try Stage("state text = \"one\"\nVStack(align: .start) { Text(text).contentTransition(\"stream\") }.fillWidth()")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("text", "two words that are long")
        XCTAssertNotNil(stage.paint(at: 1))
        XCTAssertNotNil(stage.paint(at: 1.25))
        let shown = try XCTUnwrap(stage.shown().stream).visiblePrefix(at: 1.25)
        stage.set("text", "two words that are longer")
        XCTAssertNotNil(stage.paint(at: 1.25))
        let stream = try XCTUnwrap(stage.shown().stream)
        XCTAssertNil(stream.old)
        XCTAssertEqual(stream.plan.wait, 0)
        XCTAssertEqual(stream.visiblePrefix(at: 1.25), shown)
    }

    func testAStreamedNumberFadesAndRightToLeftTextStartsOver() throws {
        prepareDesktopText()
        let number = try Stage("state n = 5\nVStack { Text(\"\\(n) files\").contentTransition(\"stream\") }")
        XCTAssertNil(number.paint(at: 0))
        number.set("n", 6)
        XCTAssertNotNil(number.paint(at: 1))
        XCTAssertNil(try number.shown().stream)
        XCTAssertNotNil(try number.shown().swap)
        XCTAssertNil(number.paint(at: 1.15))
        let mixed = try Stage("state text = \"a \u{5d0} b\"\nVStack { Text(text).contentTransition(\"stream\") }")
        XCTAssertNil(mixed.paint(at: 0))
        mixed.set("text", "a \u{5d0} c")
        XCTAssertNotNil(mixed.paint(at: 1))
        XCTAssertEqual(try mixed.shown().stream?.visiblePrefix(at: 1), -2)
        mixed.painter.reducesMotion = true
        mixed.set("text", "a \u{5d0} d")
        XCTAssertNil(mixed.paint(at: 1.1))
    }

    func testReducedMotionStopsNumbersAndLeavesTheRestToTheDocument() throws {
        let stage = try Stage("state n = 1\nVStack { Text(\"\\(n)\").counter() Text(\"\\(n)\").contentTransition(\"pushNumeric\") }")
        stage.painter.reducesMotion = true
        XCTAssertNil(stage.paint(at: 0))
        stage.set("n", 2)
        XCTAssertNil(stage.paint(at: 1))
        let push = try Stage("state n = 1\nVStack { Text(\"\\(n)\").contentTransition(\"push\") }")
        push.painter.reducesMotion = true
        XCTAssertNil(push.paint(at: 0))
        push.set("n", 2)
        XCTAssertNotNil(push.paint(at: 1))
        XCTAssertEqual(try push.shown().swap?.transition.move, .push(from: .bottom))
    }

    func testAChangedTextTakesItsWholeViewAlong() throws {
        prepareDesktopText()
        for modifiers in [
            "", ##".background("#d0e0ff").cornerRadius(6).border(on ? "#2e7d32" : "#ff3b30", 2)"##, ##".shadow(color: "#ff0000", radius: 3, x: 0, y: 2, opacity: 1)"##, ".rotation(30)", ".scale(1.5)", ".opacity(0.5)",
            ##".foreground(on ? "#ff3b30" : "#34c759")"##, ".offset(x: on ? 20 : -20)",
        ] {
            for (name, progress) in [("push", 0.25), ("pushUp", 0.75)] {
                let transition = try XCTUnwrap(LoomContentTransition.text(name, from: "One", to: "Two", reducesMotion: false))
                try SwapPicture.assertMoves("Text(on ? \"Two\" : \"One\").fontSize(16).frame(width: 40, height: 24)\(modifiers).contentTransition(\"\(name)\")", transition, by: CGSize(width: 40, height: 24), at: progress)
            }
        }
    }

    func testAChangedTextLeavesFromItsOldPlaceInARowThatGrows() throws {
        prepareDesktopText()
        for name in ["push", "pushUp"] {
            let transition = try XCTUnwrap(LoomContentTransition.text(name, from: "One", to: "Two", reducesMotion: false))
            let row = "HStack(spacing: 0) { Text(on ? \"Two\" : \"One\").fontSize(16).frame(width: 40, height: 24).contentTransition(\"\(name)\") Rect().fill(\"#ffffff00\").frame(width: on ? 50 : 10, height: 10) }"
            try SwapPicture.assertMoves(row, transition, by: CGSize(width: 40, height: 24), at: 0.75)
        }
    }

    func testAChangedTextLeavesAsItLookedLast() throws {
        let source = """
        state text = "one"
        state lead = 0
        state tone = 1.0
        state ink = "#ff0000"
        VStack(align: .start) { HStack(spacing: 0) { Rect().frame(width: lead, height: 10) HStack { Text(text).foreground(ink).opacity(tone).contentTransition("push") } } }.fillWidth()
        """
        for (name, value, lead, tone, ink) in [("lead", 30, 30, 1, 0xff0000), ("tone", 0.5, 0, 0.5, 0xff0000), ("ink", "#00ff00", 0, 1, 0x00ff00)] as [(String, Value, CGFloat, Double, UInt32)] {
            let stage = try Stage(source)
            XCTAssertNil(stage.paint(at: 0))
            stage.set(name, value)
            XCTAssertNil(stage.paint(at: 1))
            for (name, value) in ["text": "two", "lead": 60, "tone": 0.25, "ink": "#0000ff"] as [String: Value] { stage.set(name, value) }
            XCTAssertNotNil(stage.paint(at: 2))
            let old = try XCTUnwrap(stage.shown().swap).old, look = old.look.moving(below: .zero)
            XCTAssertEqual(look.frame.minX, lead, name)
            XCTAssertEqual(look.opacity, tone, name)
            XCTAssertEqual(old.placed.content.tint, Ink(rgb: ink), name)
        }
    }

    func testAnEmptiedTextFadesInItsPlace() throws {
        prepareDesktopText()
        let transition = try XCTUnwrap(LoomContentTransition.text("push", from: "One", to: "", reducesMotion: false))
        try SwapPicture.assertMoves(#"Text(on ? "" : "One").fontSize(16).frame(width: 40, height: 24).contentTransition("push")"#, transition, by: CGSize(width: 40, height: 0), at: 0.75)
    }

    func testAFadeMixesBothPictures() throws {
        prepareDesktopText()
        let fade = try XCTUnwrap(LoomContentTransition.text("fade", from: "a", to: "b", reducesMotion: false))
        for (old, new, modifiers) in [("Total 124", "Total 125", ""), ("One", "Eleven", ##".padding(6).background(on ? "#ffd0d0" : "#d0e0ff")"##), ("One", "", "")] {
            try SwapPicture.assertMixes("Text(on ? \"\(new)\" : \"\(old)\").fontSize(16)\(modifiers).contentTransition(\"fade\")", fade)
        }
        let crossfade = try XCTUnwrap(LoomContentTransition.image(0.4, from: .plain, to: .plain, hosted: false))
        try SwapPicture.assertMixes(##"Image(on ? "new" : "old").frame(width: 40, height: 40).background("#d0e0ff").crossfade(0.4, hosted: true)"##, crossfade)
    }

    func testATextThatIsDrawnTwiceKeepsItsSwap() throws {
        let stage = try Stage("state text = \"one\"\nVStack { VStack { Text(text).contentTransition(\"push\") }.replicate(2, x: 40) }")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("text", "two")
        XCTAssertNotNil(stage.paint(at: 1))
        XCTAssertNotNil(stage.paint(at: 1.1))
        XCTAssertEqual(try stage.shown().swap?.old.placed.string, "one")
    }

    func testATextOutsideTheWindowSwapsWithoutFrames() throws {
        let stage = try Stage("state text = \"one\"\nVStack { Text(text).contentTransition(\"push\").offset(x: 400) }")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("text", "two")
        XCTAssertNil(stage.paint(at: 1))
        XCTAssertNotNil(try stage.shown().swap)
        XCTAssertNil(stage.paint(at: 2))
        XCTAssertNil(try stage.shown().swap)
    }

    func testACounterKeepsItsPlaceWhenItsViewMovesAgain() throws {
        let stage = try Stage("""
        state n = 128
        VStack { Text("\\(n)").counter().frame(width: n == 129 ? 40 : 20).animation(duration: 1, curve: "linear") }.fillWidth()
        """)
        XCTAssertNil(stage.paint(at: 0))
        stage.set("n", 129)
        XCTAssertNotNil(stage.paint(at: 1))
        XCTAssertNotNil(stage.paint(at: 1.1))
        stage.set("n", 127)
        XCTAssertNotNil(stage.paint(at: 1.1))
        XCTAssertEqual(try XCTUnwrap(stage.shown().roll).glyphs(at: 1.1).first { $0.text == "1" }?.x, 0)
    }

    func testACounterThatMovedRollsInItsNewPlace() throws {
        let stage = try Stage("state n = 128\nstate lead = 0\nHStack(spacing: 0) { Rect().frame(width: lead, height: 10) Text(\"\\(n)\").counter() }")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("lead", 30)
        XCTAssertNil(stage.paint(at: 1))
        stage.set("n", 129)
        XCTAssertNotNil(stage.paint(at: 2))
        XCTAssertEqual(try XCTUnwrap(stage.shown().roll).glyphs(at: 2).first { $0.text == "1" }?.x, 0)
    }

    func testTextThatWasNotOnTheScreenDoesNotAnimate() throws {
        let stage = try Stage("state n = 1\nstate shown = true\nVStack { Text(\"\\(n)\").counter().opacity(shown ? 1 : 0) }")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("shown", false)
        XCTAssertNil(stage.paint(at: 1))
        stage.set("n", 2)
        stage.set("shown", true)
        XCTAssertNil(stage.paint(at: 2))
    }

    func testARecycledRowDoesNotAnimateFromItsOldText() throws {
        let stage = try Stage("""
        state rows = range(0, 400)
        VStack { ScrollView { List { for row in rows { Text("row \\(row)").contentTransition("fade").frame(height: 20) } } }.frame(width: 200, height: 100) }
        """)
        XCTAssertNil(stage.paint(at: 0))
        var list: Element?
        stage.session.runtime.root.forEachDescendant { if $0.kind.isScroll { list = $0 } }
        let scroll = try XCTUnwrap(list)
        var rows: [ObjectIdentifier: Set<String>] = [:]
        for frame in 1...20 {
            scroll.scrollOffset.y = CGFloat(frame) * 90
            XCTAssertNil(stage.paint(at: Double(frame) / 60), "\(frame)")
            scroll.forEachDescendant { if $0.kind == .text { rows[ObjectIdentifier($0), default: []].insert($0.style.rawText) } }
        }
        XCTAssertTrue(rows.values.contains { $0.count > 1 })
    }

    func testAPlainScreenFollowsNothing() throws {
        let stage = try Stage("state n = 1\nVStack { Text(\"\\(n)\") Image(\"icon.a\") }")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("n", 2)
        XCTAssertNil(stage.paint(at: 1))
        XCTAssertEqual(stage.painter.contentSteps, 0)
        stage.session.runtime.root.forEachDescendant { XCTAssertNil(($0.renderObject as? Look)?.changes) }
    }

    func testAnImageFadesToItsNewName() throws {
        let size = CGSize(width: 200, height: 100)
        let source = "state on = false\nVStack { Image(on ? \"b\" : \"a\").crossfade(0.3, hosted: true).frame(width: 20, height: 20) }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        func painted(at time: Double) -> [String] {
            var log: [String] = []
            screen.draw { name, canvas, _ in
                log.append("\(name) \((canvas.alpha * 100).rounded() / 100)")
                return true
            }
            screen.frame(size, scale: 1, time: time)
            return log
        }
        XCTAssertEqual(painted(at: 0), ["a 1.0"])
        screen.show(["on": true])
        XCTAssertEqual(painted(at: 1), ["a 1.0"])
        XCTAssertEqual(painted(at: 1.075), ["a 1.0", "b 1.0"])
        screen.show(["on": false])
        XCTAssertEqual(painted(at: 1.075), ["b 1.0"])
        XCTAssertEqual(painted(at: 1.195), ["b 1.0", "a 1.0"])
        XCTAssertEqual(painted(at: 1.5), ["a 1.0"])
    }

    func testAnImageThatIsDrawnTwiceKeepsItsFade() throws {
        let size = CGSize(width: 200, height: 100), source = "state on = false\nVStack { VStack { Image(on ? \"b\" : \"a\").crossfade(0.3, hosted: true).frame(width: 20, height: 20) }.replicate(2, x: 30) }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        var drawn: [String] = []
        screen.draw { name, _, _ in
            drawn.append(name)
            return true
        }
        for time in [0, 1, 1.1] {
            if time == 1 { screen.show(["on": true]) }
            drawn = []
            screen.frame(size, scale: 1, time: time)
        }
        XCTAssertEqual(drawn, ["a", "b", "a", "b"])
    }

    func testCrossfadingSymbolsKeepTheirOwnSize() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, width, height) in [("wide", 24, 12), ("tall", 12, 24)] {
            let svg = "<svg width=\"\(width)\" height=\"\(height)\" viewBox=\"0 0 \(width) \(height)\"><path d=\"M0 0H\(width)V\(height)H0Z\" fill=\"#00aa44\"/></svg>"
            try Data(svg.utf8).write(to: folder.appendingPathComponent("\(name).svg"))
        }
        let page = folder.appendingPathComponent("page.loom")
        let source = """
        state tall = false
        ZStack { Image(tall ? "tall" : "wide").symbol(size: 12).frame(width: 40, height: 40).crossfade(0.3) }
        """
        try Data(source.utf8).write(to: page)
        let screen = try Screen(Options([page.path, "--icons", folder.path, "--size", "60,60"]))
        struct Layer: Equatable {
            let name: String
            let size: CGSize
            let opacity: Double
        }
        func painted(at time: Double) -> [Layer] {
            var layers: [Layer] = []
            screen.draw { name, canvas, rect in
                layers.append(Layer(name: name, size: rect.size, opacity: (canvas.alpha * 100).rounded() / 100))
                return true
            }
            screen.frame(screen.initialSize, scale: 1, time: time)
            return layers
        }
        let wide = CGSize(width: 12, height: 6), tall = CGSize(width: 6, height: 12)
        let initial = [Layer(name: "wide", size: wide, opacity: 1)]
        XCTAssertEqual(painted(at: 0), initial)
        screen.show(["tall": true])
        XCTAssertEqual(painted(at: 1), initial)
        XCTAssertEqual(painted(at: 1.15), [Layer(name: "wide", size: wide, opacity: 1), Layer(name: "tall", size: tall, opacity: 1)])
        XCTAssertEqual(painted(at: 1.4), [Layer(name: "tall", size: tall, opacity: 1)])
    }

    func testLayoutAndAccessibilityUseTheNewTextAtOnce() throws {
        let size = CGSize(width: 200, height: 100)
        let screen = try Screen(document: LoomCompiler.compile("state text = \"one\"\nVStack { Text(text).contentTransition(\"push\").frame(width: 200, height: 100) }"), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        screen.show(["text": "two"])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(screen.accessNodes().map(\.label), ["two"])
        let hit = try XCTUnwrap(screen.hit(CGPoint(x: 100, y: 50)) { $0.kind == .text })
        XCTAssertEqual(screen.type.placed(hit.element).string, "two")
    }
}
