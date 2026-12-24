@testable import LoomDesktop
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

    func testTextFadesFromTheShownTextWhenInterrupted() throws {
        let stage = try Stage("state text = \"one\"\nVStack { Text(text).contentTransition(\"fade\") }")
        XCTAssertNil(stage.paint(at: 0))
        stage.set("text", "two")
        XCTAssertNotNil(stage.paint(at: 1))
        XCTAssertNotNil(stage.paint(at: 1.1))
        let before = try XCTUnwrap(stage.shown().swap)
        stage.set("text", "three")
        XCTAssertNotNil(stage.paint(at: 1.1))
        let after = try XCTUnwrap(stage.shown().swap).leaving(at: 1.1)
        XCTAssertEqual(after.map(\.content.placed.string), ["one", "two"])
        XCTAssertEqual(after.map(\.pose), [before.leaving(at: 1.1)[0].pose, before.entering(at: 1.1)])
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
        XCTAssertEqual(try stage.shown().swap?.leaving(at: 2).map(\.content.placed.string), ["two"])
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

    func testReducedMotionDoesNotMoveContent() throws {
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
        XCTAssertEqual(try push.shown().swap?.entering(at: 1), LoomContentPose(opacity: 0))
    }

    func testChangedTextDoesNotMoveTwiceInsideAnAnimatedFrame() throws {
        prepareDesktopText()
        for (modifier, moves) in [("", true), (".animation(duration: 1)", false)] {
            let stage = try Stage("state text = \"a long line\"\nVStack { Text(text).contentTransition(\"fade\")\(modifier) }.fillWidth()")
            XCTAssertNil(stage.paint(at: 0))
            stage.set("text", "x")
            XCTAssertNotNil(stage.paint(at: 1))
            let shown = try stage.shown(), leaving = try XCTUnwrap(shown.swap?.leaving(at: 1).first)
            XCTAssertEqual(leaving.content.origin != shown.frame.origin, moves, modifier)
        }
    }

    func testLeavingTextStaysInPlaceWhenItsViewMovesAgain() throws {
        let stage = try Stage("""
        state text = "one"
        state moved = false
        VStack { Text(text).contentTransition("fade").frame(width: text == "two" ? 100 : 20).offset(x: moved ? 30 : 0).animation(duration: 1, curve: "linear") }.fillWidth()
        """)
        func places(at time: Double) throws -> [CGPoint] {
            XCTAssertNotNil(stage.paint(at: time))
            let shown = try stage.shown()
            return try XCTUnwrap(shown.swap).leaving(at: time).map { CGPoint(x: $0.content.origin.x - shown.frame.minX, y: $0.content.origin.y - shown.frame.minY) }
        }
        XCTAssertNil(stage.paint(at: 0))
        stage.set("text", "two")
        XCTAssertEqual(try places(at: 1), [.zero])
        stage.set("text", "three")
        XCTAssertEqual(try places(at: 1.05), [.zero, .zero])
        stage.set("moved", true)
        XCTAssertEqual(try places(at: 1.1), [.zero, .zero])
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
        XCTAssertEqual(painted(at: 1.075), ["a 0.75", "b 0.25"])
        screen.show(["on": false])
        XCTAssertEqual(painted(at: 1.075), ["a 0.75", "b 0.25"])
        XCTAssertEqual(painted(at: 1.195), ["a 0.45", "b 0.15", "a 0.4"])
        XCTAssertEqual(painted(at: 1.5), ["a 1.0"])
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
        XCTAssertEqual(painted(at: 1.15), [Layer(name: "wide", size: wide, opacity: 0.5), Layer(name: "tall", size: tall, opacity: 0.5)])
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
