@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class ElementTapTests: XCTestCase {
    private var events: [String] = []

    private func run(_ steps: String...) throws {
        let source = """
        state open = false
        VStack(alignment: .leading, spacing: 0) {
            Text("a").frame(width: 60, height: 20).onTap { open = true emit("first") }.id("first")
            if open { Text("b").frame(width: 60, height: 20).onTap { emit("second") }.id("second") }
            Text("c").id("label")
            Text("d").onTap { emit("ghost") }.opacity(0).id("ghost")
            ScrollView { VStack(spacing: 0) {
                Rect().frame(width: 60, height: 50).onTap { emit("cut") }.id("cut")
                Rect().frame(width: 60, height: 50).onTap { emit("below") }.id("below")
            } }.frame(width: 60, height: 30).id("list")
            CodeField(count: 2).onFocus { emit("code") }.id("code")
        }
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 120, height: 160), state: [:])
        events = []
        screen.emitted = { [unowned self] name, _ in
            events.append(name)
            return true
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let drawn = try Desktop.run(screen, Options(["tap.loom"] + steps.flatMap { ["--tap", $0] } + ["--shot", file.path]))
        XCTAssertTrue(drawn)
    }

    private func problem(_ id: String) -> String? {
        do {
            try run(id)
            return nil
        } catch {
            return "\(error)"
        }
    }

    func testATapFollowsTheLayoutOfTheStepBefore() throws {
        try run("first", "second")
        XCTAssertEqual(events, ["first", "second"])
    }

    func testTheVisiblePartOfACutElementIsTapped() throws {
        try run("cut")
        XCTAssertEqual(events, ["cut"])
    }

    func testATapOnACodeTakesACell() throws {
        try run("code")
        XCTAssertEqual(events, ["code"])
    }

    func testAnElementThatCannotBeTappedSaysWhy() throws {
        XCTAssertEqual(problem("nope"), "cannot tap #nope: no element has this id")
        XCTAssertEqual(problem("ghost"), "cannot tap #ghost: it is hidden or fully transparent")
        XCTAssertEqual(problem("label")?.hasPrefix("cannot tap #label: it does not respond to taps"), true)
        XCTAssertEqual(problem("below")?.hasPrefix("cannot tap #below: it is clipped by #list"), true)
        XCTAssertEqual(events, [])
        try run("first")
        XCTAssertEqual(events, ["first"])
    }
}
