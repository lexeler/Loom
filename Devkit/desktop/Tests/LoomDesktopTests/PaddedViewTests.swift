@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class PaddedViewTests: XCTestCase {
    private let size = CGSize(width: 260, height: 400)

    private func screen(_ view: String, rightToLeft: Bool) throws -> Screen {
        try Screen(document: LoomCompiler.compile("""
        state amount = 25
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 260, height: 400).onTap { emit("back") }
            \(view)
        }
        """), title: "", size: size, state: [:], rightToLeft: rightToLeft)
    }

    private func open(_ view: String, rightToLeft: Bool = false) throws -> Screen {
        let screen = try screen(view, rightToLeft: rightToLeft)
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func shot(_ view: String, rightToLeft: Bool) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen(view, rightToLeft: rightToLeft), Options(["padded.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func click(_ screen: Screen, _ x: Double, _ y: Double, button: UInt32 = 0) -> [String] {
        var events: [String] = []
        screen.emitted = { name, args in events.append(([name] + args.map(\.text)).joined(separator: " ")); return true }
        screen.down(CGPoint(x: x, y: y), button: button, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: x, y: y), button: button, clicks: 1, modifiers: 0)
        return events
    }

    private func assertFrame(_ frame: CGRect, _ expected: CGRect, _ message: String, line: UInt = #line) {
        XCTAssertEqual(frame.minX, expected.minX, accuracy: 0.001, message, line: line)
        XCTAssertEqual(frame.minY, expected.minY, accuracy: 0.001, message, line: line)
        XCTAssertEqual(frame.width, expected.width, accuracy: 0.001, message, line: line)
        XCTAssertEqual(frame.height, expected.height, accuracy: 0.001, message, line: line)
    }

    func testPaddingMovesAViewLikeAMarginWithoutStretchingIt() throws {
        let views: [(view: String, width: Int, height: Int)] = [
            ("Image(\"\").background(\"#ff0000\").cornerRadius(10).border(\"#0000ff\", 4)", 80, 40),
            ("Media(\"\").background(\"#ff0000\").shadow(radius: 6)", 80, 40),
            ("Progress(0.25)", 120, 6),
            ("Slider(value: $amount, min: 0, max: 100)", 120, 22),
            ("Slider(value: $amount, min: 0, max: 100, knob: 12)", 120, 22),
            ("Segments(titles: [\"One\", \"Two\"], selected: 0)", 160, 40),
            ("ColorPicker(color: \"#2481cc\")", 160, 100),
            ("Toggle(value: true)", 44, 24),
        ]
        for (modifier, rightToLeft) in [("", false), (".rotation(180)", false), (".scale(0.5)", true), (".flipsForRightToLeft()", true)] {
            func column(_ row: (String, Int, Int) -> String) -> String {
                "VStack(alignment: .leading, spacing: 0) {\n" + views.map { row($0.view, $0.width, $0.height) + modifier }.joined(separator: "\n") + "\n}"
            }
            let padded = column { "\($0).frame(width: \($1 + 40), height: \($2 + 10)).padding(leading: 40, top: 10)" }
            let moved = column { "\($0).frame(width: \($1), height: \($2)).margin(leading: 40, top: 10)" }
            XCTAssertEqual(try shot(padded, rightToLeft: rightToLeft), try shot(moved, rightToLeft: rightToLeft), modifier)
        }
    }

    func testAMirroredViewTakesClicksInItsOwnFrame() throws {
        let screen = try open("Image(\"\").frame(width: 80, height: 40).padding(leading: 40).flipsForRightToLeft().onTap { emit(\"tap\") }", rightToLeft: true)
        XCTAssertEqual([170, 185, 215, 255].map { click(screen, $0, 20) }, [["back"], ["tap"], ["tap"], ["tap"]])
        XCTAssertEqual(click(screen, 145, 20), ["back"])
    }

    func testAPaddedViewStaysClickableInItsPadding() throws {
        let screen = try open("Image(\"\").frame(width: 80, height: 40).padding(leading: 40).onTap { emit(\"tap\") }")
        XCTAssertEqual([5, 45, 75, 85].map { click(screen, $0, 20) }, [["tap"], ["tap"], ["tap"], ["back"]])
    }

    func testScreenReadersGetTheFrameOfWhatIsDrawn() throws {
        let cases: [(modifier: String, rightToLeft: Bool, expected: CGRect)] = [
            ("", false, CGRect(x: 40, y: 0, width: 40, height: 40)),
            (".rotation(180)", false, CGRect(x: 40, y: 0, width: 40, height: 40)),
            (".scale(0.5)", false, CGRect(x: 50, y: 10, width: 20, height: 20)),
            (".flipsForRightToLeft()", true, CGRect(x: 180, y: 0, width: 40, height: 40)),
        ]
        for (modifier, rightToLeft, expected) in cases {
            let screen = try open("Image(\"\").frame(width: 80, height: 40).padding(leading: 40)\(modifier).accessibilityLabel(\"Face\")", rightToLeft: rightToLeft)
            assertFrame(try XCTUnwrap(screen.accessNodes().first { $0.label == "Face" }).frame, expected, modifier)
        }
    }

    func testTurnedSegmentsArePickedWhereTheyAreDrawn() throws {
        let screen = try open("""
        Segments(titles: ["One", "Two"], selected: -1).frame(width: 240, height: 40).padding(leading: 80).rotation(180)
            .onChange { emit("pick", newValue) }.onMenu { emit("menu", segment) }
        """)
        let nodes = screen.accessNodes().filter { $0.role == .radioButton }
        XCTAssertEqual(nodes.map(\.label), ["One", "Two"])
        assertFrame(nodes[0].frame, CGRect(x: 160, y: 3, width: 77, height: 34), "One")
        assertFrame(nodes[1].frame, CGRect(x: 83, y: 3, width: 77, height: 34), "Two")
        XCTAssertEqual(click(screen, 170, 20), ["pick 0"])
        XCTAssertEqual(click(screen, 150, 20), ["pick 1"])
        XCTAssertEqual(click(screen, 170, 20, button: 1), ["menu 0"])
        XCTAssertEqual(click(screen, 150, 20, button: 1), ["menu 1"])
        var events: [String] = []
        screen.emitted = { name, args in events.append(([name] + args.map(\.text)).joined(separator: " ")); return true }
        for node in nodes {
            screen.perform(node, .press, value: .nan, text: "")
            screen.perform(node, .menu, value: .nan, text: "")
        }
        XCTAssertEqual(events, ["pick 0", "menu 0", "pick 1", "menu 1"])
    }

    func testAScreenReaderScrollsToTheSegmentItReads() throws {
        let screen = try open("ScrollView(.horizontal) { Segments(titles: [\"One\", \"Two\"], selected: 0).frame(width: 600, height: 40).padding(leading: 200) }.frame(width: 260, height: 40).id(\"scroll\")")
        let scroll = try XCTUnwrap(screen.element(withId: "scroll")), node = try XCTUnwrap(screen.accessNodes().first { $0.label == "Two" })
        screen.perform(node, .reveal, value: .nan, text: "")
        XCTAssertEqual(scroll.scrollOffset.x, 337, accuracy: 0.001)
    }

    func testWhatOpensAtAPaddedViewStartsFromItsPicture() throws {
        for modifier in ["", ".rotation(180)", ".scale(x: -1, y: 1)"] {
            let screen = try open("Image(\"\").frame(width: 120, height: 40).padding(leading: 40)\(modifier).id(\"face\")")
            let expected = CGRect(x: 40, y: 0, width: 80, height: 40)
            assertFrame(try XCTUnwrap(screen.elementFrame("face")), expected, "effect \(modifier)")
            assertFrame(try XCTUnwrap(screen.popoverAnchorFrame(for: XCTUnwrap(screen.element(withId: "face")))), expected, "popover \(modifier)")
        }
    }

    func testTheMenuKeyOpensTheMenuInTheMiddleOfAPaddedControl() throws {
        let screen = try open("Toggle(value: true).frame(width: 84, height: 24).padding(leading: 40).onTap {}.onMenu { emit(\"menu\", x, y, rootX, rootY) }.id(\"switch\")")
        var events: [String] = []
        screen.emitted = { name, args in events.append(([name] + args.map(\.text)).joined(separator: " ")); return true }
        screen.focusControl(try XCTUnwrap(screen.element(withId: "switch")))
        screen.openFocusedMenu()
        XCTAssertEqual(events, ["menu 62 12 62 12"])
    }

    func testAPaddedSliderFollowsItsTrackInBothDirections() throws {
        for (options, end) in [("", 0.0), (", lineWidth: 3", 0), (", knob: 20", 10)] {
            for rightToLeft in [false, true] {
                let screen = try open("Slider(value: $amount, min: 0, max: 100\(options)).frame(width: 240, height: 40).padding(leading: 40).onChange { emit(\"value\", newValue) }", rightToLeft: rightToLeft)
                for value in [75.0, 25] {
                    let along = 40 + end + (200 - 2 * end) * value / 100
                    XCTAssertEqual(Set(click(screen, rightToLeft ? 260 - along : along, 20)), ["value \(Int(value))"], "\(options) \(rightToLeft)")
                }
            }
        }
    }

    func testATurnedSliderFollowsThePointerWhereItIsDrawn() throws {
        let screen = try open("""
        Slider(value: $amount, min: 0, max: 100, lineWidth: 3).frame(width: 240, height: 40).padding(leading: 40).rotation(180)
            .onScrub { emit("scrub", phase, value) }.onChange { emit("value", newValue) }
        """)
        var events: [String] = []
        screen.emitted = { name, args in events.append(([name] + args.map(\.text)).joined(separator: " ")); return true }
        for (x, value) in [(90.0, 75), (190, 25)] {
            events = []
            screen.move(CGPoint(x: x, y: 20), held: false)
            XCTAssertEqual(events, ["scrub hover \(value)"])
            XCTAssertTrue(click(screen, x, 20).contains("value \(value)"), "\(x)")
            screen.emitted = { name, args in events.append(([name] + args.map(\.text)).joined(separator: " ")); return true }
        }
    }

    func testARippleStartsUnderThePointerInsideTheView() throws {
        let screen = try open("Image(\"\").frame(width: 80, height: 40).padding(leading: 40).ripple(.accent).onTap {}"), point = CGPoint(x: 70, y: 10)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        let pressed = try XCTUnwrap(screen.hit(point) { $0.kind == .image }?.element)
        let wave = try XCTUnwrap(screen.painter.ripples.current(pressed).first)
        XCTAssertEqual(wave.center, CGPoint(x: 30, y: 10))
        XCTAssertEqual(wave.reach, hypot(30, 30), accuracy: 0.001)
    }

    func testAPaddedColorPickerTakesTheColorUnderThePointer() throws {
        func colors(_ modifier: String, _ x: Double) throws -> [String] {
            let screen = try open("ColorPicker(color: \"#2481cc\")\(modifier).onChange { emit(\"color\", newValue) }")
            var seen: [String] = []
            screen.emitted = { _, args in seen.append(args.first?.text ?? ""); return true }
            screen.down(CGPoint(x: x + 50, y: 30), button: 0, clicks: 1, modifiers: 0)
            screen.move(CGPoint(x: x + 90, y: 20), held: true)
            screen.up(CGPoint(x: x + 90, y: 20), button: 0, clicks: 1, modifiers: 0)
            return seen
        }
        let plain = try colors(".frame(width: 200, height: 122)", 0)
        XCTAssertEqual(Set(plain).count, 2)
        XCTAssertEqual(try colors(".frame(width: 240, height: 122).padding(leading: 40)", 40), plain)
    }
}
