@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class SensitiveSpeechTests: XCTestCase {
    private let size = CGSize(width: 300, height: 200)

    override func setUp() { prepareDesktopText() }

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func spoken(_ screen: Screen, _ readsSensitive: Bool) -> [String] {
        screen.accessNodes(readsSensitive: readsSensitive).map { [$0.label, $0.value].filter { !$0.isEmpty }.joined(separator: ": ") }
    }

    func testASensitiveTextIsReadOnlyWhileAScreenReaderRuns() throws {
        let screen = try open("""
        VStack {
            Text("Code")
            Text("amber leaf").accessibility(role: "sensitive")
            HStack { Text("river"); Text("stone") }.accessibility(role: "sensitive")
        }
        """)
        XCTAssertEqual(spoken(screen, false), ["Code"])
        XCTAssertEqual(screen.accessNodes(readsSensitive: true).map(\.role), [.text, .text, .text])
        XCTAssertEqual(spoken(screen, true), ["Code", "amber leaf", "river, stone"])
        XCTAssertEqual(spoken(screen, false), ["Code"])
    }

    func testTheUnknownStateReadsNothing() throws {
        let screen = try open(#"VStack { Text("Code"); Text("amber leaf").accessibility(role: "sensitive") }"#)
        XCTAssertEqual(screen.accessNodes().map(\.label), ["Code"])
    }

    func testARowReadsItsSensitiveTextByTheSameRule() throws {
        let screen = try open("""
        state on = true
        VStack {
            HStack { Text("Code"); Text("amber leaf").accessibility(role: "sensitive") }.onTap { emit("copy") }
            Toggle(isOn: $on) { Text("river stone").accessibility(role: "sensitive") }
        }
        """)
        XCTAssertEqual(spoken(screen, false), ["Code", ""])
        XCTAssertEqual(spoken(screen, true), ["Code: amber leaf", "river stone"])
    }

    func testAFocusedControlInASensitiveViewFollowsTheRule() throws {
        let screen = try open("""
        HStack {
            Text("Phrase")
            HStack { Button { Text("amber leaf") }.onTap { emit("copy") }.id("copy") }.accessibility(role: "sensitive")
        }.onTap { emit("open") }
        """)
        for _ in 0..<2 { screen.key("tab", modifiers: 0) }
        XCTAssertEqual(screen.focused?.style.id, "copy")
        XCTAssertEqual(spoken(screen, false), ["Phrase"])
        XCTAssertEqual(spoken(screen, true), ["Phrase: amber leaf", "amber leaf"])
    }

    func testASecretTextIsReadOnlyWhileAScreenReaderRuns() throws {
        let screen = try open("""
        VStack {
            Text("ignored").secretText("word", format: "2. %@")
            HStack { Text("Phrase"); Text("ignored").secretText("word") }.onTap { emit("copy") }
        }
        """)
        XCTAssertFalse(spoken(screen, true).joined().contains("ignored"))
        screen.setSecretText("amber", for: "word")
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(spoken(screen, false), ["Phrase"])
        XCTAssertEqual(spoken(screen, true), ["2. amber", "Phrase: amber"])
        XCTAssertFalse("\(screen.accessNodes(readsSensitive: false).map { ($0.label, $0.value, $0.help) })".contains("amber"))
        screen.setSecretText(nil, for: "word")
        screen.frame(size, scale: 1, time: 2)
        XCTAssertFalse(spoken(screen, true).joined().contains("amber"))
    }

    func testASecureFieldGivesNothingWhileAScreenReaderRuns() throws {
        let screen = try open("""
        state code = "amber leaf"
        VStack {
            TextField("Password", text: $code).secure()
            TextField("Hidden", text: $code).secure().accessibility(role: "sensitive")
        }
        """)
        let nodes = screen.accessNodes(readsSensitive: true)
        XCTAssertEqual(nodes.map(\.label), ["Password", "Hidden"])
        XCTAssertTrue(nodes.allSatisfy { $0.value.isEmpty && $0.text == nil })
    }
}
