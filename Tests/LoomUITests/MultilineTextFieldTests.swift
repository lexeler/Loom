import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTools
@_spi(LoomTools) @testable import LoomUI

final class MultilineTextFieldTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private let source = """
    state draft = ""
    state sent = ""
    VStack(spacing: 0) {
        TextField("Message", text: $draft).lineLimit(lines).fillWidth().onTap { sent = draft; draft = "" }.id("composer")
        TextField("Name", text: $draft).fillWidth().id("plain")
        Spacer()
    }
    """

    private func make(lines: Int, source: String? = nil) throws -> LoomView {
        let doc = try LoomCompiler.compile("state lines = \(lines)\n" + (source ?? self.source))
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 320, height: 400))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func height(_ view: LoomView, _ id: String) throws -> CGFloat {
        try XCTUnwrap(view.element(id: id)).frame.height
    }

    func testHeightGrowsWithLinesAndStopsAtTheLimit() throws {
        let view = try make(lines: 4)
        XCTAssertEqual(try height(view, "composer"), 28)
        view.runtime.set("draft", .string("one\ntwo"))
        view.updateNow()
        let two = try height(view, "composer")
        XCTAssertGreaterThan(two, 28)
        view.runtime.set("draft", .string("one\ntwo\nthree\nfour"))
        view.updateNow()
        let four = try height(view, "composer")
        XCTAssertEqual(four - 28, (two - 28) * 3, accuracy: 0.5)
        view.runtime.set("draft", .string("1\n2\n3\n4\n5\n6\n7\n8"))
        view.updateNow()
        XCTAssertEqual(try height(view, "composer"), four)
        XCTAssertEqual(try height(view, "plain"), 28)
    }

    func testLongTextWrapsInsteadOfScrollingSideways() throws {
        let view = try make(lines: 5)
        view.runtime.set("draft", .string(String(repeating: "wrapping words ", count: 20)))
        view.updateNow()
        XCTAssertGreaterThan(try height(view, "composer"), 28)
        let field = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "composer"))))
        XCTAssertEqual(field.cell?.wraps, true)
        XCTAssertEqual(field.cell?.usesSingleLineMode, false)
        let plain = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "plain"))))
        XCTAssertEqual(plain.cell?.usesSingleLineMode, true)
        XCTAssertEqual(plain.cell?.isScrollable, true)
    }

    func testLineLimitOfOneKeepsTheSingleLineField() throws {
        let view = try make(lines: 1)
        view.runtime.set("draft", .string("one\ntwo"))
        view.updateNow()
        XCTAssertEqual(try height(view, "composer"), 28)
        let field = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "composer"))))
        XCTAssertEqual(field.cell?.usesSingleLineMode, true)
    }

    func testShiftOrOptionReturnAddsALineAndReturnRunsOnTap() throws {
        let view = try make(lines: 5)
        let element = try XCTUnwrap(view.element(id: "composer"))
        let field = try XCTUnwrap(view.textField(for: element))
        view.runtime.set("draft", .string("hello"))
        view.updateNow()
        XCTAssertTrue(view.window?.makeFirstResponder(field) == true)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        XCTAssertEqual(view.runtime.value(of: "draft"), .string("hello\n"))
        XCTAssertEqual(view.runtime.value(of: "sent"), .string(""))
        editor.insertText("world", replacementRange: editor.selectedRange())
        XCTAssertEqual(view.runtime.value(of: "draft"), .string("hello\nworld"))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(view.runtime.value(of: "sent"), .string("hello\nworld"))
        XCTAssertTrue(LoomMultilineField.insertsNewline(#selector(NSResponder.insertNewline(_:)), modifiers: .shift))
        XCTAssertTrue(LoomMultilineField.insertsNewline(#selector(NSResponder.insertLineBreak(_:)), modifiers: []))
        XCTAssertFalse(LoomMultilineField.insertsNewline(#selector(NSResponder.insertNewline(_:)), modifiers: []))
    }

    func testReturnClearsTheActiveEditorBeforeTheNextMessage() throws {
        for lines in [1, 5] {
            let view = try make(lines: lines)
            let field = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "composer"))))
            XCTAssertTrue(view.window?.makeFirstResponder(field) == true)
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.insertText("first", replacementRange: editor.selectedRange())
            view.updateNow()
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "sent"), .string("first"))
            XCTAssertEqual(view.runtime.value(of: "draft"), .string(""))
            XCTAssertTrue(field.currentEditor() === editor)
            XCTAssertEqual(editor.string, "")
            editor.insertText("next", replacementRange: editor.selectedRange())
            XCTAssertEqual(view.runtime.value(of: "draft"), .string("next"))
        }
    }

    func testContentTypeReachesTheNativeField() throws {
        guard #available(macOS 11.0, *) else { return }
        let view = try make(lines: 1, source: """
        state user = ""
        state pass = ""
        state code = ""
        state kind = "password"
        VStack {
            TextField("Email", text: $user).contentType("username").id("user")
            TextField("Password", text: $pass).secure().contentType(kind).id("pass")
            TextField("Code", text: $code).contentType("oneTimeCode").id("code")
            TextField("Other", text: $code).contentType("street").id("other")
        }
        """)
        func type(_ id: String) throws -> NSTextContentType? { try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: id)))).contentType }
        XCTAssertEqual(try type("user"), .username)
        XCTAssertEqual(try type("pass"), .password)
        XCTAssertEqual(try type("code"), .oneTimeCode)
        XCTAssertNil(try type("other"))
        view.runtime.set("kind", .string(""))
        view.updateNow()
        XCTAssertNil(try type("pass"))
    }

    func testTypingPastingAndComposingKeepToAllow() throws {
        let view = try make(lines: 1, source: """
        state amount = ""
        state pin = ""
        state changes = 0
        VStack {
            TextField("Amount", text: $amount).allow("[0-9.,]").onChange { changes += 1 }.id("amount")
            TextField("PIN", text: $pin).secure().allow("[0-9]").id("pin")
        }
        """)
        let amount = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "amount"))))
        XCTAssertTrue(view.window?.makeFirstResponder(amount) == true)
        var editor = try XCTUnwrap(amount.currentEditor() as? NSTextView)
        editor.insertText("12", replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 0, length: 2))
        editor.insertText("abc", replacementRange: editor.selectedRange())
        XCTAssertEqual(editor.string, "12")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 2))
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        editor.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        editor.insertText("a", replacementRange: editor.markedRange())
        XCTAssertEqual(editor.string, "12")
        editor.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: editor.markedRange())
        editor.insertText("a", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.string, "12")
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        editor.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        XCTAssertTrue(view.window?.makeFirstResponder(nil) == true)
        XCTAssertEqual(amount.stringValue, "12")
        XCTAssertEqual(view.runtime.value(of: "amount"), .string("12"))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(1))
        XCTAssertTrue(view.window?.makeFirstResponder(amount) == true)
        editor = try XCTUnwrap(amount.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        editor.setMarkedText("5", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        XCTAssertTrue(view.window?.makeFirstResponder(nil) == true)
        XCTAssertEqual(amount.stringValue, "125")
        XCTAssertEqual(view.runtime.value(of: "amount"), .string("125"))

        let pin = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "pin"))))
        XCTAssertTrue(view.window?.makeFirstResponder(pin) == true)
        editor = try XCTUnwrap(pin.currentEditor() as? NSTextView)
        editor.insertText("34", replacementRange: editor.selectedRange())
        editor.insertText("a", replacementRange: editor.selectedRange())
        XCTAssertEqual(editor.string, "34")
        XCTAssertEqual(view.runtime.value(of: "pin"), .string("34"))
    }

    func testSubmitReplacementDoesNotEchoAnEditOrMoveAnUnchangedSelection() throws {
        let view = try make(lines: 1, source: """
        state draft = "start"
        state changes = 0
        TextField("Title", text: $draft).onChange { changes += 1 }.onTap { draft = "next" }.id("title")
        """)
        XCTAssertTrue(view.focusField(id: "title"))
        let field = try XCTUnwrap(view.textInputResponder(id: "title") as? NSTextField)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.string, "next")
        let selection = NSRange(location: 1, length: 2)
        editor.setSelectedRange(selection)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(0))
    }

    func testTestRunnerSeesTheHeight() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("multiline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try ("state lines = 3\n" + source).write(to: dir.appendingPathComponent("composer.loom"), atomically: true, encoding: .utf8)
        try """
        test "grows to three lines" {
            expect(element("composer").frame.height == 28)
            type("composer", "a\\nb")
            expect(element("composer").frame.height > 28)
            type("composer", "\\nc\\nd\\ne")
            expect(element("composer").frame.height < 80)
            focus("composer")
            key("return")
            expect(state("sent") == "a\\nb\\nc\\nd\\ne" && element("composer").frame.height == 28)
        }
        """.write(to: dir.appendingPathComponent("composer.test.loom"), atomically: true, encoding: .utf8)
        let report = try LoomDeveloperTools().test(dir.appendingPathComponent("composer.test.loom"))
        XCTAssertEqual(report.failed, 0, report.tests.compactMap(\.error).joined(separator: "\n"))
        XCTAssertEqual(report.passed, 1)
    }

    func testTypingInAFieldWithoutABindingRunsOnChange() throws {
        let view = try make(lines: 1, source: """
        state seen = ""
        VStack {
            TextField("Name").fillWidth().onChange { seen = newValue }.id("free")
            Spacer()
        }
        """)
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSTextField }.first)
        view.window?.makeFirstResponder(field)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("Ann", replacementRange: editor.selectedRange())
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "seen"), .string("Ann"))
        XCTAssertEqual(editor.string, "Ann")
    }

    func testLineBreaksPastedIntoAOneLineFieldBecomeSpaces() throws {
        let view = try make(lines: 1, source: """
        state name = ""
        state pin = ""
        state note = ""
        VStack {
            TextField("Name", text: $name).id("name")
            TextField("PIN", text: $pin).secure().allow("[0-9]").id("pin")
            TextField("Note", text: $note).lineLimit(3).id("note")
        }
        """)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        func paste(_ text: String, into id: String) throws {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            XCTAssertTrue(view.focusField(id: id))
            let field = try XCTUnwrap(view.textInputResponder(id: id) as? NSTextField)
            _ = try XCTUnwrap(field.currentEditor() as? NSTextView).readSelection(from: pasteboard, type: .string)
        }
        try paste("Anna\r\nMaria\n", into: "name")
        XCTAssertEqual(view.runtime.value(of: "name"), .string("Anna Maria"))
        try paste("1234\n", into: "pin")
        XCTAssertEqual(view.runtime.value(of: "pin"), .string("1234"))
        try paste("one\ntwo", into: "note")
        XCTAssertEqual(view.runtime.value(of: "note"), .string("one\ntwo"))
        try paste("\r\n", into: "name")
        XCTAssertEqual(view.runtime.value(of: "name"), .string("Anna Maria"))
    }
}
