@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class ToggleMotionTests: XCTestCase {
    private let size = CGSize(width: 44, height: 24)

    override func setUp() { GlassSetting.requested = .flat }

    override func tearDown() {
        GlassSetting.requested = nil
        LoomStandardLibrary.reduceMotionOverride = nil
    }

    private func open(_ toggle: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("state on = false\nstate away = false\n\(toggle)"), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func draw(_ screen: Screen, at time: Double) throws -> (slide: SwitchSlide, place: Double, wakes: Bool) {
        func find(_ e: Element) -> Element? { e.kind == .toggle ? e : e.children.lazy.compactMap(find).first }
        screen.frame(size, scale: 1, time: time)
        let slide = try XCTUnwrap(screen.painter.look(XCTUnwrap(find(screen.runtime.root))).slide)
        return (slide, slide.place, screen.painter.wake != nil)
    }

    private func assertSlides(_ screen: Screen, to side: Double, from time: Double, _ name: String) throws {
        let start = try draw(screen, at: time), middle = try draw(screen, at: time + 0.1), end = try draw(screen, at: time + 1.1)
        XCTAssertEqual(start.place, 1 - side, accuracy: 1e-6, name)
        XCTAssertTrue(start.wakes && middle.wakes, name)
        XCTAssertGreaterThan(middle.place, 0.2, name)
        XCTAssertLessThan(middle.place, 0.8, name)
        XCTAssertEqual(end.place, side, name)
        XCTAssertFalse(end.wakes, name)
    }

    func testAChangedValueSlidesTheThumb() throws {
        for modifier in ["", ".opacity(0.5)", ".rotation(20)", ".blend(\"multiply\")"] {
            let screen = try open("Toggle(value: on)\(modifier)")
            screen.runtime.set("on", .bool(true))
            try assertSlides(screen, to: 1, from: 1, modifier)
            screen.runtime.set("on", .bool(false))
            try assertSlides(screen, to: 0, from: 3, modifier)
        }
    }

    func testAKeyAndAScreenReaderSlideTheThumb() throws {
        let screen = try open("Toggle(isOn: $on).accessibilityLabel(\"Sound\")")
        for key in ["tab", "space"] {
            if !screen.takes(key, modifiers: 0) { screen.key(key, modifiers: 0) }
        }
        try assertSlides(screen, to: 1, from: 1, "space")
        screen.perform(try XCTUnwrap(screen.accessNodes().first { $0.label == "Sound" }), .press, value: .nan, text: "")
        try assertSlides(screen, to: 0, from: 3, "press")
    }

    func testAThumbTurnedBackKeepsItsPlaceAndSpeed() throws {
        let screen = try open("Toggle(value: on)")
        screen.runtime.set("on", .bool(true))
        _ = try draw(screen, at: 1)
        let before = try draw(screen, at: 1.1).place
        screen.runtime.set("on", .bool(false))
        XCTAssertEqual(try draw(screen, at: 1.1).place, before, accuracy: 1e-9)
        let after = try draw(screen, at: 1.11).place
        XCTAssertGreaterThan(after, before)
        XCTAssertLessThan(after, before + 0.1)
        XCTAssertEqual(try draw(screen, at: 2.2).place, 0)
    }

    func testASwitchThatWasNotShownDoesNotSlide() throws {
        let fresh = try draw(open("Toggle(value: true)"), at: 0)
        XCTAssertEqual(fresh.place, 1)
        XCTAssertFalse(fresh.wakes)
        let screen = try open("Toggle(value: on).hidden(away)")
        screen.runtime.set("away", .bool(true))
        screen.runtime.set("on", .bool(true))
        _ = try draw(screen, at: 1)
        screen.runtime.set("away", .bool(false))
        let shown = try draw(screen, at: 2)
        XCTAssertEqual(shown.place, 1)
        XCTAssertFalse(shown.wakes)
    }

    func testAPressLiftsTheThumbWithoutGlass() throws {
        let screen = try open("Toggle(isOn: $on)")
        screen.down(CGPoint(x: 10, y: 12), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(try draw(screen, at: 1).slide.lift, 0)
        XCTAssertEqual(try draw(screen, at: 1.1).slide.lift, 0.5, accuracy: 0.01)
        XCTAssertEqual(try draw(screen, at: 1.21).slide.lift, 1)
        screen.move(CGPoint(x: 30, y: 12), held: true)
        try assertSlides(screen, to: 1, from: 2, "drag")
        screen.up(CGPoint(x: 30, y: 12), button: 0, clicks: 1, modifiers: 0)
        let released = try draw(screen, at: 4).slide
        XCTAssertEqual(released.lift, 1)
        XCTAssertEqual(released.offset, 2, accuracy: 1e-9)
        XCTAssertEqual(try draw(screen, at: 4.1).slide.offset, 1, accuracy: 0.02)
        let rest = try draw(screen, at: 4.21)
        XCTAssertEqual([rest.slide.lift, rest.slide.offset, rest.place], [0, 0, 1])
        XCTAssertFalse(rest.wakes)
    }

    func testEscapePutsTheThumbBackAtOnce() throws {
        let screen = try open("Toggle(isOn: $on)")
        for x in [10, 30] as [CGFloat] {
            let start = Double(x)
            screen.down(CGPoint(x: 10, y: 12), button: 0, clicks: 1, modifiers: 0)
            screen.move(CGPoint(x: x, y: 12), held: true)
            _ = try draw(screen, at: start)
            let held = try draw(screen, at: start + 1.1)
            XCTAssertEqual([held.place, held.slide.lift], [x == 30 ? 1 : 0, 1])
            XCTAssertTrue(screen.takes("escape", modifiers: 0))
            let back = try draw(screen, at: start + 1.1)
            XCTAssertEqual([back.place, back.slide.lift, back.slide.offset], [0, 0, 0])
            XCTAssertFalse(back.wakes)
            screen.up(CGPoint(x: x, y: 12), button: 0, clicks: 1, modifiers: 0)
        }
    }

    func testReducedMotionMovesTheThumbAtOnce() throws {
        let supported = GlassSetting.supported
        defer { GlassSetting.supported = supported }
        (GlassSetting.requested, GlassSetting.supported, LoomStandardLibrary.reduceMotionOverride) = (.gpui, { true }, true)
        let screen = try open("Toggle(isOn: $on)")
        screen.runtime.set("on", .bool(true))
        let turned = try draw(screen, at: 1)
        XCTAssertEqual(turned.place, 1)
        XCTAssertFalse(turned.wakes)
        screen.down(CGPoint(x: 10, y: 12), button: 0, clicks: 1, modifiers: 0)
        _ = try draw(screen, at: 2)
        XCTAssertEqual(try draw(screen, at: 2.1).slide.lift, 0)
        XCTAssertTrue(screen.painter.lenses.isEmpty)
    }

    private func shot(_ screen: Screen) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["toggle.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testTheTrackFadesBetweenItsColours() throws {
        defer { Desktop.draw = nil }
        func track(_ off: String, _ on: String, at time: Double) throws -> Data {
            let screen = try open("Toggle(value: on).offTint(\"\(off)\").tint(\"\(on)\")")
            screen.runtime.set("on", .bool(true))
            screen.frame(size, scale: 1, time: 1)
            Desktop.draw = { _ in
                PressFades.areInstant = false
                screen.frame(self.size, scale: 1, time: time)
            }
            return try shot(screen)
        }
        let middle = try track("#0000ff", "#ff0000", at: 1.1), end = try track("#0000ff", "#ff0000", at: 2.1)
        XCTAssertNotEqual(middle, try track("#00ff00", "#ff0000", at: 1.1))
        XCTAssertNotEqual(middle, try track("#0000ff", "#00ff00", at: 1.1))
        XCTAssertEqual(end, try track("#00ff00", "#ff0000", at: 2.1))
        XCTAssertNotEqual(end, try track("#0000ff", "#00ff00", at: 2.1))
    }

    func testAWhiteTintIsDrawnGray() throws {
        XCTAssertEqual(try shot(open("Toggle(value: true).tint(\"#ffffff\")")), try shot(open("Toggle(value: true).tint(\"#8a8a8a\")")))
        XCTAssertNotEqual(try shot(open("Toggle(value: true).disabled(true).disabledTint(\"#ffffff\")")), try shot(open("Toggle(value: true).disabled(true).disabledTint(\"#8a8a8a\")")))
    }
}
