#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class EditorAccessTests: XCTestCase {
    private var window: LoomViewWindow!
    private var stage: DesktopStage!
    private var view: LoomView!
    private var editor: LoomTypesetEditor!
    private let none = NSRange(location: NSNotFound, length: 0)

    override func setUp() {
        super.setUp()
        prepareDesktopText()
        DesktopStage.install()
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.onNeedsFrame = nil
        (editor, view, stage, window) = (nil, nil, nil, nil)
        super.tearDown()
    }

    private func open(_ text: String, width: CGFloat = 300, height: CGFloat = 60, focused: Bool = true, prepare: (LoomView) -> LoomHostView = { $0 }) throws {
        window = LoomViewWindow(size: CGSize(width: 400, height: 200))
        view = LoomView(document: try LoomCompiler.compile("Rect().fillWidth().fillHeight()"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 20, y: 30, width: width, height: height), trust: .app)
        editor = LoomTypesetEditor(attributes: [.font: LoomFont.systemFont(ofSize: 15)])
        editor.attach(to: view)
        window.root.addSubview(prepare(view))
        stage = try DesktopStage(window, title: "Editor")
        stage.show()
        editor.insert(text, replacing: none)
        editor.setAccessibilityLabel("Message")
        if focused { window.makeFirstResponder(view) }
        draw()
    }

    private func draw() {
        for _ in 0..<2 {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            frame(400, 200, 1, LoomHostClock.now)
        }
    }

    private func nodes(sensitive: Bool = false) -> [Access.Node] { stage.screen.accessNodes(readsSensitive: sensitive) }
    private func field(_ role: Access.Role = .area) throws -> Access.Node {
        let found = nodes().filter { $0.role == role }
        XCTAssertEqual(found.count, 1)
        return try XCTUnwrap(found.first)
    }

    private func perform(_ node: Access.Node, _ action: Access.Action, _ choice: String = "") throws {
        try XCTUnwrap(node.screen).perform(node, action, value: .nan, text: choice)
        draw()
    }

    private func texts(_ speech: FieldSpeech, _ text: String) -> [String] { speech.runs.runs.map { String(decoding: Array(text.utf8)[$0.bytes], as: UTF8.self) } }

    func testTheEditorIsOneAreaWithItsTextAndCaret() throws {
        try open("Hi 👍🏽 you")
        let node = try field(), speech = try XCTUnwrap(node.text)
        XCTAssertEqual([node.label, node.value], ["Message", "Hi 👍🏽 you"])
        XCTAssertTrue(node.focused)
        XCTAssertEqual(node.frame, view.frame)
        XCTAssertEqual(node.allowed.intersection([.focus, .select, .edit]), [.focus, .select])
        XCTAssertEqual(nodes().filter { ($0.label + $0.value).contains("you") }.count, 1)
        XCTAssertEqual(speech.runs.runs.map(\.characters), [[1, 1, 1, 8, 1, 1, 1, 1]])
        XCTAssertEqual(speech.selection?.anchor, .init(run: 0, character: 8))
        XCTAssertEqual(speech.selection?.caret, .init(run: 0, character: 8))
        let box = try XCTUnwrap(speech.boxes.first.flatMap { $0 })
        XCTAssertTrue(view.frame.insetBy(dx: -1, dy: -1).contains(box.frame), "\(box.frame)")
        for (character, next) in zip(box.characters, box.characters.dropFirst()) { XCTAssertEqual(character.x + character.width, next.x, accuracy: 0.51) }
        XCTAssertEqual(Double(box.frame.minX) + box.characters[1].x, Double(view.convert(editor.caretRect(at: 1), to: nil).minX), accuracy: 0.51)
    }

    func testTypingChangesTheTextAndTheCaret() throws {
        try open("one")
        editor.insert(" two", replacing: none)
        draw()
        var node = try field()
        XCTAssertEqual(node.value, "one two")
        XCTAssertEqual(node.text?.selection?.caret.character, 7)
        XCTAssertTrue(editor.performCommand("moveWordLeftAndModifySelection:"))
        draw()
        node = try field()
        XCTAssertEqual(node.text?.selection?.anchor.character, 7)
        XCTAssertEqual(node.text?.selection?.caret.character, 4)
    }

    func testAReaderMovesTheFocusAndTheSelection() throws {
        try open("one two\nthree", focused: false)
        let calm = try field()
        XCTAssertFalse(calm.focused)
        XCTAssertNil(calm.text?.selection)
        XCTAssertEqual(calm.text?.boxes.count, 0)
        try perform(calm, .focus)
        XCTAssertTrue(window.focusTarget === view)
        let node = try field()
        XCTAssertEqual(texts(try XCTUnwrap(node.text), "one two\nthree"), ["one two\n", "three"])
        try perform(node, .select, "0 4 1 2")
        XCTAssertEqual(editor.selection, NSRange(location: 4, length: 6))
        editor.setAttributedText(NSAttributedString(string: "new", attributes: editor.typingAttributes))
        editor.select(NSRange(location: 1, length: 0))
        try perform(node, .select, "0 0 0 2")
        XCTAssertEqual(editor.selection, NSRange(location: 1, length: 0))
        editor.mark("x", selecting: NSRange(location: 1, length: 0), replacing: none)
        draw()
        let marked = editor.selection
        try perform(try field(), .select, "0 0 0 1")
        XCTAssertEqual(editor.selection, marked)
    }

    func testLinesThatWrapKeepTheirPlacesAndOnlyVisibleOnesHaveSome() throws {
        let text = "alpha beta gamma delta epsilon zeta eta theta"
        try open(text, width: 90, height: 40)
        let speech = try XCTUnwrap(try field().text), runs = texts(speech, text)
        XCTAssertGreaterThan(runs.count, 3)
        XCTAssertEqual(runs.joined(), text)
        XCTAssertEqual(speech.runs.runs.map(\.line), Array(runs.indices))
        XCTAssertNil(try XCTUnwrap(speech.boxes.last))
        let shown = speech.boxes.compactMap { $0 }
        XCTAssertGreaterThan(shown.count, 0)
        for (line, next) in zip(shown, shown.dropFirst()) { XCTAssertGreaterThan(next.frame.minY, line.frame.minY) }
    }

    func testAnEmptyEditorAndAnEmptyLastLineHaveACaret() throws {
        try open("")
        var speech = try XCTUnwrap(try field().text)
        XCTAssertEqual(speech.selection?.caret, .init(run: 0, character: 0))
        XCTAssertNotNil(try XCTUnwrap(speech.boxes.first))
        editor.insert("a\n", replacing: none)
        draw()
        speech = try XCTUnwrap(try field().text)
        XCTAssertEqual(speech.runs.runs.count, 2)
        XCTAssertEqual(speech.selection?.caret, .init(run: 1, character: 0))
        XCTAssertEqual(speech.boxes.first??.characters.last?.width, 0)
    }

    func testHebrewRunsBackwards() throws {
        let text = "ab שלום cd"
        try open(text)
        let speech = try XCTUnwrap(try field().text)
        XCTAssertEqual(speech.runs.runs.map(\.isBackwards), [false, true, false])
        XCTAssertEqual(texts(speech, text)[1], "שלום")
        let box = try XCTUnwrap(try XCTUnwrap(speech.boxes[1]))
        XCTAssertEqual(try XCTUnwrap(box.characters.first).x, 0, accuracy: 0.51)
        XCTAssertGreaterThan(try XCTUnwrap(box.characters.last).x, 0)
    }

    func testASecretEditorNeverGivesItsText() throws {
        let around = LoomHostView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let cases: [(LoomView) -> LoomHostView] = [
            { $0.accessibility.isSecure = true; return $0 },
            { $0.setAccessibilitySubrole(.secureTextField); return $0 },
            { around.setAccessibilitySubrole(.secureTextField); around.addSubview($0); return around },
        ]
        for (index, prepare) in cases.enumerated() {
            for focused in [false, true] {
                try open("amber leaf", focused: focused, prepare: prepare)
                editor.select(NSRange(location: 0, length: 5))
                draw()
                for sensitive in [false, true] {
                    let read = nodes(sensitive: sensitive)
                    XCTAssertFalse(read.contains { ($0.label + $0.value + $0.help).contains("amber") || $0.text != nil }, "\(index)")
                    XCTAssertFalse(read.contains { $0.role == .area }, "\(index)")
                }
                let secrets = nodes().filter { $0.role == .secret }
                XCTAssertEqual(secrets.count, index == 2 ? 0 : 1, "\(index)")
                guard let secret = secrets.first else { continue }
                XCTAssertEqual(secret.label, "Message")
                XCTAssertFalse(secret.allowed.contains(.select))
                try perform(secret, .select, "0 0 0 2")
                XCTAssertEqual(editor.selection, NSRange(location: 0, length: 5))
            }
        }
    }

    func testASensitiveOrHiddenEditorIsOnlyThereWhenItMayBeRead() throws {
        try open("amber leaf", prepare: { $0.accessibility.role = "sensitive"; return $0 })
        XCTAssertFalse(nodes().contains { $0.value.contains("amber") })
        try open("amber leaf", prepare: { $0.hideFromAccessibility(); return $0 })
        XCTAssertFalse(nodes(sensitive: true).contains { $0.value.contains("amber") })
        try open("amber leaf", prepare: { $0.usesAppKitAccessibility = true; return $0 })
        XCTAssertEqual(try field().value, "amber leaf")
    }
}
#endif
