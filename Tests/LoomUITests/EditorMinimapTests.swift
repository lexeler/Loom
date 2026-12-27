import AppKit
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomTools

final class EditorMinimapTests: XCTestCase {
    func testContentBeyondLineLimitDoesNotAffectTheMinimap() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 68, height: 460)
        let code = LoomCodeTextView(frame: frame)
        let minimap = CodeMinimapView(frame: frame)
        minimap.textView = code
        let visible = String(repeating: "    Text(\"🧑🏽‍💻 Café\")\n\n  state value = 1\r\n", count: 1200)
        let large = visible + String(repeating: "Rectangle()\n", count: 4000)
        XCTAssertEqual(try snapshot(visible, in: code, minimap: minimap), try snapshot(large, in: code, minimap: minimap))
        XCTAssertNotEqual(try snapshot(visible, in: code, minimap: minimap), try snapshot("\n", in: code, minimap: minimap))
    }

    func testRowsNearTheEndOfALongDocumentAppearInTheMinimap() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 68, height: 460)
        let code = LoomCodeTextView(frame: frame)
        let minimap = CodeMinimapView(frame: frame)
        minimap.textView = code
        var rows = Array(repeating: "", count: 2400)
        let blank = try snapshot(rows.joined(separator: "\n"), in: code, minimap: minimap)
        for i in 2200..<2240 { rows[i] = "Text(\"Near the end of the document\")" }
        let marked = try snapshot(rows.joined(separator: "\n"), in: code, minimap: minimap)
        XCTAssertNotEqual(blank, marked)
        let windowsLines = try snapshot(rows.joined(separator: "\r\n"), in: code, minimap: minimap)
        XCTAssertEqual(marked, windowsLines)
    }

    func testMixedEndingsKeepBlankRowsAndGraphemeWidths() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 68, height: 460)
        let code = LoomCodeTextView(frame: frame)
        let minimap = CodeMinimapView(frame: frame)
        minimap.textView = code
        let mixed = "\r\n\t Text(\"👩🏽‍💻e\u{301}画\")\r\n\n  state value = 2\n// end\r\n"
        let plain = "\n  Text(\"abc\")\n\n  state value = 2\n// end\n"
        let expected = try snapshot(plain, in: code, minimap: minimap)
        XCTAssertEqual(try snapshot(mixed, in: code, minimap: minimap), expected)
        XCTAssertNotEqual(try snapshot(plain + "Text(1)", in: code, minimap: minimap), expected)
    }

    func testLongLineKeepsQuoteBeyondTheVisibleWidth() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 68, height: 460)
        let code = LoomCodeTextView(frame: frame)
        let minimap = CodeMinimapView(frame: frame)
        minimap.textView = code
        let short = String(repeating: "a", count: 100)
        let long = String(repeating: "a", count: 5000)
        let expected = try snapshot(short + "\"x\"\n", in: code, minimap: minimap)
        XCTAssertEqual(try snapshot(long + "\"x\"\r\n", in: code, minimap: minimap), expected)
        XCTAssertNotEqual(try snapshot(long + "\r\n", in: code, minimap: minimap), expected)
    }

    private func snapshot(_ source: String, in code: LoomCodeTextView, minimap: CodeMinimapView) throws -> Data {
        code.string = source
        minimap.scheduleRender(immediate: true)
        return try XCTUnwrap(minimap.host.loomView.snapshotPNG(scale: 1))
    }
}
