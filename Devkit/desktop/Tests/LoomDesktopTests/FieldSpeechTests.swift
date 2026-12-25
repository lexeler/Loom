@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class FieldSpeechTests: XCTestCase {
    private let size = CGSize(width: 300, height: 300)

    override func setUp() { prepareDesktopText() }

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { _, _ in true }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func node(_ screen: Screen, _ label: String = "Note") throws -> Access.Node {
        try XCTUnwrap(screen.accessNodes().first { $0.label == label })
    }

    private func speech(_ screen: Screen, _ label: String = "Note") throws -> FieldSpeech { try XCTUnwrap(node(screen, label).text) }

    private func select(_ screen: Screen, _ choice: String, in label: String = "Note") throws {
        screen.perform(try node(screen, label), .select, value: .nan, text: choice)
        screen.frame(size, scale: 1, time: 0)
    }

    private func note(_ text: String, _ options: String = "", width: Int = 200) throws -> Screen {
        try open("state note = \"\(text)\"\nVStack { TextField(\"Note\", text: $note)\(options).frame(width: \(width)) }")
    }

    private func texts(_ speech: FieldSpeech, _ text: String) -> [String] {
        let bytes = Array(text.utf8)
        return speech.runs.runs.map { String(decoding: bytes[$0.bytes], as: UTF8.self) }
    }

    func testOnlyTheFocusedFieldTellsItsCaretAndTheirPlaces() throws {
        let screen = try note("one 👍🏽")
        let calm = try speech(screen)
        XCTAssertEqual(calm.runs.runs.map(\.characters), [[1, 1, 1, 1, 8]])
        XCTAssertNil(calm.selection)
        XCTAssertTrue(calm.boxes.isEmpty)
        XCTAssertTrue(try node(screen).allowed.contains(.select))

        try select(screen, "0 5 0 1")
        let field = try XCTUnwrap(screen.painter.field)
        XCTAssertEqual(field.edit.anchor, 8)
        XCTAssertEqual(field.edit.caret, 1)
        let speech = try speech(screen), frame = try node(screen).frame
        XCTAssertEqual(speech.selection?.anchor, .init(run: 0, character: 5))
        XCTAssertEqual(speech.selection?.caret, .init(run: 0, character: 1))
        let box = try XCTUnwrap(speech.boxes.first.flatMap { $0 })
        XCTAssertTrue(frame.contains(box.frame), "\(box.frame) \(frame)")
        XCTAssertEqual(box.characters.count, 5)
        for (character, next) in zip(box.characters, box.characters.dropFirst()) { XCTAssertEqual(character.x + character.width, next.x, accuracy: 0.01) }
        XCTAssertEqual(Double(box.frame.minX) + box.characters[1].x, Double(try XCTUnwrap(screen.caret(field.session, 1..<1)).minX), accuracy: 0.01)
        XCTAssertEqual(box.characters.reduce(0) { $0 + $1.width }, Double(box.frame.width), accuracy: 0.01)
    }

    func testCharacterFramesExcludeTheFixedPartsOfAField() throws {
        let screen = try note("news", #".prefix("@").suffix("bot")"#)
        try select(screen, "0 0 0 4")
        let field = try XCTUnwrap(screen.painter.field), speech = try speech(screen)
        XCTAssertEqual(field.edit.selected, "news")
        let box = try XCTUnwrap(speech.boxes.first.flatMap { $0 })
        XCTAssertEqual(box.characters.count, 4)
        for (index, character) in box.characters.enumerated() {
            let rect = try XCTUnwrap(screen.caret(field.session, index..<index + 1))
            XCTAssertEqual(box.frame.minX + character.x, rect.minX, accuracy: 0.01)
            XCTAssertEqual(character.width, rect.width, accuracy: 0.01)
        }
    }

    func testAFieldPrefixCanOccupyALineBeforeTheValue() throws {
        let screen = try note("ab\\ncd", #".lineLimit(4).prefix("名\n@")"#)
        let speech = try speech(screen)
        XCTAssertEqual(texts(speech, "ab\ncd"), ["ab\n", "cd"])
        XCTAssertEqual(speech.runs.runs.map(\.line), [1, 2])
        try select(screen, "1 0 1 2")
        XCTAssertEqual(screen.painter.field?.edit.selected, "cd")
    }

    func testWrappedLinesAndBreaksAreRunsOfTheirLines() throws {
        let text = "one two three four five six\n\nend\n"
        let screen = try note("one two three four five six\\n\\nend\\n", ".lineLimit(9)", width: 100)
        try select(screen, "0 0 0 0")
        let field = try XCTUnwrap(screen.painter.field), speech = try speech(screen), made = texts(speech, text)
        XCTAssertEqual(made.joined(), text)
        XCTAssertGreaterThan(made.count, 5)
        XCTAssertEqual(Array(made.suffix(3)), ["\n", "end\n", ""])
        XCTAssertEqual(speech.runs.runs.map(\.line), Array(made.indices))
        XCTAssertFalse(speech.runs.runs.contains(where: \.joinsPrevious))
        let tops = speech.boxes.compactMap { $0?.frame.minY }
        XCTAssertEqual(tops, tops.sorted())
        XCTAssertEqual(Set(tops).count, tops.count)

        let wrap = made[0].utf16.count
        field.place(FieldSpot(offset: wrap, line: 0))
        XCTAssertEqual(try self.speech(screen).selection?.caret, .init(run: 0, character: wrap))
        field.place(FieldSpot(offset: wrap, line: 1))
        XCTAssertEqual(try self.speech(screen).selection?.caret, .init(run: 1, character: 0))
        field.edit.place(field.edit.length)
        XCTAssertEqual(try self.speech(screen).selection?.caret, .init(run: made.count - 1, character: 0))
        try select(screen, "0 \(wrap) 0 \(wrap)")
        XCTAssertEqual(screen.painter.field?.spot?.line, 0)
    }

    func testAnEmptyFieldAndItsPlaceholder() throws {
        let screen = try note("")
        XCTAssertEqual(try speech(screen).runs.runs.map(\.characters), [[]])
        try select(screen, "0 0 0 0")
        let speech = try speech(screen)
        XCTAssertEqual(speech.selection?.caret, .init(run: 0, character: 0))
        XCTAssertEqual(speech.boxes.first??.frame.width, 0)
    }

    func testMixedDirectionsAreSeparateRunsOfOneLine() throws {
        let screen = try note("ab שלום 12")
        XCTAssertEqual(texts(try speech(screen), "ab שלום 12"), ["ab שלום 12"])
        try select(screen, "0 0 0 0")
        let speech = try speech(screen), runs = speech.runs.runs
        let hebrew = try XCTUnwrap(runs.first { $0.isBackwards })
        XCTAssertEqual(texts(speech, "ab שלום 12").first { $0.contains("ש") }?.trimmingCharacters(in: .whitespaces), "שלום")
        XCTAssertEqual(runs.map(\.joinsPrevious), [false] + Array(repeating: true, count: runs.count - 1))
        let box = try XCTUnwrap(speech.boxes[runs.firstIndex(of: hebrew)!])
        let field = try XCTUnwrap(screen.painter.field)
        for (at, character) in box.characters.enumerated() where at < 4 {
            let own = try XCTUnwrap(screen.caret(field.session, 3 + at..<4 + at))
            let right = Double(box.frame.maxX) - character.x
            XCTAssertEqual(right - character.width, Double(own.minX), accuracy: 0.6, "\(at)")
            XCTAssertEqual(right, Double(own.maxX), accuracy: 0.6, "\(at)")
        }
    }

    func testOnlyVisibleLinesHavePlaces() throws {
        let screen = try note((1...40).map { "line \($0)" }.joined(separator: "\\n"), ".lineLimit(3).frame(height: 60)")
        try select(screen, "0 0 0 0")
        let speech = try speech(screen)
        XCTAssertEqual(speech.boxes.count, 40)
        XCTAssertNotNil(speech.boxes[0])
        XCTAssertNil(speech.boxes[20])
    }

    func testTheTextOfEveryFieldIsItsValue() throws {
        let screen = try open("""
        state note = "one two"
        VStack {
            TextField("Note", text: $note)
            SearchField("Find", text: $note)
            TokenField("To", text: $note, tokens: [["id": 1, "title": "Ann"]])
        }
        """)
        for label in ["Note", "Find", "To"] {
            for _ in 0..<2 {
                let node = try node(screen, label), speech = try XCTUnwrap(node.text, label)
                XCTAssertEqual(texts(speech, node.value).joined(), node.value, label)
                XCTAssertEqual(speech.runs.runs.reduce(0) { $0 + $1.bytes.count }, node.value.utf8.count, label)
                try select(screen, "0 1 0 3", in: label)
                XCTAssertEqual(screen.painter.field?.edit.selection, 1..<3, label)
            }
        }
    }

    func testASecureOrSecretFieldGivesNoText() throws {
        let screen = try open("""
        state word = "hunter2"
        VStack {
            TextField("Secure", text: $word).secure()
            TextField("Secret").secretField("password")
            SearchField("Search", text: $word).secure()
            TokenField("Token", text: $word, tokens: []).secure()
            CodeField(count: 7, code: $word).accessibilityLabel("Code")
            TextField("Open", text: $word)
        }
        """)
        for label in ["Secure", "Secret", "Search", "Token"] {
            let node = try node(screen, label)
            XCTAssertNil(node.text, label)
            XCTAssertFalse(node.allowed.contains(.select), label)
            screen.perform(node, .focus, value: .nan, text: "")
            screen.type("x")
            screen.frame(size, scale: 1, time: 0)
            XCTAssertNil(try self.node(screen, label).text, label)
            XCTAssertEqual(try self.node(screen, label).value, "", label)
        }
        XCTAssertEqual(screen.accessNodes().compactMap { $0.text == nil ? nil : $0.label }, ["Open"])
    }

    private func assertSecret(_ screen: Screen, _ step: String) throws {
        let node = try node(screen)
        XCTAssertNil(node.text, step)
        XCTAssertEqual(node.value, "", step)
        XCTAssertFalse(node.allowed.contains(.select), step)
    }

    func testAFieldThatBecomesSecureWhileItIsFocusedGivesNoText() throws {
        let screen = try open("state word = \"hunter2\"\nstate hides = false\nVStack { TextField(\"Note\", text: $word).secure(hides) }")
        try select(screen, "0 1 0 3")
        for step in ["first", "second"] {
            let open = try node(screen)
            XCTAssertEqual(open.value, "hunter2", step)
            XCTAssertEqual(open.text?.runs.runs.map(\.characters.count), [7], step)
            XCTAssertTrue(open.allowed.contains(.select), step)
            screen.change(0) { $0.set("hides", .bool(true)) }
            screen.frame(size, scale: 1, time: 0)
            XCTAssertNotNil(screen.painter.field, step)
            try assertSecret(screen, step)
            screen.change(0) { $0.set("hides", .bool(false)) }
            screen.frame(size, scale: 1, time: 0)
        }
    }

    func testAFieldThatGetsASecretNameWhileItIsFocusedGivesNoText() throws {
        let screen = try open("state name = \"\"\nVStack { TextField(\"Note\").secretField(name) }")
        func call(_ name: String) {
            screen.change(0) { $0.set("name", .string(name)) }
            screen.frame(size, scale: 1, time: 0)
        }
        screen.perform(try node(screen), .focus, value: .nan, text: "")
        screen.type("open")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try node(screen).value, "open")
        XCTAssertEqual(try speech(screen).runs.runs.map(\.characters.count), [4])
        for name in ["one", "two"] {
            call(name)
            try assertSecret(screen, name)
            screen.perform(try node(screen), .focus, value: .nan, text: "")
            screen.type("hunter")
            screen.frame(size, scale: 1, time: 0)
            XCTAssertNotNil(screen.painter.field, name)
            try assertSecret(screen, name)
        }
        call("")
        let plain = try node(screen)
        XCTAssertFalse(plain.value.contains("hunter"), plain.value)
        XCTAssertEqual(texts(try XCTUnwrap(plain.text), plain.value).joined(), plain.value)
    }

    func testTheRunsOfAnUnchangedTextAreKept() throws {
        let screen = try note("ab שלום 12"), text = "ab שלום 12"
        func block() throws -> TextBlock {
            let e = try XCTUnwrap(node(screen).element), field = screen.painter.field
            return FieldLayout(e, screen.type, field: field, texts: screen.painter.texts).block
        }
        XCTAssertEqual(try speech(screen).runs, LoomFieldTextRuns(text, lineStarts: [0]))
        XCTAssertEqual(try block().speech?.runs, try speech(screen).runs)
        try select(screen, "0 0 0 0")
        XCTAssertTrue(try speech(screen).runs.runs.contains(where: \.isBackwards))
        XCTAssertEqual(try block().speech?.turned, true)
        try block().speech?.runs = LoomFieldTextRuns("kept", lineStarts: [0])
        XCTAssertEqual(try speech(screen).runs, LoomFieldTextRuns("kept", lineStarts: [0]))
        screen.type("x")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(texts(try speech(screen), "x" + text).joined(), "x" + text)
    }

    func testNothingIsDescribedWithoutAScreenReader() throws {
        let screen = try note("one two")
        try select(screen, "0 0 0 0")
        XCTAssertFalse(loom_access_active())
        XCTAssertTrue(screen.described.isEmpty)
    }

    func testTheSelectionActionTurnsTheFieldToItsRunsAndCharacters() throws {
        let screen = try open("""
        state note = "one two"
        state other = "abc"
        state off = false
        state waiting = false
        VStack {
            TextField("Note", text: $note).disabled(off).busy(waiting)
            TextField("Other", text: $other)
        }
        """)
        try select(screen, "0 1 0 5")
        XCTAssertEqual(screen.painter.field?.edit.selection, 1..<5)
        try select(screen, "0 5 0 1")
        XCTAssertEqual(screen.painter.field?.edit.caret, 1)
        XCTAssertEqual(screen.painter.field?.edit.anchor, 5)
        try select(screen, "0 2 0 2", in: "Other")
        XCTAssertEqual(try node(screen, "Other").text?.selection?.caret, .init(run: 0, character: 2))
        XCTAssertNil(try speech(screen).selection)

        for refused in ["", "0 1", "9 0 0 1", "a b c d", "0 0 0 0 0"] {
            try select(screen, refused, in: "Note")
            XCTAssertEqual(screen.painter.field?.element?.style.placeholder, "Other", refused)
        }
        let earlier = try node(screen)
        screen.change(0) { $0.set("off", .bool(true)) }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertFalse(try node(screen).allowed.contains(.select))
        XCTAssertNotNil(try node(screen).text)
        screen.perform(earlier, .select, value: .nan, text: "0 0 0 1")
        XCTAssertEqual(screen.painter.field?.element?.style.placeholder, "Other")
        screen.change(0) { $0.set("off", .bool(false)); $0.set("waiting", .bool(true)) }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertFalse(try node(screen).allowed.contains(.select))
        screen.perform(earlier, .select, value: .nan, text: "0 0 0 1")
        XCTAssertEqual(screen.painter.field?.element?.style.placeholder, "Other")
    }

    func testASelectionInTextThatHasChangedStaysBetweenItsCharacters() throws {
        let screen = try note("one two three")
        try select(screen, "0 0 0 0")
        let earlier = try node(screen)
        let field = try XCTUnwrap(screen.painter.field)
        field.edit.reset("a👨‍👩‍👧")
        screen.perform(earlier, .select, value: .nan, text: "0 4 0 13")
        XCTAssertEqual(field.edit.anchor, 1)
        XCTAssertEqual(field.edit.caret, field.edit.length)
    }

    func testASelectionWaitsForTheInputMethod() throws {
        let screen = try note("one")
        try select(screen, "0 3 0 3")
        let field = try XCTUnwrap(screen.painter.field)
        field.edit.mark(with: "ni")
        try select(screen, "0 0 0 1")
        XCTAssertEqual(field.edit.marked, 3..<5)
        XCTAssertEqual(field.edit.selection, 5..<5)
    }

    func testTheSelectionActionHasTheNumberOfTheHost() { XCTAssertEqual(Access.Action.select.rawValue, 8) }
}
