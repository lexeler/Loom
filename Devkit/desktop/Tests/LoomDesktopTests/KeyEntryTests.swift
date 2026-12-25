@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class KeyEntryTests: XCTestCase {
    private let size = CGSize(width: 200, height: 120), inside = CGPoint(x: 30, y: 50), jump: UInt32 = 4
    private let copy = Screen.copy
    private var records: [LoomRecord] = []
    private var submitted: [String] = []
    private var copied: [String] = []

    override func setUp() {
        Screen.copy = { [unowned self] text in
            copied.append(text)
            return true
        }
    }

    override func tearDown() { Screen.copy = copy }

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { [unowned self] name, args in
            if name == "submit" { submitted.append(args.map(\.text).joined()) } else if case let .record(fields)? = args.first { records.append(fields) }
            return true
        }
        draw(screen)
        return screen
    }

    private func entry(text: String = "12.5", selection: [Int] = [4, 4], modifiers: String = "") throws -> Screen {
        try open("""
        state amount = "\(text)"
        state sel = \(selection)
        state on = false
        VStack(spacing: 0, alignment: .leading) {
            TextField("Before").frame(width: 200, height: 40).id("before")
            KeyEntry(text: amount, selection: sel).frame(width: 200, height: 40).id("entry")
                .accessibility(label: "Amount", value: amount + " coins")\(modifiers)
                .onChange { emit("edit", newValue) }.onTap { emit("submit", amount) }
            TextField("After").frame(width: 200, height: 40).id("after")
        }
        """)
    }

    private func draw(_ screen: Screen) { screen.frame(size, scale: 1, time: 0) }

    private func click(_ screen: Screen, _ p: CGPoint, clicks: Int = 1, modifiers: UInt32 = 0) {
        screen.down(p, button: 0, clicks: clicks, modifiers: modifiers)
        screen.up(p, button: 0, clicks: clicks, modifiers: modifiers)
        draw(screen)
    }

    private func focused(_ screen: Screen) throws -> UInt32 {
        var session: UInt32?
        screen.onFieldSync = { field, _ in session = field?.session }
        click(screen, inside)
        records = []
        return try XCTUnwrap(session)
    }

    private func type(_ screen: Screen, _ text: String, _ session: UInt32) {
        for character in text { screen.edit(0, session: session, range: nil, text: String(character), selected: nil) }
    }

    private var log: [String] {
        records.map { fields in
            let kind = fields["kind"]?.text ?? ""
            switch kind {
            case "insert", "paste", "set": return kind + ":" + (fields["text"]?.text ?? "")
            case "command": return (fields["name"]?.text ?? "") + (fields["shift"]?.isTruthy == true ? "+shift" : "")
            case "focus": return fields["focused"]?.isTruthy == true ? "focus" : "blur"
            default: return kind
            }
        }
    }

    private func node(_ screen: Screen) throws -> Access.Node { try XCTUnwrap(screen.accessNodes().first { $0.element.kind == .keyEntry }) }

    func testClicksFocusAndReportThePointInsideTheEntry() throws {
        let screen = try entry()
        click(screen, inside)
        XCTAssertTrue(screen.editing)
        XCTAssertEqual(log, ["focus", "click"])
        click(screen, inside, clicks: 2, modifiers: 1)
        XCTAssertEqual(log, ["focus", "click", "click"])
        XCTAssertEqual(records[1], ["kind": "click", "x": 30.0, "y": 10.0, "clicks": 1, "shift": false, "wasFocused": false])
        XCTAssertEqual(records[2], ["kind": "click", "x": 30.0, "y": 10.0, "clicks": 2, "shift": true, "wasFocused": true])
    }

    func testADragReportsPointsUntilTheRelease() throws {
        let screen = try entry()
        screen.down(inside, button: 0, clicks: 2, modifiers: 0)
        screen.move(CGPoint(x: 90, y: 50), held: true)
        screen.move(CGPoint(x: 260, y: 10), held: true)
        screen.up(CGPoint(x: 260, y: 10), button: 0, clicks: 2, modifiers: 0)
        screen.move(CGPoint(x: 90, y: 50), held: false)
        let drags = records.filter { $0["kind"]?.text == "drag" }
        XCTAssertEqual(drags.map { [$0["x"]?.asDouble, $0["y"]?.asDouble] }, [[90, 10], [260, -30]])
        XCTAssertEqual(drags.map { $0["clicks"]?.asInt }, [2, 2])
    }

    func testTypedCharactersAndKeysArriveAsRecords() throws {
        let screen = try entry(), session = try focused(screen)
        type(screen, "1., ", session)
        XCTAssertEqual(log, ["insert:1", "insert:.", "insert:,", "insert: "])
        records = []
        for name in ["backspace", "delete", "left", "right", "home", "end", "up", "down", "a", "z", "pageup", "pagedown"] { screen.key(name, modifiers: 0) }
        XCTAssertEqual(log, ["deleteBackward", "deleteForward", "left", "right", "home", "end", "home", "end", "selectAll"])
        records = []
        for name in ["backspace", "delete", "left", "right"] { screen.key(name, modifiers: jump) }
        for name in ["backspace", "left", "right", "home", "end"] { screen.key(name, modifiers: 1) }
        screen.key("left", modifiers: jump | 1)
        XCTAssertEqual(log, ["deleteToStart", "deleteToEnd", "home", "end", "deleteBackward", "left+shift", "right+shift", "home+shift", "end+shift", "home+shift"])
    }

    func testPasteCopyAndCutUseTheDocumentsSelection() throws {
        let screen = try entry(text: "1🙂34.5", selection: [3, 1]), session = try focused(screen)
        screen.edit(4, session: session, range: nil, text: "7,25", selected: nil)
        screen.type("8")
        screen.key("c", modifiers: 16)
        screen.key("x", modifiers: 16)
        XCTAssertEqual(copied, ["🙂3", "🙂3"])
        XCTAssertEqual(log, ["paste:7,25", "paste:8", "cut"])
        screen.show(["sel": .list([.int(2), .int(2)])])
        draw(screen)
        screen.key("c", modifiers: 16)
        screen.key("x", modifiers: 16)
        XCTAssertEqual(copied.count, 2)
        XCTAssertEqual(log.count, 3)
    }

    func testReturnSubmitsTheTextAndEscapeEndsEditing() throws {
        let screen = try entry()
        _ = try focused(screen)
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(submitted, ["12.5"])
        screen.key("escape", modifiers: 0)
        XCTAssertFalse(screen.editing)
        XCTAssertEqual(log, ["blur"])
    }

    func testTabMovesThroughTheEntryInDocumentOrder() throws {
        let screen = try entry()
        click(screen, CGPoint(x: 30, y: 10))
        for (key, back, expected) in [("tab", 0, "focus"), ("tab", 0, "blur"), ("tab", 1, "focus"), ("tab", 1, "blur")] as [(String, UInt32, String)] {
            screen.key(key, modifiers: back)
            XCTAssertEqual(log.last, expected)
        }
        XCTAssertEqual(records.count, 4)
        screen.type("a")
        XCTAssertEqual(screen.text("before"), "a")
    }

    func testEveryKeySeesTheDocumentsAnswerToTheOneBefore() throws {
        let screen = try open("""
        state amount = ""
        component Field(text) {
            KeyEntry(text: text, selection: [0, count(text)]).frame(width: 200, height: 120).id("entry")
                .onChange { if newValue.kind == "insert" { amount = text + newValue.text } }.onTap { emit("submit", text) }
        }
        Field(text: amount)
        """)
        let session = try focused(screen)
        type(screen, "740", session)
        screen.key("c", modifiers: 16)
        screen.key("enter", modifiers: 0)
        XCTAssertEqual(copied, ["740"])
        XCTAssertEqual(submitted, ["740"])
    }

    func testADisabledEntryKeepsTheKeyboardButIgnoresEdits() throws {
        let screen = try entry(selection: [0, 2], modifiers: ".disabled(on)"), session = try focused(screen)
        screen.show(["on": .bool(true)])
        draw(screen)
        XCTAssertTrue(screen.editing)
        type(screen, "1", session)
        screen.edit(4, session: session, range: nil, text: "2", selected: nil)
        for name in ["backspace", "a", "x", "enter"] { screen.key(name, modifiers: 0) }
        click(screen, inside)
        try screen.perform(node(screen), .edit, value: .nan, text: "5")
        XCTAssertEqual(log, [])
        XCTAssertEqual(submitted, [])
        XCTAssertEqual(copied, [])
        screen.key("c", modifiers: 16)
        XCTAssertEqual(copied, ["12"])
        screen.show(["on": .bool(false)])
        draw(screen)
        type(screen, "1", session)
        XCTAssertEqual(log, ["insert:1"])
        screen.show(["on": .bool(true)])
        draw(screen)
        screen.key("tab", modifiers: 0)
        XCTAssertEqual(log, ["insert:1", "blur"])
        screen.type("a")
        XCTAssertEqual(screen.text("after"), "a")
        screen.key("tab", modifiers: 1)
        XCTAssertEqual(log, ["insert:1", "blur"])
    }

    func testABusyEntryKeepsTheKeyboardButIgnoresEdits() throws {
        let screen = try entry(selection: [0, 2], modifiers: ".busy(on)"), session = try focused(screen)
        screen.show(["on": .bool(true)])
        draw(screen)
        type(screen, "1", session)
        screen.edit(4, session: session, range: nil, text: "2", selected: nil)
        for name in ["backspace", "x", "enter"] { screen.key(name, modifiers: 0) }
        XCTAssertFalse(try node(screen).enabled)
        XCTAssertEqual(log, [])
        XCTAssertEqual(submitted, [])
        XCTAssertEqual(copied, [])
        screen.show(["on": .bool(false)])
        draw(screen)
        type(screen, "1", session)
        XCTAssertEqual(log, ["insert:1"])
    }

    func testAHiddenEntryLosesTheKeyboard() throws {
        let screen = try entry(modifiers: ".hidden(on)"), session = try focused(screen)
        screen.show(["on": .bool(true)])
        draw(screen)
        XCTAssertFalse(screen.editing)
        XCTAssertEqual(log, ["blur"])
        type(screen, "1", session)
        XCTAssertEqual(log, ["blur"])
    }

    func testComposedTextArrivesOnceWhenTheInputMethodFinishes() throws {
        let screen = try entry(), session = UInt64(try focused(screen))
        for text in ["7", "78"] { XCTAssertTrue(screen.imeSetComposingText(text, cursor: 1, session: session)) }
        XCTAssertEqual(log, [])
        for _ in 0 ..< 2 { XCTAssertTrue(screen.imeFinishComposingText(session: session)) }
        XCTAssertEqual(log, ["insert:78"])
        XCTAssertTrue(screen.imeSetComposingText("9", cursor: 1, session: session))
        XCTAssertTrue(screen.imeCommitText("9", cursor: 1, session: session))
        XCTAssertTrue(screen.imeFinishComposingText(session: session))
        XCTAssertEqual(log, ["insert:78", "insert:9"])
        XCTAssertTrue(screen.imeSetComposingText("5", cursor: 1, session: session))
        click(screen, CGPoint(x: 30, y: 10))
        XCTAssertFalse(screen.imeFinishComposingText(session: session))
        XCTAssertEqual(log.last, "blur")
    }

    func testRowsChangedBetweenKeysTakeTheHover() throws {
        let screen = try open("""
        state amount = ""
        VStack(spacing: 0, alignment: .leading) {
            KeyEntry(text: amount, selection: [0, 0]).frame(width: 200, height: 40)
                .onChange { if newValue.kind == "insert" { amount = amount + newValue.text } }
            List {
                for name in amount == "" ? ["a", "x"] : ["b", "c"] key name {
                    Rect().frame(width: 200, height: 40).onHover { emit("hover", name, hovering) }
                }
            }.frame(width: 200, height: 80)
        }
        """)
        var hovers: [String] = [], session: UInt32?
        screen.emitted = { name, args in
            if name == "hover" { hovers.append(args.map(\.text).joined(separator: " ")) }
            return true
        }
        screen.onFieldSync = { field, _ in session = field?.session }
        click(screen, CGPoint(x: 30, y: 10))
        screen.move(CGPoint(x: 30, y: 60), held: false)
        draw(screen)
        XCTAssertEqual(hovers, ["a true"])
        type(screen, "12", try XCTUnwrap(session))
        draw(screen)
        XCTAssertEqual(hovers, ["a true", "a false", "b true"])
    }

    func testTheInputMethodGetsNoText() throws {
        let screen = try entry(), session = try focused(screen)
        var seen: [String] = []
        screen.onFieldSync = { field, _ in seen.append(field?.edit.text ?? "none") }
        screen.edit(1, session: session, range: nil, text: "に", selected: nil)
        screen.edit(2, session: session, range: nil, text: "", selected: nil)
        screen.edit(3, session: session, range: 0..<2, text: "", selected: nil)
        screen.edit(0, session: session, range: nil, text: "", selected: nil)
        screen.edit(0, session: session + 1, range: nil, text: "9", selected: nil)
        XCTAssertTrue(screen.imeSetComposingText("9", cursor: 1, session: UInt64(session)))
        XCTAssertFalse(screen.imeSetComposingRegion(start: 0, end: 1, session: UInt64(session)))
        XCTAssertEqual(log, [])
        XCTAssertNil(screen.index(session, inside))
        XCTAssertEqual(screen.caret(session, 0..<0), CGRect(x: 0, y: 40, width: 200, height: 40))
        XCTAssertTrue(screen.imeCommitText("9", cursor: 1, session: UInt64(session)))
        XCTAssertTrue(screen.imeDeleteSurrounding(before: 1, after: 0, codePoints: false, session: UInt64(session)))
        XCTAssertTrue(screen.imePerformAction(103, session: UInt64(session)))
        XCTAssertTrue(screen.imePerformAction(4, session: UInt64(session)))
        XCTAssertEqual(log, ["insert:9", "deleteBackward", "left"])
        XCTAssertEqual(submitted, ["12.5"])
        XCTAssertEqual(Set(seen), [""])
    }

    func testAScreenReaderGetsATextFieldAndSetsItsValue() throws {
        let screen = try entry()
        let shown = try node(screen)
        XCTAssertEqual([shown.label, shown.value, shown.help], ["Amount", "12.5", "12.5 coins"])
        XCTAssertEqual(shown.role, .field)
        XCTAssertEqual(shown.allowed, [.focus, .edit, .reveal])
        XCTAssertFalse(shown.focused)
        screen.perform(shown, .edit, value: .nan, text: "7")
        XCTAssertEqual(log, ["set:7"])
        screen.perform(shown, .focus, value: .nan, text: "")
        XCTAssertEqual(log, ["set:7", "focus"])
        XCTAssertTrue(try node(screen).focused)
        let locked = try node(entry(modifiers: ".disabled(true)"))
        XCTAssertFalse(locked.enabled)
        XCTAssertEqual(locked.allowed, [.reveal])
        XCTAssertNil(try entry(modifiers: ".accessibility(role: \"sensitive\")").accessNodes().first { $0.element.kind == .keyEntry })
    }

    func testBrokenSelectionsStayInsideTheText() throws {
        for (selection, expected) in [("[]", ""), ("nil", ""), ("[\"a\", 2]", ""), ("[-5, 2]", "12"), ("[3, 900]", "5"), ("[900, -900]", "12.5"), ("[2]", "")] {
            let screen = try open("KeyEntry(text: \"12.5\", selection: \(selection)).frame(width: 200, height: 120).id(\"entry\").onChange { emit(\"edit\", newValue) }")
            _ = try focused(screen)
            XCTAssertEqual(try KeyEntry(node(screen).element).selected, expected, selection)
        }
    }

    func testTheEntryTakesNoEditMenu() throws {
        let screen = try entry()
        screen.down(inside, button: 1, clicks: 1, modifiers: 0)
        XCTAssertNil(screen.openMenu)
        XCTAssertEqual(log, [])
    }
}
