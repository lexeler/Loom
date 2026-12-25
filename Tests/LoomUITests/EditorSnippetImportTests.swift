import AppKit
import LoomTools
import XCTest

final class EditorSnippetImportTests: XCTestCase {
    func testInsertKeepsTheRequestedImportWhenReplacingTheDocument() throws {
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let scroll = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSScrollView }.first)
        let view = try XCTUnwrap(scroll.documentView as? NSTextView)
        let snippet = "Text(format.bytes(1536))"
        for source in ["import time\nText()", "import format\nText()"] {
            editor.setText(source, language: .loom)
            view.setSelectedRange(NSRange(location: 0, length: source.utf16.count))
            editor.insert(snippet, importing: "format")
            XCTAssertEqual(editor.text, "import format\n" + snippet)
        }
    }

    func testInsertAfterFinalImportWithoutTrailingNewline() throws {
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let source = "import existing"
        editor.setText(source, language: .loom)
        let scroll = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSScrollView }.first)
        let view = try XCTUnwrap(scroll.documentView as? NSTextView)
        view.setSelectedRange(NSRange(location: source.utf16.count, length: 0))
        editor.insert("Text(\"demo\")", importing: "extra")
        XCTAssertEqual(editor.text, "import existing\nimport extra\nText(\"demo\")")
    }

    func testInsertKeepsExistingCRLFImport() throws {
        for (requested, expectedHeader) in [
            ("extra", "import extra\r\n"),
            ("other", "import extra\r\nimport other\r\n")
        ] {
            let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            let source = "import extra\r\n"
            editor.setText(source, language: .loom)
            let scroll = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSScrollView }.first)
            let view = try XCTUnwrap(scroll.documentView as? NSTextView)
            view.setSelectedRange(NSRange(location: source.utf16.count, length: 0))
            editor.insert("Text(\"demo\")", importing: requested)
            XCTAssertEqual(editor.text, expectedHeader + "Text(\"demo\")")
        }
    }
}
